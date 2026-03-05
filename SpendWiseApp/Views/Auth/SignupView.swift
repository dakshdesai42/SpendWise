import SwiftUI

struct SignupView: View {
    @EnvironmentObject private var authService: AuthService
    @Environment(\.dismiss) private var dismiss

    @State private var displayName = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var homeCurrency = "USD"
    @State private var hostCurrency = "USD"
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showCurrencyPicker = false
    @State private var currencyPickerTarget: CurrencyTarget = .home

    enum CurrencyTarget { case home, host }

    var passwordsMatch: Bool { password == confirmPassword }
    var isFormValid: Bool {
        !displayName.isEmpty && !email.isEmpty && password.count >= 6 && passwordsMatch
    }

    var body: some View {
        ZStack {
            Color.surfacePrimary.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 24) {
                    // Header
                    VStack(spacing: 8) {
                        Text("Create Account")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundColor(.textPrimary)
                        Text("Start tracking your spending today")
                            .font(.subheadline)
                            .foregroundColor(.textSecondary)
                    }
                    .padding(.top, 20)

                    // Form Fields
                    VStack(spacing: 16) {
                        FormField(title: "Display Name", placeholder: "Your name", text: $displayName)

                        FormField(title: "Email", placeholder: "your@email.com", text: $email, keyboardType: .emailAddress)

                        SecureFormField(title: "Password", placeholder: "Min 6 characters", text: $password)

                        SecureFormField(title: "Confirm Password", placeholder: "Repeat password", text: $confirmPassword)

                        if !confirmPassword.isEmpty && !passwordsMatch {
                            Text("Passwords don't match")
                                .font(.caption)
                                .foregroundColor(.danger)
                        }
                    }

                    // Currency Selection
                    VStack(spacing: 12) {
                        Text("Currency Settings")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        CurrencyRow(
                            label: "Home Currency",
                            description: "Currency you use for daily expenses",
                            code: homeCurrency
                        ) {
                            currencyPickerTarget = .home
                            showCurrencyPicker = true
                        }

                        CurrencyRow(
                            label: "Host Currency",
                            description: "Currency you earn in",
                            code: hostCurrency
                        ) {
                            currencyPickerTarget = .host
                            showCurrencyPicker = true
                        }
                    }

                    // Error
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundColor(.danger)
                    }

                    // Sign Up Button
                    Button {
                        signUp()
                    } label: {
                        Group {
                            if isLoading {
                                ProgressView().tint(.white)
                            } else {
                                Text("Create Account")
                                    .font(.system(size: 17, weight: .semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(isFormValid ? Color.accentPrimary : Color.accentPrimary.opacity(0.5))
                        .foregroundColor(.white)
                        .cornerRadius(25)
                        .shadow(color: .accentPrimary.opacity(0.4), radius: 12, y: 4)
                    }
                    .disabled(!isFormValid || isLoading)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
            }
        }
        .navigationBarBackButtonHidden(false)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showCurrencyPicker) {
            CurrencyPickerView(
                selectedCode: currencyPickerTarget == .home ? $homeCurrency : $hostCurrency,
                title: currencyPickerTarget == .home ? "Home Currency" : "Host Currency"
            )
        }
    }

    private func signUp() {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                try await authService.signUp(
                    email: email,
                    password: password,
                    displayName: displayName,
                    homeCurrency: homeCurrency,
                    hostCurrency: hostCurrency
                )
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}

// MARK: - Form Field

struct FormField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.textPrimary)
            TextField("", text: $text)
                .placeholder(when: text.isEmpty) {
                    Text(placeholder).foregroundColor(.textTertiary)
                }
                .keyboardType(keyboardType)
                .textInputAutocapitalization(keyboardType == .emailAddress ? .never : .words)
                .autocorrectionDisabled()
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color.surfaceElevated)
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.borderSubtle, lineWidth: 1))
                .foregroundColor(.textPrimary)
        }
    }
}

// MARK: - Secure Form Field

struct SecureFormField: View {
    let title: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.textPrimary)
            SecureField("", text: $text)
                .placeholder(when: text.isEmpty) {
                    Text(placeholder).foregroundColor(.textTertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color.surfaceElevated)
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.borderSubtle, lineWidth: 1))
                .foregroundColor(.textPrimary)
        }
    }
}

// MARK: - Currency Row

struct CurrencyRow: View {
    let label: String
    let description: String
    let code: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.textPrimary)
                    Text(description)
                        .font(.caption)
                        .foregroundColor(.textTertiary)
                }
                Spacer()
                Text(code)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.accentPrimary)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.textTertiary)
            }
            .padding(16)
            .glassSurface()
        }
    }
}
