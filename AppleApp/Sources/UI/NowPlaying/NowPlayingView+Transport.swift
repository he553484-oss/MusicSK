import SwiftUI
import BitChordShared
import UniformTypeIdentifiers
import AVKit
import CoreImage
import CoreImage.CIFilterBuiltins
#if os(iOS)
import UIKit
import AVFAudio
#else
import AppKit
#endif

// Position, volume and transport controls, the More menu, and nerd stats.
extension NowPlayingView {
    var positionControls: some View { positionControls(showsStatus: true) }

    /// The scrubber with its timestamps. `showsStatus` puts the playback-source
    /// caption ("YouTube · Opus") in the timestamp row, centred between the two
    /// times, instead of on a line of its own above the deck.
    func positionControls(showsStatus: Bool) -> some View {
        VStack(spacing: 6) {
            ThinSlider(
                value: controller.position,
                maximum: controller.duration,
                mixing: controller.smartMixInProgress,
                transitionWindow: controller.smartTransitionWindow.flatMap { w in
                    w.end > w.start ? w.start...w.end : nil
                },
                onEditingChanged: { controller.seek(to: $0) },
                onDraggingChanged: { dragging in
                    lyricsScrubbing = dragging
                    if !dragging { lyricsControlActivity += 1 }
                }
            )
            .tint(.white)

            HStack(spacing: 8) {
                // Equal-width time columns keep the caption on the true centre.
                Text(Self.timestamp(controller.position))
                    .frame(minWidth: 48, alignment: .leading)
                Spacer(minLength: 0)
                if showsStatus, showsPlaybackStatusLine, let status = songStatusLine {
                    Button { showPipeline = true } label: { Text(status) }
                        .buttonStyle(.plain)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityLabel(status)
                    Spacer(minLength: 0)
                }
                Text(remainingLabel)
                    .frame(minWidth: 48, alignment: .trailing)
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(0.7))
            .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        }
    }

    private var remainingLabel: String {
        guard controller.duration > 0 else { return "-0:00" }
        return "-\(Self.timestamp(max(0, controller.duration - controller.position)))"
    }

    var deckVolumeRow: some View { volumeRow(hugsGlyphs: false) }

