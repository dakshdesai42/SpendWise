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
            SegmentedControl(
                selection: $selectedSegment,
                segments: Segment.allCases.map { .init(id: $0, label: $0.rawValue) }
            )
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
    }
}
#endif
