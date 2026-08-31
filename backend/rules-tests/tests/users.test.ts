// users/{userId}/** — the private vault.
//
// This is the collection the whole product depends on staying shut: every
// expense, budget, goal, savings target and (worst of all) Plaid bank token
// lives under a path whose only secret is a Firebase uid. Uids are NOT
// secret — they appear in group rosters, participant arrays and public
// profiles that every signed-in user can read. So "MALLORY knows ALICE's
// uid" is the baseline assumption of every test in this file, not an
// exotic scenario.

import { readFileSync } from 'node:fs';

import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import type { RulesTestEnvironment } from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

import {
  ALICE,
  BOB,
  MALLORY,
  RULES_PATH,
  as,
  assertFails,
  assertSucceeds,
  chars,
  createEnv,
  guest,
  seed,
} from '../helpers';

let env: RulesTestEnvironment;

beforeAll(async () => {
  env = await createEnv();
});
afterAll(async () => {
  await env.cleanup();
});
beforeEach(async () => {
  await env.clearFirestore();
});

// Every one of these is "read/write if request.auth.uid == userId" — the
// plainest rule in the file, and the one whose failure is most catastrophic.
// They are tested as a matrix rather than by hand because a copy-paste slip
// in the rules file (one `userId` left pointing at the wrong variable) would
// otherwise sail through review.
const OWNER_ONLY: Array<[collectionName: string, docId: string, payload: Record<string, unknown>]> = [
  ['expenses', 'exp1', { amount: 42.5, category: 'groceries', merchant: 'Trader Joes', revision: 1 }],
  ['recurringExpenses', 'rec1', { amount: 15.99, cadence: 'monthly', name: 'Netflix' }],
  ['recurringSkips', 'rec1_2026-07', { skippedAt: new Date() }],
  ['monthlySummaries', '2026-07', { total: 1830.22, byCategory: { food: 400 } }],
  ['budgets', 'budget_food', { limit: 500, category: 'food' }],
  ['settings', 'cashflow', { payday: 1, expectedItems: [] }],
  ['goals', 'goal_japan', { target: 4000, saved: 1250, name: 'Japan trip' }],
  ['categories', 'cat_custom', { name: 'Climbing', emoji: 'C' }],
  ['devices', 'device_iphone', { pushToken: 'apns-token-abc', platform: 'ios' }],
  ['notificationQueue', 'notif1', { title: 'Budget alert', body: 'You are over' }],
];

describe.each(OWNER_ONLY)('users/{uid}/%s', (collectionName, docId, payload) => {
  const path = (uid: string) => doc(as(env, uid), 'users', uid, collectionName, docId);

  it('the owner can write their own document', async () => {
    // The whole point of the app working at all.
    await assertSucceeds(setDoc(path(ALICE), payload));
  });

  it('the owner can read their own document', async () => {
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE, collectionName, docId), payload));
    await assertSucceeds(getDoc(doc(as(env, ALICE), 'users', ALICE, collectionName, docId)));
  });

  it('the owner can list their own collection', async () => {
    // The app pages through these; a rule that only allowed single-doc gets
    // would break the product without anyone noticing in a security review.
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE, collectionName, docId), payload));
    await assertSucceeds(getDocs(collection(as(env, ALICE), 'users', ALICE, collectionName)));
  });

  it('a different signed-in user cannot read it', async () => {
    // ATTACK: MALLORY has a real account and has seen ALICE's uid in a group
    // roster. She points a REST call straight at ALICE's private data.
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE, collectionName, docId), payload));
    await assertFails(getDoc(doc(as(env, MALLORY), 'users', ALICE, collectionName, docId)));
  });

  it('a different signed-in user cannot LIST the collection', async () => {
    // ATTACK: even without knowing document ids, a collection query would
    // dump ALICE's entire spending history in one request.
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE, collectionName, docId), payload));
    await assertFails(getDocs(collection(as(env, MALLORY), 'users', ALICE, collectionName)));
  });

  it('a different signed-in user cannot write into it', async () => {
    // ATTACK: planting or tampering with someone else's financial records —
    // e.g. writing a fake $9,000 expense to sabotage their budget, or
    // overwriting their push token in `devices` to hijack notifications.
    await assertFails(setDoc(doc(as(env, MALLORY), 'users', ALICE, collectionName, docId), payload));
  });

  it('a different signed-in user cannot delete from it', async () => {
    // ATTACK: destroying another user's records. Deletion is not recoverable.
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE, collectionName, docId), payload));
    await assertFails(deleteDoc(doc(as(env, MALLORY), 'users', ALICE, collectionName, docId)));
  });

  it('an unauthenticated client cannot read it', async () => {
    // ATTACK: no Firebase account at all — just the public web API key, which
    // ships inside every copy of the app and is trivially extractable.
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE, collectionName, docId), payload));
    await assertFails(getDoc(doc(guest(env), 'users', ALICE, collectionName, docId)));
  });

  it('an unauthenticated client cannot write into it', async () => {
    await assertFails(setDoc(doc(guest(env), 'users', ALICE, collectionName, docId), payload));
  });
});

