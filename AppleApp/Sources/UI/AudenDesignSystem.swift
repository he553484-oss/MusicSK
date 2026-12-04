import SwiftUI
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(AVKit) && !os(macOS)
import AVKit
#endif

// MARK: - Auden Accent Palette (adapted from Auden AppAccent.kt, GPLv3)

enum AudenAccentChoice: String, CaseIterable, Identifiable {
    case blue, red, green, lime, yellow, orange, pink, magenta, violet, white

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .blue: return Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
        case .red: return Color(red: 0xFC / 255, green: 0x3C / 255, blue: 0x53 / 255)
        case .green: return Color(red: 0x03 / 255, green: 0xBA / 255, blue: 0x9E / 255)
        case .lime: return Color(red: 0xB5 / 255, green: 0xD6 / 255, blue: 0x09 / 255)
        case .yellow: return Color(red: 0xFE / 255, green: 0xCA / 255, blue: 0x36 / 255)
        case .orange: return Color(red: 0xFD / 255, green: 0x7F / 255, blue: 0x66 / 255)
        case .pink: return Color(red: 0xF7 / 255, green: 0x70 / 255, blue: 0xAA / 255)
        case .magenta: return Color(red: 0xDB / 255, green: 0x69 / 255, blue: 0xDB / 255)
        case .violet: return Color(red: 0x9F / 255, green: 0x5B / 255, blue: 0xFC / 255)
        case .white: return .white
        }
    }

    func resolved(for scheme: ColorScheme) -> Color {
        self == .white && scheme == .light ? .black : color
    }
}

@MainActor @Observable
final class AudenAccentStore {
    static let shared = AudenAccentStore()
    private static let key = "auden.accent.choice"

    var choice: AudenAccentChoice {
        didSet { UserDefaults.standard.set(choice.rawValue, forKey: Self.key) }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.key)
        self.choice = saved.flatMap(AudenAccentChoice.init(rawValue:)) ?? .blue
    }
}

// MARK: - Auden Motion Constants (adapted from Auden CoverTransition.kt & NowPlayingScreen.kt)

enum AudenMotion {
    static let shimmerPeriod: Double = 1.4
    static let lyricSettle: Double = 0.32
    static let tintFade: Double = 0.26
    static let deckFadeIn: Double = 0.70
    static let meshRefresh: Double = 3.0

    static func coverSpring(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.31, dampingFraction: 1.0)
    }

    static func lyricAnimation(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.10) : .easeInOut(duration: lyricSettle)
    }
}

// MARK: - Auden Skeletons (adapted from Auden Skeletons.kt)

struct AudenSkeletonBox: View {
    var cornerRadius: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -0.6

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.secondary.opacity(0.16))
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        let band = max(geo.size.width * 0.5, 48)
                        LinearGradient(
                            colors: [.clear, Color.primary.opacity(0.10), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: band)
                        .offset(x: phase * (geo.size.width + band * 2) - band)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .onAppear {
                        withAnimation(.linear(duration: AudenMotion.shimmerPeriod).repeatForever(autoreverses: false)) {
                            phase = 1.0
                        }
                    }
                }
            }
    }
}

struct AudenSkeletonRow: View {
    var index: Int = 0
    private static let titleWidths: [CGFloat] = [0.68, 0.46, 0.58, 0.74, 0.52]
    private static let subtitleWidths: [CGFloat] = [0.34, 0.44, 0.27, 0.38, 0.31]

    var body: some View {
        HStack(spacing: 12) {
            AudenSkeletonBox(cornerRadius: 6)
                .frame(width: Theme.Metrics.rowArt, height: Theme.Metrics.rowArt)
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    AudenSkeletonBox(cornerRadius: 4)
                        .frame(width: geo.size.width * Self.titleWidths[index % Self.titleWidths.count], height: 13)
                }
                .frame(height: 13)
                GeometryReader { geo in
                    AudenSkeletonBox(cornerRadius: 4)
                        .frame(width: geo.size.width * Self.subtitleWidths[index % Self.subtitleWidths.count], height: 10)
                }
                .frame(height: 10)
            }
        }
        .padding(.vertical, 4)
    }
}

struct AudenSkeletonShelf: View {
    var count: Int = 4
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(0..<count, id: \.self) { idx in
                    VStack(alignment: .leading, spacing: 8) {
                        AudenSkeletonBox(cornerRadius: 10)
                            .frame(width: Theme.Metrics.shelfCard, height: Theme.Metrics.shelfCard)
                        AudenSkeletonBox(cornerRadius: 4)
                            .frame(width: Theme.Metrics.shelfCard * 0.72, height: 12)
                        AudenSkeletonBox(cornerRadius: 4)
                            .frame(width: Theme.Metrics.shelfCard * 0.48, height: 10)
                    }
                }
            }
            .padding(.horizontal, Theme.Metrics.l)
        }
    }
}

// MARK: - 2x2 Mosaic Cover (for local playlists)

struct AudenMosaicCover: View {
    let artworkURLs: [String]
    var cornerRadius: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            let urls = Array(artworkURLs.prefix(4))
            if urls.isEmpty {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.secondary.opacity(0.18))
                    .overlay(Image(systemName: "music.note.list").font(.title2).foregroundStyle(.secondary))
            } else if urls.count < 4 {
                AsyncImage(url: URL(string: urls[0])) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.18)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                VStack(spacing: 1) {
                    HStack(spacing: 1) {
                        tile(urls[0], size: half)
                        tile(urls[1], size: half)
                    }
                    HStack(spacing: 1) {
                        tile(urls[2], size: half)
                        tile(urls[3], size: half)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func tile(_ raw: String, size: CGFloat) -> some View {
        AsyncImage(url: URL(string: raw)) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            Color.secondary.opacity(0.18)
        }
        .frame(width: size, height: size)
        .clipped()
    }
}

// MARK: - Audio Output Device Pill (adapted from Auden AudioOutputSheet.kt)

struct AudenAudioOutputPill: View {
    @State private var routeName: String = "iPhone"
    @State private var routeSymbol: String = "iphone"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: routeSymbol)
                .font(.caption.weight(.semibold))
            Text(routeName)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            #if canImport(AVKit) && !os(macOS)
            RoutePickerOverlay()
                .frame(width: 20, height: 20)
            #endif
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .onAppear(perform: refreshRoute)
        #if canImport(AVFoundation) && !os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            refreshRoute()
        }
        #endif
    }

    private func refreshRoute() {
        #if canImport(AVFoundation) && !os(macOS)
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let first = outputs.first else {
            routeName = "Speaker"
            routeSymbol = "speaker.wave.2"
            return
        }
        routeName = first.portName
        switch first.portType {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
            routeSymbol = first.portName.localizedCaseInsensitiveContains("airpods") ? "airpodspro" : "headphones"
        case .headphones:
            routeSymbol = "headphones"
        case .airPlay:
            routeSymbol = "airplayaudio"
        case .HDMI, .usbAudio:
            routeSymbol = "hifispeaker"
        default:
            routeSymbol = "iphone"
        }
        #endif
    }
}

#if canImport(AVKit) && !os(macOS)
private struct RoutePickerOverlay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .label
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
