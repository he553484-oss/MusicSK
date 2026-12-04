import SwiftUI
import UniformTypeIdentifiers

struct LocalPlaylistsView: View {
    @State private var store = LocalPlaylistStore.shared
    @State private var dj = AudenDJService.shared
    @State private var showCreate = false
    @State private var newTitle = ""
    @State private var showImporter = false
    @State private var exportedText: String? = nil
    @Environment(PlaybackController.self) private var controller

    var body: some View {
        List {
            if !dj.currentScript.isEmpty {
                Section("Auden DJ") {
                    HStack(spacing: 10) {
                        Image(systemName: dj.hasFishApiKey ? "waveform.circle.fill" : "text.bubble.fill")
                            .foregroundStyle(AudenAccentStore.shared.choice.color)
                        Text(dj.currentScript).font(.subheadline)
                    }
                }
            }

            Section {
                ForEach(store.playlists) { playlist in
                    NavigationLink {
                        LocalPlaylistDetailView(playlistId: playlist.id)
                    } label: {
                        HStack(spacing: 12) {
                            AudenMosaicCover(artworkURLs: playlist.mosaicArtworkURLs, cornerRadius: 8)
                                .frame(width: 52, height: 52)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(playlist.title).font(.body.weight(.semibold))
                                Text("\(playlist.tracks.count) tracks")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { store.delete(id: playlist.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("Local Playlists")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showImporter = true } label: { Image(systemName: "square.and.arrow.down") }
                Button { showCreate = true } label: { Image(systemName: "plus") }
            }
        }
        .alert("New Local Playlist", isPresented: $showCreate) {
            TextField("Title", text: $newTitle)
            Button("Create") {
                _ = store.create(title: newTitle)
                newTitle = ""
            }
            Button("Cancel", role: .cancel) { newTitle = "" }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .plainText, .xml]) { result in
            if case .success(let url) = result,
               url.startAccessingSecurityScopedResource(),
               let data = try? Data(contentsOf: url) {
                defer { url.stopAccessingSecurityScopedResource() }
                _ = store.importPlaylist(data: data, filename: url.lastPathComponent)
            }
        }
    }
}

struct LocalPlaylistDetailView: View {
    let playlistId: String
    @State private var store = LocalPlaylistStore.shared
    @Environment(PlaybackController.self) private var controller
    @State private var exportPayload: String? = nil

    private var playlist: LocalPlaylist? {
        store.playlists.first { $0.id == playlistId }
    }

    var body: some View {
        if let playlist {
            List {
                Section {
                    HStack(spacing: 16) {
                        AudenMosaicCover(artworkURLs: playlist.mosaicArtworkURLs, cornerRadius: 12)
                            .frame(width: 96, height: 96)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(playlist.title).font(.title3.bold())
                            Text("\(playlist.tracks.count) tracks").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("Tracks") {
                    ForEach(playlist.tracks) { track in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.body)
                            Text(LocalTrackMatcher.splitArtists(track.artist).joined(separator: " • "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { store.removeTracks(at: $0, from: playlist.id) }
                    .onMove { store.moveTracks(from: $0, to: $1, in: playlist.id) }
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    #if !os(macOS)
                    EditButton()
                    #endif
                    Menu {
                        Button("Export M3U8") { exportPayload = store.exportM3U8(playlist) }
                        Button("Export XSPF") { exportPayload = store.exportXSPF(playlist) }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            .sheet(item: Binding(
                get: { exportPayload.map { ExportItem(text: $0) } },
                set: { exportPayload = $0?.text }
            )) { item in
                NavigationStack {
                    ScrollView { Text(item.text).font(.caption.monospaced()).padding() }
                        .navigationTitle("Exported Playlist")
                }
            }
        } else {
            ContentUnavailableView("Playlist not found", systemImage: "music.note.list")
        }
    }

    private struct ExportItem: Identifiable {
        let id = UUID()
        let text: String
    }
}
