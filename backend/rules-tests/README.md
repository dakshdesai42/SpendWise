# Firestore rules tests

Adversarial tests for `backend/firestore.rules`, run against the Firestore
emulator with `@firebase/rules-unit-testing`.

These rules are the only thing standing between one SpendWise user and another
user's financial data — expenses, budgets, goals, shared ledgers and Plaid bank
tokens all live behind them. Every rule here is tested in **both directions**:
the legitimate access succeeds *and* the illegitimate access is denied. A test
suite that only checks the happy path would pass just as happily against
`allow read, write: if true`.

## Running

From this directory, with the emulator started and torn down for you:

```sh
npm install
firebase emulators:exec --only firestore "npm test"
```

(`npm run emulate` is the same command, wrapped.) `emulators:exec` finds
`backend/firebase.json` by walking up from here, starts Firestore on the fixed
port declared in its `emulators` block, exports `FIRESTORE_EMULATOR_HOST`, runs
the suite and shuts the emulator down again.

Against an already-running emulator (`firebase emulators:start --only
firestore` in `backend/`), just `npm test`.

Requires Java 11+ on the machine — that is the Firestore emulator's runtime,
not ours.

## Layout

| file | what it protects |
| --- | --- |
| `tests/users.test.ts` | `users/{uid}/**` — the private vault, including `plaidTokens` (bank credentials, closed even to the owner) and `bankConnections` |
| `tests/splitExpenses.test.ts` | shared bills: who can see them, what a valid one looks like, and the scope-immutability rule on edits. Also `splitEvents` |
| `tests/settlements.test.ts` | payment records: forging one cancels real debt, so creation is fenced and deletion is available to the people named |
| `tests/splitGroups.test.ts` | the roster, which is really an authorisation table for the two collections above |
| `tests/friends.test.ts` | the consent graph every other rule reads from |
| `tests/publicProfiles.test.ts` | the one deliberately-open collection, plus `supportRequests` (closed entirely) |

`helpers.ts` holds the cast: ALICE (victim/owner), BOB (accepted friend),
CAROL (group co-member), DAN (friend but outsider to the group), and MALLORY —
a real signed-in account with no relationship to anyone, whose every attempt
must fail.

## Conventions

- Every test carries a comment naming the **real attack** it represents, not
  just a restatement of the assertion.
- Boundaries are tested from both sides (10 participants allowed, 11 denied;
  99,999 FX allowed, 100,000 denied), because an off-by-one in a clamp is
  invisible otherwise.
- Fixtures an attacker could not legitimately create (an 11-member group, a
  legacy doc with an oversized name) are seeded with
  `withSecurityRulesDisabled` so a boundary test isolates exactly one clause.
- Files must not run in parallel: the emulator is one shared database and each
  file clears it between tests. `vitest.config.ts` enforces this.

## Known gaps

Tests named `GAP:` are `it.skip`ped. They assert the behaviour we *want* and
fail today, and each carries a comment explaining what is missing and how
severe it is. **The rules file was not changed to make them pass.** If a gap is
closed, delete the `.skip` and it becomes a regression guard.
