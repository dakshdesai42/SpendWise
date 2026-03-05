import SwiftUI

struct GlassCard<Content: View>: View {
    let content: Content
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 16

    init(
        padding: CGFloat = 16,
        cornerRadius: CGFloat = 16,
        @ViewBuilder content: () -> Content
    ) {
        self.content = content()
        self.padding = padding
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        content
            .padding(padding)
            .glassCard(cornerRadius: cornerRadius)
    }
}

// MARK: - Loading Spinner

struct LoadingSpinner: View {
    var message: String? = nil

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .accentPrimary))
                .scaleEffect(1.2)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundColor(.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Empty State

struct EmptyState: View {
    let icon: String
    let title: String
    var message: String? = nil
    var buttonTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Text(icon)
                .font(.system(size: 48))
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.textPrimary)
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundColor(.textTertiary)
                    .multilineTextAlignment(.center)
            }
            if let buttonTitle, let action {
                Button(action: action) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.caption)
                        Text(buttonTitle)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentPrimary)
                    .foregroundColor(.white)
                    .cornerRadius(20)
                }
                .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Currency Display

struct CurrencyDisplay: View {
    let amount: Double
    let code: String
    var style: CurrencyStyle = .standard
    var showSign: Bool = false

    enum CurrencyStyle {
        case standard, compact, large
    }

    var body: some View {
        Text(formattedText)
            .font(font)
    }

    private var formattedText: String {
        let prefix = showSign && amount > 0 ? "+" : ""
        switch style {
        case .standard:
            return prefix + Formatters.currency(amount, code: code)
        case .compact:
            return prefix + Formatters.currencyCompact(amount, code: code)
        case .large:
            return prefix + Formatters.currency(amount, code: code)
        }
    }

    private var font: Font {
        switch style {
        case .standard: return .system(size: 17, weight: .semibold)
        case .compact: return .system(size: 13, weight: .medium)
        case .large: return .system(size: 34, weight: .bold, design: .rounded)
        }
    }
}

// MARK: - Budget Progress Bar

struct BudgetProgressBar: View {
    let progress: Double
    var color: Color = .accentPrimary
    var height: CGFloat = 8
    var showOverBudget: Bool = true

    private var effectiveColor: Color {
        if showOverBudget && progress >= 1.0 { return .danger }
        if progress >= 0.8 { return .warning }
        return color
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(Color.surfaceTertiary)
                    .frame(height: height)

                RoundedRectangle(cornerRadius: height / 2)
                    .fill(effectiveColor)
                    .frame(width: geometry.size.width * min(progress, 1.0), height: height)
                    .animation(.easeInOut(duration: 0.5), value: progress)
            }
        }
        .frame(height: height)
    }
}

// MARK: - Currency Picker View

struct CurrencyPickerView: View {
    @Binding var selectedCode: String
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    var filteredCurrencies: [CurrencyInfo] {
        if searchText.isEmpty { return Constants.popularCurrencies }
        let query = searchText.lowercased()
        return Constants.popularCurrencies.filter {
            $0.code.lowercased().contains(query) ||
            $0.name.lowercased().contains(query) ||
            $0.symbol.contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.surfacePrimary.ignoresSafeArea()
                List {
                    ForEach(filteredCurrencies) { currency in
                        Button {
                            selectedCode = currency.code
                            HapticManager.selection()
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(currency.symbol) \(currency.code)")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundColor(.textPrimary)
                                    Text(currency.name)
                                        .font(.caption)
                                        .foregroundColor(.textTertiary)
                                }
                                Spacer()
                                if currency.code == selectedCode {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.accentPrimary)
                                }
                            }
                        }
                        .listRowBackground(Color.surfaceSecondary)
                    }
                }
                .listStyle(.plain)
                .searchable(text: $searchText, prompt: "Search currencies")
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
