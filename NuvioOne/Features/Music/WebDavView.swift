import SwiftUI

/// Music > WebDAV (the source's music/MusicWebDavScreen.kt): a connect
/// form until a server is saved, then a folder browser. Tapping a folder
/// opens it, tapping a track plays the folder's tracks from that one,
/// "Play folder" plays them all; Back goes up one level, never above the
/// saved root. Long-press a track for Play next / Download. Not ported:
/// the "Link with phone" QR panel (the iPad has a keyboard).
struct WebDavView: View {
    @ObservedObject private var server = MusicWebDav.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var editing = false
    @State private var browseUrl = ""
    @State private var entries: [WebDavEntry] = []
    @State private var loading = false
    @State private var error: String?
    @State private var reload = 0

    private var root: String { server.config?.url ?? "" }

    /// Cancel only when a server is already saved (the source's onCancel).
    private var cancelEditing: (() -> Void)? {
        guard server.isConfigured else { return nil }
        return { editing = false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if editing || !server.isConfigured {
                ScrollView {
                    WebDavConnectForm(current: server.config,
                                      onCancel: cancelEditing,
                                      onSaved: {
                                          editing = false
                                          browseUrl = root
                                          reload += 1
                                      })
                    .padding(.bottom, 110)
                }
            } else {
                browser
            }
        }
        .padding(.horizontal, 26)
        .onChange(of: root, initial: true) { _, newRoot in
            if newRoot.isEmpty {
                browseUrl = ""
                entries = []
            } else if browseUrl.isEmpty || !browseUrl.hasPrefix(newRoot) {
                browseUrl = newRoot
            }
        }
        .task(id: "\(root)|\(browseUrl)|\(reload)") { await load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Stream music from your own server.")
                .font(Aurora.font(13)).foregroundStyle(Aurora.textMuted)
            Spacer()
            if server.isConfigured && !editing {
                MusicSourcePill(title: "Refresh", icon: "arrow.clockwise") { reload += 1 }
                MusicSourcePill(title: "Server", icon: "gearshape") { editing = true }
            }
        }
    }

    // MARK: - Browser

    private var browser: some View {
        let audio = entries.filter { $0.isPlayableAudio }
        let folders = entries.filter { $0.isDirectory }.count
        let label = MusicWebDav.folderLabel(browseUrl, root: root)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if browseUrl != root {
                    MusicSourcePill(title: "Back", icon: "chevron.left") {
                        browseUrl = MusicWebDav.parentUrl(browseUrl, root: root)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label.localized).font(Aurora.font(18, .bold)).foregroundStyle(Aurora.text).lineLimit(1)
                    Text("\(folders) folders · \(audio.count) tracks")
                        .font(Aurora.font(11)).foregroundStyle(Aurora.textMuted)
                }
                Spacer()
                if !audio.isEmpty {
                    MusicSourcePill(title: "Play folder", icon: "play.fill", primary: true) {
                        play(audio, startAt: 0, from: label)
                    }
                    MusicSourcePill(title: "Shuffle", icon: "shuffle") {
                        MusicPlayer.shared.play(audio.map { MusicWebDav.item(for: $0) }.shuffled(), from: label)
                    }
                }
            }
            if loading {
                ProgressView().tint(Aurora.textSecondary).frame(maxWidth: .infinity).padding(40)
            } else if let error {
                VStack(alignment: .leading, spacing: 10) {
                    Text(error).font(Aurora.font(13)).foregroundStyle(Aurora.accentCoral)
                    MusicSourcePill(title: "Try again", icon: "arrow.clockwise") { reload += 1 }
                }
                .padding(.vertical, 20)
            } else if entries.isEmpty {
                Text("No music files in this folder.")
                    .font(Aurora.font(13)).foregroundStyle(Aurora.textSecondary)
                    .frame(maxWidth: .infinity).padding(40)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(entries) { entry in
                            row(entry, audio: audio, label: label)
                        }
                    }
                    .padding(.bottom, 110)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: WebDavEntry, audio: [WebDavEntry], label: String) -> some View {
        let isCurrent = player.current?.id == "webdav:\(entry.url)"
        let unsupported = !entry.isDirectory && !entry.isPlayableAudio
        Button {
            if entry.isDirectory {
                browseUrl = entry.url
            } else if let index = audio.firstIndex(where: { $0.url == entry.url }) {
                play(audio, startAt: index, from: label)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.isDirectory ? "folder.fill" : "music.note")
                    .font(.system(size: 18))
                    .foregroundStyle(entry.isDirectory ? Aurora.accent : Aurora.accentTeal)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayTitle)
                        .font(Aurora.font(14, .semibold))
                        .foregroundStyle(isCurrent ? Aurora.accent : (unsupported ? Aurora.textMuted : Aurora.text))
                        .lineLimit(1)
                    Text(subtitle(entry, unsupported: unsupported))
                        .font(Aurora.font(11)).foregroundStyle(Aurora.textMuted).lineLimit(1)
                }
                Spacer()
                Text(entry.isDirectory ? "Open" : (unsupported ? "" : "Play"))
                    .font(Aurora.font(11, .semibold)).foregroundStyle(Aurora.textSecondary)
                if !entry.isDirectory {
                    DownloadMark(item: MusicWebDav.item(for: entry))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 58)
            .background(Aurora.surface, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(unsupported)
        .contextMenu {
            if entry.isPlayableAudio {
                let item = MusicWebDav.item(for: entry)
                Button("Play next") { MusicPlayer.shared.playNext(item) }
                if MusicDownloads.shared.isDownloaded(item) {
                    Button("Remove download", role: .destructive) { MusicDownloads.shared.remove(item) }
                } else {
                    Button("Download") { MusicDownloads.shared.download([item]) }
                }
            }
        }
    }

    private func subtitle(_ entry: WebDavEntry, unsupported: Bool) -> String {
        if entry.isDirectory { return "Folder" }
        let size = entry.size > 0 ? ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file) : ""
        if unsupported {
            let note = "\(entry.fileExtension.uppercased()) can't play on iPad"
            return size.isEmpty ? note : "\(size) · \(note)"
        }
        return size
    }

    private func play(_ audio: [WebDavEntry], startAt: Int, from source: String) {
        let items = audio.map { MusicWebDav.item(for: $0) }
        MusicPlayer.shared.play(items, startAt: startAt, from: source)
    }

    private func load() async {
        guard server.isConfigured, !browseUrl.isEmpty else { return }
        loading = true
        error = nil
        do {
            let listed = try await server.list(browseUrl)
            guard !Task.isCancelled else { return }
            entries = listed
        } catch {
            guard !Task.isCancelled else { return }
            entries = []
            self.error = error.localizedDescription
        }
        loading = false
    }
}

