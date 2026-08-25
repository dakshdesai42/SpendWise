import { createHash, timingSafeEqual } from 'crypto';
import { getFirestore } from 'firebase-admin/firestore';
import { onRequest } from 'firebase-functions/v2/https';
import { DUPLICATE_WINDOW_MS, settlementSignature, toMillis } from './splitLedgerGuard';

// ---------------------------------------------------------------------------
// Ledger repair sweep — one-time cleanup of corruption that predates the
// write-time guards.
//
// Two kinds of damage already sitting in the data:
//   1. DUPLICATE settlements — the same handover recorded twice (the retry
//      bug, or both parties logging it). The later copies overshoot and flip
//      balances.
//   2. ORPHANED ledger docs — expenses/settlements whose group was deleted
//      before the deletion cascade existed. Group deletion required a settled
//      (net-zero) group, so removing these is balance-neutral; they only
//      linger to resurrect phantom "Deleted group" debts.
//
// SAFETY FIRST — this touches every user's money, so:
//   • Admin-gated by a shared secret (x-admin-token vs ADMIN_REPAIR_TOKEN).
//   • DRY RUN by default: returns a full report and changes NOTHING. Only
//     `?apply=true` mutates.
//   • Duplicates are FLAGGED (integrityFlagged), never deleted — the record
//     survives for audit and the in-app review card; balances simply exclude
//     it. Orphans (whose group is gone) ARE deleted, completing the cascade
//     retroactively.
//   • Idempotent: re-running flags nothing new and deletes nothing new.
// ---------------------------------------------------------------------------

type Data = Record<string, unknown>;

const str = (v: unknown): string => (typeof v === 'string' ? v : '');

/**
 * Constant-time admin token check.
 *
 * `provided !== expected` short-circuits on the first differing byte, so the
 * response time leaks how much of the token a guess got right — enough to
 * recover it byte-by-byte given enough attempts against an endpoint that has
 * no rate limit and, with `?apply=true`, deletes ledger documents for every
 * user in the project. Both sides are hashed first so the comparison length is
 * fixed regardless of what the caller sends (timingSafeEqual throws on a
 * length mismatch, which is itself an oracle).
 */
function adminTokenMatches(provided: unknown, expected: string): boolean {
  if (typeof provided !== 'string' || provided.length === 0) return false;
  const a = createHash('sha256').update(provided).digest();
  const b = createHash('sha256').update(expected).digest();
  return timingSafeEqual(a, b);
}

interface RepairReport {
  dryRun: boolean;
  duplicateSettlements: { flagged: number; sample: string[] };
  orphanedSettlements: { deleted: number; sample: string[] };
  orphanedExpenses: { deleted: number; sample: string[] };
  scanned: { settlements: number; expenses: number; groups: number };
}

/** Duplicate clusters among a single pair's same-signature settlements. */
function duplicateIdsFor(docs: Array<{ id: string; data: Data }>): string[] {
  const bySignature = new Map<string, Array<{ id: string; created: number }>>();
  for (const { id, data } of docs) {
    if (data.integrityFlagged === true) continue;
    const key = settlementSignature(data);
    const created = toMillis(data.createdAt) ?? 0;
    const bucket = bySignature.get(key) ?? [];
    bucket.push({ id, created });
    bySignature.set(key, bucket);
  }

  const duplicates: string[] = [];
  for (const bucket of bySignature.values()) {
    if (bucket.length < 2) continue;
    bucket.sort((a, b) => (a.created !== b.created ? a.created - b.created : a.id.localeCompare(b.id)));
    // Everything within the window of the canonical (earliest) is an echo.
    const canonical = bucket[0];
    for (const doc of bucket.slice(1)) {
      if (Math.abs(doc.created - canonical.created) <= DUPLICATE_WINDOW_MS) {
        duplicates.push(doc.id);
      }
    }
  }
  return duplicates;
}

