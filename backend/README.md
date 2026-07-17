# SpendWise Backend

The server side of SpendWise — shared by the native iOS app (and any future client).
Moved out of `web-app/` so the web UI can be deleted without touching the server.

- `functions/` — Cloud Functions (notifications, split change receipts, etc.)
- `firestore.rules` / `firestore.indexes.json` — database rules and indexes
- `storage.rules` — Storage rules

Also hosts the legal pages (`legal/` — privacy policy, terms) so the
App Store's privacy-policy URL stays live.

Deploy from this folder:

    firebase deploy --only functions,firestore:rules,firestore:indexes,storage,hosting

The web prototype that once lived in `web-app/` is fully retired.