/// The source's WebDavConnectForm: server URL, optional username and
/// password, Connect / Save changes, Cancel when a server is already set.
/// The server is checked with a folder listing before it is kept.
private struct WebDavConnectForm: View {
    let current: MusicWebDav.Config?
    let onCancel: (() -> Void)?
    let onSaved: () -> Void
    @State private var url = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?
    @State private var connecting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "cloud.fill").font(.system(size: 24)).foregroundStyle(Aurora.accent)
                Text("Connect your server").font(Aurora.font(22, .bold)).foregroundStyle(Aurora.text)
            }
            Text("Enter the collection URL and credentials. Files stream directly from the server; nothing is uploaded.")
                .font(Aurora.font(12)).foregroundStyle(Aurora.textSecondary)
            fieldLabel("Server URL")
            field("https://example.com/music/", text: $url, secure: false)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("Username")
                    field("optional", text: $username, secure: false)
                }
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("Password")
                    field("optional", text: $password, secure: true)
                }
            }
            if let error {
                Text(error).font(Aurora.font(12)).foregroundStyle(Aurora.accentCoral)
            }
            HStack(spacing: 10) {
                MusicSourcePill(title: connecting ? "Connecting…" : (current == nil ? "Connect" : "Save changes"),
                                icon: "cloud", primary: true) { connect() }
                    .disabled(connecting || url.trimmingCharacters(in: .whitespaces).isEmpty)
                if let onCancel {
                    MusicSourcePill(title: "Cancel", icon: "chevron.left", action: onCancel)
                }
                Spacer()
                if current != nil {
                    Button("Disconnect") { MusicWebDav.shared.disconnect() }
                        .font(Aurora.font(12, .semibold)).foregroundStyle(Aurora.accentCoral)
                }
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(maxWidth: 720, alignment: .leading)
        .background(Aurora.surface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Aurora.border, lineWidth: 1))
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .onAppear {
            url = current?.url ?? ""
            username = current?.username ?? ""
            password = current?.password ?? ""
        }
    }

    private func connect() {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") else {
            error = "The server URL must start with http:// or https://."
            return
        }
        error = nil
        connecting = true
        Task {
            let failure = await MusicWebDav.shared.connect(url: trimmed, username: username, password: password)
            connecting = false
            if let failure {
                error = failure
            } else {
                onSaved()
            }
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text.localized).font(Aurora.font(12, .semibold)).foregroundStyle(Aurora.textSecondary)
    }

    @ViewBuilder
    private func field(_ prompt: String, text: Binding<String>, secure: Bool) -> some View {
        if secure {
            SecureField("", text: text, prompt: Text(prompt).foregroundStyle(Aurora.textMuted))
                .foregroundStyle(Aurora.text)
                .padding(.horizontal, 14).frame(height: 44)
                .background(Aurora.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
        } else {
            TextField("", text: text, prompt: Text(prompt).foregroundStyle(Aurora.textMuted))
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                .foregroundStyle(Aurora.text)
                .padding(.horizontal, 14).frame(height: 44)
                .background(Aurora.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

/// The pill buttons of the WebDAV and Local screens (WebDavPill /
/// LocalActionButton in the source).
struct MusicSourcePill: View {
    let title: String
    let icon: String
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                Text(title.localized).font(Aurora.font(12, .semibold))
            }
            .foregroundStyle(primary ? Aurora.background : Aurora.text)
            .padding(.horizontal, 15)
            .frame(height: 36)
            .background(primary ? Aurora.accent : Aurora.surfaceRaised, in: Capsule())
            .overlay(Capsule().stroke(Aurora.border, lineWidth: primary ? 0 : 1))
        }
        .buttonStyle(.plain)
    }
}
