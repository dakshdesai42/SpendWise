import SwiftUI

// MARK: - Namespace Environment Key

struct NamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var animationNamespace: Namespace.ID? {
        get { self[NamespaceKey.self] }
        set { self[NamespaceKey.self] = newValue }
    }
}

// MARK: - Staggered List Animation

struct StaggeredAppearModifier: ViewModifier {
    let index: Int
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 20)
            .scaleEffect(appeared ? 1 : 0.95)
            .onAppear {
                let delay = Double(index) * 0.05
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85).delay(delay)) {
                    appeared = true
                }
            }
    }
}

extension View {
    func staggeredAppear(index: Int) -> some View {
        modifier(StaggeredAppearModifier(index: index))
    }
}

// MARK: - Card Appear Animation

struct CardAppearModifier: ViewModifier {
    @State private var appeared = false
    var delay: Double = 0

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 16)
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.8).delay(delay)) {
                    appeared = true
                }
            }
    }
}

extension View {
    func cardAppear(delay: Double = 0) -> some View {
        modifier(CardAppearModifier(delay: delay))
    }
}

// MARK: - Slide Transition for Tab Content

struct SlideTransitionModifier: ViewModifier {
    let direction: Edge

    func body(content: Content) -> some View {
        content
            .transition(.asymmetric(
                insertion: .move(edge: direction).combined(with: .opacity),
                removal: .move(edge: direction == .leading ? .trailing : .leading).combined(with: .opacity)
            ))
    }
}

// MARK: - Scale Bounce Button Style

struct ScaleBounceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Tab Underline Indicator

struct AnimatedTabIndicator: View {
    let tabs: [String]
    @Binding var selectedIndex: Int
    var color: Color = .accentPrimary

    var body: some View {
        GeometryReader { geometry in
            let tabWidth = geometry.size.width / CGFloat(tabs.count)

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { index, title in
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                selectedIndex = index
                            }
                            HapticManager.selection()
                        } label: {
                            Text(title)
                                .font(.system(size: 15, weight: selectedIndex == index ? .semibold : .regular))
                                .foregroundColor(selectedIndex == index ? .textPrimary : .textTertiary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                    }
                }

                // Animated underline
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.borderSubtle)
                        .frame(height: 2)

                    Rectangle()
                        .fill(color)
                        .frame(width: tabWidth * 0.6, height: 2)
                        .cornerRadius(1)
                        .offset(x: tabWidth * CGFloat(selectedIndex) + tabWidth * 0.2)
                        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: selectedIndex)
                }
            }
        }
        .frame(height: 44)
    }
}

// MARK: - Page Transition Container

struct PageTransitionContainer<Content: View>: View {
    let content: Content
    @State private var appeared = false

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)
            .onAppear {
                withAnimation(.easeOut(duration: 0.3)) {
                    appeared = true
                }
            }
    }
}

// MARK: - Expense Detail Transition

struct ExpenseDetailView: View {
    let expense: Expense
    let namespace: Namespace.ID
    let onDismiss: () -> Void
    let onEdit: (Expense) -> Void
    let onDelete: (Expense) -> Void

    @State private var contentAppeared = false

    private var category: ExpenseCategory {
        Constants.category(for: expense.category, type: expense.type)
    }

    var body: some View {
        ZStack {
            // Backdrop
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 20) {
                    // Matched card
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(category.color.opacity(0.2))
                                .frame(width: 56, height: 56)
                            Text(category.icon)
                                .font(.title2)
                        }
                        .matchedGeometryEffect(id: "icon-\(expense.id ?? "")", in: namespace)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(expense.note?.isEmpty == false ? expense.note! : category.label)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(.textPrimary)
                                .matchedGeometryEffect(id: "title-\(expense.id ?? "")", in: namespace)
                            Text(Formatters.date(expense.date))
                                .font(.subheadline)
                                .foregroundColor(.textTertiary)
                        }
                        Spacer()
                    }

                    // Amount
                    Text("\(expense.isIncome ? "+" : "")\(Formatters.currency(expense.amount, code: "USD"))")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundColor(expense.isIncome ? .success : .textPrimary)
                        .matchedGeometryEffect(id: "amount-\(expense.id ?? "")", in: namespace)

                    // Detail rows
                    VStack(spacing: 12) {
                        detailRow(label: "Category", value: category.label)
                        detailRow(label: "Date", value: Formatters.date(expense.date))
                        detailRow(label: "Type", value: expense.isIncome ? "Income" : "Expense")
                        if expense.isRecurring, let freq = expense.frequency {
                            detailRow(label: "Frequency", value: freq.capitalized)
                        }
                    }
                    .opacity(contentAppeared ? 1 : 0)
                    .offset(y: contentAppeared ? 0 : 20)

                    // Actions
                    HStack(spacing: 12) {
                        Button {
                            HapticManager.medium()
                            onEdit(expense)
                        } label: {
                            Label("Edit", systemImage: "pencil")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(Color.accentPrimary)
                                .foregroundColor(.white)
                                .cornerRadius(14)
                        }
                        Button {
                            HapticManager.medium()
                            onDelete(expense)
                        } label: {
                            Label("Delete", systemImage: "trash")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(Color.danger.opacity(0.15))
                                .foregroundColor(.danger)
                                .cornerRadius(14)
                        }
                    }
                    .opacity(contentAppeared ? 1 : 0)
                    .offset(y: contentAppeared ? 0 : 20)
                }
                .padding(24)
                .glassCard(cornerRadius: 24)
                .padding(.horizontal, 16)

                Spacer()
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8).delay(0.15)) {
                contentAppeared = true
            }
        }
    }

    private func dismiss() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            onDismiss()
        }
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14))
                .foregroundColor(.textTertiary)
            Spacer()
            Text(value)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.textPrimary)
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - Number Counting Animation

struct AnimatedCounter: View {
    let value: Double
    let code: String
    var style: CurrencyDisplay.CurrencyStyle = .large

    @State private var displayValue: Double = 0

    var body: some View {
        CurrencyDisplay(amount: displayValue, code: code, style: style)
            .onAppear { animateTo(value) }
            .onChange(of: value) { _, newValue in animateTo(newValue) }
    }

    private func animateTo(_ target: Double) {
        withAnimation(.easeOut(duration: 0.6)) {
            displayValue = target
        }
    }
}