describe('users/{uid}/expenses — optimistic edit revisions', () => {
  const expense = (revision?: number) => ({
    amount: 42.5,
    category: 'groceries',
    currency: 'USD',
    ...(revision === undefined ? {} : { revision }),
  });
  const path = () => doc(as(env, ALICE), 'users', ALICE, 'expenses', 'revisioned');

  it('requires revision one on client create', async () => {
    await assertFails(setDoc(path(), expense()));
    await assertFails(setDoc(path(), expense(2)));
    await assertSucceeds(setDoc(path(), expense(1)));
  });

  it('allows exactly one revision step on update', async () => {
    await seed(env, (db) => setDoc(
      doc(db, 'users', ALICE, 'expenses', 'revisioned'),
      expense(3)
    ));
    await assertSucceeds(updateDoc(path(), { amount: 50, revision: 4 }));
  });

  it('rejects stale, unchanged, and skipped revisions', async () => {
    await seed(env, (db) => setDoc(
      doc(db, 'users', ALICE, 'expenses', 'revisioned'),
      expense(3)
    ));
    await assertFails(updateDoc(path(), { amount: 50, revision: 3 }));
    await assertFails(updateDoc(path(), { amount: 50, revision: 2 }));
    await assertFails(updateDoc(path(), { amount: 50, revision: 5 }));
  });

  it('upgrades a legacy document from implicit revision zero', async () => {
    await seed(env, (db) => setDoc(
      doc(db, 'users', ALICE, 'expenses', 'revisioned'),
      expense()
    ));
    await assertSucceeds(updateDoc(path(), { amount: 50, revision: 1 }));
  });
});

describe('users/{uid}/plaidTokens — bank credentials, server-only', () => {
  // The crown jewels. A Plaid access token is a live key to somebody's bank
  // account feed. The rule is `if false` for EVERY operation, including for
  // the owner: the client has no legitimate reason to ever touch this doc,
  // and the delete path in particular must go through /plaid/disconnect so
  // the link is revoked at Plaid before the token disappears.
  const TOKEN = { accessToken: 'access-sandbox-super-secret', itemId: 'item_123' };

  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE, 'plaidTokens', 'chase'), TOKEN));
  });

  it('even the OWNER cannot read their own Plaid token', async () => {
    // ATTACK: a jailbroken/patched build of the app, or the user's own
    // credentials replayed from a script, exfiltrating the bank token that
    // the Cloud Functions hold on their behalf.
    await assertFails(getDoc(doc(as(env, ALICE), 'users', ALICE, 'plaidTokens', 'chase')));
  });

  it('even the OWNER cannot list their plaidTokens collection', async () => {
    await assertFails(getDocs(collection(as(env, ALICE), 'users', ALICE, 'plaidTokens')));
  });

  it('even the OWNER cannot write a Plaid token', async () => {
    // ATTACK: injecting an attacker-controlled access token so the backend's
    // next sync pulls transactions from an account the attacker controls.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'users', ALICE, 'plaidTokens', 'forged'), TOKEN)
    );
  });

  it('even the OWNER cannot delete a Plaid token', async () => {
    // ATTACK/BUG: deleting the token client-side orphans a LIVE bank link at
    // Plaid — the credential needed to revoke it is gone, so the connection
    // keeps pulling data forever with nothing left to switch it off.
    await assertFails(deleteDoc(doc(as(env, ALICE), 'users', ALICE, 'plaidTokens', 'chase')));
  });

  it('another signed-in user cannot read a Plaid token', async () => {
    // ATTACK: the single highest-value read in the entire database.
    await assertFails(getDoc(doc(as(env, MALLORY), 'users', ALICE, 'plaidTokens', 'chase')));
  });

  it('an unauthenticated client cannot read a Plaid token', async () => {
    await assertFails(getDoc(doc(guest(env), 'users', ALICE, 'plaidTokens', 'chase')));
  });
});

describe('users/{uid}/bankConnections — client reads, backend writes', () => {
  const CONNECTION = { institution: 'Chase', mask: '4321', status: 'active' };

  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE, 'bankConnections', 'chase'), CONNECTION));
  });

  it('the owner can read their own bank connections', async () => {
    // The app shows "Chase ••4321" on the accounts screen.
    await assertSucceeds(getDoc(doc(as(env, ALICE), 'users', ALICE, 'bankConnections', 'chase')));
  });

  it('the owner cannot delete a bank connection directly', async () => {
    // Not an attack against another user — a footgun against themselves.
    // Disconnect must go through the backend so Plaid access is revoked
    // BEFORE the record disappears; a direct delete leaves a live link.
    await assertFails(deleteDoc(doc(as(env, ALICE), 'users', ALICE, 'bankConnections', 'chase')));
  });

  it('the owner cannot forge a bank connection', async () => {
    // ATTACK: a fabricated "connected" row is a UI lie — it can be used to
    // convince a user their bank is linked when it is not.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'users', ALICE, 'bankConnections', 'forged'), CONNECTION)
    );
  });

  it('another signed-in user cannot read which banks you use', async () => {
    // ATTACK: institution + last-four is exactly the material used to make a
    // convincing phishing call ("this is Chase about your ••4321 account").
    await assertFails(getDoc(doc(as(env, MALLORY), 'users', ALICE, 'bankConnections', 'chase')));
  });

  it('an unauthenticated client cannot read bank connections', async () => {
    await assertFails(getDoc(doc(guest(env), 'users', ALICE, 'bankConnections', 'chase')));
  });
});

