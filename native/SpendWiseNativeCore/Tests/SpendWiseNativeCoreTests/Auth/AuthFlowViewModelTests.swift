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
                UserProfile(id: "u1", displayName: "Daksh", email: "daksh@example.com", homeCurrency: "USD", hostCurrency: "USD")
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
    func signUpValidationRejectsMissingDisplayName() async {
        let authService = AuthServiceStub(
            currentUserIdHandler: { nil },
            loadProfileHandler: { _ in
                UserProfile(id: "u1", displayName: "Daksh", email: "daksh@example.com", homeCurrency: "USD", hostCurrency: "USD")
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
                UserProfile(id: "u1", displayName: "Daksh", email: "daksh@example.com", homeCurrency: "USD", hostCurrency: "USD")
            }
        )
        let viewModel = AuthFlowViewModel(authService: authService)
        viewModel.email = "invalid-email"

        let success = await viewModel.sendPasswordReset()

        #expect(!success)
        #expect(viewModel.errorMessage == "Enter a valid email address first.")
    }
}
