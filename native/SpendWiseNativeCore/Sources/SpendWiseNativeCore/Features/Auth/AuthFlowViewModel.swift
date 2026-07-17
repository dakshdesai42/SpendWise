import Foundation
import Observation

@MainActor
@Observable
public final class AuthFlowViewModel {
    public var mode: AuthFlowMode = .signIn

    public var displayName: String = ""
    public var email: String = ""
    public var password: String = ""
    public var currency: String = "USD"

    public private(set) var isSubmitting = false
    public private(set) var errorMessage: String?
    public private(set) var infoMessage: String?
    public private(set) var signedInUserId: String?

    private let authService: AuthActionService

    public init(authService: AuthActionService) {
        self.authService = authService
    }

    @discardableResult
    public func submit() async -> Bool {
        guard !isSubmitting else { return false }
        errorMessage = nil
        infoMessage = nil

        do {
            try validateForSubmission()
            isSubmitting = true
            defer { isSubmitting = false }

            switch mode {
            case .signIn:
                let userId = try await authService.signIn(
                    email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: password
                )
                signedInUserId = userId
                infoMessage = "Signed in."

            case .signUp:
                let userId = try await authService.signUp(
                    email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: password,
                    displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                    currency: currency.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                signedInUserId = userId
                infoMessage = "Account created."
            }
            return true
        } catch {
            signedInUserId = nil
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    /// Completes Sign in with Apple after the system sheet returns a
    /// credential. The view extracts the token/nonce; this exchanges it for a
    /// session through the auth service.
    @discardableResult
    public func completeAppleSignIn(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        email: String?
    ) async -> Bool {
        guard !isSubmitting else { return false }
        errorMessage = nil
        infoMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let userId = try await authService.signInWithApple(
                idToken: idToken,
                rawNonce: rawNonce,
                displayName: displayName,
                email: email
            )
            signedInUserId = userId
            infoMessage = "Signed in with Apple."
            return true
        } catch {
            signedInUserId = nil
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    /// Surfaces a Sign in with Apple failure from the system sheet.
    /// Cancellation should not be routed here — staying silent when the user
    /// backs out is the expected behavior.
    public func reportAppleSignInFailure(_ error: Error) {
        errorMessage = Self.userFacingMessage(from: error)
    }

    @discardableResult
    public func sendPasswordReset() async -> Bool {
        guard !isSubmitting else { return false }
        errorMessage = nil
        infoMessage = nil

        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidEmail(trimmedEmail) else {
            errorMessage = "Enter a valid email address first."
            return false
        }

        isSubmitting = true
        defer { isSubmitting = false }

        do {
            try await authService.sendPasswordReset(email: trimmedEmail)
            infoMessage = "Password reset email sent."
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    @discardableResult
    public func signOut() async -> Bool {
        guard !isSubmitting else { return false }
        errorMessage = nil
        infoMessage = nil

        isSubmitting = true
        defer { isSubmitting = false }

        do {
            try await authService.signOut()
            signedInUserId = nil
            infoMessage = "Signed out."
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    private func validateForSubmission() throws {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidEmail(trimmedEmail) else {
            throw ValidationError("Enter a valid email address.")
        }
        guard password.count >= 6 else {
            throw ValidationError("Password must be at least 6 characters.")
        }

        if mode == .signUp {
            guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError("Display name is required.")
            }
            guard !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError("Currency is required.")
            }
        }
    }

    private func isValidEmail(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return value.contains("@") && value.contains(".")
    }

    private static func userFacingMessage(from error: Error) -> String {
        // Some system/Firebase errors (e.g. keychain failures) put the useful
        // detail in the failure reason, not the description — append it so
        // the banner is actionable instead of generic.
        let failureReason = ((error as NSError).userInfo[NSLocalizedFailureReasonErrorKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var message: String?
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            message = description
        } else {
            let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fallback.isEmpty { message = fallback }
        }

        if var message {
            if let failureReason, !failureReason.isEmpty, !message.contains(failureReason) {
                message += " (\(failureReason))"
            }
            return message
        }
        return "SpendWise could not finish sign-in. Check your details and try again."
    }
}

private struct ValidationError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
