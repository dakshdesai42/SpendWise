# SpendWise — Security Audit

**Date:** 24 July 2026
**Scope:** Firestore & Storage rules, Cloud Functions (Express API, Plaid integration, Firestore triggers), iOS client (`native/SpendWiseNativeCore`, `ios/App`), dependencies, git history.
**Mandate:** fix clear-cut issues directly; report anything architectural for review.

**Result:** 10 issues fixed, 6 observations noted.

---

## Summary

| # | Severity | Issue | Status |
|---|---|---|---|
| H1 | **High** | Friend requests let a stranger write unbounded text and an arbitrary URL into your document | Fixed |
| H2 | **High** | Group deletion wipes other members' ledger records; "must be settled" is client-side only | Fixed |
| M3 | Medium | Unauthenticated Plaid webhook forces an outbound Plaid API call per request | Fixed |
| M4 | Medium | Admin repair endpoint: timing-unsafe token compare, secret never declared | Fixed |
| M5 | Medium | 22 dependency vulnerabilities (2 critical, 6 high) incl. axios credential leaks | Fixed (22 → 9) |
| M6 | Medium | Sign-out left the previous account's full financial history on disk | Fixed |
| M7 | Medium | Storage rules accepted SVG uploads; photo deletion was impossible | Fixed |
| M8 | Medium | A split expense's ledger scope was mutable after creation | Fixed |
| L9 | Low | `/split/lookup-email` is an email-existence oracle at 30 req/min | Fixed |
| L10 | Low | Support-request email field unbounded into a backtracking regex | Fixed |
| L11 | Low | Push-token cleanup could delete the wrong device's registration | Fixed |

---

## H1 — Friend requests let a stranger write unbounded text and an arbitrary URL into your document

**Fixed** · `backend/firestore.rules`

A friend request writes an edge into the *recipient's* `users/{uid}/friends/{senderUid}` document. The rule permitting that write checked exactly one thing:

```
allow create: if request.auth != null && request.auth.uid == friendUid
  && request.resource.data.status == "incoming";
```

`displayName` and `photoURL` came straight from the sender, unvalidated. This is the only place in the schema where one user writes into another user's document, and it was the only place those two fields weren't bounded — the rules already validate them on `publicProfiles` and `users`, with a comment naming this exact threat ("an unbounded/hostile name is both a storage-abuse and a phishing vector").

Two concrete impacts:

- **In-app phishing.** The pending-requests list renders the sender's chosen `displayName`. `"SpendWise Security — tap to verify your account"` renders as a legitimate-looking row inside the app, from an unsolicited request, to any user whose UID is known.
- **Unsolicited tracking beacon.** `photoURL` is fetched by the recipient's device the moment the row renders. Any URL there leaks the recipient's IP address and app-open time to the sender, with no interaction and no way to decline first.

**Fix:** added `validForeignFriendEdge()` — a closed key set, a bounded `displayName`, a bounded `email`, and `photoURL` restricted to the hosts the app actually serves avatars from (Firebase Storage / Google user content). Applied to both the `incoming` create path and the group auto-friend path. Also pinned `displayName`/`photoURL` immutable across an accept: accepting a request flips a status, it isn't a licence to rewrite the name the owner already has on file.

---

## H2 — Group deletion wipes other members' ledger records, and "must be settled" is enforced only on the client

**Fixed** · `backend/functions/src/splitIntegrity.ts`, `backend/functions/src/utils/groupLedgerBalance.ts`

The rule:

```
match /splitGroups/{groupId} {
  allow delete: if request.auth != null
    && request.auth.uid == resource.data.createdBy;
}
```

The trigger that fires on that delete (`cleanupDeletedGroupLedger`) then loops until empty, deleting **every** `splitExpenses` and `settlements` document carrying that `groupId` — including records created by other members, recording money they are owed.

The code comment states the safety assumption plainly:

> The client only allows deleting a SETTLED group, so its ledger nets to zero — deleting the docs destroys no live debt.

That check exists only in the app. Anyone holding a Firebase ID token can `DELETE` the group document directly, and the server-side cascade fires regardless of the balance. A group creator can therefore destroy an unsettled ledger — erasing the record of money owed to other members, who did not consent and cannot recover it. This is the same class of gap the rules close carefully everywhere else; the destructive path is the one where the enforcement stayed on the client.

### The fix

The assumption is now **verified rather than trusted**. `cleanupDeletedGroupLedger` recomputes the group's balances itself and branches:

- **Settled** → deletes, exactly as before. The normal path is unchanged.
- **Unsettled** → **preserves**. The docs are unlinked from the group (`groupId` removed, provenance recorded in `orphanedFromGroupId` / `orphanedFromGroupName` / `orphanedAt`) instead of destroyed. Since the app reads these documents by `participants` / `fromUid` / `toUid` anyway, removing the group link turns them into ordinary pairwise balances between the two people involved — which is exactly what the money still is.

