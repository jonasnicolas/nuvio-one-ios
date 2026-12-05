import SwiftUI

/// Sign-in gate, restyled with the app theme: Background canvas, Surface
/// card (radius 16, the dialog shape), Field inputs, accent action button.
struct SignInView: View {
    @EnvironmentObject private var auth: AuthService
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var creating = false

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
                Text("HOMEYO")
                    .nuvioText(.headline)
                    .foregroundStyle(NuvioTheme.textPrimary)
            }
            Text("Your Homeyo account. Continue Watching and your addons sync through it.")
                .nuvioText(.bodyCompact)
                .foregroundStyle(NuvioTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, NuvioSpacing.xxxl)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: NuvioSpacing.lg) {
            HStack {
                Text(creating ? "CREATE A HOMEYO ACCOUNT" : "HOMEYO ACCOUNT")
                    .nuvioText(.badge)
                    .foregroundStyle(NuvioTheme.textTertiary)
                Spacer()
                Button(creating ? "I have an account" : "Create account") { creating.toggle() }
                    .nuvioText(.button)
                    .foregroundStyle(NuvioTheme.accent)
            }

            field(label: "Email") {
                TextField("", text: $email, prompt: Text("Email").foregroundStyle(NuvioTheme.textTertiary))
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            field(label: "Password") {
                SecureField("", text: $password, prompt: Text("Password").foregroundStyle(NuvioTheme.textTertiary))
                    .textContentType(creating ? .newPassword : .password)
            }

            if let error = auth.lastError {
                Text(error)
                    .nuvioText(.bodyCompact)
                    .foregroundStyle(NuvioTheme.error)
            }
            if let notice = auth.notice {
                Text(notice)
                    .nuvioText(.bodyCompact)
                    .foregroundStyle(NuvioTheme.textSecondary)
            }

            Button {
                isWorking = true
                Task {
                    if creating {
                        await auth.signUp(email: email, password: password)
                    } else {
                        await auth.signIn(email: email, password: password)
                    }
                    isWorking = false
                }
            } label: {
                Group {
                    if isWorking {
                        ProgressView()
                            .tint(NuvioTheme.onAccent)
                    } else {
                        Text(creating ? "Create Account" : "Sign In")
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
            Text(label.localized)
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
