#if canImport(SwiftUI)
import SwiftUI
#if canImport(AuthenticationServices) && canImport(CryptoKit)
import AuthenticationServices
#endif

struct SettingsFeedback: Identifiable {
    let id = UUID()
    let message: String
    let isError: Bool
}

struct NativeSettingsProfileSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String
    @State private var email: String
    @State private var currentPassword: String = ""
    @State private var errorMessage: String?
    @State private var isSaving = false

    private let onSave: (String, String, String?) async throws -> Void

    init(
        profile: UserProfile,
        onSave: @escaping (String, String, String?) async throws -> Void
    ) {
        _displayName = State(initialValue: profile.displayName)
        _email = State(initialValue: profile.email)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    sheetDescription(
                        title: "Edit Profile",
                        text: "Update your display name and email. Your current password is only required if you're changing the email address, and new email addresses must be verified before the change completes."
                    )

                    labeledField("Display Name") {
                        TextField("Display Name", text: $displayName)
                            .settingsWordsAutocapitalization()
                    }

                    labeledField("Email") {
                        TextField("Email", text: $email)
                            .settingsEmailKeyboardType()
                            .settingsNeverAutocapitalization()
                            .autocorrectionDisabled()
                    }

                    labeledField("Current Password (optional)") {
                        SecureField("Required for email changes", text: $currentPassword)
                    }

                    if let errorMessage {
                        errorBanner(errorMessage)
                    }

                    primaryButton(title: isSaving ? "Saving…" : "Save Changes", isLoading: isSaving) {
                        await save()
                    }
                }
                .padding(SpendWiseSpacing.xl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Edit Profile")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
        }
        .settingsSheetNavigationChrome()
    }

    private func save() async {
        let cleanDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanDisplayName.isEmpty else {
            errorMessage = "Display name is required."
            return
        }
        guard cleanEmail.contains("@"), cleanEmail.contains(".") else {
            errorMessage = "Enter a valid email address."
            return
        }

        errorMessage = nil
        isSaving = true
        defer { isSaving = false }

        do {
            let password = currentPassword.trimmingCharacters(in: .whitespacesAndNewlines)
            try await onSave(cleanDisplayName, cleanEmail, password.isEmpty ? nil : password)
            dismiss()
        } catch {
            errorMessage = userFacingMessage(error)
        }
    }
}

struct NativeSettingsPasswordSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var isSaving = false

    private let onSave: (String, String) async throws -> Void

    init(onSave: @escaping (String, String) async throws -> Void) {
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    sheetDescription(
                        title: "Change Password",
                        text: "Enter your current password, then choose a new password with at least 6 characters."
                    )

                    labeledField("Current Password") {
                        SecureField("Current Password", text: $currentPassword)
                    }

                    labeledField("New Password") {
                        SecureField("New Password", text: $newPassword)
                    }

                    labeledField("Confirm New Password") {
                        SecureField("Confirm New Password", text: $confirmPassword)
                    }

                    if let errorMessage {
                        errorBanner(errorMessage)
                    }

                    primaryButton(title: isSaving ? "Updating…" : "Update Password", isLoading: isSaving) {
                        await save()
                    }
                }
                .padding(SpendWiseSpacing.xl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Change Password")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
        }
        .settingsSheetNavigationChrome()
    }

    private func save() async {
        guard !currentPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Current password is required."
            return
        }
        guard newPassword.count >= 6 else {
            errorMessage = "New password must be at least 6 characters."
            return
        }
        guard newPassword == confirmPassword else {
            errorMessage = "New passwords don’t match."
            return
        }

        errorMessage = nil
        isSaving = true
        defer { isSaving = false }

        do {
            try await onSave(currentPassword, newPassword)
            dismiss()
        } catch {
            errorMessage = userFacingMessage(error)
        }
    }
}

struct NativeSettingsDeleteAccountSheet: View {
    /// How the user proves their identity before deletion. Email/password
    /// accounts type their password; Sign in with Apple accounts (which have
    /// no password) re-confirm with a fresh Apple authorization.
    enum Method {
        case password
        case apple
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var currentPassword = ""
    @State private var confirmationText = ""
    @State private var errorMessage: String?
    @State private var isDeleting = false
    @State private var appleNonce: String?

    private let email: String
    private let method: Method
    private let onDelete: (AccountDeletionCredential) async throws -> Void

    init(
        email: String,
        method: Method = .password,
        onDelete: @escaping (AccountDeletionCredential) async throws -> Void
    ) {
        self.email = email
        self.method = method
        self.onDelete = onDelete
    }

    private var confirmationTyped: Bool {
        confirmationText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "DELETE"
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    sheetDescription(
                        title: "Delete Account",
                        text: method == .apple
                            ? "This permanently deletes your SpendWise account for \(email.isEmpty ? "the current user" : email), including all expenses, budgets, and goals. Type DELETE, then confirm with your Apple ID."
                            : "This permanently deletes your SpendWise account for \(email.isEmpty ? "the current user" : email), including all expenses, budgets, and goals. Type DELETE and enter your current password to continue."
                    )

                    labeledField("Type DELETE to confirm") {
                        TextField("DELETE", text: $confirmationText)
                            .settingsCharactersAutocapitalization()
                            .autocorrectionDisabled()
                    }

                    if method == .password {
                        labeledField("Current Password") {
                            SecureField("Current Password", text: $currentPassword)
                        }
                    }

                    if let errorMessage {
                        errorBanner(errorMessage)
                    }

                    if method == .apple {
                        appleConfirmButton
                    } else {
                        deleteButton
                    }
                }
                .padding(SpendWiseSpacing.xl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Delete Account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
        }
        .settingsSheetNavigationChrome()
    }

