# SpendWise

A native iOS expense tracker: personal spending, budgets, bills, savings
goals, and Splitwise-style shared expenses — with a Firebase backend.

## Layout

| Folder | What it is |
| --- | --- |
| `native/SpendWiseNativeCore` | The app itself — a SwiftUI package: features, view models, design system, tests |
| `ios/` | The Xcode app shell: app delegate, Firebase services, widgets, App Intents |
| `backend/` | The server: Cloud Functions, Firestore rules & indexes, Storage rules |
| `docs/` | Plans, setup guides, design screenshots, archived coursework |
| `scripts/` | Tooling (demo data seeding) |

## Build the app

Open `ios/App/App.xcodeproj` in Xcode (15+, iOS 17 target) and run the
**App** scheme. The SwiftUI core builds as a local package dependency; no
CocoaPods, no web tooling.

Package tests: select the `SpendWiseNativeCore` scheme and ⌘U, or:

```bash
cd native/SpendWiseNativeCore && swift test
```

## Deploy the backend

```bash
cd backend
firebase deploy --only functions,firestore:rules,firestore:indexes,storage
```

Legal pages (privacy policy, terms) deploy from `backend/` too:

```bash
cd backend && firebase deploy --only hosting
```

## History

SpendWise began as a React/Capacitor web prototype to validate the concept.
The product is now fully native; the prototype was retired entirely and the backend
extracted to `backend/` (which also hosts the legal pages). See `docs/NATIVE_SWIFT_MIGRATION_PLAN.md` for the
migration story.
