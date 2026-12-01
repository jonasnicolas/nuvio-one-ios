import SwiftUI

/// Sign-in gate, restyled with the app theme: Background canvas, Surface
/// card (radius 16, the dialog shape), Field inputs, accent action button.
struct SignInView: View {
    @EnvironmentObject private var auth: AuthService
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false

    let onSkip: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: NuvioSpacing.xl) {
                header
                card
                Button("Continue without an account", action: onSkip)
                    .nuvioText(.button)
                    .foregroundStyle(NuvioTheme.textSecondary)
            }
            .padding(NuvioSpacing.xxl)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(NuvioTheme.background)
    }

    @ViewBuilder
    private var header: some View {
        VStack(spacing: NuvioSpacing.md) {
            if let image = BundledImage.wordmark {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: NuvioSize.Logo.width, height: NuvioSize.Logo.height)
            } else {
                Text("NUVIO ONE")
                    .nuvioText(.headline)
                    .foregroundStyle(NuvioTheme.textPrimary)
            }
            Text("The same account as the Android and TV apps. Profiles and progress sync through it.")
                .nuvioText(.bodyCompact)
                .foregroundStyle(NuvioTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, NuvioSpacing.xxxl)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.lg) {
            Text("NUVIO ACCOUNT")
                .nuvioText(.badge)
                .foregroundStyle(NuvioTheme.textTertiary)

            field(label: "Email") {
                TextField("", text: $email, prompt: Text("Email").foregroundStyle(NuvioTheme.textTertiary))
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            field(label: "Password") {
                SecureField("", text: $password, prompt: Text("Password").foregroundStyle(NuvioTheme.textTertiary))
                    .textContentType(.password)
            }

            if let error = auth.lastError {
                Text(error)
                    .nuvioText(.bodyCompact)
                    .foregroundStyle(NuvioTheme.error)
            }

            Button {
                isWorking = true
                Task {
                    await auth.signIn(email: email, password: password)
                    isWorking = false
                }
            } label: {
                Group {
                    if isWorking {
                        ProgressView()
                            .tint(NuvioTheme.onAccent)
                    } else {
                        Text("Sign In")
                            .nuvioText(.button)
                    }
                }
                .foregroundStyle(NuvioTheme.onAccent)
                .frame(maxWidth: .infinity)
                .frame(height: NuvioSize.Button.defaultHeight)
                .background(
                    email.isEmpty || password.isEmpty || isWorking
                        ? NuvioTheme.disabledContainer
                        : NuvioTheme.accent,
                    in: RoundedRectangle(cornerRadius: NuvioRadius.button)
                )
            }
            .buttonStyle(.plain)
            .disabled(email.isEmpty || password.isEmpty || isWorking)
        }
        .padding(NuvioSpacing.Dialog.inner)
        .background(NuvioTheme.surface, in: RoundedRectangle(cornerRadius: NuvioRadius.dialog))
        .overlay {
            RoundedRectangle(cornerRadius: NuvioRadius.dialog)
                .stroke(NuvioTheme.border, lineWidth: NuvioStroke.hairline)
        }
    }

    private func field<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.sm) {
            Text(label)
                .nuvioText(.metadata)
                .foregroundStyle(NuvioTheme.textSecondary)
            content()
                .nuvioText(.bodyCompact)
                .foregroundStyle(NuvioTheme.textPrimary)
                .padding(.horizontal, NuvioSpacing.lg)
                .padding(.vertical, NuvioSpacing.md)
                .background(NuvioTheme.field, in: RoundedRectangle(cornerRadius: NuvioRadius.field))
        }
    }
}
