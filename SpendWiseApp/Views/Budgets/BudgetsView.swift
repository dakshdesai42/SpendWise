import SwiftUI

struct BudgetsView: View {
    @EnvironmentObject private var authService: AuthService
    @EnvironmentObject private var currencyService: CurrencyService
    @StateObject private var viewModel = BudgetsViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                headerSection
                overviewCard
                categoryBudgetsList
                unbudgetedSection
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 100)
        }
        .background(Color.surfacePrimary)
        .refreshable {
            guard let uid = authService.userId else { return }
            await viewModel.refresh(userId: uid)
        }
        .task {
            guard let uid = authService.userId else { return }
            await viewModel.loadData(userId: uid)
        }
        .sheet(isPresented: $viewModel.showBudgetForm) {
            BudgetFormView(
                existingBudget: viewModel.budget,
                onSave: { overall, categories in
                    guard let uid = authService.userId else { return }
                    try await viewModel.saveBudget(
                        userId: uid,
                        overall: overall,
                        categories: categories,
                        currency: currencyService.hostCurrency
                    )
                }
            )
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Budgets")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(.textPrimary)
                Text(Formatters.monthFromKey(viewModel.currentMonth))
                    .font(.subheadline)
                    .foregroundColor(.textSecondary)
            }
            Spacer()
            Button {
                viewModel.showBudgetForm = true
                HapticManager.light()
            } label: {
                Text(viewModel.hasBudget ? "Edit" : "Set Budget")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.accentPrimary)
                    .foregroundColor(.white)
                    .cornerRadius(20)
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Overview

    private var overviewCard: some View {
        GlassCard {
            if viewModel.hasBudget {
                VStack(spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Total Budget")
                                .font(.system(size: 13))
                                .foregroundColor(.textSecondary)
                            CurrencyDisplay(
                                amount: viewModel.overallBudget,
                                code: currencyService.hostCurrency,
                                style: .large
                            )
                            .foregroundColor(.textPrimary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(viewModel.isOverBudget ? "Over budget" : "Remaining")
                                .font(.system(size: 13))
                                .foregroundColor(viewModel.isOverBudget ? .danger : .textSecondary)
                            CurrencyDisplay(
                                amount: abs(viewModel.budgetRemaining),
                                code: currencyService.hostCurrency
                            )
                            .foregroundColor(viewModel.isOverBudget ? .danger : .success)
                        }
                    }

                    BudgetProgressBar(progress: viewModel.overallProgress)

                    HStack {
                        Text("Spent: \(Formatters.currency(viewModel.totalSpent, code: currencyService.hostCurrency))")
                            .font(.caption)
                            .foregroundColor(.textTertiary)
                        Spacer()
                        Text("\(Int(viewModel.overallProgress * 100))%")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(viewModel.isOverBudget ? .danger : .accentPrimary)
                    }
                }
            } else {
                EmptyState(
                    icon: "📊",
                    title: "No budget set",
                    message: "Set a monthly budget to track your spending",
                    buttonTitle: "Set Budget",
                    action: { viewModel.showBudgetForm = true }
                )
            }
        }
    }

    // MARK: - Category Budgets

    private var categoryBudgetsList: some View {
        Group {
            if !viewModel.categoryBudgets.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Category Budgets")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.textPrimary)

                    ForEach(viewModel.categoryBudgets) { status in
                        GlassCard(padding: 14) {
                            VStack(spacing: 10) {
                                HStack {
                                    Text(status.category.icon)
                                        .font(.title3)
                                    Text(status.category.label)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundColor(.textPrimary)
                                    Spacer()
                                    if status.budgeted > 0 {
                                        Text("\(Int(status.progress * 100))%")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(status.isOverBudget ? .danger : .textSecondary)
                                    }
                                }

                                if status.budgeted > 0 {
                                    BudgetProgressBar(progress: status.progress, color: status.category.color)
                                }

                                HStack {
                                    Text("Spent: \(Formatters.currency(status.spent, code: currencyService.hostCurrency))")
                                        .font(.caption)
                                        .foregroundColor(.textTertiary)
                                    Spacer()
                                    if status.budgeted > 0 {
                                        Text("Budget: \(Formatters.currency(status.budgeted, code: currencyService.hostCurrency))")
                                            .font(.caption)
                                            .foregroundColor(.textTertiary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Unbudgeted

    private var unbudgetedSection: some View {
        Group {
            if !viewModel.unbudgetedSpending.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Unbudgeted Spending")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.textPrimary)

                    ForEach(viewModel.unbudgetedSpending) { status in
                        GlassCard(padding: 12) {
                            HStack {
                                Text(status.category.icon).font(.title3)
                                Text(status.category.label)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.textPrimary)
                                Spacer()
                                CurrencyDisplay(amount: status.spent, code: currencyService.hostCurrency)
                                    .foregroundColor(.warning)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Budget Form View

struct BudgetFormView: View {
    let existingBudget: Budget?
    let onSave: (Double, [String: Double]) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var step = 1
    @State private var overallAmount = ""
    @State private var categoryAmounts: [String: String] = [:]
    @State private var isLoading = false

    var overallValue: Double { Double(overallAmount) ?? 0 }
    var categoryValues: [String: Double] {
        categoryAmounts.compactMapValues { Double($0) }.filter { $0.value > 0 }
    }
    var allocatedTotal: Double { categoryValues.values.reduce(0, +) }
    var remaining: Double { overallValue - allocatedTotal }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.surfacePrimary.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 24) {
                        // Step indicator
                        HStack(spacing: 8) {
                            ForEach(1...2, id: \.self) { s in
                                Circle()
                                    .fill(s <= step ? Color.accentPrimary : Color.surfaceTertiary)
                                    .frame(width: 8, height: 8)
                            }
                        }

                        if step == 1 {
                            step1View
                        } else {
                            step2View
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(step == 1 ? "Set Overall Budget" : "Category Budgets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let budget = existingBudget {
                overallAmount = String(format: "%.0f", budget.overall)
                for (key, value) in budget.categories {
                    categoryAmounts[key] = String(format: "%.0f", value)
                }
            }
        }
    }

    private var step1View: some View {
        VStack(spacing: 24) {
            Text("How much do you want to spend this month?")
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(.textPrimary)
                .multilineTextAlignment(.center)

            TextField("0", text: $overallAmount)
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .foregroundColor(.textPrimary)
                .padding(.vertical, 20)

            Button {
                step = 2
                HapticManager.light()
            } label: {
                Text("Next: Category Budgets")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(overallValue > 0 ? Color.accentPrimary : Color.accentPrimary.opacity(0.5))
                    .foregroundColor(.white)
                    .cornerRadius(25)
            }
            .disabled(overallValue <= 0)
        }
    }

    private var step2View: some View {
        VStack(spacing: 20) {
            // Allocation status
            HStack {
                Text("Allocated")
                    .font(.caption)
                    .foregroundColor(.textTertiary)
                Spacer()
                Text("\(Formatters.currency(allocatedTotal, code: "USD")) / \(Formatters.currency(overallValue, code: "USD"))")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(remaining < 0 ? .danger : .textSecondary)
            }
            BudgetProgressBar(progress: overallValue > 0 ? allocatedTotal / overallValue : 0)

            // Category inputs
            ForEach(Constants.expenseCategories) { cat in
                HStack(spacing: 12) {
                    Text(cat.icon).font(.title3)
                    Text(cat.label)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.textPrimary)
                    Spacer()
                    TextField("0", text: binding(for: cat.id))
                        .font(.system(size: 15, weight: .semibold))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .glassSurface()
                        .foregroundColor(.textPrimary)
                }
            }

            // Save button
            Button {
                save()
            } label: {
                Group {
                    if isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Text("Save Budget")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Color.accentPrimary)
                .foregroundColor(.white)
                .cornerRadius(25)
            }
            .disabled(isLoading)

            Button {
                step = 1
            } label: {
                Text("Back to Overall Budget")
                    .font(.system(size: 15))
                    .foregroundColor(.textSecondary)
            }
        }
    }

    private func binding(for id: String) -> Binding<String> {
        Binding(
            get: { categoryAmounts[id] ?? "" },
            set: { categoryAmounts[id] = $0 }
        )
    }

    private func save() {
        isLoading = true
        Task {
            do {
                try await onSave(overallValue, categoryValues)
                HapticManager.success()
                dismiss()
            } catch {
                print("Error saving budget: \(error)")
            }
            isLoading = false
        }
    }
}
