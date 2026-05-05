#if canImport(SwiftUI)
import SwiftUI

public struct SavingsGoalSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amountText = ""
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .month, value: 3, to: Date()) ?? Date()
    @State private var selectedIcon = "star.fill"
    @State private var errorMessage: String?

    private let currencyCode: String
    private let editingGoal: SavingsGoal?
    private let onSave: (String, Decimal, Date?, String) async -> Bool

    private let iconOptions = [
        "star.fill", "airplane", "house.fill", "car.fill",
        "graduationcap.fill", "gift.fill", "heart.fill", "trophy.fill",
        "laptopcomputer", "tshirt.fill", "camera.fill", "bag.fill"
    ]

    public init(
        currencyCode: String = "USD",
        editingGoal: SavingsGoal? = nil,
        onSave: @escaping (String, Decimal, Date?, String) async -> Bool
    ) {
        self.currencyCode = currencyCode
        self.editingGoal = editingGoal
        self.onSave = onSave
        if let goal = editingGoal {
            self._name = State(initialValue: goal.name)
            self._amountText = State(initialValue: "\(goal.targetAmount)")
            self._selectedIcon = State(initialValue: goal.icon)
            self._hasDeadline = State(initialValue: goal.deadline != nil)
            self._deadline = State(initialValue: goal.deadline ?? Calendar.current.date(byAdding: .month, value: 3, to: Date()) ?? Date())
        }
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xxl) {
                // Header
                HStack {
                    Text(editingGoal != nil ? "Edit Savings Goal" : "New Savings Goal")
                        .font(SpendWiseFont.title2)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                    .buttonStyle(.plain)
                }

                // Name
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text("GOAL NAME")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .tracking(1)
                    TextField("Vacation, Emergency Fund...", text: $name)
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .padding(SpendWiseSpacing.md)
                        .background(SpendWiseColors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1)
                        )
                }

                // Amount
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text("TARGET AMOUNT")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .tracking(1)

                    HStack(spacing: 4) {
                        Text(CurrencyFormatter.symbol(for: currencyCode))
                            .font(SpendWiseFont.sectionAmount)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        TextField("0", text: $amountText)
                            .font(SpendWiseFont.sectionAmount)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                            .accessibilityLabel("Goal target amount in \(currencyCode)")
                    }
                    .padding(SpendWiseSpacing.md)
                    .background(SpendWiseColors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                            .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1)
                    )
                }

                // Icon picker
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text("ICON")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .tracking(1)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 6), spacing: SpendWiseSpacing.sm) {
                        ForEach(iconOptions, id: \.self) { icon in
                            Button {
                                selectedIcon = icon
                                HapticFeedback.light()
                            } label: {
                                Image(systemName: icon)
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(selectedIcon == icon ? .white : SpendWiseColors.textSecondary)
                                    .frame(width: 44, height: 44)
                                    .background(selectedIcon == icon ? SpendWiseColors.accentBlue : SpendWiseColors.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Deadline toggle
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Toggle(isOn: $hasDeadline) {
                        Text("Set a deadline")
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                    }
                    .toggleStyle(SwitchToggleStyle(tint: SpendWiseColors.accentBlue))

                    if hasDeadline {
                        DatePicker("Target date", selection: $deadline, in: Date()..., displayedComponents: .date)
                            .datePickerStyle(.compact)
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .tint(SpendWiseColors.accentBlue)
                    }
                }

                if let error = errorMessage {
                    Text(error)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.accentRed)
                }

                // Save button
                Button {
                    Task { await save() }
                } label: {
                    Text(editingGoal != nil ? "Save Changes" : "Create Goal")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .glassEffect(.regular.tint(.blue).interactive(), in: .capsule)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 40)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.top, SpendWiseSpacing.xl)
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func save() async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "Enter a goal name."
            return
        }
        guard let amount = Decimal(string: amountText.replacingOccurrences(of: ",", with: "")), amount > 0 else {
            errorMessage = "Enter a valid target amount."
            return
        }
        errorMessage = nil
        let success = await onSave(trimmedName, amount, hasDeadline ? deadline : nil, selectedIcon)
        if success {
            dismiss()
        }
    }
}
#endif
