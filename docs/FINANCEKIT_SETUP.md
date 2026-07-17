# Apple Wallet Import (FinanceKit) — Setup Guide

SpendWise can suggest expenses from Apple Card / Apple Cash activity via
FinanceKit. Transactions land in a **review inbox** — nothing counts toward
budgets until the user approves it.

## What's already implemented

| Piece | Location |
|---|---|
| Platform-neutral models (`WalletTransaction`, `WalletImportCandidate`) | `native/.../Features/WalletImport/WalletTransaction.swift` |
| Service protocol + availability/auth enums | `native/.../Features/WalletImport/WalletImportService.swift` |
| FinanceKit implementation (only file touching FinanceKit) | `native/.../Features/WalletImport/FinanceKitWalletImportService.swift` |
| MCC → SpendWise category mapping | `native/.../Features/WalletImport/WalletCategoryMapper.swift` |
| Handled-IDs + sync-anchor persistence | `native/.../Features/WalletImport/WalletImportStateStore.swift` |
| Review-inbox view model | `native/.../Features/WalletImport/WalletImportViewModel.swift` |
| Review inbox UI (connect / denied / unavailable / list states) | `native/.../UI/WalletImportInboxView.swift` |
| Dashboard banner ("N Apple Pay transactions to review") | `NativeDashboardView` (`walletImportCount` / `onWalletImportTap`) |
| Settings entry point (Data & Tools → Apple Wallet Import) | `NativeSettingsView` (`onShowWalletImport`) |
| Host wiring: VM, sheet, foreground refresh, approve→`submitNewEntry` | `ios/App/App/AppDelegate.swift` |
| Usage-description string | `ios/App/App/Info.plist` (`NSFinancialDataDescription`) |
| Unit tests (mapper, VM sync/dedupe/auth flows) | `native/.../Tests/.../WalletImport/` |

> **⚠️ Safety gate (added after a live crash):** FinanceKit `fatalError`s —
> it does not throw — when the process lacks the entitlement
> (`Fatal error: Process is not entitled`). The feature is therefore OFF by
> default behind `SpendWiseWalletImportEnabled` (Bool) in Info.plist. Flip it
> to `true` only in the same change that adds the granted entitlement to
> `App.entitlements`. While false, no FinanceKit API is ever called and the
> Wallet Import UI is hidden.

## What YOU must do before it works on device

1. **Request the managed entitlement from Apple.**
   FinanceKit is gated: apply at https://developer.apple.com/financekit/
   (Account Holder of an **organization** developer account; granted per
   bundle ID). Without it, `availability()` reports unavailable and the
   feature quietly hides — the app still builds and runs.

2. **Add the entitlement once granted.**
   In Xcode → App target → Signing & Capabilities → add FinanceKit, or add to
   `ios/App/App/App.entitlements`:
   ```xml
   <key>com.apple.developer.financekit</key>
   <array>
       <string>financial-data</string>
   </array>
   ```
   *(Not added to the repo on purpose — including it before Apple grants the
   entitlement breaks provisioning/signing.)*

3. **Verify the SDK property names compile.**
   `FinanceKitWalletImportService.map(_:)` is the only place FinanceKit types
   are touched. It was written against the documented API
   (`transactionAmount.amount/currencyCode`, `creditDebitIndicator`,
   `merchantCategoryCode`, `status == .booked`, `transactionType`) but could
   not be compiled in this environment — check that file first if the build
   complains.

4. **Test on a physical US device** with Apple Card or Apple Cash in Wallet.
   Simulator reports `isDataAvailable == false` → the inbox shows the
   "unavailable" state (that's correct behavior, not a bug).

## Behavior notes

- **Pending transactions are skipped** (amounts can change before booking).
- **Card statement payments are skipped** (paying the bill isn't new
  spending); refunds import as income suggestions.
- First sync looks back 30 days; later syncs use a persisted anchor with a
  1-day overlap, deduped by FinanceKit transaction UUID.
- Approve writes through the host's standard `submitNewEntry` path, so
  offline queueing, analytics, and budget-alert refresh all behave exactly
  like a manually added expense.
- Dismissed/approved IDs persist per user in `UserDefaults` (bounded to the
  most recent 2,000).
