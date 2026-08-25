import Foundation

// MARK: - Centralized Strings for Localization
// All user-facing strings in one place for future i18n.
// To localize, replace each value with NSLocalizedString or String(localized:).

public enum Strings {

    // MARK: - Common
    public enum Common {
        public static let cancel = "Cancel"
        public static let delete = "Delete"
        public static let done = "Done"
        public static let next = "Next"
        public static let edit = "Edit"
        public static let save = "Save"
        public static let tryAgain = "Try again"
        public static let ok = "OK"
        public static let reset = "Reset"
    }

    // MARK: - Entry Composer
    public enum EntryComposer {
        public static let possibleDuplicate = "Possible Duplicate"
        public static let addAnyway = "Add Anyway"
        public static let amountPlaceholder = "0.00"
        public static let recentHeader = "RECENT"
        public static let categoryHeader = "CATEGORY"
        public static let newCategory = "New"
        public static let recurringHeader = "RECURRING"
        public static let trackInBills = "Track in Bills automatically"
        public static let trackInBillsSubtitle = "Turn this on to create a recurring bill in Plan."
        public static let editLinkedBillSubtitle = "Changes here will also update the linked recurring bill in Plan."
        public static let frequencyNotLoaded = "Current frequency isn't loaded yet. Save to keep the existing bill cadence, or choose a new one."
        public static let frequencyHeader = "FREQUENCY"
        public static let avoidableLabel = "Avoidable"
        public static let avoidableSubtitle = "Mark if this expense could have been avoided."
        public static let moreDetails = "More Details"
        public static let noteHeader = "NOTE"
        public static let notePlaceholder = "Add a note (optional)"
        public static let dateHeader = "DATE"
        public static let saveAndAddAnother = "Save & Add Another"
        public static let duplicateFallback = "A similar entry was found. Are you sure this isn't a duplicate?"
        public static let failedToSave = "That entry did not save. Check the details and try again."
        public static let enterValidAmount = "Enter a valid amount."
        public static let addNewEntry = "Add new entry"
        public static let addExpense = "Add Expense"
        public static let addIncome = "Add Income"
        public static let addEntry = "Add Entry"
    }

    // MARK: - Expenses
    public enum Expenses {
        public static let deleteExpenseTitle = "Delete Expense"
        public static let expenseDeleted = "Expense deleted"
        public static let failedToDelete = "That expense is still here. Try deleting it again."
        public static let searchPlaceholder = "Try \"food last week\" or \"Starbucks over 10\""
        public static let clearAll = "Clear all"
        public static let clearFilters = "Clear Filters"
        public static let categoryFilterHeader = "CATEGORY"
        public static let typeFilterHeader = "TYPE"
        public static let recurringOnly = "Recurring only"
        public static let amountRangeHeader = "AMOUNT RANGE"
        public static let recurring = "Recurring"
        public static let income = "Income"
        public static let amountMustBePositive = "Amount must be greater than zero."
        public static let categoryRequired = "Category is required."
        public static let expenseNotFound = "That expense is no longer in this month."
    }

    // MARK: - Offline / Sync
    public enum Sync {
        public static func synced(_ count: Int) -> String {
            "\(count) offline \(count == 1 ? "change is" : "changes are") now up to date."
        }
        public static func pendingChanges(_ count: Int) -> String {
            "\(count) \(count == 1 ? "change is" : "changes are") saved here and will sync when you're back online."
        }
        public static let recurringSyncFailed = "Bills are showing saved data. Pull to refresh when you're back online."
        public static let offlineNotice = "You're offline. New entries stay saved here and sync when you're back online."
        public static let savedOffline = "Saved on this device. We'll sync it when you're back online."
        public static let updateSavedOffline = "Update saved on this device. We'll sync it when you're back online."
        public static let deleteSavedOffline = "Delete saved on this device. We'll sync it when you're back online."
        public static let memoryOnlyWarning = "SpendWise couldn't save this change to your device. It is only available while the app stays open. Keep the app open and try again."
        public static let offlineQueueRejected = "SpendWise couldn't keep this change for later. Please try again."
        public static let offlineBanner = "Offline - changes are saved here"
    }

    // MARK: - Dashboard
    public enum Dashboard {
        public static let spentThisMonth = "Spent this month"
        public static let refreshing = "Updating Home…"
        public static let couldNotRefresh = "Home is showing saved data"
        public static let partialRefreshFailed = "Home is showing saved data. Pull to refresh when you're back online."
        public static let budget = "Budget"
        public static let biggestOneOff = "Biggest one-off"
        public static let showMore = "Show More"
        public static let seeAll = "See All"
        public static let setGoal = "Set a savings goal"
        public static let setGoalSubtitle = "Track progress toward vacations, purchases & more"
        public static let onTrack = "On Track"
        public static let watchIt = "Watch It"
        public static let almostThere = "Almost There"
        public static let overBudget = "Over Budget"
    }

    // MARK: - Budget
    public enum Budget {
        public static let budgetSaved = "Budget saved"
        public static let budgetDeleted = "Budget deleted"
        public static let failedToDelete = "That budget is still here. Try deleting it again."
        public static let deleteBudgetTitle = "Delete Budget"
        public static let noBudgetYet = "No budget yet"
        public static let noBudgetSubtitle = "Set a monthly budget to track\nyour spending by category"
        public static let setBudget = "Set Budget"
        public static let couldNotLoad = "Budget is showing saved data"
        public static let monthlyBudget = "MONTHLY BUDGET"
        public static let spent = "Spent"
        public static let byCategory = "By Category"
        public static let editBudget = "Edit Budget"
        public static let deleteBudget = "Delete Budget"
        public static let totalBudget = "TOTAL BUDGET"
        public static let autoCalculated = "Auto-calculated from categories"
        public static let categoriesHeader = "CATEGORIES"
        public static let addCategoriesSubtitle = "Add categories to build your budget"
        public static let addCategory = "Add Category"
        public static let addAtLeastOne = "Add at least one category."
        public static let enterValidAmounts = "Enter valid amounts for all categories."
        public static let saveBudget = "Save Budget"
        public static let failedToSaveBudget = "Your budget is still unchanged. Try saving again."
    }

