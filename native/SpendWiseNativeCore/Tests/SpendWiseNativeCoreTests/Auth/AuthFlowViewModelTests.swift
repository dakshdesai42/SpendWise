import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct AuthFlowViewModelTests {
    @Test
    func signInSuccessSetsSignedInUser() async {
        let authService = AuthServiceStub(
            currentUserIdHandler: { nil },
            loadProfileHandler: { _ in
                UserProfile(id: "u1", displayName: "Daksh", email: "daksh@example.com", currency: "USD")
            },
            signInHandler: { email, password in
                #expect(email == "daksh@example.com")
                #expect(password == "password123")
                return "u1"
            }
        )

        let viewModel = AuthFlowViewModel(authService: authService)
        viewModel.mode = .signIn
        viewModel.email = "daksh@example.com"
        viewModel.password = "password123"

        let success = await viewModel.submit()

        #expect(success)
        #expect(viewModel.signedInUserId == "u1")
        #expect(viewModel.errorMessage == nil)
    }

    @Test
    func appleSignInSuccessSetsSignedInUser() async {
        let authService = AuthServiceStub(
            currentUserIdHandler: { nil },
            loadProfileHandler: { _ in
                UserProfile(id: "apple-1", displayName: "Daksh", email: "d@example.com", currency: "USD")
            },
            signInWithAppleHandler: { idToken, rawNonce, displayName, email in
                #expect(idToken == "token-123")
                #expect(rawNonce == "nonce-abc")
                #expect(displayName == "Daksh Desai")
                #expect(email == "d@privaterelay.appleid.com")
                return "apple-1"
            }
        )

        let viewModel = AuthFlowViewModel(authService: authService)
        let success = await viewModel.completeAppleSignIn(
            idToken: "token-123",
            rawNonce: "nonce-abc",
            displayName: "Daksh Desai",
            email: "d@privaterelay.appleid.com"
        )

        #expect(success)
        #expect(viewModel.signedInUserId == "apple-1")
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.infoMessage == "Signed in with Apple.")
    }

    @Test
    func appleSignInFailureSurfacesError() async {
        let authService = AuthServiceStub(
            currentUserIdHandler: { nil },
            loadProfileHandler: { _ in
                UserProfile(id: "u1", displayName: "Daksh", email: "d@example.com", currency: "USD")
            },
            signInWithAppleHandler: { _, _, _, _ in throw StubError.forced }
        )

        let viewModel = AuthFlowViewModel(authService: authService)
        let success = await viewModel.completeAppleSignIn(
            idToken: "t", rawNonce: "n", displayName: nil, email: nil
        )

        #expect(!success)
        #expect(viewModel.signedInUserId == nil)
        #expect(viewModel.errorMessage != nil)
    }

    @Test
    func signUpValidationRejectsMissingDisplayName() async {
        let authService = AuthServiceStub(
            currentUserIdHandler: { nil },
            loadProfileHandler: { _ in
                UserProfile(id: "u1", displayName: "Daksh", email: "daksh@example.com", currency: "USD")
            }
        )

        let viewModel = AuthFlowViewModel(authService: authService)
        viewModel.mode = .signUp
        viewModel.email = "daksh@example.com"
        viewModel.password = "password123"
        viewModel.displayName = "  "

        let success = await viewModel.submit()

        #expect(!success)
        #expect(viewModel.signedInUserId == nil)
        #expect(viewModel.errorMessage == "Display name is required.")
    }

    @Test
    func sendPasswordResetValidatesEmail() async {
        let authService = AuthServiceStub(
            currentUserIdHandler: { nil },
            loadProfileHandler: { _ in
                UserProfile(id: "u1", displayName: "Daksh", email: "daksh@example.com", currency: "USD")
            }
        )
        let viewModel = AuthFlowViewModel(authService: authService)
        viewModel.email = "invalid-email"

        let success = await viewModel.sendPasswordReset()

        #expect(!success)
        #expect(viewModel.errorMessage == "Enter a valid email address first.")
    }
}