Every ambiguity resolves toward preserving: an unreadable group document, a missing roster, or a ledger too large to scan (>20,000 docs) all count as unsettled. Deleting is the irreversible branch, so it is only taken on positive evidence that nothing is owed. The unsettled path logs at `warn` with a reason, so it's visible if it ever fires.

This required no client change and no rule change — it ships with a functions deploy and protects everyone immediately, including users on old builds.

### Why the balance math is its own module

The check lives in `utils/groupLedgerBalance.ts` rather than inline, because it is a deliberate port of the client's `pairwiseLedger`, `isGroupSettled`, `memberNets` and `ledgerParticipants`, and **the two must agree**:

- server stricter than client → deleting a genuinely settled trip starts leaving orphans behind, reintroducing the phantom-balance bug
- server looser than client → it deletes records of money people still owe

The subtlety that makes this non-trivial is `simplifyDebts`. A simplified group settles on per-**person** nets, so a closed ring (A→B→C→A) is genuinely settled — nobody has to move money — even though no individual *pair* is zero. Judging that pairwise would refuse to clean up a square group. Your own comments record this as the Thailand case: four people, every net zero, six pairwise rows totalling $1,658.52. The server mirrors the same branch.

The module is pure (no Firestore imports) so it's directly testable. `npm test` covers 19 cases: the ring under both modes, mixed currencies that must not offset each other, frozen FX rates including a zero rate falling back to 1, integrity-flagged expenses *and* settlements (a flagged payment must not be able to fake a settled group), debts owed to departed members, reversed payment direction, and pair-order normalisation. Wired into CI — silent drift here destroys financial records, so it gets a build gate.

---

## M3 — Unauthenticated Plaid webhook forces an outbound Plaid API call per request

**Fixed** · `backend/functions/src/plaidWebhook.ts`

`plaidWebhook` is public and unauthenticated by necessity. Verification requires fetching Plaid's signing key by `kid`, and `kid` is read from the *unverified* JWT header — so the key fetch has to happen before any signature check can. That ordering is unavoidable; the lack of caching was not.

Uncached, anyone who knows the URL turns every POST into an outbound `webhookVerificationKeyGet` call. That burns the Plaid API rate limit, Cloud Functions invocations and egress, and can get the project throttled by Plaid itself — from a single attacker with a loop and a list of random `kid` values.

**Fix:** a key cache with a 1-hour positive TTL, a 5-minute negative TTL (so invented `kid`s cost one lookup rather than one per request), and a 200-entry cap with sweep so a random-`kid` flood can't grow the map without bound.

The signature verification itself was left untouched — it is genuinely well built: `alg` pinned to ES256, `kid` length-bounded, `iat` freshness window, full key-metadata validation including `kid` match and expiry, and a timing-safe comparison of the body digest.

---

## M4 — Admin repair endpoint: timing-unsafe token compare, and the secret was never declared

**Fixed** · `backend/functions/src/repairSplitLedger.ts`

```js
if (!expected || provided !== expected) { res.status(403)... }
```

`!==` on strings short-circuits at the first differing byte, so response time leaks how much of a guess was correct. This endpoint has no App Check, no rate limit, reads every settlement and every split expense in the project into memory, and with `?apply=true` deletes documents across all users. It is the highest-value token in the system guarded by the weakest possible comparison.

Second, `ADMIN_REPAIR_TOKEN` was never declared in the function's `secrets` array, so it isn't present in `process.env` at runtime. The endpoint currently returns 403 unconditionally — which is fail-closed, but looks identical to "the gate is working" right up until someone actually needs the sweep and can't run it.

**Fix:** `adminTokenMatches()` hashes both sides with SHA-256 and compares with `timingSafeEqual`. Hashing first is deliberate — `timingSafeEqual` throws on a length mismatch, which is itself an oracle, so fixing the compared length removes that too. Declared `ADMIN_REPAIR_TOKEN` as a function secret.

---

## M5 — Dependency vulnerabilities

**Fixed: 22 → 9** · `backend/functions/package-lock.json`

Before: 2 critical, 6 high, 13 moderate, 1 low. Applied `npm audit fix` (no breaking changes):

| Package | Before | After |
|---|---|---|
| axios | 1.13.5 | 1.18.1 |
| express | 4.21.2 | 4.22.2 |
| websocket-driver | 0.7.4 | 0.7.5 |
| @grpc/grpc-js | — | 1.14.4 |
| protobufjs | — | 7.6.5 |