export const repairSplitLedger = onRequest(
  // ADMIN_REPAIR_TOKEN must be DECLARED as a secret, or it is simply absent
  // from process.env at runtime and this endpoint silently 403s forever —
  // which looks identical to "the gate is working" right up until someone
  // needs the sweep. Declaring it also keeps the value out of the deployed
  // function's plain environment.
  { region: 'us-central1', secrets: ['ADMIN_REPAIR_TOKEN'] },
  async (req, res) => {
    const expected = process.env.ADMIN_REPAIR_TOKEN;
    if (!expected || !adminTokenMatches(req.header('x-admin-token'), expected)) {
      res.status(403).json({ error: 'Forbidden' });
      return;
    }

    const apply = req.query.apply === 'true';
    const db = getFirestore();

    // Live group ids — the set an orphan check is measured against.
    const groupSnap = await db.collection('splitGroups').get();
    const liveGroupIds = new Set(groupSnap.docs.map((d) => d.id));

    // --- Settlements: duplicates (flag) + orphans (delete) ---
    const settlementSnap = await db.collection('settlements').get();
    const byPair = new Map<string, Array<{ id: string; data: Data }>>();
    const orphanSettlementIds: string[] = [];
    for (const doc of settlementSnap.docs) {
      const data = doc.data() as Data;
      const groupId = str(data.groupId);
      if (groupId && !liveGroupIds.has(groupId)) {
        orphanSettlementIds.push(doc.id);
        continue; // an orphan is being removed; don't also dup-scan it
      }
      const pairKey = `${str(data.fromUid)}|${str(data.toUid)}`;
      const bucket = byPair.get(pairKey) ?? [];
      bucket.push({ id: doc.id, data });
      byPair.set(pairKey, bucket);
    }
    const duplicateSettlementIds = [...byPair.values()].flatMap(duplicateIdsFor);

    // --- Expenses: orphans only (duplicate bills are legitimately common) ---
    const expenseSnap = await db.collection('splitExpenses').get();
    const orphanExpenseIds: string[] = [];
    for (const doc of expenseSnap.docs) {
      const groupId = str((doc.data() as Data).groupId);
      if (groupId && !liveGroupIds.has(groupId)) orphanExpenseIds.push(doc.id);
    }

    if (apply) {
      await commitInChunks(duplicateSettlementIds, (id) =>
        db.collection('settlements').doc(id)
      , 'flag');
      await commitInChunks(orphanSettlementIds, (id) =>
        db.collection('settlements').doc(id)
      , 'delete');
      await commitInChunks(orphanExpenseIds, (id) =>
        db.collection('splitExpenses').doc(id)
      , 'delete');
    }

    const report: RepairReport = {
      dryRun: !apply,
      duplicateSettlements: { flagged: duplicateSettlementIds.length, sample: duplicateSettlementIds.slice(0, 20) },
      orphanedSettlements: { deleted: orphanSettlementIds.length, sample: orphanSettlementIds.slice(0, 20) },
      orphanedExpenses: { deleted: orphanExpenseIds.length, sample: orphanExpenseIds.slice(0, 20) },
      scanned: {
        settlements: settlementSnap.size,
        expenses: expenseSnap.size,
        groups: groupSnap.size,
      },
    };
    console.log(`[ledger-repair] ${apply ? 'APPLIED' : 'dry-run'} ${JSON.stringify(report)}`);
    res.json(report);
  }
);

/** Batched flag/delete, ≤400 writes per commit (Firestore caps at 500). */
async function commitInChunks(
  ids: string[],
  ref: (id: string) => FirebaseFirestore.DocumentReference,
  op: 'flag' | 'delete'
): Promise<void> {
  const db = getFirestore();
  for (let i = 0; i < ids.length; i += 400) {
    const batch = db.batch();
    for (const id of ids.slice(i, i + 400)) {
      if (op === 'delete') {
        batch.delete(ref(id));
      } else {
        batch.set(ref(id), { integrityFlagged: true, integrityReason: 'suspected_duplicate' }, { merge: true });
      }
    }
    await batch.commit();
  }
}
