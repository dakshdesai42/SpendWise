# SpendWise Native iOS Rewrite Plan

## Goal
Migrate SpendWise from the Capacitor web shell to a fully native Swift/SwiftUI app while preserving backend compatibility (Firebase + existing Cloud Functions) and minimizing release risk.

## Phase 1: Native Foundation (1-2 weeks)
Objective: Build the native architectural base without breaking the current shipped app.

Deliverables:
- New Swift-native core module (`native/SpendWiseNativeCore`) for shared domain + app state.
- App startup state machine mirroring existing UX states:
  - `authLoading`
  - `authRequired`
  - `dataLoading`
  - `ready`
  - `error`
- Service protocols for auth, expenses, recurring, budgets, goals, import.
- Firebase adapter boundaries defined (implementation can be swapped/tested).
- First dashboard view model scaffold in Swift.

Exit criteria:
- Core module compiles and is testable.
- Native shell can be built incrementally with no dependency on web UI components.

## Phase 2: Feature Parity by Vertical Slice (2-4 weeks)
Objective: Replace core user flows end-to-end with native screens.

Workstreams:
- Auth + onboarding: sign up, login, logout, reset password, session restore.
- Dashboard: summary cards, trend/chart placeholders, upcoming bills logic.
- Expenses: list, add/edit/delete, swipe actions, category filters, month navigation.
- Recurring + budgets + goals: creation, updates, deletion, edge-case handling.
- Reusable design system in SwiftUI: typography, spacing tokens, cards, buttons, form fields, toasts, sheets.

Release strategy:
- Ship behind internal feature flag (`nativeModeEnabled`) and test internally before public exposure.

Exit criteria:
- Core flows reach parity with the current Capacitor app.
- Major logic regressions closed (especially recurring/upcoming calculations).

## Phase 3: Cutover, Hardening, and Performance (1-2 weeks)
Objective: Make native build production-ready and retire Capacitor UI.

Workstreams:
- Import flow hardening (CSV/PDF), background sync, notification polish.
- Biometric lock, safe-area audit, keyboard handling, accessibility pass.
- Performance pass: startup time, list rendering, chart rendering, memory footprint.
- QA matrix across devices + iOS versions + TestFlight cohorts.
- Migration/cutover checklist and rollback plan.

Exit criteria:
- Native app is stable in TestFlight and approved for broad beta.
- Capacitor UI path is deprecated from release branch.

## Immediate next actions (started)
1. Native core package scaffolded.
2. Startup state machine implemented in Swift.
3. Service contracts and first dashboard view model scaffolded.
