import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var auth: AuthService
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false

    let onSkip: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                } header: {
                    Text("Nuvio account")
                } footer: {
                    Text("The same account as the Android and TV apps. Profiles and progress sync through it.")
                }

                if let error = auth.lastError {
                    Section {
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        isWorking = true
                        Task {
                            await auth.signIn(email: email, password: password)
                            isWorking = false
                        }
                    } label: {
                        if isWorking {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Text("Sign In")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(email.isEmpty || password.isEmpty || isWorking)

                    Button("Continue without an account", action: onSkip)
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Nuvio One")
        }
    }
}
