# SpendWise Bank Linking API Contract (Plaid)

All app endpoints require both a valid Firebase ID token and Firebase App
Check token. The JSON body includes the signed-in `userId`; the backend rejects
it unless it matches the verified Firebase identity.

## Create Link Token

`POST /plaid/create-link-token`

Response:

```json
{
  "linkToken": "link-sandbox-...",
  "expiration": "2026-07-22T13:00:00Z"
}
```

The server requests Transactions with up to 730 days of history and supplies
the configured OAuth redirect and webhook URLs.

## Repair an Existing Connection

`POST /plaid/create-update-link-token`

Request:

```json
{
  "userId": "firebase-uid",
  "connectionId": "plaid-item-id"
}
```

The server creates an update-mode Link token from the server-only access
token. After the user re-authenticates, the phone syncs the existing Item;
it does not exchange another public token or create a duplicate connection.

## Exchange Public Token

`POST /plaid/exchange-public-token`

Request:

```json
{
  "userId": "firebase-uid",
  "publicToken": "public-sandbox-...",
  "linkSessionId": "..."
}
```

The phone does not supply trusted institution or account data. After exchange,
the server calls Plaid `/accounts/get` and `/institutions/get_by_id`, stores the
access token in the server-only `plaidTokens` collection, creates the readable
bank connection summary, and attempts an initial transaction sync.

## Sync Transactions

`POST /plaid/sync-transactions`

`connectionId` is optional; omitting it syncs all non-disconnected connections.

```json
{
  "importedCount": 12,
  "updatedCount": 2,
  "removedCount": 1,
  "skippedCount": 0,
  "errorCount": 0,
  "lastSyncAt": "2026-07-22T12:42:31.000Z"
}
```

Synchronization is incremental and idempotent. It imports posted expenses and
income, preserves each transaction's currency, reconciles Plaid modifications
without overwriting user-edited merchant/category/note fields, and removes
retracted records unless they are linked to an auditable Split expense.

## Automatic Sync

Plaid calls the public `plaidWebhook` Cloud Function. The function verifies the
`Plaid-Verification` ES256 JWT and body hash before recording a sync request.
A Firestore trigger performs the same locked, idempotent sync used by the app.

## Disconnect

`POST /plaid/disconnect`

The backend calls Plaid `/item/remove` before deleting its server-only token.
If revocation fails, the token is retained so the user can retry; clients
cannot delete connection or token documents directly.

## Required configuration

- Secret Manager: `PLAID_CLIENT_ID`, `PLAID_SECRET`
- Environment: `PLAID_ENV`, `PLAID_COUNTRY_CODES`
- `PLAID_REDIRECT_URI=https://spendwise-5f4ed.web.app/plaid/oauth/`
- `PLAID_WEBHOOK_URL=https://us-central1-spendwise-5f4ed.cloudfunctions.net/plaidWebhook`
