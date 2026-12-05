import SwiftUI

/// Settings > Live TV: sources in order with enable switches, status and
/// account notes; "Add Xtream Codes Login", "Add M3U Playlist" and "Add
/// Stalker / Ministra Portal" with the source's fields
/// (LiveTvSettingsContent.kt). Logins live in the Keychain.
struct LiveTVSettingsView: View {
    @ObservedObject private var store = LiveTVStore.shared

    var body: some View {
        Form {
            Section {
                if store.sources.isEmpty {
                    Text("No sources yet.").foregroundStyle(NuvioTheme.textSecondary)
                }
                ForEach(store.sources) { source in
                    Toggle(isOn: Binding(get: { source.enabled }, set: { store.setEnabled(source, $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name)
                            Text(subtitle(for: source))
                                .font(.footnote)
                                .foregroundStyle(NuvioTheme.textSecondary)
                                .lineLimit(1)
                            if let error = store.errors[source.id] {
                                Text(error).font(.footnote).foregroundStyle(NuvioTheme.error)
                            } else if let note = store.accountNotes[source.id] {
                                Text(note).font(.footnote).foregroundStyle(NuvioTheme.textTertiary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets { store.remove(store.sources[index]) }
                }
                .onMove { store.move(from: $0, to: $1) }
                Button(store.isLoading ? "Refreshing…" : "Refresh channels") {
                    Task { await store.refresh(force: true) }
                }
                .disabled(store.isLoading)
            } header: {
                Text("Sources")
            } footer: {
                Text("Channels refresh every 24 hours. Swipe to remove; Edit to reorder.")
            }

            Section {
                NavigationLink {
                    XtreamFormView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add Xtream Codes Login")
                        Text("Sign in with the server, username and password from your provider. Its TV guide comes with it.")
                            .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
                NavigationLink {
                    M3UFormView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add M3U Playlist")
                        Text("A playlist link from your provider, with an optional guide link.")
                            .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
                NavigationLink {
                    StalkerFormView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add Stalker / Ministra Portal")
                        Text("Use the portal URL and MAC address supplied by your provider")
                            .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
            }

            Section {
                NavigationLink {
                    ParentalControlsView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Parental Controls")
                        Text(store.parentalEnabled ? "On · \(store.lockedGroups.count) locked" : "Off")
                            .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                    }
                }
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Live TV")
        .toolbar { EditButton() }
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private func subtitle(for source: LiveSource) -> String {
        switch source.kind {
        case .xtream: return "Xtream Codes · \(source.url)"
        case .m3u: return "M3U playlist"
        case .stalker: return "Stalker portal · \(source.url)"
        }
    }
}

private struct XtreamFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var guide = ""
    @State private var saving = false

    var body: some View {
        Form {
            Section {
                TextField("My provider", text: $name)
                TextField("host:port", text: $server)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password)
                TextField("http://…/epg.xml.gz (optional)", text: $guide)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            } footer: {
                Text("Name, server, username and password from your provider. The guide link is optional: the provider's own guide is used when it's empty.")
            }
            Button(saving ? "Adding…" : "Add") {
                saving = true
                Task {
                    await LiveTVStore.shared.addXtream(name: name, server: server, username: username,
                                                       password: password, guideURL: guide)
                    saving = false
                    dismiss()
                }
            }
            .disabled(saving || server.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .navigationTitle("Add Xtream Codes login")
    }
}

private struct M3UFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var guide = ""
    @State private var userAgent = ""
    @State private var saving = false

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                TextField("Playlist URL", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Guide link (optional)", text: $guide)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("User agent (optional)", text: $userAgent)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button(saving ? "Adding…" : "Add") {
                saving = true
                Task {
                    await LiveTVStore.shared.addM3U(name: name, url: url, guideURL: guide, userAgent: userAgent)
                    saving = false
                    dismiss()
                }
            }
            .disabled(saving || url.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .navigationTitle("Add M3U playlist")
    }
}

/// StalkerSourceDialog (LiveTvSettingsContent.kt): name, portal URL,
/// provider-issued MAC address, optional guide link, then the advanced
/// provider settings. Provider identity is explicit: no MAC or device
/// identifier is generated or guessed. Login, serial, device IDs and
/// signature keep their spaces as typed.
private struct StalkerFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var portal = ""
    @State private var mac = ""
    @State private var guide = ""
    @State private var username = ""
    @State private var password = ""
    @State private var serialNumber = ""
    @State private var deviceId = ""
    @State private var deviceId2 = ""
    @State private var signature = ""
    @State private var timezone = "UTC"
    @State private var language = "en"
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        Form {
            Section {
                TextField("My provider", text: $name)
                TextField("https://…/stalker_portal/c/", text: $portal)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("00:00:00:00:00:00", text: $mac)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                TextField("Guide (EPG) link (optional)", text: $guide)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Portal URL and provider-issued MAC address")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(NuvioTheme.error)
                }
            }
            Section {
                TextField("Username (optional)", text: $username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password (optional)", text: $password)
                TextField("Serial number (optional)", text: $serialNumber)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Device ID (optional)", text: $deviceId)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Device ID 2 (optional)", text: $deviceId2)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Signature (optional)", text: $signature)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                LabeledContent("Provider time zone") {
                    TextField("UTC", text: $timezone)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                LabeledContent("Language") {
                    TextField("en", text: $language)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            } header: {
                Text("Advanced provider settings")
            } footer: {
                Text("Only enter values supplied by your provider")
            }
            Button(saving ? "Adding…" : "Add") { save() }
                .disabled(saving || portal.trimmingCharacters(in: .whitespaces).isEmpty
                          || mac.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .navigationTitle("Add Stalker / Ministra portal")
    }

    /// The dialog's checks: an http(s) portal URL with a host and no user
    /// info, and a MAC address in 00:00:00:00:00:00 (or dash) form.
    private func save() {
        let portalURL = portal.trimmingCharacters(in: .whitespacesAndNewlines)
        let macAddress = mac.trimmingCharacters(in: .whitespacesAndNewlines)
        let components = URLComponents(string: portalURL)
        let scheme = components?.scheme?.lowercased() ?? ""
        if (scheme != "http" && scheme != "https") || (components?.host ?? "").isEmpty
            || components?.user != nil || components?.password != nil {
            problem = "Enter the full HTTP or HTTPS portal URL supplied by your provider."
            return
        }
        if macAddress.range(of: "^[0-9a-fA-F]{2}([:-][0-9a-fA-F]{2}){5}$", options: .regularExpression) == nil {
            problem = "Enter the MAC address supplied by your provider."
            return
        }
        problem = nil
        let zone = timezone.trimmingCharacters(in: .whitespacesAndNewlines)
        let lang = language.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = StalkerConfig(portalUrl: portalURL, mac: macAddress, username: username, password: password,
                                   serialNumber: serialNumber, deviceId: deviceId, deviceId2: deviceId2,
                                   signature: signature, timezone: zone.isEmpty ? "UTC" : zone,
                                   language: lang.isEmpty ? "en" : lang)
        saving = true
        Task {
            await LiveTVStore.shared.addStalker(name: name, config: config, guideURL: guide)
            saving = false
            dismiss()
        }
    }
}

/// Parental Controls (LiveTvSettingsContent.kt, ParentalControls.kt): a
/// 4-digit PIN turns them on; locked groups need it to open and stay out
/// of All Channels and search until unlocked (until the app closes).
private struct ParentalControlsView: View {
    @ObservedObject private var store = LiveTVStore.shared
    @State private var stage: Stage?
    @State private var current = ""
    @State private var newPin = ""
    @State private var error: String?

    private enum Stage: Identifiable {
        case set, change, turnOff
        var id: Int { hashValue }
    }

    var body: some View {
        Form {
            Section {
                Button(store.parentalEnabled ? "Change PIN" : "Set a PIN") {
                    reset()
                    stage = store.parentalEnabled ? .change : .set
                }
                if store.parentalEnabled {
                    Toggle(isOn: $store.lockAdultContent) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lock Adult Content Automatically")
                            Text("Locks groups and categories with names like Adult, XXX or 18+")
                                .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                        }
                    }
                    Button(role: .destructive) {
                        reset()
                        stage = .turnOff
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Turn Off Parental Controls")
                            Text("Removes the PIN. Your locked groups are remembered.")
                                .font(.footnote).foregroundStyle(NuvioTheme.textSecondary)
                        }
                    }
                }
            } header: {
                Text(store.parentalEnabled ? "Parental controls are on" : "Parental Controls")
            } footer: {
                Text("Locked groups and categories need the PIN to open, and stay out of All Channels and search until unlocked. Long-press a group in Live TV to lock it.")
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Parental Controls")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .sheet(item: $stage) { stage in
            NavigationStack {
                Form {
                    if stage != .set {
                        SecureField(stage == .turnOff ? "Enter your PIN to turn parental controls off" : "Current PIN",
                                    text: $current)
                            .keyboardType(.numberPad)
                    }
                    if stage != .turnOff {
                        SecureField("New PIN (4 digits)", text: $newPin)
                            .keyboardType(.numberPad)
                    }
                    if let error {
                        Text(error).foregroundStyle(NuvioTheme.error)
                    }
                }
                .navigationTitle(stage == .turnOff ? "Turn Off Parental Controls" : (stage == .set ? "Set a PIN" : "Change PIN"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.stage = nil } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { save(stage) } }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func reset() {
        current = ""
        newPin = ""
        error = nil
    }

    private func save(_ stage: Stage) {
        if stage != .set, !store.checkPin(current) {
            error = "Wrong PIN, try again"
            current = ""
            return
        }
        if stage == .turnOff {
            store.setPin("")
            self.stage = nil
            return
        }
        let pin = newPin.trimmingCharacters(in: .whitespaces)
        guard pin.count == 4, pin.allSatisfy(\.isNumber) else {
            error = "The PIN is 4 digits"
            return
        }
        store.setPin(pin)
        self.stage = nil
    }
}
