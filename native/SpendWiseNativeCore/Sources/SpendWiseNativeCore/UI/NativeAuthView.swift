#if canImport(SwiftUI)
import SwiftUI
#if canImport(AuthenticationServices) && canImport(CryptoKit)
import AuthenticationServices
import CryptoKit
import Security
#endif

public struct NativeAuthView: View {
    @Bindable private var viewModel: AuthFlowViewModel
    /// Hide the Apple button in builds where the Sign in with Apple
    /// entitlement isn't provisioned (e.g. free-team test builds) — a button
    /// that errors at the token exchange is worse than no button.
    private let showsAppleSignIn: Bool

    /// Raw nonce for the in-flight Sign in with Apple request. Apple receives
    /// its SHA-256; Firebase later verifies the raw value against the token.
    @State private var appleSignInNonce: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The front door's entrance: Pip arrives, the name settles, the
    // form fades up — one slow, confident arrival. 0 = nothing, 1 = logo,
    // 2 = wordmark + tagline, 3 = everything.
    @State private var entrancePhase = 0

    public init(viewModel: AuthFlowViewModel, showsAppleSignIn: Bool = true) {
        self.viewModel = viewModel
        self.showsAppleSignIn = showsAppleSignIn
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: SpendWiseSpacing.xxl) {
                Spacer(minLength: 40)

                // Branding — Pip arrives inside the theme's glow. The same
                // character welcomes people into onboarding after sign-up,
                // so launch -> auth -> first run reads as one brand story.
                VStack(spacing: SpendWiseSpacing.sm) {
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [SpendWiseColors.accentBlue.opacity(0.28), .clear],
                                    center: .center,
                                    startRadius: 12,
                                    endRadius: 110
                                )
                            )
                            .frame(width: 220, height: 220)
                            .opacity(entrancePhase >= 1 ? 1 : 0)

