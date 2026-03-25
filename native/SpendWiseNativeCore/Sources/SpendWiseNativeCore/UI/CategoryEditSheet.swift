#if canImport(SwiftUI)
import SwiftUI

public struct CategoryEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var selectedIcon: String
    @State private var selectedColorHex: String
    @State private var errorMessage: String?

    private let categoryType: CategoryType
    private let editingCategory: SpendCategory?
    private let onSave: (String, String, String) async -> Bool

    private static let iconOptions = [
        "fork.knife", "car.fill", "house.fill", "film.fill",
        "book.fill", "bag.fill", "heart.fill", "repeat",
        "bolt.fill", "airplane", "gift.fill", "laptopcomputer",
        "banknote.fill", "chart.line.uptrend.xyaxis", "building.2.fill",
        "arrow.uturn.backward.circle.fill", "tshirt.fill", "camera.fill",
        "graduationcap.fill", "trophy.fill", "star.fill", "cup.and.saucer.fill",
        "pawprint.fill", "dumbbell.fill"
    ]

    private static let colorOptions = [
        "#0A84FF", "#64D2FF", "#32D74B", "#FF9F0A",
        "#FF375F", "#FF453A", "#FFD60A", "#8E8E93"
    ]

    public init(
        type: CategoryType,
        editingCategory: SpendCategory? = nil,
        onSave: @escaping (String, String, String) async -> Bool
    ) {
        self.categoryType = type
        self.editingCategory = editingCategory
        self.onSave = onSave
        _name = State(initialValue: editingCategory?.name ?? "")
        _selectedIcon = State(initialValue: editingCategory?.icon ?? "star.fill")
        _selectedColorHex = State(initialValue: editingCategory?.colorHex ?? "#0A84FF")
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xxl) {
                // Header
                HStack {
                    Text(editingCategory != nil ? "Edit Category" : "New Category")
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

                // Preview
                HStack(spacing: SpendWiseSpacing.md) {
                    ZStack {
                        Circle()
                            .fill(Color(hex: selectedColorHex).opacity(0.15))
                            .frame(width: 48, height: 48)
                        Image(systemName: selectedIcon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color(hex: selectedColorHex))
                    }
                    Text(name.isEmpty ? "Category Name" : name.capitalized)
                        .font(SpendWiseFont.headline)
                        .foregroundStyle(name.isEmpty ? SpendWiseColors.textTertiary : SpendWiseColors.textPrimary)
                }
                .padding(SpendWiseSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))

                // Name
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text("NAME")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .tracking(1)
                    TextField("e.g. Groceries, Gym, Side Hustle", text: $name)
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

                // Icon picker
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text("ICON")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .tracking(1)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 6), spacing: SpendWiseSpacing.sm) {
                        ForEach(Self.iconOptions, id: \.self) { icon in
                            Button {
                                selectedIcon = icon
                                HapticFeedback.light()
                            } label: {
                                Image(systemName: icon)
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(selectedIcon == icon ? .white : SpendWiseColors.textSecondary)
                                    .frame(width: 44, height: 44)
                                    .background(selectedIcon == icon ? Color(hex: selectedColorHex) : SpendWiseColors.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Color picker
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text("COLOR")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .tracking(1)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 6), spacing: SpendWiseSpacing.sm) {
                        ForEach(Self.colorOptions, id: \.self) { hex in
                            Button {
                                selectedColorHex = hex
                                HapticFeedback.light()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(hex: hex))
                                        .frame(width: 36, height: 36)
                                    if selectedColorHex == hex {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                        }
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
                    Text(editingCategory != nil ? "Save Changes" : "Add Category")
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
            errorMessage = "Enter a category name."
            return
        }
        errorMessage = nil
        let success = await onSave(trimmedName, selectedIcon, selectedColorHex)
        if success {
            dismiss()
        } else {
            errorMessage = "Failed to save category. Please try again."
        }
    }
}
#endif
