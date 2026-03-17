#if canImport(SwiftUI)
import SwiftUI

public struct NativePlanView: View {
    public enum Segment: String, CaseIterable {
        case budget = "Budget"
        case bills = "Bills"
        case goals = "Goals"
    }

    @Binding private var selectedSegment: Segment

    private let budgetContent: AnyView
    private let goalsContent: AnyView
    private let billsContent: AnyView

    public init<B: View, G: View, L: View>(
        selectedSegment: Binding<Segment>,
        @ViewBuilder budget: () -> B,
        @ViewBuilder goals: () -> G,
        @ViewBuilder bills: () -> L
    ) {
        _selectedSegment = selectedSegment
        self.budgetContent = AnyView(budget())
        self.goalsContent = AnyView(goals())
        self.billsContent = AnyView(bills())
    }

    public var body: some View {
        VStack(spacing: 0) {
            segmentedControl
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, SpendWiseSpacing.sm)

            switch selectedSegment {
            case .budget:
                budgetContent
            case .goals:
                goalsContent
            case .bills:
                billsContent
            }
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: selectedSegment)
    }

    private var segmentedControl: some View {
        HStack(spacing: 0) {
            ForEach(Segment.allCases, id: \.self) { segment in
                Button {
                    HapticFeedback.selection()
                    selectedSegment = segment
                } label: {
                    Text(segment.rawValue)
                        .font(SpendWiseFont.subheadline)
                        .foregroundStyle(selectedSegment == segment ? .white : SpendWiseColors.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            selectedSegment == segment
                                ? SpendWiseColors.accentBlue.opacity(0.25)
                                : Color.clear
                        )
                        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
        )
    }
}
#endif
