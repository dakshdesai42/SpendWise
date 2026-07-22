#if canImport(SwiftUI)
import SwiftUI

public struct ManageCategoriesView: View {
    @Bindable private var viewModel: CategoryViewModel
    private let userId: String
    @State private var addCategoryType: CategoryType?
    @State private var editingCategory: SpendCategory?
    @State private var archiveConfirmId: String?
    @State private var showArchived = false

    public init(viewModel: CategoryViewModel, userId: String) {
        self.viewModel = viewModel
        self.userId = userId
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                HStack {
                    Text("Manage Categories")
                        .font(SpendWiseFont.title)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Spacer()
                }

                // Expense categories
                categorySection(
                    title: "Expense Categories",
                    categories: viewModel.activeExpenseCategories,
                    type: .expense
                )

                // Income categories
                categorySection(
                    title: "Income Categories",
                    categories: viewModel.activeIncomeCategories,
                    type: .income
                )

                // Archived
                if !viewModel.archivedCategories.isEmpty {
                    archivedSection
                }

                Spacer(minLength: 100)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.top, SpendWiseSpacing.sm)
        }
        .spendWiseScreenBackground()
        .sheet(item: $editingCategory) { cat in
            CategoryEditSheet(type: cat.type, editingCategory: cat) { name, icon, colorHex in
                await viewModel.updateCategory(categoryId: cat.id, name: name, icon: icon, colorHex: colorHex)
            }
        }
        .sheet(item: $addCategoryType) { type in
            CategoryEditSheet(type: type) { name, icon, colorHex in
                await viewModel.addCategory(userId: userId, name: name, type: type, icon: icon, colorHex: colorHex)
            }
        }
        .confirmationDialog("Archive Category?", isPresented: .init(
            get: { archiveConfirmId != nil },
            set: { if !$0 { archiveConfirmId = nil } }
        )) {
            Button("Archive", role: .destructive) {
                if let id = archiveConfirmId {
                    Task { _ = await viewModel.archive(userId: userId, categoryId: id) }
                }
                archiveConfirmId = nil
            }
        } message: {
            Text("Archived categories are hidden from new entries but preserved in history.")
        }
        .task {
            await viewModel.load(userId: userId)
        }
    }

    // MARK: - Section

    private func categorySection(title: String, categories: [SpendCategory], type: CategoryType) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text(title)
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textSecondary)

            ForEach(Array(categories.enumerated()), id: \.element.id) { index, cat in
                categoryRow(cat, index: index, count: categories.count, type: type)
            }

            Button {
                addCategoryType = type
            } label: {
                HStack(spacing: SpendWiseSpacing.sm) {
                    Image(systemName: "plus.circle.fill")
                        .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                    Text("Add Category")
                        .font(SpendWiseFont.callout)
                }
                .foregroundStyle(SpendWiseColors.accentBlue)
                .padding(.vertical, SpendWiseSpacing.sm)
            }
            .buttonStyle(.spendWiseTappable)
        }
    }

    // MARK: - Row

    private func categoryRow(_ cat: SpendCategory, index: Int, count: Int, type: CategoryType) -> some View {
        GlassCard(cornerRadius: SpendWiseRadius.md, padding: SpendWiseSpacing.md) {
            HStack(spacing: SpendWiseSpacing.md) {
                // Reorder buttons
                VStack(spacing: 2) {
                    Button {
                        Task { await viewModel.reorder(userId: userId, type: type, fromIndex: index, toIndex: index - 1) }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(SpendWiseFont.scaled(size: 10, weight: .bold))
                            .foregroundStyle(index > 0 ? SpendWiseColors.textSecondary : SpendWiseColors.textTertiary.opacity(0.3))
                    }
                    .buttonStyle(.spendWiseTappable)
                    .disabled(index == 0)

                    Button {
                        Task { await viewModel.reorder(userId: userId, type: type, fromIndex: index, toIndex: index + 1) }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(SpendWiseFont.scaled(size: 10, weight: .bold))
                            .foregroundStyle(index < count - 1 ? SpendWiseColors.textSecondary : SpendWiseColors.textTertiary.opacity(0.3))
                    }
                    .buttonStyle(.spendWiseTappable)
                    .disabled(index >= count - 1)
                }
                .frame(width: 20)

                SpendWiseIconContainer(size: 40, accent: Color(hex: cat.colorHex), style: .category) {
                    Image(systemName: cat.icon)
                        .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                        .foregroundStyle(Color(hex: cat.colorHex))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(cat.name.capitalized)
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    if cat.isSystem {
                        Text("System")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                }

                Spacer()

                Button {
                    editingCategory = cat
                } label: {
                    Image(systemName: "pencil")
                        .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                .buttonStyle(.spendWiseTappable)

                Button {
                    archiveConfirmId = cat.id
                } label: {
                    Image(systemName: "archivebox")
                        .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
                .buttonStyle(.spendWiseTappable)
            }
        }
    }

    // MARK: - Archived

    private var archivedSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Button {
                withAnimation(SpendWiseAnimation.snappy) { showArchived.toggle() }
            } label: {
                HStack(spacing: SpendWiseSpacing.sm) {
                    Text("Archived (\(viewModel.archivedCategories.count))")
                        .font(SpendWiseFont.headline)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                    Image(systemName: showArchived ? "chevron.up" : "chevron.down")
                        .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
            .buttonStyle(.spendWiseTappable)

            if showArchived {
                ForEach(viewModel.archivedCategories) { cat in
                    GlassCard(cornerRadius: SpendWiseRadius.md, padding: SpendWiseSpacing.md) {
                        HStack(spacing: SpendWiseSpacing.md) {
                            ZStack {
                                Circle()
                                    .fill(Color(hex: cat.colorHex).opacity(0.08))
                                    .frame(width: 40, height: 40)
                                Image(systemName: cat.icon)
                                    .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                                    .foregroundStyle(Color(hex: cat.colorHex).opacity(0.5))
                            }

                            Text(cat.name.capitalized)
                                .font(SpendWiseFont.body)
                                .foregroundStyle(SpendWiseColors.textTertiary)

                            Spacer()

                            Button {
                                Task { _ = await viewModel.restore(userId: userId, categoryId: cat.id) }
                            } label: {
                                Text("Restore")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.accentBlue)
                                    .padding(.horizontal, SpendWiseSpacing.md)
                                    .padding(.vertical, SpendWiseSpacing.sm)
                                    .background(SpendWiseColors.blueSelectedSurface)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.spendWiseTappable)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Make CategoryType work with .sheet(item:)
extension CategoryType: Identifiable {
    public var id: String { rawValue }
}
#endif
