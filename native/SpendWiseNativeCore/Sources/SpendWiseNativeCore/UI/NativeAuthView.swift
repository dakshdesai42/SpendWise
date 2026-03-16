#if canImport(SwiftUI)
import SwiftUI

public struct NativeAuthView: View {
    @Bindable private var viewModel: AuthFlowViewModel

    public init(viewModel: AuthFlowViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: SpendWiseSpacing.xxl) {
                Spacer(minLength: 40)

                // Branding
                VStack(spacing: SpendWiseSpacing.sm) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [SpendWiseColors.accentBlue, SpendWiseColors.accentPurple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 64, height: 64)
                        Image(systemName: "dollarsign.circle.fill")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    Text("SpendWise")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(SpendWiseColors.textPrimary)

                    Text("Track smarter. Spend wiser.")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                .frame(maxWidth: .infinity)

                // Mode toggle
                HStack(spacing: 0) {
                    modeButton("Sign In", mode: .signIn)
                    modeButton("Sign Up", mode: .signUp)
                }
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))

                // Form fields
                VStack(spacing: SpendWiseSpacing.lg) {
                    if viewModel.mode == .signUp {
                        authField("Display Name", text: $viewModel.displayName, icon: "person.fill")
                    }

                    authField("Email", text: $viewModel.email, icon: "envelope.fill")
                        .textContentType(.emailAddress)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif

                    authField("Password", text: $viewModel.password, icon: "lock.fill", secure: true)

                    if viewModel.mode == .signUp {
                        currencyPicker
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.9), value: viewModel.mode)

                // Status messages
                if let info = viewModel.infoMessage {
                    statusBanner(text: info, icon: "checkmark.circle.fill", color: SpendWiseColors.accentGreen)
                }
                if let error = viewModel.errorMessage {
                    statusBanner(text: error, icon: "exclamationmark.circle.fill", color: SpendWiseColors.accentRed)
                }

                // Submit
                Button {
                    Task { _ = await viewModel.submit() }
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSubmitting {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        }
                        Text(viewModel.mode == .signIn ? "Sign In" : "Create Account")
                            .font(SpendWiseFont.subheadline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(SpendWiseColors.accentBlue)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSubmitting)

                // Forgot password
                if viewModel.mode == .signIn {
                    Button {
                        Task { _ = await viewModel.sendPasswordReset() }
                    } label: {
                        Text("Forgot Password?")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSubmitting)
                }

                Spacer(minLength: 40)
            }
            .padding(.horizontal, SpendWiseSpacing.xxl)
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
    }

    // MARK: - Components

    private func modeButton(_ title: String, mode: AuthFlowMode) -> some View {
        Button {
            withAnimation(.spring(response: 0.3)) { viewModel.mode = mode }
        } label: {
            Text(title)
                .font(SpendWiseFont.callout)
                .foregroundStyle(viewModel.mode == mode ? .white : SpendWiseColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(viewModel.mode == mode ? SpendWiseColors.accentBlue : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func authField(_ placeholder: String, text: Binding<String>, icon: String, secure: Bool = false) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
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
                    .font(.system(size: 14, weight: .medium))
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
                    .font(.system(size: 12, weight: .medium))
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
                .font(.system(size: 15, weight: .medium))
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
