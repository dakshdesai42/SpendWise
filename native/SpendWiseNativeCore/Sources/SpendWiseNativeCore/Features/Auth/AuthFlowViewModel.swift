import Foundation
import Observation

@MainActor
@Observable
public final class AuthFlowViewModel {
    public var mode: AuthFlowMode = .signIn

    public var displayName: String = ""
    public var email: String = ""
    public var password: String = ""
    public var homeCurrency: String = "USD"
    public var hostCurrency: String = "USD"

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
                    homeCurrency: homeCurrency.trimmingCharacters(in: .whitespacesAndNewlines),
                    hostCurrency: hostCurrency.trimmingCharacters(in: .whitespacesAndNewlines)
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
            guard !homeCurrency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError("Home currency is required.")
            }
            guard !hostCurrency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ValidationError("Host currency is required.")
            }
        }
    }

    private func isValidEmail(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        return value.contains("@") && value.contains(".")
    }

    private static func userFacingMessage(from error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }

        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }
        return "Authentication request failed."
    }
}

private struct ValidationError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