    func volumeRow(hugsGlyphs: Bool) -> some View {
        #if os(iOS)
        SystemVolumeRow(hugsGlyphs: hugsGlyphs) { editing in
            volumeDragging = editing
            if !editing { lyricsControlActivity += 1 }
        }
        #else
        HStack(spacing: 10) {
            Image(systemName: controller.volume == 0 ? "speaker.slash.fill" : "speaker.fill")
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 16, height: 16, alignment: hugsGlyphs ? .leading : .center)
                .playerGlyph()
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let x = w * min(max(controller.volume, 0), 1)
                ZStack(alignment: .leading) {
                    let trackHeight: CGFloat = volumeDragging ? 10 : 6
                    Capsule()
                        .fill(.white.opacity(0.22))
                        .frame(height: trackHeight)
                    Capsule()
                        .fill(.white.opacity(0.82))
                        .frame(width: max(trackHeight, x), height: trackHeight)
                }
                .animation(.spring(response: 0.24, dampingFraction: 0.85), value: volumeDragging)
                .frame(height: geo.size.height)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            volumeDragging = true
                            controller.volume = min(max(0, g.location.x / w), 1)
                        }
                        .onEnded { _ in volumeDragging = false }
                )
            }
            .frame(height: 14)
            Image(systemName: "speaker.wave.3.fill")
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 16, height: 16, alignment: hugsGlyphs ? .trailing : .center)
                .playerGlyph()
        }
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(controller.volume * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: controller.volume = min(1, controller.volume + 0.1)
            case .decrement: controller.volume = max(0, controller.volume - 0.1)
            default: break
            }
        }
        #endif
    }

    /// Music's order: shuffle · previous · play-in-circle · next · repeat.
    /// Play sits on a white disc so it never disappears into a bright wash.
    /// The transport row.
    ///
    /// Every control carries an explicit `accessibilityLabel` as well as a
    /// `.help()`. The help text is macOS-only, so on iOS these were unlabelled
    /// template images and VoiceOver announced the asset name — "bch shuffle,
    /// button" — rather than what the button does. The labels are the same
    /// strings, so the two platforms say the same thing.
    /// Transport: skip, play, skip — and nothing else.
    ///
    /// Shuffle and repeat are not here. They live in the queue-modes pill
    /// (`queueModesPill`), which is their single home on every platform and
    /// pane; repeating them beside the playback keys put the same two switches
    /// on screen twice with nothing saying they are the same switch.
    var playerTransport: some View {
        HStack(spacing: 14) {
            Button {
                Haptics.play(.skipPrevious)
                controller.previous()
            } label: {
                Image(.bchPrevious)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 53, height: 53)
                    .scaleEffect(y: 0.85)
                    .playerGlyph()
            }
            .buttonStyle(PlayerPressButtonStyle())
            .disabled(!controller.canPlayPrevious)
            .help("Previous")
            .accessibilityLabel("Previous track")

            Button {
                Haptics.play(controller.isPlaying ? .pause : .resume)
                controller.togglePlayPause()
            } label: {
                ZStack {
                    if controller.isBuffering {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white)
                            .frame(width: 38, height: 38)
                    } else {
                        Image(controller.isPlaying ? .bchTransportPause : .bchTransportPlay)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 74, height: 74)
                            .playerGlyph()
                    }
                }
                .frame(width: 92, height: 92)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPressButtonStyle())
            .disabled(controller.current == nil && !controller.isBuffering)
            .help(controller.isPlaying ? "Pause" : "Play")
            .accessibilityLabel(controller.isBuffering ? "Buffering" : (controller.isPlaying ? "Pause" : "Play"))

            Button {
                Haptics.play(.skipNext)
                controller.next()
            } label: {
                Image(.bchNext)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 53, height: 53)
                    .scaleEffect(y: 0.85)
                    .playerGlyph()
            }
            .buttonStyle(PlayerPressButtonStyle())
            .disabled(!controller.canPlayNext)
            .help("Next")
            .accessibilityLabel("Next track")
        }
        .foregroundStyle(.white)
    }

    var repeatLabel: String {
        switch controller.repeatMode {
        case .one: "Repeat one"
        case .all: "Repeat all"
        case .off: "Repeat off"
        }
    }

    var moreMenu: some View {
        Menu {
            if let current = controller.current {
                ControlGroup {
                    if !current.isLocal {
                        Button {
                            Haptics.play(.tap)
                            DownloadStore.shared.download(current)
                        } label: {
                            Label("Descargar", systemImage: "arrow.down.circle")
                        }
                    }
                    if auth.signedIn, current.videoId != nil {
                        Button {
                            Haptics.play(.tap)
                            controller.toggleLike()
                        } label: {
                            Label(controller.isLiked ? "Quitar" : "Favorito", systemImage: controller.isLiked ? "star.fill" : "star")
                        }
                    }
                    if let vid = current.videoId, let shareURL = URL(string: "https://music.youtube.com/watch?v=\(vid)") {
                        ShareLink(item: shareURL) {
                            Label("Compartir", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                SongActionButtons(entry: current, showSleepTimer: true, showDebugLog: true)
            }
            // Keep the detailed route and pipeline available alongside the
            // system's direct output picker in the player controls.
            Button("Audio Output") { showOutputDevice = true }
            #if os(iOS)
            if usesApplePlayerLayout {
                Button {
                    let enabled = !controller.mixWithOtherAudio
                    Haptics.play(enabled ? .toggleOn : .toggleOff)
                    controller.setMixWithOtherAudio(enabled)
                } label: {
                    Label("Mix with Other Apps", systemImage: controller.mixWithOtherAudio ? "checkmark.circle.fill" : "circle")
                }
                Button {
                    let enabled = !showMusicVideos
                    Haptics.play(enabled ? .toggleOn : .toggleOff)
                    showMusicVideos = enabled
                } label: {
                    Label("Music Videos", systemImage: showMusicVideos ? "checkmark.circle.fill" : "circle")
                }
                Button {
                    Haptics.play(.tap)
                    if party.inParty { appModel.partyMembersPresented = true }
                    else { appModel.listenTogetherPresented = true }
                } label: {
                    if party.inParty { Text("People listening") }
                    else { Text("Listen Together") }
                }
            }
            #endif
            if !controller.displayedLyrics.isEmpty {
                Divider()
                Button("Cambiar fuente de letra…") { showLyricsSources = true }
                Button(sharePicking ? "Terminar selección" : "Compartir letras") {
                    Haptics.play(.tap)
                    if pane != .lyrics { pane = .lyrics }
                    sharePicking.toggle()
                }
                Button("Lyrics Offset…") { showLyricsOffset = true }
            } else {
                Divider()
                Button("Cambiar fuente de letra…") { showLyricsSources = true }
            }
        } label: {
            Image(systemName: "ellipsis")
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("More")
    }

    static func timestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let mins = total / 60
        let secs = total % 60
        let hours = mins / 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, mins % 60, secs)
            : String(format: "%d:%02d", mins, secs)
    }

    func nerdLine(_ nerd: NerdStatsRec) -> String {
        var parts = [nerd.codec]
        if nerd.kbps > 0 { parts.append("\(nerd.kbps) kbps") }
        if nerd.bitDepth > 0 { parts.append("\(nerd.bitDepth)-bit") }
        if nerd.sampleRate > 0 { parts.append("\(nerd.sampleRate) Hz") }
        if nerd.channels > 0 { parts.append("\(nerd.channels) ch") }
        if let source = controller.playbackSourceName { parts.append(localizedPlaybackSource(source)) }
        if controller.racingLossless { parts.append("Upgrading Quality") }
        if let gain = nerd.loudnessGainDb, gain != 0 {
            parts.append(String(format: "%+.1f dB", gain))
        }
        if let tier = controller.analysisTier, !tier.isEmpty { parts.append(tier) }
        if let sources = controller.analysisSources, !sources.isEmpty { parts.append(sources) }
        if let conf = controller.analysisConfidence { parts.append(String(format: "%.0f%% mix", conf * 100)) }
        if controller.smartMixInProgress { parts.append("Automix") }
        // Only when the transition actually cued the track somewhere other than
        // the top — which is now the minority of transitions, so a non-nil value
        // is the interesting one.
        if let cue = controller.automixCueSeconds, cue > 0.05 {
            parts.append(String(format: "in at %@", QueueEntry.formatDuration(cue)))
        }
        return parts.joined(separator: " · ")
    }
}
