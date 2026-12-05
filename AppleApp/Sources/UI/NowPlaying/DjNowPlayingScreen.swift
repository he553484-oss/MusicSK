import SwiftUI

/// Full-screen Auden DJ player in Spanish (adapted from Auden `DjNowPlayingScreen.kt`, GPLv3).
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
                    Button {
                        Haptics.play(.tap)
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                    Text("TU DJ")
                        .font(.caption.weight(.bold))
                        .tracking(1.6)
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Button {
                        Haptics.play(.tap)
                        showAskSheet = true
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .padding(.horizontal, 24)

                Spacer()

                // Animated DJ Ring Cover
                ZStack {
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [.white.opacity(0.9), Color.accentColor, .white.opacity(0.3), .white.opacity(0.9)],
                                center: .center
                            ),
                            lineWidth: 10
                        )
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

                Text(dj.currentScript.isEmpty ? "Toca «Pide al DJ» o «Sorpréndeme» para iniciar una mezcla." : dj.currentScript)
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.94))
                    .padding(.horizontal, 28)
                    .frame(minHeight: 60)

                if let note = dj.lastError {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.6))
                }

                Spacer()

                HStack(spacing: 32) {
                    Button {
                        Haptics.play(.tap)
                        Task { await dj.surpriseMe(controller: controller) }
                    } label: {
                        Image(systemName: "die.face.5.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }

                    Button {
                        Haptics.play(controller.isPlaying ? .pause : .resume)
                        controller.togglePlayPause()
                    } label: {
                        Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 60))
                            .foregroundStyle(.white)
                    }

                    Button {
                        Haptics.play(.skipNext)
                        controller.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }
                }

                HStack(spacing: 12) {
                    Button("Pide al DJ") {
                        Haptics.play(.tap)
                        showAskSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    Button("Sorpréndeme") {
                        Haptics.play(.tap)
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
                    Section("¿Qué quieres escuchar?") {
                        TextField("Ej. Synthwave nocturno, rock de los 90, chill…", text: $promptText)
                        Button("Iniciar mezcla") {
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
                .navigationTitle("Pide a tu DJ")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cerrar") { showAskSheet = false }
                    }
                }
            }
        }
    }
}