axios is the one that matters most here. The Plaid client sends `PLAID-SECRET` as a header on every outbound call, and the advisories fixed include *Proxy-Authorization credential leak to origin across HTTP→HTTPS redirect*, *credential theft via prototype pollution in config merge*, and *header injection* — all directly in the path that carries your Plaid credentials.

`tsc --noEmit` passes after the update.

**Remaining 9 (all moderate, all the same root):** a transitive `uuid <11.1.1` reached via `@google-cloud/storage` → `firebase-admin`. Only resolvable by moving to `firebase-admin` v14, which is semver-major — I left that for you to schedule. It is not reachable from this codebase regardless: the advisory requires passing a `buf` argument to uuid v3/v5/v6, and firebase-admin uses v4.

---

## M6 — Sign-out left the previous account's full financial history on the device

**Fixed** · `ios/App/App/NativeAppHostView.swift`, `native/.../AppBootstrapper.swift`

`handleAuthChange(nil)` cleared the widget snapshot, cashflow memory and scheduled notifications — but not `DashboardSnapshotCache`, `SplitSnapshotCache`, or the cached launch profile. Those were only cleared inside `AppBootstrapper.bootstrap()`, on a **cold launch that found no session**.

So after tapping Sign Out, the month's expenses, the entire Split ledger, the friends list, group names and the cached profile stayed in `UserDefaults` on disk indefinitely — present in unencrypted iTunes/Finder backups, and still there if the device is handed to someone else or sold.

The read-side `userId` guards on both caches meant the data was never *displayed* to a subsequent user, so this is data retention rather than cross-account leakage. Fixed by clearing all three at sign-out; each is a cache of server state that rehydrates on next sign-in, so nothing is lost. Added `AppBootstrapper.clearCachedProfile(defaults:)` as a static so sign-out can reach it without a bootstrapper instance.

---

## M7 — Storage rules accepted SVG uploads, and made photo deletion impossible

**Fixed** · `backend/storage.rules`

`request.resource.contentType.matches('image/.*')` also matches `image/svg+xml`. An SVG is a script-bearing document: served from a Firebase Storage download URL it executes in whatever web context renders it, with access to that origin. Profile photos are readable by every signed-in user. Replaced the pattern with an explicit allow-list — `image/jpeg`, `image/png`, `image/heic`, `image/webp`.

Separately, a functional bug in the same rule: `allow write` covers create, update *and* delete, but on a delete `request.resource` is null, so `isValidImage()` errored and the delete was always denied — users could never remove their own profile photo. Split into `create, update` (validated) and `delete` (ownership only).

---

## M8 — A split expense's ledger scope was mutable after creation

**Fixed** · `backend/firestore.rules`

The `splitExpenses` update rule carefully re-validated participants, amount and FX rate — but never pinned `groupId`. The creator could re-home an existing bill into a different group, or out of one entirely, after the fact. That moves a debt into a ledger whose members never agreed to it and silently rewrites balances for two sets of people at once.

Editing a bill's amount is a normal operation. Editing *which ledger it belongs to* is not. Added `request.resource.data.get('groupId','') == resource.data.get('groupId','')`.

---

## L9 — `/split/lookup-email` is an email-existence oracle

**Fixed** · `backend/functions/src/app.ts`

The endpoint answers "does this address have a SpendWise account?" — that is its purpose, and the design note explaining why it exists (keeping email out of readable profile docs) is sound. But it inherited the shared `/split` budget of 30 req/min, which is roughly 43,000 confirmations per day per account. Run against a breach list, that maps your user base into a targeted-phishing list.

Adding a friend by email is a handful of attempts, not thousands. Given its own bucket at 8/min, mounted before the general `/split` limiter so it wins the route match.

---

## L10 — Support-request email field unbounded

**Fixed** · `backend/functions/src/routes/support.ts`

`isLikelyEmail` runs a regex with adjacent quantified character classes against a string with no length check. The 50 KB body limit allows a 50 KB "email", and the engine backtracks over all of it. Capped at 320 characters (RFC 5321 maximum) before the shape check, so no real address is affected.

---

## L11 — Push-token cleanup could delete the wrong device's registration

**Fixed** · `backend/functions/src/utils/pushNotifications.ts`

`cleanupInvalidTokens` maps FCM's per-token response back to a device document **by array index**, and deletes the document FCM reported as dead. But `eligibleDocs` and `tokens` were built by two independent `filter` passes — docs by eligibility, tokens by non-empty. Any document that passed eligibility with a blank token would shift the alignment, after which a "registration-token-not-registered" verdict for device *N* silently deletes device *N+1*, unsubscribing a perfectly healthy phone.