    // MARK: - Goals
    public enum Goals {
        public static let savingsGoals = "Savings Goals"
        public static let deleteGoalTitle = "Delete Goal?"
        public static let deleteGoalMessage = "This goal will be permanently removed."
        public static let refreshing = "Updating goals…"
        public static let couldNotLoad = "Goals are showing saved data"
        public static let goalReached = "Goal reached!"
        public static let addSavings = "Add Savings"
        public static let noGoalsYet = "No savings goals yet"
        public static let noGoalsSubtitle = "Create a goal to start saving toward something meaningful."
        public static let goalNameHeader = "GOAL NAME"
        public static let goalNamePlaceholder = "Vacation, Emergency Fund..."
        public static let targetAmountHeader = "TARGET AMOUNT"
        public static let iconHeader = "ICON"
        public static let setDeadline = "Set a deadline"
        public static let enterGoalName = "Enter a goal name."
        public static let enterValidTarget = "Enter a valid target amount."
        public static let saved = "saved"
        public static let target = "Target"
        public static let toGo = "To go"
        public static let amountHeader = "AMOUNT"
        public static let nameRequired = "Enter a goal name."
        public static let nameTooLong = "Goal name must be 100 characters or fewer."
        public static let targetMustBePositive = "Target amount must be greater than zero."
        public static let targetTooLarge = "Target amount is too large."
        public static let contributionMustBePositive = "Contribution amount must be greater than zero."
    }

    // MARK: - Bills / Recurring
    public enum Bills {
        public static let deleteBillTitle = "Delete Bill?"
        public static let deleteBillMessage = "This will delete the recurring bill and all future occurrences. This cannot be undone."
        public static let couldNotLoad = "Bills are showing saved data"
        public static let soon = "Soon"
        public static let billNameHeader = "BILL NAME"
        public static let billNamePlaceholder = "e.g. Netflix, Rent, Gym"
        public static let amountHeader = "AMOUNT"
        public static let categoryHeader = "CATEGORY"
        public static let frequencyHeader = "FREQUENCY"
        public static let nextDueDate = "NEXT DUE DATE"
        public static let active = "Active"
        public static let billNameRequired = "Bill name is required."
        public static let ruleNotFound = "That bill is no longer in your list."
    }

    // MARK: - Settings / Account
    public enum Settings {
        public static let lookAhead = "Look ahead"
        public static let changePassword = "Change Password"
        public static let changePasswordSubtitle = "Update your password from inside the app."
        public static let signOut = "Sign Out"
        public static let appName = "SpendWise"
        public static let editProfile = "Edit Profile"
        public static let editProfileDescription = "Update your display name and email. Your current password is only required if you're changing the email address, and new email addresses must be verified before the change completes."
        public static let displayNamePlaceholder = "Display Name"
        public static let emailPlaceholder = "Email"
        public static let passwordForEmailPlaceholder = "Required for email changes"
        public static let displayNameRequired = "Display name is required."
        public static let enterValidEmail = "Enter a valid email address."
        public static let changePasswordDescription = "Enter your current password, then choose a new password with at least 6 characters."
        public static let currentPasswordPlaceholder = "Current Password"
        public static let newPasswordPlaceholder = "New Password"
        public static let confirmPasswordPlaceholder = "Confirm New Password"
        public static let currentPasswordRequired = "Current password is required."
        public static let newPasswordTooShort = "New password must be at least 6 characters."
        public static let passwordsMismatch = "New passwords don't match."
        public static let deleteAccountTitle = "Delete Account"
        public static let deleteConfirmPlaceholder = "DELETE"
        public static let deleteAccount = "Delete Account"
        public static let deleting = "Deleting…"
        public static let typeDeleteToConfirm = "Type DELETE to confirm."
    }

    // MARK: - Auth
    public enum Auth {
        public static let tagline = "Track smarter. Spend wiser."
        public static let signIn = "Sign In"
        public static let signUp = "Sign Up"
        public static let createAccount = "Create Account"
        public static let forgotPassword = "Forgot Password?"
        public static let passwordPlaceholder = "Password"
        public static let selectCurrency = "Select Currency"
        public static let signInRequired = "Sign in required"
        public static let noActiveSession = "Sign in to see your spending."
        public static let somethingWentWrong = "SpendWise needs a moment"
        public static let enterValidEmailFirst = "Enter a valid email address first."
    }

    // MARK: - Categories
    public enum Categories {
        public static let manageTitle = "Manage Categories"
        public static let archiveTitle = "Archive Category?"
        public static let archive = "Archive"
        public static let archiveDescription = "Archived categories are hidden from new entries but preserved in history."
        public static let nameHeader = "NAME"
        public static let namePlaceholder = "e.g. Groceries, Gym, Side Hustle"
        public static let iconHeader = "ICON"
        public static let colorHeader = "COLOR"
        public static let enterName = "Enter a category name."
        public static let system = "System"
        public static let restore = "Restore"
        public static let failedToSaveOrder = "Your category order is still saved here. Try again when the connection settles."
    }
}
