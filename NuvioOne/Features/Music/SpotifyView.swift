import SwiftUI

/// Music > Spotify (the source's Spotify card in MusicIntegrationsScreen.kt
/// plus MusicSpotifyLinkPanel.kt): sign in with Spotify (PKCE), import
/// Liked Songs or one of the account's playlists, or paste a public
/// playlist link without signing in. Each track is matched to a YouTube
/// Music song; the result is saved under "Your playlists".
struct SpotifyView: View {
    @ObservedObject private var auth = SpotifyAuth.shared
    @ObservedObject private var importer = SpotifyImporter.shared
    @State private var link = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Text("Import playlists from Spotify. Each song is matched in the music catalogue.")
                    .font(Aurora.font(13)).foregroundStyle(Aurora.textMuted)
                statusLines
                linkCard
                account
                SavedPlaylistsSection()
                    .padding(.top, 8)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 110)
        }
        .task(id: auth.isSignedIn) { await importer.loadAccount() }
    }

    // MARK: - Status

    @ViewBuilder
    private var statusLines: some View {
        if let progress = importer.progress {
            HStack(spacing: 12) {
                ProgressView().tint(Aurora.accent)
                Text(progress).font(Aurora.font(14, .semibold)).foregroundStyle(Aurora.text)
                Spacer()
                MusicSourcePill(title: "Cancel", icon: "xmark") { importer.cancel() }
            }
            .padding(14)
            .background(Aurora.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
        }
        if let message = importer.resultMessage {
            Text(message).font(Aurora.font(14, .semibold)).foregroundStyle(Aurora.accentTeal)
        }
        if let error = importer.importError {
            Text(error).font(Aurora.font(13)).foregroundStyle(Aurora.accentCoral)
                .textSelection(.enabled)
        }
    }

    // MARK: - Public link

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Paste a public playlist link").font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
            Text("Works without signing in. Up to 100 songs are imported.")
                .font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary)
            HStack(spacing: 10) {
                TextField("", text: $link,
                          prompt: Text("https://open.spotify.com/playlist/…").foregroundStyle(Aurora.textMuted))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { startLinkImport() }
                    .foregroundStyle(Aurora.text)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Aurora.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                if importer.busyKey == "link" {
                    ProgressView().tint(Aurora.accent).frame(width: 44)
                } else {
                    MusicSourcePill(title: "Import", icon: "square.and.arrow.down", primary: true) { startLinkImport() }
                        .disabled(importer.busyKey != nil || link.trimmingCharacters(in: .whitespaces).isEmpty)
                        .opacity(importer.busyKey != nil ? 0.5 : 1)
                }
            }
        }
        .padding(16)
        .background(Aurora.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Aurora.border, lineWidth: 1))
    }

    private func startLinkImport() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, importer.busyKey == nil else { return }
        importer.importLink(text)
    }

    // MARK: - Account

    @ViewBuilder
    private var account: some View {
        if !auth.isSignedIn {
            VStack(alignment: .leading, spacing: 10) {
                Text("Your Spotify account").font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
                Text("Sign in to import your private playlists and Liked Songs. Homeyo only reads your playlists.")
                    .font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary)
                if let error = auth.lastError {
                    Text(error).font(Aurora.font(13)).foregroundStyle(Aurora.accentCoral)
                        .textSelection(.enabled)
                }
                Button {
                    auth.signIn()
                } label: {
                    HStack(spacing: 8) {
                        if auth.isSigningIn { ProgressView().tint(Aurora.background) }
                        Text(auth.isSigningIn ? "Opening Spotify…" : "Sign in with Spotify")
                            .font(Aurora.font(14, .semibold))
                    }
                    .foregroundStyle(Aurora.background)
                    .padding(.horizontal, 20)
                    .frame(height: 40)
                    .background(Color(hex: 0x1DB954), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(auth.isSigningIn)
            }
            .padding(16)
            .background(Aurora.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Aurora.border, lineWidth: 1))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your Spotify account").font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
                        Text(signedInLine).font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary)
                    }
                    Spacer()
                    MusicSourcePill(title: "Refresh", icon: "arrow.clockwise") {
                        Task { await importer.loadAccount(force: true) }
                    }
                    MusicSourcePill(title: "Sign out", icon: "rectangle.portrait.and.arrow.right") {
                        auth.signOut()
                    }
                }
                if let error = auth.lastError {
                    Text(error).font(Aurora.font(13)).foregroundStyle(Aurora.accentCoral)
                        .textSelection(.enabled)
                }
                if let error = importer.accountError {
                    Text(error).font(Aurora.font(13)).foregroundStyle(Aurora.accentCoral)
                        .textSelection(.enabled)
                }
                importRow(title: "Liked Songs", subtitle: likedSubtitle, icon: "heart.fill", key: "liked") {
                    importer.importLiked()
                }
                if importer.loadingAccount && importer.playlists.isEmpty {
                    ProgressView().tint(Aurora.textSecondary).frame(maxWidth: .infinity).padding(20)
                } else if importer.accountLoaded && importer.playlists.isEmpty {
                    Text("No playlists in this Spotify account.")
                        .font(Aurora.font(13)).foregroundStyle(Aurora.textMuted)
                }
                ForEach(importer.playlists) { playlist in
                    importRow(title: playlist.name, subtitle: subtitle(for: playlist), icon: "music.note.list",
                              key: playlist.id) {
                        importer.importPlaylist(playlist)
                    }
                }
            }
        }
    }

    private var signedInLine: String {
        if let name = auth.displayName { return "Signed in as \(name)" }
        return "Signed in"
    }

    private var likedSubtitle: String {
        guard let count = importer.likedCount else { return "Your saved songs" }
        return count == 1 ? "1 song" : "\(count) songs"
    }

    private func subtitle(for playlist: SpotifyPlaylist) -> String {
        let count = playlist.trackCount == 1 ? "1 song" : "\(playlist.trackCount) songs"
        if let owner = playlist.ownerName { return "\(count) · \(owner)" }
        return count
    }

    private func importRow(title: String, subtitle: String, icon: String, key: String,
                           action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(key == "liked" ? Aurora.accentCoral : Color(hex: 0x1DB954))
                .frame(width: 48, height: 48)
                .background(Aurora.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Aurora.font(15, .medium)).foregroundStyle(Aurora.text).lineLimit(1)
                Text(subtitle).font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
            }
            Spacer()
            if importer.busyKey == key {
                Text(importer.progress ?? "").font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary)
                ProgressView().tint(Aurora.accent)
            } else {
                MusicSourcePill(title: "Import", icon: "square.and.arrow.down", action: action)
                    .disabled(importer.busyKey != nil)
                    .opacity(importer.busyKey != nil ? 0.5 : 1)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Saved playlists

/// Navigation value for a saved playlist page (MusicView's stack).
struct SavedPlaylistRoute: Hashable {
    let id: String
}

/// "Your playlists": imported playlists; tap opens the page, long-press to
/// play, shuffle or delete.
struct SavedPlaylistsSection: View {
    @ObservedObject private var library = MusicLibrary.shared
    @State private var pendingDelete: MusicPlaylist?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your playlists").font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text)
            if library.playlists.isEmpty {
                Text("Playlists you import from Spotify show up here.")
                    .font(Aurora.font(13)).foregroundStyle(Aurora.textMuted)
            }
            ForEach(library.playlists) { playlist in
                NavigationLink(value: SavedPlaylistRoute(id: playlist.id)) {
                    row(playlist)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Play") { MusicPlayer.shared.play(playlist.items, from: playlist.name) }
                    Button("Shuffle") { MusicPlayer.shared.play(playlist.items.shuffled(), from: playlist.name) }
                    Button("Delete playlist", role: .destructive) { pendingDelete = playlist }
                }
            }
        }
        .confirmationDialog("Delete this playlist?",
                            isPresented: Binding<Bool>(get: { pendingDelete != nil },
                                                       set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete playlist", role: .destructive) {
                if let playlist = pendingDelete { library.removePlaylist(id: playlist.id) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.name ?? "")
        }
    }

    private func row(_ playlist: MusicPlaylist) -> some View {
        HStack(spacing: 12) {
            MusicArtwork(url: playlist.items.first?.thumbnail, seed: playlist.name, corner: 8)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).font(Aurora.font(15, .medium)).foregroundStyle(Aurora.text).lineLimit(1)
                Text("\(playlist.items.count) songs · \(playlist.source)")
                    .font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Aurora.textMuted)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// A saved playlist's page: Play / Shuffle / Delete and its songs.
struct SavedPlaylistView: View {
    let playlistId: String
    @ObservedObject private var library = MusicLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        let playlist: MusicPlaylist? = library.playlist(id: playlistId)
        ZStack {
            Aurora.background.ignoresSafeArea()
            Aurora.wash(playlist?.name ?? "playlist").ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.title3.weight(.semibold)).foregroundStyle(Aurora.text)
                    }
                    .buttonStyle(.plain)
                    if let playlist {
                        header(playlist)
                        LazyVStack(spacing: 2) {
                            ForEach(playlist.items) { item in
                                MusicRow(item: item, queue: playlist.items, source: playlist.name)
                            }
                        }
                    } else {
                        Text("This playlist was deleted.")
                            .font(Aurora.font(14)).foregroundStyle(Aurora.textSecondary)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("Delete this playlist?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete playlist", role: .destructive) {
                library.removePlaylist(id: playlistId)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func header(_ playlist: MusicPlaylist) -> some View {
        HStack(alignment: .bottom, spacing: 20) {
            MusicArtwork(url: MusicClient.resized(playlist.items.first?.thumbnail, 600), seed: playlist.name, corner: 14)
                .frame(width: 212, height: 212)
            VStack(alignment: .leading, spacing: 8) {
                Text(playlist.source.uppercased() + " PLAYLIST")
                    .font(Aurora.font(10, .semibold)).tracking(1.8).foregroundStyle(Aurora.accentTeal)
                Text(playlist.name)
                    .font(Aurora.font(30, .bold)).foregroundStyle(Aurora.text).lineLimit(2)
                Text("\(playlist.items.count) songs · imported \(playlist.created.formatted(date: .abbreviated, time: .omitted))")
                    .font(Aurora.font(13)).foregroundStyle(Aurora.textSecondary).lineLimit(2)
                HStack(spacing: 10) {
                    MusicSourcePill(title: "Play", icon: "play.fill", primary: true) {
                        MusicPlayer.shared.play(playlist.items, from: playlist.name)
                    }
                    MusicSourcePill(title: "Shuffle", icon: "shuffle") {
                        MusicPlayer.shared.play(playlist.items.shuffled(), from: playlist.name)
                    }
                    MusicSourcePill(title: "Delete", icon: "trash") {
                        confirmDelete = true
                    }
                }
            }
        }
    }
}
