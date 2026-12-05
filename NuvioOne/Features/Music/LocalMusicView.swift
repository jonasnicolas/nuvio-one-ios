import SwiftUI
import UniformTypeIdentifiers

/// Music > Local (the source's music/MusicLocalScreen.kt): a Scan button,
/// a notice when there is nothing to show, then every track sorted by
/// title. The source scans the TV and its USB drives after a storage
/// permission; the iPad port asks for a folder in the Files app instead
/// (LocalMusic). Added for the iPad: Artists and Albums views grouping the
/// same tracks. Not ported: the LAN share page and the Google Drive upload
/// panels.
struct LocalMusicView: View {
    enum Scope: String, CaseIterable { case songs = "Songs", artists = "Artists", albums = "Albums" }

    @ObservedObject private var local = LocalMusic.shared
    @State private var picking = false
    @State private var scope: Scope = .songs

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                if !local.hasFolder {
                    notice(icon: "folder.badge.plus", title: "Choose your music folder",
                           message: local.error ?? "Pick a folder of audio files in the Files app: On My iPad, iCloud Drive, a USB drive or a network share. MP3, M4A, AAC, FLAC and WAV play here.",
                           action: "Choose folder") { picking = true }
                } else if local.scanning && local.tracks.isEmpty {
                    HStack(spacing: 14) {
                        ProgressView().tint(Aurora.accent)
                        Text("Scanning your music folder… \(local.scanned) files")
                            .font(Aurora.font(14)).foregroundStyle(Aurora.textSecondary)
                    }
                    .padding(.vertical, 24)
                } else if let error = local.error {
                    notice(icon: "exclamationmark.triangle", title: "The scan failed", message: error,
                           action: "Choose folder") { picking = true }
                } else if local.tracks.isEmpty {
                    notice(icon: "music.note.list", title: "No music found",
                           message: "Copy audio files into this folder with the Files app, then press Scan.",
                           action: "Scan again") { local.scan() }
                } else {
                    scopePicker
                    switch scope {
                    case .songs: songs
                    case .artists: artists
                    case .albums: albums
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 110)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { local.choose(folder: url) }
        }
        .task {
            if local.hasFolder && local.tracks.isEmpty && !local.scanning { local.scan() }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Local Music").font(Aurora.font(28, .bold)).foregroundStyle(Aurora.text)
                Text(local.folderName.map { "Music from \"\($0)\" in the Files app." } ?? "Music from a folder in the Files app.")
                    .font(Aurora.font(13)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
            }
            Spacer()
            if local.hasFolder {
                MusicSourcePill(title: local.scanning ? "Scanning…" : "Scan", icon: "arrow.clockwise") { local.scan() }
                    .disabled(local.scanning)
                MusicSourcePill(title: "Change folder", icon: "folder") { picking = true }
                Menu {
                    Button("Forget this folder", role: .destructive) { local.forgetFolder() }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Aurora.text).frame(width: 36, height: 36)
                        .background(Aurora.surfaceRaised, in: Circle())
                }
            }
        }
        .padding(.top, 4)
    }

    private var scopePicker: some View {
        HStack(spacing: 8) {
            ForEach(Scope.allCases, id: \.self) { item in
                Button { scope = item } label: {
                    Text(item.rawValue)
                        .font(Aurora.font(13, scope == item ? .semibold : .regular))
                        .foregroundStyle(scope == item ? Aurora.background : Aurora.text)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(scope == item ? Aurora.text : Aurora.surfaceRaised, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if local.scanning {
                ProgressView().controlSize(.small).tint(Aurora.textSecondary)
                Text("\(local.scanned) files").font(Aurora.font(11)).foregroundStyle(Aurora.textMuted)
            }
        }
    }

    // MARK: - Songs

    @ViewBuilder
    private var songs: some View {
        let source = local.folderName ?? "Local Music"
        let queue = local.items(for: local.tracks)
        HStack {
            Text(source).font(Aurora.font(21, .bold)).foregroundStyle(Aurora.text).lineLimit(1)
            Spacer()
            Text(local.tracks.count == 1 ? "1 track" : "\(local.tracks.count) tracks")
                .font(Aurora.font(11.5)).foregroundStyle(Aurora.textMuted)
            if !queue.isEmpty {
                MusicSourcePill(title: "Play all", icon: "play.fill", primary: true) {
                    MusicPlayer.shared.play(queue, from: source)
                }
                MusicSourcePill(title: "Shuffle", icon: "shuffle") {
                    MusicPlayer.shared.play(queue.shuffled(), from: source)
                }
            }
        }
        if local.unsupportedCount > 0 {
            Text(local.unsupportedCount == 1
                 ? "1 file is OGG, Opus or WebM, which iPad can't play. It is listed but skipped."
                 : "\(local.unsupportedCount) files are OGG, Opus or WebM, which iPad can't play. They are listed but skipped.")
                .font(Aurora.font(12)).foregroundStyle(Aurora.textMuted)
        }
        ForEach(local.tracks) { track in
            if track.playable {
                MusicRow(item: local.item(for: track), queue: queue, source: source)
            } else {
                LocalUnsupportedRow(track: track)
            }
        }
    }

    // MARK: - Artists / albums

    @ViewBuilder
    private var artists: some View {
        ForEach(local.artists) { group in
            NavigationLink { LocalTrackGroupView(group: group, kind: "ARTIST") } label: {
                HStack(spacing: 12) {
                    MusicArtwork(url: group.artwork, seed: group.title, corner: 26).frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title).font(Aurora.font(15, .medium)).foregroundStyle(Aurora.text).lineLimit(1)
                        Text(group.subtitle).font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Aurora.textMuted)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var albums: some View {
        let groups = local.albums
        if groups.isEmpty {
            Text("None of these files has an album tag.")
                .font(Aurora.font(13)).foregroundStyle(Aurora.textMuted)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 154), spacing: 10, alignment: .top)], alignment: .leading, spacing: 12) {
            ForEach(groups) { group in
                NavigationLink { LocalTrackGroupView(group: group, kind: "ALBUM") } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        MusicArtwork(url: group.artwork, seed: group.title, corner: 12).frame(width: 142, height: 142)
                        Text(group.title).font(Aurora.font(14, .semibold)).foregroundStyle(Aurora.text).lineLimit(1)
                        Text(group.subtitle).font(Aurora.font(10.5)).foregroundStyle(Aurora.textSecondary).lineLimit(1)
                    }
                    .padding(6)
                    .frame(width: 154, alignment: .leading)
                    .background(Aurora.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func notice(icon: String, title: String, message: String, action: String,
                        perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 22)).foregroundStyle(Aurora.textSecondary)
                Text(title.localized).font(Aurora.font(20, .bold)).foregroundStyle(Aurora.text)
            }
            Text(message.localized).font(Aurora.font(14)).foregroundStyle(Aurora.textSecondary)
            MusicSourcePill(title: action, icon: "folder", primary: true, action: perform)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Aurora.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// A file AVPlayer can't decode: shown greyed out with its format.
private struct LocalUnsupportedRow: View {
    let track: LocalMusic.Track

    var body: some View {
        HStack(spacing: 12) {
            MusicArtwork(url: nil, seed: track.title, corner: 8).frame(width: 48, height: 48).opacity(0.5)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(Aurora.font(15, .medium)).foregroundStyle(Aurora.textMuted).lineLimit(1)
                Text("\(track.fileExtension) can't play on iPad").font(Aurora.font(12)).foregroundStyle(Aurora.textMuted)
            }
            Spacer()
        }
        .padding(.vertical, 6)
    }
}

/// An artist or album from the local folder: header, Play / Shuffle and
/// its tracks (laid out like NavidromeAlbumView).
struct LocalTrackGroupView: View {
    let group: LocalMusic.TrackGroup
    let kind: String
    @ObservedObject private var local = LocalMusic.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let queue = local.items(for: group.tracks)
        ZStack {
            Aurora.background.ignoresSafeArea()
            Aurora.wash(group.title).ignoresSafeArea()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.title3.weight(.semibold)).foregroundStyle(Aurora.text)
                    }
                    .buttonStyle(.plain)
                    HStack(alignment: .bottom, spacing: 20) {
                        MusicArtwork(url: group.artwork, seed: group.title, corner: kind == "ARTIST" ? 90 : 14)
                            .frame(width: 180, height: 180)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(kind).font(Aurora.font(10, .semibold)).tracking(1.8).foregroundStyle(Aurora.accentTeal)
                            Text(group.title).font(Aurora.font(28, .bold)).foregroundStyle(Aurora.text).lineLimit(2)
                            Text(group.subtitle).font(Aurora.font(13)).foregroundStyle(Aurora.textSecondary)
                            if !queue.isEmpty {
                                HStack(spacing: 10) {
                                    MusicSourcePill(title: "Play", icon: "play.fill", primary: true) {
                                        MusicPlayer.shared.play(queue, from: group.title)
                                    }
                                    MusicSourcePill(title: "Shuffle", icon: "shuffle") {
                                        MusicPlayer.shared.play(queue.shuffled(), from: group.title)
                                    }
                                }
                            }
                        }
                    }
                    ForEach(group.tracks) { track in
                        if track.playable {
                            MusicRow(item: local.item(for: track), queue: queue, source: group.title)
                        } else {
                            LocalUnsupportedRow(track: track)
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 12)
                .padding(.bottom, 110)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