Currently latent — `canReceivePush` already requires a truthy `fcmToken`, so the lists happen to stay aligned. It is one edit to that predicate away from being live, and the failure mode is silent. Rebuilt as a single pass so the two arrays are constructed together and cannot diverge.

---

## Observations — reviewed, not changed

**N12 · App Check is disabled.** `APP_CHECK_ENFORCED=false` in both `.env` and `.env.example`. The middleware is correctly written and the client registers App Attest — enforcement is simply off. Until it's on, the whole API is reachable from curl by anyone holding a valid Firebase ID token, and the in-memory rate limiter is the only thing between an attacker and your Plaid quota. The comment says this is a TestFlight rollout guard; worth confirming that cohort has aged out and flipping it.

**N13 · `publicProfiles` is listable.** `allow read: if request.auth != null` grants both *get* and *list*, so any signed-in user can enumerate every user's `displayName` and `photoURL`. This is load-bearing for the name-prefix friend search, so I left it. Moving that search behind a backend endpoint — the same move already made for email — would close it.

**N14 · `cors({ origin: true })` reflects any origin.** Exploitability is low: no web client calls this API (the hosted legal/OAuth pages make no requests), and auth is a Bearer header rather than a cookie, so there's no ambient-credential CSRF path. It is still unnecessary surface for a native-only API.

**N15 · Rate limiting is per warm instance.** The `Map` is in-process, so limits don't apply across Cloud Functions instances. The code documents this honestly. Acceptable while App Check is the primary gate — but see N12: while App Check is off, this is the *only* gate, and it's bypassable by forcing cold starts.

**N16 · PII in logs.** `sendNotificationToUser` logs the userId plus a full per-device eligibility dump on every send. Useful diagnostics, but it lands in Cloud Logging under its retention policy.

**N17 · `aps-environment` is `development`** in `App.entitlements` while `appattest-environment` is `production`. Push notifications won't work from a production build. Not a vulnerability — flagging it because it sits in the file next to two things that are.

---

## What's already solid

Worth stating, because these are the things that most often go wrong in an app like this and didn't:

- **No secrets in the repo, ever.** `.env` and `.secret.local` are correctly gitignored, and a full history scan (`git log --all --diff-filter=A`) shows neither was ever committed. Only `.env.example` was, and it contains no values.
- **Plaid access tokens are genuinely server-only.** `plaidTokens` denies all six client operations in rules, disconnect revokes at Plaid *before* deleting the token, and the "don't discard the only revocation credential on failure" reasoning is right.
- **The global IDOR guard is a strong pattern.** `authMiddleware` requiring `body.userId === token.uid` on every route means no handler can forget the check, and it fails closed on a missing body.
- **`safeError` is the right instinct** — an Axios error object carries `config` with your Plaid `client_id` and `secret`, and reducing it to an allow-listed summary before logging is exactly correct.
- **No transport weaknesses on iOS:** no ATS exceptions, no `URLAuthenticationChallenge` handling, no hardcoded credentials, no `http://` endpoints.
- **Offline queues are userId-scoped and use file protection** (`.completeFileProtection` / `.completeFileProtectionUntilFirstUserAuthentication`), and both snapshot caches verify `userId` on read before returning anything.

---

## Deploying the fixes

```bash
# rules
firebase deploy --only firestore:rules,storage:rules

# functions (typecheck + balance tests first)
cd backend/functions && npm test && cd ../.. \
  && firebase deploy --only functions

# the admin sweep now requires its secret to be set before it will run
firebase functions:secrets:set ADMIN_REPAIR_TOKEN
```

The iOS changes (`NativeAppHostView.swift`, `AppBootstrapper.swift`) ship with the next build. I could not compile them here — this sandbox is Linux and has no Swift toolchain — so please run `swift build` in `native/SpendWiseNativeCore` and build the app target before shipping. The changes are small and call three existing public statics.

**Suggested test after deploying rules,** since H1 and H8 tighten write paths the client uses:

1. Send a friend request by email → accept it from the other side.
2. Create a group with 2+ members (exercises the auto-friend edge path).
3. Upload a profile photo, then remove it (M7 — deletion was previously broken).
4. Create a group split expense, then edit its amount.
5. Settle a group fully, then delete it — the ledger docs should disappear as before (H2, settled path). Check the log line says `SETTLED`.

### One remaining recommendation for H2

The server now refuses to *destroy* an unsettled ledger, which closes the data-loss hole. But the group document itself can still be deleted by its creator at any time, settled or not — the rule is unchanged. When you have the appetite, moving deletion behind a backend endpoint (`allow delete: if false` plus `POST /split/delete-group` that verifies net-zero before deleting) would stop the *group* from vanishing out from under other members too, not just its records. That needs a client change and careful deploy ordering, which is why it wasn't bundled here.
