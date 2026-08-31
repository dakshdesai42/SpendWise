// Talking to the Functions emulator from a test.
//
// These are the first tests in this repo that actually EXECUTE a Cloud
// Function. Everything under functions/src/utils is a pure-function unit test
// compiled to lib/ and run with node, and backend/rules-tests starts the
// emulator with `--only firestore`, so triggers are excluded there too. The
// entire server-side ledger-integrity layer — the duplicate guard, the repair
// sweep, the un-flag counterpart — had never run under test.
//
// The difference that shapes this file: a trigger is not something you call
// and await. You write a document, the runtime notices, and some time later
// another document changes. There is no completion signal, so every
// assertion here is "poll until true, or fail loudly at the timeout".

import { deleteApp, initializeApp, type App } from 'firebase-admin/app';
import { getFirestore, Timestamp, type Firestore } from 'firebase-admin/firestore';

export const PROJECT_ID = 'spendwise-test';

let app: App | undefined;

/// Admin SDK bound to the emulator.
///
/// `FIRESTORE_EMULATOR_HOST` is what redirects the SDK; without it these
/// tests would silently read and write PRODUCTION. Rather than trusting the
/// caller to have exported it, we refuse to start if it is missing — a test
/// suite that deletes documents must never be one env var away from doing it
/// for real.
export function db(): Firestore {
  if (!process.env.FIRESTORE_EMULATOR_HOST) {
    throw new Error(
      'FIRESTORE_EMULATOR_HOST is not set. Run these through `npm run emulate` ' +
        'so they cannot reach a real project.'
    );
  }
  if (!app) {
    app = initializeApp({ projectId: PROJECT_ID });
  }
  return getFirestore(app);
}

export async function shutdown(): Promise<void> {
  if (app) {
    await deleteApp(app);
    app = undefined;
  }
}

/// Poll `probe` until it returns a value that isn't null/undefined/false.
///
/// Triggers are eventually consistent by nature, so a fixed sleep is either
/// flaky or slow. This returns the moment the condition holds and only burns
/// the full budget on an actual failure.
export async function waitUntil<T>(
  describe: string,
  probe: () => Promise<T | null | undefined | false>,
  { timeoutMs = 20_000, intervalMs = 250 } = {}
): Promise<T> {
  const deadline = Date.now() + timeoutMs;
  let last: unknown;
  while (Date.now() < deadline) {
    last = await probe();
    if (last !== null && last !== undefined && last !== false) return last as T;
    await new Promise((resolve) => setTimeout(resolve, intervalMs));
  }
  throw new Error(`timed out after ${timeoutMs}ms waiting for: ${describe}`);
}

/// Assert something is STILL not true after a grace period.
///
/// The inverse of waitUntil, and the harder assertion: "the trigger did not
/// flag this" is indistinguishable from "the trigger has not run yet" unless
/// you wait long enough to be convincing. Used for the cases where doing
/// nothing is the correct behaviour.
export async function staysFalse(
  describe: string,
  probe: () => Promise<boolean>,
  { forMs = 4_000, intervalMs = 250 } = {}
): Promise<void> {
  const deadline = Date.now() + forMs;
  while (Date.now() < deadline) {
    if (await probe()) throw new Error(`expected to stay false, but became true: ${describe}`);
    await new Promise((resolve) => setTimeout(resolve, intervalMs));
  }
}

export interface SettlementSeed {
  fromUid: string;
  toUid: string;
  amount: number;
  currency?: string;
  settlementCurrency?: string;
  groupId?: string;
  note?: string;
  /// Milliseconds relative to `base` — lets a test place documents in a
  /// deliberate order without sleeping between writes.
  createdOffsetMs?: number;
  integrityFlagged?: boolean;
  integrityReason?: string;
}

/// Write a settlement and return its id.
///
/// `createdAt` is set explicitly rather than with a server timestamp: the
/// guard's canonical choice is "earliest createdAt wins", so a test that
/// cannot control ordering cannot test the thing that matters.
export async function seedSettlement(
  seed: SettlementSeed,
  base: number
): Promise<string> {
  const ref = db().collection('settlements').doc();
  const doc: Record<string, unknown> = {
    fromUid: seed.fromUid,
    toUid: seed.toUid,
    amount: seed.amount,
    currency: seed.currency ?? 'USD',
    settlementCurrency: seed.settlementCurrency ?? seed.currency ?? 'USD',
    groupId: seed.groupId ?? '',
    note: seed.note ?? '',
    createdAt: Timestamp.fromMillis(base + (seed.createdOffsetMs ?? 0)),
  };
  if (seed.integrityFlagged !== undefined) doc.integrityFlagged = seed.integrityFlagged;
  if (seed.integrityReason !== undefined) doc.integrityReason = seed.integrityReason;
  await ref.set(doc);
  return ref.id;
}

export async function flagOf(id: string): Promise<{ flagged: boolean; reason: string }> {
  const snap = await db().doc(`settlements/${id}`).get();
  const data = snap.data() ?? {};
  return {
    flagged: data.integrityFlagged === true,
    reason: typeof data.integrityReason === 'string' ? data.integrityReason : '',
  };
}

export const isFlagged = async (id: string): Promise<boolean> => (await flagOf(id)).flagged;

/// A fresh participant pair per test.
///
/// The guard queries `settlements` by (fromUid, toUid), so two tests sharing
/// a pair would each see the other's documents as cohort members. Unique uids
/// give every test its own ledger without a wipe between them.
let counter = 0;
export function freshPair(label: string): { from: string; to: string } {
  counter += 1;
  const tag = `${label}-${Date.now().toString(36)}-${counter}`;
  return { from: `from-${tag}`, to: `to-${tag}` };
}
