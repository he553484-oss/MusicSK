#if os(iOS)
import AVFAudio
import MediaPlayer
import SwiftUI
import UIKit

struct SystemVolumeRow: View {
    var hugsGlyphs: Bool
    var onEditingChanged: (Bool) -> Void
    @State private var volume = AVAudioSession.sharedInstance().outputVolume
    @State private var targetVolume: Float?
    @State private var editing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            speaker(volume == 0 ? "speaker.slash.fill" : "speaker.fill",
                    alignment: hugsGlyphs ? .leading : .center)
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fraction = CGFloat(min(max(targetVolume ?? volume, 0), 1))
                let barHeight: CGFloat = editing ? 11 : 7
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.24))
                        .frame(height: barHeight)
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(editing ? 0.96 : 0.85))
                        .frame(width: max(barHeight, width * fraction), height: barHeight)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !editing {
                                editing = true
                                onEditingChanged(true)
                            }
                            let next = Float(min(max(value.location.x / width, 0), 1))
                            targetVolume = next
                            volume = next
                        }
                        .onEnded { value in
                            let next = Float(min(max(value.location.x / width, 0), 1))
                            targetVolume = next
                            volume = next
                            editing = false
                            onEditingChanged(false)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                if !editing { targetVolume = nil }
                            }
                        }
                )
                .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: editing)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(
                SystemVolumeBridge(targetVolume: targetVolume, onVolumeChanged: { actual in
                    if !editing {
                        volume = actual
                    }
                })
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            )
            speaker("speaker.wave.3.fill", alignment: hugsGlyphs ? .trailing : .center)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((volume * 100).rounded()))%")
    }

    private func speaker(_ symbol: String, alignment: Alignment) -> some View {
        Image(systemName: symbol)
            .scaledFont(size: 12, weight: .semibold)
            .foregroundStyle(.white.opacity(0.7))
            .frame(width: 16, height: 16, alignment: alignment)
            .playerGlyph()
            .accessibilityHidden(true)
    }
}

private struct SystemVolumeBridge: UIViewRepresentable {
    var targetVolume: Float?
    var onVolumeChanged: (Float) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onVolumeChanged: onVolumeChanged)
    }

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.showsVolumeSlider = true
        view.showsRouteButton = false
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        context.coordinator.connect(to: view)
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        context.coordinator.onVolumeChanged = onVolumeChanged
        if let targetVolume {
            context.coordinator.setSystemVolume(targetVolume, in: uiView)
        }
    }

    static func dismantleUIView(_ uiView: MPVolumeView, coordinator: Coordinator) {
        coordinator.disconnect()
    }

    @MainActor
    final class Coordinator: NSObject {
        var onVolumeChanged: (Float) -> Void
        private var observation: NSKeyValueObservation?
        private weak var cachedSlider: UISlider?

        init(onVolumeChanged: @escaping (Float) -> Void) {
            self.onVolumeChanged = onVolumeChanged
        }

        func connect(to view: MPVolumeView) {
            cachedSlider = findSlider(in: view)
            observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.observation != nil else { return }
                    self.onVolumeChanged(AVAudioSession.sharedInstance().outputVolume)
                }
            }
        }

        func setSystemVolume(_ value: Float, in view: MPVolumeView) {
            let slider = cachedSlider ?? findSlider(in: view)
            cachedSlider = slider
            guard let slider else { return }
            let clamped = min(max(value, 0), 1)
            if abs(slider.value - clamped) > 0.002 {
                slider.value = clamped
                slider.sendActions(for: .valueChanged)
            }
        }

        private func findSlider(in root: UIView) -> UISlider? {
            for sub in root.subviews {
                if let slider = sub as? UISlider { return slider }
                if let nested = findSlider(in: sub) { return nested }
            }
            return nil
        }

        func disconnect() {
            observation?.invalidate()
            observation = nil
        }
    }
}
#endif