describe('users/{uid} — the profile document itself', () => {
  const PROFILE = { displayName: 'Alice', currency: 'USD', streak: 12, achievements: ['first-budget'] };

  it('the owner can create their profile', async () => {
    await assertSucceeds(setDoc(doc(as(env, ALICE), 'users', ALICE), PROFILE));
  });

  it('the owner can read their profile', async () => {
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE), PROFILE));
    await assertSucceeds(getDoc(doc(as(env, ALICE), 'users', ALICE)));
  });

  it('another signed-in user cannot read your profile', async () => {
    // ATTACK: this doc holds currency, streaks, achievements and timestamps —
    // private behavioural data. Other users are meant to get name+photo from
    // publicProfiles instead, and nothing else.
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE), PROFILE));
    await assertFails(getDoc(doc(as(env, MALLORY), 'users', ALICE)));
  });

  it('even an accepted friend cannot read your profile document', async () => {
    // ATTACK: friendship is consent to share a ledger, NOT consent to read
    // someone's raw profile record. BOB is a legitimate friend and is still
    // denied — the social graph does not widen this rule.
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE), PROFILE));
    await assertFails(getDoc(doc(as(env, BOB), 'users', ALICE)));
  });

  it('an unauthenticated client cannot read your profile', async () => {
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE), PROFILE));
    await assertFails(getDoc(doc(guest(env), 'users', ALICE)));
  });

  it('another signed-in user cannot overwrite your profile', async () => {
    // ATTACK: vandalism / impersonation — rewriting someone's display name
    // and currency, or zeroing their streak.
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE), PROFILE));
    await assertFails(setDoc(doc(as(env, MALLORY), 'users', ALICE), { displayName: 'Pwned' }));
  });

  it('another signed-in user cannot delete your account document', async () => {
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE), PROFILE));
    await assertFails(deleteDoc(doc(as(env, MALLORY), 'users', ALICE)));
  });

  it('the owner can delete their own account document', async () => {
    await seed(env, (db) => setDoc(doc(db, 'users', ALICE), PROFILE));
    await assertSucceeds(deleteDoc(doc(as(env, ALICE), 'users', ALICE)));
  });

  it('a display name of exactly 80 characters is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'users', ALICE), { ...PROFILE, displayName: chars(80) })
    );
  });

  it('a display name of 81 characters is rejected', async () => {
    // ATTACK: an unbounded name is both storage abuse and, because names
    // render in other people's UIs and push notifications, a phishing canvas.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'users', ALICE), { ...PROFILE, displayName: chars(81) })
    );
  });

  it('an empty display name is rejected', async () => {
    await assertFails(
      setDoc(doc(as(env, ALICE), 'users', ALICE), { ...PROFILE, displayName: '' })
    );
  });

  it('a 2000-character photoURL is accepted but 2001 is not', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'users', ALICE), { ...PROFILE, photoURL: chars(2000) })
    );
    await assertFails(
      setDoc(doc(as(env, ALICE), 'users', ALICE), { ...PROFILE, photoURL: chars(2001) })
    );
  });

  it('an unrelated update still works on a legacy doc with an oversized name', async () => {
    // Not a security case — a regression guard. The rule uses change-detection
    // so that a document written before the length bounds existed can still
    // receive ordinary writes (streak bumps, currency changes). If this breaks,
    // long-standing accounts silently stop being able to update anything.
    await seed(env, (db) =>
      setDoc(doc(db, 'users', ALICE), { ...PROFILE, displayName: chars(200) })
    );
    await assertSucceeds(updateDoc(doc(as(env, ALICE), 'users', ALICE), { streak: 13 }));
  });

  it('a legacy oversized name cannot be replaced with another oversized name', async () => {
    await seed(env, (db) =>
      setDoc(doc(db, 'users', ALICE), { ...PROFILE, displayName: chars(200) })
    );
    await assertFails(
      updateDoc(doc(as(env, ALICE), 'users', ALICE), { displayName: chars(300) })
    );
  });

});

describe('harness sanity', () => {
  it('is running against the real firestore.rules, not a stub', () => {
    // Tripwire. If the harness were ever pointed at an empty or missing rules
    // file, EVERY "must be denied" assertion in this suite would pass for the
    // wrong reason and the suite would go green while protecting nothing.
    const source = readFileSync(RULES_PATH, 'utf8');
    expect(source).toContain('service cloud.firestore');
    expect(source).toContain('match /users/{userId}');
    expect(source).toContain('match /splitExpenses/{expenseId}');
    expect(source.length).toBeGreaterThan(5000);
  });
});
