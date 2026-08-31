// Shared harness for the Firestore rules test suite.
//
// These tests are the ONLY automated thing standing between one SpendWise
// user and another user's financial data. Everything else in the stack —
// the app, the Cloud Functions — is code we control; `firestore.rules` is
// what stops a hand-rolled HTTP request from a stranger's laptop.
//
// Cast of characters used throughout:
//   ALICE    — the victim / legitimate owner
//   BOB      — a real, mutually-accepted friend of ALICE
//   CAROL    — a group co-member of ALICE (also an accepted friend)
//   DAN      — an accepted friend of ALICE, used for 3rd-party cases
//   MALLORY  — the attacker. Signed in with a valid Firebase account, but no
//              friendship with anyone and no group membership. Everything she
//              tries must be denied.

import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  initializeTestEnvironment,
  type RulesTestEnvironment,
} from '@firebase/rules-unit-testing';
import type { Firestore } from 'firebase/firestore';
import { doc, setDoc } from 'firebase/firestore';

export { assertFails, assertSucceeds } from '@firebase/rules-unit-testing';

const HERE = dirname(fileURLToPath(import.meta.url));

/** The rules file under test — the real one, never a copy. */
export const RULES_PATH = resolve(HERE, '..', 'firestore.rules');

export const PROJECT_ID = 'spendwise-rules-test';

export const ALICE = 'uid_alice';
export const BOB = 'uid_bob';
export const CAROL = 'uid_carol';
export const DAN = 'uid_dan';
export const MALLORY = 'uid_mallory';

/**
 * Connect to the emulator named in `firebase.json` (ports are fixed there so
 * this never has to guess). `emulators:exec` also exports
 * FIRESTORE_EMULATOR_HOST, which wins when present.
 */
export async function createEnv(): Promise<RulesTestEnvironment> {
  const [host, port] = (process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8080').split(':');
  return initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: readFileSync(RULES_PATH, 'utf8'),
      host,
      port: Number(port),
    },
  });
}

/** A client signed in as `uid` — a normal, honest Firebase Auth session. */
export function as(env: RulesTestEnvironment, uid: string): Firestore {
  return env.authenticatedContext(uid).firestore() as unknown as Firestore;
}

/** A client with no Firebase Auth session at all (curl with an API key). */
export function guest(env: RulesTestEnvironment): Firestore {
  return env.unauthenticatedContext().firestore() as unknown as Firestore;
}

/**
 * Seed fixtures with rules OFF. This is how the Admin SDK / Cloud Functions
 * write, and it lets us set up state an attacker could not create themselves
 * (e.g. an 11-member group) so a boundary test isolates exactly one clause.
 */
export function seed(
  env: RulesTestEnvironment,
  fn: (db: Firestore) => Promise<unknown>
): Promise<void> {
  return env.withSecurityRulesDisabled(async (ctx) => {
    await fn(ctx.firestore() as unknown as Firestore);
  });
}

/**
 * A mutually-ACCEPTED friendship, written the way the app writes it: an edge
 * in each person's own list. The consent helpers in the rules read the
 * *victim's* list, so both directions matter.
 */
export async function befriend(db: Firestore, a: string, b: string): Promise<void> {
  await setDoc(doc(db, 'users', a, 'friends', b), {
    status: 'accepted',
    displayName: `Friend ${b}`,
    addedAt: new Date(),
  });
  await setDoc(doc(db, 'users', b, 'friends', a), {
    status: 'accepted',
    displayName: `Friend ${a}`,
    addedAt: new Date(),
  });
}

/** A Split group document, seeded directly (bypassing the create rule). */
export async function makeGroup(
  db: Firestore,
  groupId: string,
  createdBy: string,
  memberUids: string[],
  extra: Record<string, unknown> = {}
): Promise<void> {
  await setDoc(doc(db, 'splitGroups', groupId), {
    name: `Group ${groupId}`,
    createdBy,
    memberUids,
    createdAt: new Date(),
    ...extra,
  });
}

/** A string of exactly `n` characters — for testing size clamps. */
export function chars(n: number): string {
  return 'x'.repeat(n);
}
