import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings > TorBox: link by device code (the source's flow: start ->
/// show code + QR of the verification link -> poll every `interval` s),
/// or paste an API key (validated with GET user/me). The key is stored in
/// the Keychain and used to resolve torrent streams.
struct TorBoxSettingsView: View {
    @State private var linked = TorBox.isLinked
    @State private var authorization: TorBox.DeviceAuthorization?
    @State private var pollTask: Task<Void, Never>?
    @State private var apiKey = ""
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        Form {
            if linked {
                Section {
                    Label("TorBox is linked", systemImage: "checkmark.circle.fill")
                    Button("Unlink TorBox", role: .destructive) {
                        TorBox.unlink()
                        linked = false
                    }
                } footer: {
                    Text("Torrent streams are resolved through your TorBox account. Streams marked Cached start right away.")
                }
            } else {
                Section {
                    if let authorization {
                        VStack(spacing: NuvioSpacing.md) {
                            Text("Scan the QR and enter this code to approve Homeyo.")
                                .multilineTextAlignment(.center)
                            if let qr = Self.qrImage(authorization.friendlyVerificationURL) {
                                Image(uiImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 180, height: 180)
                            }
                            Text(authorization.code)
                                .font(.system(size: 34, weight: .bold, design: .monospaced))
                            Link(authorization.verificationURL,
                                 destination: URL(string: authorization.friendlyVerificationURL)
                                    ?? URL(string: "https://torbox.app")!)
                            HStack(spacing: NuvioSpacing.sm) {
                                ProgressView()
                                Text("Waiting for you to approve…")
                                    .foregroundStyle(NuvioTheme.textSecondary)
                            }
                            Button("Cancel") { cancel() }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, NuvioSpacing.sm)
                    } else {
                        Button(busy ? "Starting…" : "Link with a code") { Task { await start() } }
                            .disabled(busy)
                    }
                } header: {
                    Text("Link your account")
                } footer: {
                    Text("Approve on torbox.app from any device; this page finishes by itself.")
                }

                Section {
                    SecureField("TorBox API key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save key") { Task { await saveKey() } }
                        .disabled(busy || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Or use an API key")
                } footer: {
                    Text("Found on torbox.app under Settings.")
                }
            }
            if let message {
                Section { Text(message.localized).foregroundStyle(NuvioTheme.error) }
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("TorBox")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .onDisappear { pollTask?.cancel() }
    }

    private func start() async {
        busy = true
        message = nil
        defer { busy = false }
        guard let auth = await TorBox.startDeviceAuthorization() else {
            message = "TorBox didn't answer. Try again in a moment."
            return
        }
        authorization = auth
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(auth.interval) * 1_000_000_000)
                guard !Task.isCancelled else { return }
                if let token = await TorBox.redeem(deviceCode: auth.deviceCode) {
                    TorBox.save(apiKey: token)
                    authorization = nil
                    linked = true
                    return
                }
            }
        }
    }

    private func cancel() {
        pollTask?.cancel()
        authorization = nil
    }

    private func saveKey() async {
        busy = true
        message = nil
        defer { busy = false }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if await TorBox.validate(apiKey: key) {
            TorBox.save(apiKey: key)
            apiKey = ""
            linked = true
        } else {
            message = "TorBox didn't accept that key."
        }
    }

    static func qrImage(_ string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
