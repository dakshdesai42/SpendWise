#if canImport(SwiftUI)
import SwiftUI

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
            .background(SpendWiseColors.background.ignoresSafeArea())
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
            .background(SpendWiseColors.background.ignoresSafeArea())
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
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var confirmationText = ""
    @State private var errorMessage: String?
    @State private var isDeleting = false

    private let email: String
    private let onDelete: (String) async throws -> Void

    init(
        email: String,
        onDelete: @escaping (String) async throws -> Void
    ) {
        self.email = email
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    sheetDescription(
                        title: "Delete Account",
                        text: "This permanently deletes your SpendWise account for \(email.isEmpty ? "the current user" : email). Type DELETE and enter your current password to continue."
                    )

                    labeledField("Type DELETE to confirm") {
                        TextField("DELETE", text: $confirmationText)
                            .settingsCharactersAutocapitalization()
                            .autocorrectionDisabled()
                    }

                    labeledField("Current Password") {
                        SecureField("Current Password", text: $currentPassword)
                    }

                    if let errorMessage {
                        errorBanner(errorMessage)
                    }

                    Button {
                        Task { await deleteAccount() }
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
                    .buttonStyle(.plain)
                    .disabled(isDeleting)
                }
                .padding(SpendWiseSpacing.xl)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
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

    private func deleteAccount() async {
        guard confirmationText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "DELETE" else {
            errorMessage = "Type DELETE to confirm."
            return
        }
        guard !currentPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Current password is required."
            return
        }

        errorMessage = nil
        isDeleting = true
        defer { isDeleting = false }

        HapticFeedback.warning()

        do {
            try await onDelete(currentPassword)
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

private func primaryButton(title: String, isLoading: Bool, action: @escaping () async -> Void) -> some View {
    Button {
        Task { await action() }
    } label: {
        HStack(spacing: 8) {
            if isLoading {
                ProgressView()
                    .tint(.white)
                    .controlSize(.small)
            }
            Text(title)
                .font(SpendWiseFont.subheadline)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(SpendWiseColors.accentBlue)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
    }
    .buttonStyle(.plain)
    .disabled(isLoading)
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

    return "Something went wrong."
}

private extension View {
    @ViewBuilder
    func settingsSheetNavigationChrome() -> some View {
#if os(iOS)
        self
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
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