    private var deleteButton: some View {
        Button {
            Task { await deleteWithPassword() }
        } label: {
            HStack(spacing: 8) {
                if isDeleting {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text(isDeleting ? "Deleting…" : "Delete Account")
                    .font(SpendWiseFont.subheadline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .glassEffect(.regular.tint(.red).interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.spendWiseTappable)
        .disabled(isDeleting)
    }

    @ViewBuilder
    private var appleConfirmButton: some View {
        #if canImport(AuthenticationServices) && canImport(CryptoKit)
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            SignInWithAppleButton(.continue) { request in
                let nonce = AppleAuthSupport.randomNonce()
                appleNonce = nonce
                request.requestedScopes = []
                request.nonce = AppleAuthSupport.sha256(nonce)
            } onCompletion: { result in
                handleAppleCompletion(result)
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            .disabled(isDeleting || !confirmationTyped)
            .opacity(isDeleting || !confirmationTyped ? 0.4 : 1)
            .accessibilityLabel("Confirm account deletion with Apple")

            if isDeleting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Deleting…")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            } else if !confirmationTyped {
                Text("Type DELETE above to enable the button.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        #else
        deleteButton
        #endif
    }

    #if canImport(AuthenticationServices) && canImport(CryptoKit)
    private func handleAppleCompletion(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8),
                  let rawNonce = appleNonce else {
                errorMessage = "Apple didn't return a valid credential. Try again."
                return
            }
            appleNonce = nil
            let authorizationCode = credential.authorizationCode
                .flatMap { String(data: $0, encoding: .utf8) }
            Task {
                await performDelete(.apple(
                    idToken: idToken,
                    rawNonce: rawNonce,
                    authorizationCode: authorizationCode
                ))
            }
        case .failure(let error):
            appleNonce = nil
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                return
            }
            errorMessage = userFacingMessage(error)
        }
    }
    #endif

    private func deleteWithPassword() async {
        guard confirmationTyped else {
            errorMessage = "Type DELETE to confirm."
            return
        }
        guard !currentPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Current password is required."
            return
        }
        await performDelete(.password(currentPassword))
    }

    private func performDelete(_ credential: AccountDeletionCredential) async {
        guard confirmationTyped else {
            errorMessage = "Type DELETE to confirm."
            return
        }

        errorMessage = nil
        isDeleting = true
        defer { isDeleting = false }

        HapticFeedback.warning()

        do {
            try await onDelete(credential)
            dismiss()
        } catch {
            HapticFeedback.error()
            errorMessage = userFacingMessage(error)
        }
    }
}

private func labeledField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
        Text(title.uppercased())
            .font(SpendWiseFont.label)
            .foregroundStyle(SpendWiseColors.textTertiary)
            .tracking(1)
        content()
            .font(SpendWiseFont.body)
            .foregroundStyle(SpendWiseColors.textPrimary)
            .padding(.horizontal, SpendWiseSpacing.md)
            .padding(.vertical, SpendWiseSpacing.md)
            .background(SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                    .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
            )
    }
}

private func sheetDescription(title: String, text: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title)
            .font(SpendWiseFont.headline)
            .foregroundStyle(SpendWiseColors.textPrimary)
        Text(text)
            .font(SpendWiseFont.callout)
            .foregroundStyle(SpendWiseColors.textSecondary)
    }
}

private func errorBanner(_ message: String) -> some View {
    HStack(spacing: 8) {
        Image(systemName: "exclamationmark.circle.fill")
            .foregroundStyle(SpendWiseColors.accentRed)
        Text(message)
            .font(SpendWiseFont.caption)
            .foregroundStyle(SpendWiseColors.accentRed)
    }
    .padding(SpendWiseSpacing.md)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SpendWiseColors.accentRed.opacity(0.1))
    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
}

// Thin wrapper over the shared `PrimaryButton` component so these sheets stay
// on the app-wide button language.
private func primaryButton(title: String, isLoading: Bool, action: @escaping () async -> Void) -> some View {
    PrimaryButton(title, isLoading: isLoading) {
        Task { await action() }
    }
}

private func userFacingMessage(_ error: Error) -> String {
    if let localized = error as? LocalizedError,
       let description = localized.errorDescription,
       !description.isEmpty {
        return description
    }

    let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    if !fallback.isEmpty {
        return fallback
    }

    return "SpendWise could not finish that account change. Try again in a moment."
}

private extension View {
    @ViewBuilder
    func settingsSheetNavigationChrome() -> some View {
#if os(iOS)
        self
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
#else
        self
#endif
    }

    @ViewBuilder
    func settingsWordsAutocapitalization() -> some View {
#if os(iOS)
        self.textInputAutocapitalization(.words)
#else
        self
#endif
    }

    @ViewBuilder
    func settingsNeverAutocapitalization() -> some View {
#if os(iOS)
        self.textInputAutocapitalization(.never)
#else
        self
#endif
    }

    @ViewBuilder
    func settingsEmailKeyboardType() -> some View {
#if os(iOS)
        self.keyboardType(.emailAddress)
#else
        self
#endif
    }

    @ViewBuilder
    func settingsCharactersAutocapitalization() -> some View {
#if os(iOS)
        self.textInputAutocapitalization(.characters)
#else
        self
#endif
    }
}
#endif