                        Image("SpendWisePip")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 150, height: 150)
                            .shadow(
                                color: SpendWiseColors.accentBlue.opacity(0.18),
                                radius: 18,
                                y: 10
                            )
                            .scaleEffect(entrancePhase >= 1 ? 1 : 0.82)
                            .offset(y: entrancePhase >= 1 ? 0 : -28)
                            .opacity(entrancePhase >= 1 ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                    .frame(height: 154)

                    Text("SpendWise")
                        .font(SpendWiseFont.scaled(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .opacity(entrancePhase >= 2 ? 1 : 0)
                        .offset(y: entrancePhase >= 2 ? 0 : 8)

                    Text("Know where it goes.")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .opacity(entrancePhase >= 2 ? 1 : 0)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("SpendWise. Know where it goes.")

                // Mode toggle
                HStack(spacing: 0) {
                    modeButton("Sign In", mode: .signIn)
                    modeButton("Sign Up", mode: .signUp)
                }
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .opacity(entrancePhase >= 3 ? 1 : 0)
                .offset(y: entrancePhase >= 3 ? 0 : 10)

                // Form fields
                VStack(spacing: SpendWiseSpacing.lg) {
                    if viewModel.mode == .signUp {
                        authField("Display Name", text: $viewModel.displayName, icon: "person.fill")
                            .textContentType(.name)
                    }

                    authField("Email", text: $viewModel.email, icon: "envelope.fill")
                        .textContentType(viewModel.mode == .signUp ? .username : .emailAddress)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif

                    // `.newPassword` on sign-up lets iCloud Keychain OFFER a
                    // strong generated password; `.password` on sign-in lets
                    // it FILL the saved one. Without these, autofill never
                    // engages at all.
                    authField("Password", text: $viewModel.password, icon: "lock.fill", secure: true)
                        .textContentType(viewModel.mode == .signUp ? .newPassword : .password)

                    if viewModel.mode == .signUp {
                        currencyPicker
                    }
                }
                .animation(SpendWiseAnimation.spring, value: viewModel.mode)
                .opacity(entrancePhase >= 3 ? 1 : 0)
                .offset(y: entrancePhase >= 3 ? 0 : 10)

                // Status messages
                if let info = viewModel.infoMessage {
                    statusBanner(text: info, icon: "checkmark.circle.fill", color: SpendWiseColors.accentGreen)
                }
                if let error = viewModel.errorMessage {
                    statusBanner(text: error, icon: "exclamationmark.circle.fill", color: SpendWiseColors.accentRed)
                }

                // Submit
                PrimaryButton(
                    viewModel.mode == .signIn ? "Sign In" : "Create Account",
                    isLoading: viewModel.isSubmitting
                ) {
                    Task { _ = await viewModel.submit() }
                }
                .opacity(entrancePhase >= 3 ? 1 : 0)

                #if canImport(AuthenticationServices) && canImport(CryptoKit)
                if showsAppleSignIn {
                    Group {
                        orDivider
                        appleSignInButton
                    }
                    .opacity(entrancePhase >= 3 ? 1 : 0)
                }
                #endif

                // Forgot password
                if viewModel.mode == .signIn {
                    Button {
                        Task { _ = await viewModel.sendPasswordReset() }
                    } label: {
                        Text("Forgot Password?")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                    .buttonStyle(.spendWiseTappable)
                    .disabled(viewModel.isSubmitting)
                    .opacity(entrancePhase >= 3 ? 1 : 0)
                }

                Spacer(minLength: 40)
            }
            .padding(.horizontal, SpendWiseSpacing.xxl)
        }
        .spendWiseScreenBackground()
        .onAppear { runEntrance() }
    }

    /// The slow logo drop. Reduce Motion (or a re-appearance) shows the
    /// finished screen immediately.
    private func runEntrance() {
        guard entrancePhase < 3 else { return }
        if reduceMotion {
            entrancePhase = 3
            return
        }
        // A decisive drop — a tighter spring with a touch of overshoot reads
        // as confident, not floaty; the stagger is compressed so a RETURNING
        // user (who sees this every launch) isn't kept waiting ~2s. First-run
        // still gets the choreography, just crisper.
        withAnimation(.spring(response: 0.55, dampingFraction: 0.74).delay(0.1)) {
            entrancePhase = 1
        }
        withAnimation(SpendWiseMotionGrammar.arrive.delay(0.42)) {
            entrancePhase = 2
        }
        withAnimation(SpendWiseMotionGrammar.arrive.delay(0.62)) {
            entrancePhase = 3
        }
    }

    // MARK: - Sign in with Apple

    #if canImport(AuthenticationServices) && canImport(CryptoKit)
    private var orDivider: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Rectangle()
                .fill(SpendWiseColors.separator)
                .frame(height: 1)
            Text("or")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Rectangle()
                .fill(SpendWiseColors.separator)
                .frame(height: 1)
        }
    }

    private var appleSignInButton: some View {
        SignInWithAppleButton(.signIn) { request in
            // Fresh nonce per request: Apple gets the SHA-256, the raw value
            // travels with the credential to the auth service for replay
            // protection.
            let nonce = AppleAuthSupport.randomNonce()
            appleSignInNonce = nonce
            request.requestedScopes = [.fullName, .email]
            request.nonce = AppleAuthSupport.sha256(nonce)
        } onCompletion: { result in
            handleAppleSignInCompletion(result)
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        .disabled(viewModel.isSubmitting)
        .opacity(viewModel.isSubmitting ? 0.5 : 1)
        .accessibilityLabel("Sign in with Apple")
    }

    private func handleAppleSignInCompletion(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8),
                  let rawNonce = appleSignInNonce else {
                viewModel.reportAppleSignInFailure(NSError(
                    domain: "NativeAuthView",
                    code: 400,
                    userInfo: [NSLocalizedDescriptionKey: "Apple didn't return a valid credential. Try again."]
                ))
                return
            }
            appleSignInNonce = nil

            // Only provided on the first-ever authorization.
            let displayName = credential.fullName.flatMap { name -> String? in
                let formatted = PersonNameComponentsFormatter().string(from: name)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return formatted.isEmpty ? nil : formatted
            }

            Task {
                _ = await viewModel.completeAppleSignIn(
                    idToken: idToken,
                    rawNonce: rawNonce,
                    displayName: displayName,
                    email: credential.email
                )
            }

        case .failure(let error):
            appleSignInNonce = nil
            // Backing out of the system sheet isn't an error worth showing.
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                return
            }
            viewModel.reportAppleSignInFailure(error)
        }
    }

    #endif

    // MARK: - Components

    private func modeButton(_ title: String, mode: AuthFlowMode) -> some View {
        Button {
            withAnimation(SpendWiseAnimation.spring) { viewModel.mode = mode }
        } label: {
            Text(title)
                .font(SpendWiseFont.callout)
                .foregroundStyle(viewModel.mode == mode ? .white : SpendWiseColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(viewModel.mode == mode ? SpendWiseColors.accentBlue : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
        }
        .buttonStyle(.spendWiseTappable)
    }

    private func authField(_ placeholder: String, text: Binding<String>, icon: String, secure: Bool = false) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: icon)
                .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                .foregroundStyle(SpendWiseColors.textTertiary)
                .frame(width: 20)

            if secure {
                SecureField(placeholder, text: text)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(SpendWiseColors.accentBlue)
            } else {
                TextField(placeholder, text: text)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(SpendWiseColors.accentBlue)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.lg)
        .padding(.vertical, SpendWiseSpacing.md)
        .background(SpendWiseColors.surface)
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    private var currencyPicker: some View {
        let selectedItem = SupportedCurrencies.all.first(where: { $0.code == viewModel.currency })
        return Menu {
            ForEach(SupportedCurrencies.all) { item in
                Button {
                    viewModel.currency = item.code
                } label: {
                    HStack {
                        Text("\(item.flag) \(item.code) – \(item.name)")
                        if viewModel.currency == item.code {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: SpendWiseSpacing.md) {
                Image(systemName: "banknote.fill")
                    .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .frame(width: 20)

                if let item = selectedItem {
                    Text("\(item.flag) \(item.code) – \(item.name)")
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                } else {
                    Text("Select Currency")
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }

                Spacer()

                Image(systemName: "chevron.up.chevron.down")
                    .font(SpendWiseFont.scaled(size: 12, weight: .medium))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, SpendWiseSpacing.md)
            .background(SpendWiseColors.surface)
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                    .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
        }
    }

    private func statusBanner(text: String, icon: String, color: Color) -> some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            Image(systemName: icon)
                .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                .foregroundStyle(color)
            Text(text)
                .font(SpendWiseFont.caption)
                .foregroundStyle(color)
                .multilineTextAlignment(.leading)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }
}
#endif
