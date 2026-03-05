import SwiftUI

struct AddEntrySheet: View {
    let onAddExpense: () -> Void
    let onAddIncome: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            // Handle
            RoundedRectangle(cornerRadius: 2.5)
                .fill(Color.white.opacity(0.3))
                .frame(width: 36, height: 5)
                .padding(.top, 8)

            // Header
            VStack(spacing: 4) {
                Text("Add Transaction")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.textSecondary)
                Text("Choose what you want to log")
                    .font(.system(size: 12))
                    .foregroundColor(.textTertiary)
            }
            .padding(.top, 4)

            VStack(spacing: 10) {
                // Add Expense
                Button {
                    HapticManager.medium()
                    dismiss()
                    onAddExpense()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 20))
                        Text("Add Expense")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Color.surfaceSecondary.opacity(0.85))
                    .foregroundColor(.accentPrimary)
                    .cornerRadius(14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.borderSubtle, lineWidth: 1)
                    )
                }

                // Add Income
                Button {
                    HapticManager.medium()
                    dismiss()
                    onAddIncome()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 20))
                        Text("Add Income")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Color.surfaceSecondary.opacity(0.85))
                    .foregroundColor(.success)
                    .cornerRadius(14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.borderSubtle, lineWidth: 1)
                    )
                }

                // Cancel
                Button {
                    HapticManager.light()
                    dismiss()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Color.surfaceSecondary.opacity(0.85))
                        .foregroundColor(.accentPrimary)
                        .cornerRadius(14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(Color.borderSubtle, lineWidth: 1)
                        )
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .background(Color.surfacePrimary)
        .preferredColorScheme(.dark)
    }
}
