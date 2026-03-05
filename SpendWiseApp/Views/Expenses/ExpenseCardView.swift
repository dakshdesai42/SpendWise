import SwiftUI

struct ExpenseCardView: View {
    let expense: Expense
    var onEdit: ((Expense) -> Void)? = nil
    var onDelete: ((Expense) -> Void)? = nil

    @State private var offset: CGFloat = 0
    @State private var showActions = false

    private var isIncome: Bool { expense.type == .income }
    private var category: ExpenseCategory {
        Constants.category(for: expense.category, type: expense.type)
    }

    var body: some View {
        ZStack {
            // Swipe-reveal actions
            HStack(spacing: 0) {
                Spacer()
                if let onEdit {
                    Button {
                        onEdit(expense)
                        HapticManager.medium()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: 60, height: .infinity)
                            .background(Color.accentPrimary)
                    }
                }
                if let onDelete {
                    Button {
                        onDelete(expense)
                        HapticManager.medium()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: 60, height: .infinity)
                            .background(Color.danger)
                    }
                }
            }

            // Main card content
            HStack(spacing: 12) {
                // Category icon
                ZStack {
                    Circle()
                        .fill(Color.surfaceTertiary)
                        .frame(width: 48, height: 48)
                        .overlay(
                            Circle().stroke(Color.borderLight, lineWidth: 1)
                        )
                    Text(category.icon)
                        .font(.title3)
                }

                // Details
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(expense.note?.isEmpty == false ? expense.note! : category.label)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundColor(.textPrimary)
                            .lineLimit(1)

                        if isIncome {
                            Text("Income")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.success.opacity(0.15))
                                .foregroundColor(.success)
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.success.opacity(0.2), lineWidth: 1)
                                )
                        }

                        if !isIncome && expense.isRecurring {
                            HStack(spacing: 2) {
                                Text("🔁")
                                    .font(.system(size: 8))
                                Text(expense.frequency ?? "")
                                    .font(.system(size: 10, weight: .medium))
                                    .textCase(.capitalize)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.accentPrimary.opacity(0.15))
                            .foregroundColor(.accentPrimary)
                            .cornerRadius(10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.accentPrimary.opacity(0.2), lineWidth: 1)
                            )
                        }
                    }

                    Text(Formatters.relativeTime(expense.date))
                        .font(.system(size: 13))
                        .foregroundColor(.textTertiary)
                }

                Spacer()

                // Amount
                Text("\(isIncome ? "+" : "")\(Formatters.currency(expense.amount, code: "USD"))")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(isIncome ? .success : .textPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background(Color.surfacePrimary)
            .offset(x: offset)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        if value.translation.width < 0 {
                            offset = max(value.translation.width, -120)
                        }
                    }
                    .onEnded { value in
                        withAnimation(.spring(response: 0.3)) {
                            if value.translation.width < -60 {
                                offset = -120
                                showActions = true
                            } else {
                                offset = 0
                                showActions = false
                            }
                        }
                    }
            )
            .onTapGesture {
                if showActions {
                    withAnimation(.spring(response: 0.3)) {
                        offset = 0
                        showActions = false
                    }
                }
            }
        }
        .clipped()
    }
}
