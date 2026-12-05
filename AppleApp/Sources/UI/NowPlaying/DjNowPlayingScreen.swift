import SwiftUI

/// Full-screen Auden DJ player (adapted from Auden `DjNowPlayingScreen.kt`, GPLv3).
struct DjNowPlayingScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PlaybackController.self) private var controller
    @State private var dj = AudenDJService.shared
    @State private var showAskSheet = false
    @State private var promptText = ""
    @State private var pulse = false

    var body: some View {
        ZStack {
            MeshBackdrop(seed: 7)
                .ignoresSafeArea()
            Color.black.opacity(0.32).ignoresSafeArea()

            VStack(spacing: 24) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                    Text("AUDEN DJ")
                        .font(.caption.weight(.bold))
                        .tracking(1.6)
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Button { showAskSheet = true } label: {
                        Image(systemName: "sparkles")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .padding(.horizontal, 24)

                Spacer()

                // Animated DJ Cover
                ZStack {
                    Circle()
                        .fill(AudenAccentStore.shared.choice.color.opacity(0.28))
                        .frame(width: 220, height: 220)
                        .scaleEffect(reduceMotion ? 1 : (dj.isSpeaking || pulse ? 1.06 : 0.96))
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: 1.2).repeatForever(autoreverses: true),
                            value: pulse
                        )
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 180, height: 180)
                    Image(systemName: dj.isLoading ? "ellipsis" : (dj.isSpeaking ? "waveform" : "waveform.circle.fill"))
                        .font(.system(size: 64, weight: .semibold))
                        .foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: !reduceMotion && (dj.isSpeaking || dj.isLoading))
                }
                .onAppear { pulse = true }

                VStack(spacing: 8) {
                    Text(dj.activeTheme.label)
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                    if let current = controller.current {
                        Text("\(current.title) — \(current.artist)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 24)

                Text(dj.currentScript.isEmpty ? "Tap Ask DJ or Surprise Me to start a curated mix." : dj.currentScript)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 28)
                    .frame(minHeight: 60)

                if let note = dj.lastError {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.6))
                }

                Spacer()

                // Transport + DJ Controls
                HStack(spacing: 32) {
                    Button {
                        Task { await dj.surpriseMe(controller: controller) }
                    } label: {
                        Image(systemName: "die.face.5.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }

                    Button {
                        controller.togglePlayPause()
                    } label: {
                        Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 60))
                            .foregroundStyle(.white)
                    }

                    Button {
                        controller.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }
                }

                HStack(spacing: 12) {
                    Button("Ask DJ") { showAskSheet = true }
                        .buttonStyle(.borderedProminent)
                        .tint(AudenAccentStore.shared.choice.color)
                    Button("Surprise Me") {
                        Task { await dj.surpriseMe(controller: controller) }
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
                .padding(.bottom, 24)
            }
            .padding(.top, 12)
        }
        .sheet(isPresented: $showAskSheet) {
            NavigationStack {
                Form {
                    Section("What do you want to hear?") {
                        TextField("e.g. Late night synthwave, 90s rock, chill…", text: $promptText)
                        Button("Start Mix") {
                            let q = promptText
                            promptText = ""
                            showAskSheet = false
                            Task { await dj.ask(prompt: q, controller: controller) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Section("Moods") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                            ForEach(AudenDJService.DjMood.allCases) { mood in
                                Button(mood.rawValue) {
                                    showAskSheet = false
                                    Task { await dj.start(theme: .mood(mood), controller: controller) }
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .navigationTitle("Ask Auden DJ")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { showAskSheet = false }
                    }
                }
            }
        }
    }
}
