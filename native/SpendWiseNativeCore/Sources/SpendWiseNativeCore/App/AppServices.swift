import Foundation

// MARK: - AppServices
//
// Every backend the app talks to, in one value. Nothing here knows about
// Firebase — these are the protocols from `ServiceProtocols.swift`, so the
// same bundle is satisfied by the Firestore implementations in the app
// target, by the on-device prototype store, or by fakes in a test.
//
// Before this existed, the choice between "real Firebase" and "prototype
// store" was made inside a SwiftUI view's initializer, alongside the
// construction of a dozen view models and the app's navigation state. That
// made the wiring impossible to exercise without launching the UI.

public struct AppServices {
    public let auth: any AuthActionService
    public let expenses: any ExpensesService
    public let recurring: any RecurringService & RecurringSkipService
    public let budget: any BudgetDataService
    public let goals: any GoalsDataService

    /// Optional because the prototype store has no equivalent — the app
    /// falls back to built-in categories when absent.
    public let categories: (any CategoryService)?
    public let profilePhotos: (any ProfilePhotoService)?
    public let groupPhotos: (any GroupPhotoService)?
    /// Shared expenses. Absent outside Firebase builds: Split's backend is
    /// the same collections the web app used, with no local equivalent.
    public let split: (any SplitService)?

    public init(
        auth: any AuthActionService,
        expenses: any ExpensesService,
        recurring: any RecurringService & RecurringSkipService,
        budget: any BudgetDataService,
        goals: any GoalsDataService,
        categories: (any CategoryService)? = nil,
        profilePhotos: (any ProfilePhotoService)? = nil,
        groupPhotos: (any GroupPhotoService)? = nil,
        split: (any SplitService)? = nil
    ) {
        self.auth = auth
        self.expenses = expenses
        self.recurring = recurring
        self.budget = budget
        self.goals = goals
        self.categories = categories
        self.profilePhotos = profilePhotos
        self.groupPhotos = groupPhotos
        self.split = split
    }
}
