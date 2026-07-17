# SpendWise Backend

The server side of SpendWise — shared by the native iOS app (and any future client).
Moved out of `web-app/` so the web UI can be deleted without touching the server.

- `functions/` — Cloud Functions (notifications, split change receipts, etc.)
- `firestore.rules` / `firestore.indexes.json` — database rules and indexes
- `storage.rules` — Storage rules

Deploy from this folder:

    firebase deploy --only functions,firestore:rules,firestore:indexes,storage

`web-app/firebase.json` now only serves the hosted legal pages.
