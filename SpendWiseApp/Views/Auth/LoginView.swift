import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var authService: AuthService
    @State private var email = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var showSignup = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.surfacePrimary.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 32) {
                        // Logo & Title
                        VStack(spacing: 12) {
                            Text("💰")
                                .font(.system(size: 64))
                            Text("SpendWise")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundColor(.textPrimary)
                            Text("Track smarter. Spend wiser.")
                                .font(.subheadline)
                                .foregroundColor(.textSecondary)
                        }
                        .padding(.top, 60)

                        // Form
                        VStack(spacing: 16) {
                            // Email
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Email")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.textPrimary)
                                TextField("", text: $email)
                                    .placeholder(when: email.isEmpty) {
                                        Text("your@email.com").foregroundColor(.textTertiary)
                                    }
                                    .textInputAutocapitalization(.never)
                                    .keyboardType(.emailAddress)
                                    .autocorrectionDisabled()
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 14)
                                    .background(Color.surfaceElevated)
                                    .cornerRadius(12)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(Color.borderSubtle, lineWidth: 1)
                                    )
                                    .foregroundColor(.textPrimary)
                            }

                            // Password
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Password")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.textPrimary)
                                SecureField("", text: $password)
                                    .placeholder(when: password.isEmpty) {
                                        Text("Enter your password").foregroundColor(.textTertiary)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 14)
                                    .background(Color.surfaceElevated)
                                    .cornerRadius(12)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(Color.borderSubtle, lineWidth: 1)
                                    )
                                    .foregroundColor(.textPrimary)
                            }
                        }
                        .padding(.horizontal, 24)

                        // Error
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundColor(.danger)
                                .padding(.horizontal, 24)
                        }

                        // Sign In Button
                        VStack(spacing: 12) {
                            Button {
                                signIn()
                            } label: {
                                Group {
                                    if isLoading {
                                        ProgressView()
                                            .tint(.white)
                                    } else {
                                        Text("Sign In")
                                            .font(.system(size: 17, weight: .semibold))
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(Color.accentPrimary)
                                .foregroundColor(.white)
                                .cornerRadius(25)
                                .shadow(color: .accentPrimary.opacity(0.4), radius: 12, y: 4)
                            }
                            .disabled(email.isEmpty || password.isEmpty || isLoading)
                            .opacity(email.isEmpty || password.isEmpty ? 0.5 : 1)

                            // Google Sign In
                            Button {
                                signInWithGoogle()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "globe")
                                    Text("Continue with Google")
                                        .font(.system(size: 17, weight: .semibold))
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(Color.surfaceSecondary)
                                .foregroundColor(.textPrimary)
                                .cornerRadius(25)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 25)
                                        .stroke(Color.borderLight, lineWidth: 1)
                                )
                            }
                        }
                        .padding(.horizontal, 24)

                        // Sign Up Link
                        Button {
                            showSignup = true
                        } label: {
                            HStack(spacing: 4) {
                                Text("Don't have an account?")
                                    .foregroundColor(.textSecondary)
                                Text("Sign Up")
                                    .foregroundColor(.accentPrimary)
                                    .fontWeight(.semibold)
                            }
                            .font(.subheadline)
                        }
                    }
                    .padding(.bottom, 40)
                }
            }
            .navigationDestination(isPresented: $showSignup) {
                SignupView()
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Actions

    private func signIn() {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                try await authService.signIn(email: email, password: password)
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func signInWithGoogle() {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                try await authService.signInWithGoogle()
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}

// MARK: - Placeholder Modifier

extension View {
    func placeholder<Content: View>(
        when shouldShow: Bool,
        alignment: Alignment = .leading,
        @ViewBuilder placeholder: () -> Content
    ) -> some View {
        ZStack(alignment: alignment) {
            placeholder().opacity(shouldShow ? 1 : 0)
            self
        }
    }
}
