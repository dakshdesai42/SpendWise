import { FieldPath, FieldValue, getFirestore } from 'firebase-admin/firestore';
import { onDocumentDeleted, onDocumentWritten } from 'firebase-functions/v2/firestore';
import {
  applyExpenseToNets,
  applySettlementToNets,
  createLedgerNets,
  type LedgerNets,
  ledgerIsSettled,
} from './utils/groupLedgerBalance';

// MARK: - Split integrity guard
//
// Firestore rules can bound a single number, but they CANNOT sum a map — so
// the one monetary vector they can't close is `splitAmounts` that don't add
// up to `amount`. A forged client could write shares that total more or less
// than the bill and silently move another participant's debt.
//
// The authenticated /split/expenses endpoint validates this BEFORE writing.
// This trigger remains the server-side backstop for legacy/direct Firestore
// paths: on every splitExpenses write it recomputes, and if the shares don't
// reconcile with the amount (within a rounding penny), it FLAGS the doc
// (`integrityFlagged: true` + `integrityReason`). The app already ignores
// flagged docs in balance math, so a bad legacy write cannot poison a ledger.
//
// Flagging (not deleting) keeps an auditable trail and never destroys a
// legitimate-but-quirky historical import; balances simply exclude it.

const PENNY = 0.02;

function toNumber(value: unknown): number | undefined {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  return undefined;
}

function numberMap(value: unknown): Record<string, number> {
  const out: Record<string, number> = {};
  if (value && typeof value === 'object') {
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      const n = toNumber(v);
      if (n !== undefined) out[k] = n;
    }
  }
  return out;
}

export const validateSplitExpenseIntegrity = onDocumentWritten(
  {
    document: 'splitExpenses/{expenseId}',
    region: 'us-central1',
    // RETRY IS LOAD-BEARING. Rules cannot sum a map, so this trigger is the
    // only protection for a legacy/direct write that bypasses the validated
    // endpoint. If a single invocation fails (cold-start timeout, contention,
    // a deploy window) and we don't retry, that document may never be checked
    // again. The work is idempotent (recompute + set-merge), so retrying is
    // safe.
    retry: true,
  },
  async (event) => {
    const after = event.data?.after;
    if (!after?.exists) return; // deleted — nothing to validate

    const data = after.data() ?? {};
    const amount = toNumber(data.amount);
    const splitAmounts = numberMap(data.splitAmounts);
    const participants = Array.isArray(data.participants)
      ? (data.participants as unknown[]).filter((x): x is string => typeof x === 'string')
      : [];

    // Avoid an infinite loop: our own flag-write re-triggers this function.
    const alreadyFlagged = data.integrityFlagged === true;

    let reason: string | undefined;

    if (amount === undefined || amount <= 0) {
      reason = 'amount missing or non-positive';
    } else if (Object.keys(splitAmounts).length === 0) {
      reason = 'no split shares';
    } else {
      // Every share must be non-negative.
      const negative = Object.entries(splitAmounts).find(([, v]) => v < -0.0001);
      if (negative) {
        reason = `negative share for ${negative[0]}`;
      } else {
        // Shares must sum to the amount within a rounding penny.
        const sum = Object.values(splitAmounts).reduce((a, b) => a + b, 0);
        if (Math.abs(sum - amount) > PENNY) {
          reason = `shares (${sum.toFixed(2)}) do not reconcile with amount (${amount.toFixed(2)})`;
        } else {
          // Every share-holder must be a listed participant.
          const orphan = Object.keys(splitAmounts).find((uid) => !participants.includes(uid));
          if (orphan) reason = `share for non-participant ${orphan}`;
        }
      }
    }

    const db = getFirestore();
    const ref = db.doc(`splitExpenses/${event.params.expenseId}`);

    if (reason) {
      if (alreadyFlagged) return; // already flagged with the same problem
      console.warn(
        `[integrity] flagging splitExpense ${event.params.expenseId}: ${reason}`
      );
      await ref.set(
        { integrityFlagged: true, integrityReason: reason },
        { merge: true }
      );
    } else if (alreadyFlagged) {
      // A previously bad doc was corrected (e.g. edited) — clear the flag.
      console.log(`[integrity] clearing flag on splitExpense ${event.params.expenseId}`);
      await ref.set(
        { integrityFlagged: false, integrityReason: null },
        { merge: true }
      );
    }
  }
);

// MARK: - Deleted-group ledger cascade
//
// A group's expenses and settlements are queried per-user (participants /
// fromUid / toUid), so they keep flowing into every member's ledger even
// after the group document itself is deleted. Those orphans are what
// resurrect "phantom" balances: docs from a settled, simplified, deleted
// trip get re-read as open pairwise debts, label themselves "Deleted
// group", and can't be settled into a group that no longer exists.
//
// This trigger is the server-side cascade: group doc gone → its ledger goes
// with it, in batches, for every member at once.
//
// ---------------------------------------------------------------------------
// WHY THE BALANCE IS RE-CHECKED HERE
//
// This used to delete unconditionally, on the strength of one assumption:
// "the client only allows deleting a SETTLED group, so its ledger nets to
// zero — deleting the docs destroys no live debt."
//
// That check lives only in the app. The rule guarding the group document is
// `allow delete: if request.auth.uid == resource.data.createdBy` — no balance
// condition — so anyone holding an ID token can DELETE the group directly and
// this cascade fires regardless of what anyone owes. A group's creator could
// therefore erase an unsettled ledger: every expense and payment in it, docs
// authored by OTHER members recording money owed to them, gone, with no
// consent and no recovery. "Creator" and "the person who owes the money" are
// very often the same person.
//
// So the assumption is now VERIFIED rather than trusted. This recomputes the
// group's balances with the same math the app uses (SplitViewModel's
// `pairwiseLedger` / `isGroupSettled`, mirrored below) and branches:
//
//   settled   → delete, exactly as before. The common path is unchanged.
//   unsettled → PRESERVE. The docs are unlinked from the group (groupId
//               removed, provenance recorded) instead of destroyed, so the
//               debt survives as a plain pairwise balance between the two
//               people involved.
//
// Preserving reintroduces a little of the phantom-balance shape this cascade
// was written to remove — but only for a group that someone deleted while
// money was still owed, which the app itself refuses to do. In that case a
// slightly untidy ledger is strictly better than a destroyed one.
//
// Every ambiguity resolves toward preserving: an unreadable group doc, a
// ledger too large to scan, a scan that fails. Deleting is the irreversible
// branch, so it is only taken on positive evidence that nothing is owed.
// ---------------------------------------------------------------------------

/** Refuse to judge a ledger bigger than this — preserve instead. */
const MAX_LEDGER_SCAN_DOCS = 20000;

/** Safety valve on the drain loops, which would otherwise be `for(;;)`. */
const MAX_DRAIN_PASSES = 200;

const LEDGER_PAGE_SIZE = 500;
const LEDGER_BATCH_SIZE = 400;
const LEDGER_COLLECTIONS = ['splitExpenses', 'settlements'] as const;

/**
 * Server-only audit trail of cascade verdicts, keyed by the deleted group id.
 * Written by the Admin SDK; no client rule grants access, so it is
 * unreadable and unwritable from any app. Retries replay the verdict stored
 * here rather than re-judging a partially mutated ledger.
 */
const CASCADE_DECISIONS = 'ledgerCascadeDecisions';

interface LedgerScan {
  nets: LedgerNets;
  docCount: number;
  /** True when the ledger was too large to scan — treat as unsettled. */
  tooLarge: boolean;
}

function text(value: unknown): string {
  return typeof value === 'string' ? value : '';
}

/** Page through the group's whole ledger, accumulating pairwise balances. */
async function scanGroupLedger(groupId: string): Promise<LedgerScan> {
  const db = getFirestore();
  const nets = createLedgerNets();
  let docCount = 0;

  for (const collection of LEDGER_COLLECTIONS) {
    let cursor: FirebaseFirestore.QueryDocumentSnapshot | undefined;
    for (;;) {
      let query = db
        .collection(collection)
        .where('groupId', '==', groupId)
        .orderBy(FieldPath.documentId())
        .limit(LEDGER_PAGE_SIZE);
      if (cursor) query = query.startAfter(cursor);

      const snapshot = await query.get();
      if (snapshot.empty) break;

      for (const doc of snapshot.docs) {
        const data = doc.data() as Record<string, unknown>;
        if (collection === 'splitExpenses') {
          applyExpenseToNets(nets, data);
        } else {
          applySettlementToNets(nets, data);
        }
      }

      docCount += snapshot.size;
      if (docCount > MAX_LEDGER_SCAN_DOCS) {
        return { nets, docCount, tooLarge: true };
      }

      cursor = snapshot.docs[snapshot.docs.length - 1];
      if (snapshot.size < LEDGER_PAGE_SIZE) break;
    }
  }

  return { nets, docCount, tooLarge: false };
}

/** Delete every ledger doc in the group. Only for a verified-settled group. */
async function deleteGroupLedger(groupId: string): Promise<number> {
  const db = getFirestore();
  let deleted = 0;

  for (const collection of LEDGER_COLLECTIONS) {
    // Loop until empty: one group can hold more docs than a single batch's
    // 500-write limit. Each pass removes what it read, so the query shrinks.
    for (let pass = 0; pass < MAX_DRAIN_PASSES; pass += 1) {
      const snapshot = await db
        .collection(collection)
        .where('groupId', '==', groupId)
        .limit(LEDGER_BATCH_SIZE)
        .get();
      if (snapshot.empty) break;

      const batch = db.batch();
      snapshot.docs.forEach((doc) => batch.delete(doc.ref));
      await batch.commit();
      deleted += snapshot.size;
    }
  }

  return deleted;
}

/**
 * Unlink the ledger from its deleted group WITHOUT destroying it.
 *
 * Removing `groupId` is what does the work: the app reads these docs by
 * `participants` / `fromUid` / `toUid` regardless, so with no group to belong
 * to they simply become ordinary pairwise balances between the people
 * involved — which is exactly what the money still is. The provenance fields
 * are breadcrumbs for support, not something the app needs to read.
 *
 * The drain loop terminates for the same reason the delete loop does: each
 * pass clears `groupId`, so those docs stop matching the query.
 */
async function preserveGroupLedger(groupId: string, groupName: string): Promise<number> {
  const db = getFirestore();
  let preserved = 0;

  for (const collection of LEDGER_COLLECTIONS) {
    for (let pass = 0; pass < MAX_DRAIN_PASSES; pass += 1) {
      const snapshot = await db
        .collection(collection)
        .where('groupId', '==', groupId)
        .limit(LEDGER_BATCH_SIZE)
        .get();
      if (snapshot.empty) break;

      const batch = db.batch();
      for (const doc of snapshot.docs) {
        batch.set(
          doc.ref,
          {
            groupId: FieldValue.delete(),
            orphanedFromGroupId: groupId,
            ...(groupName ? { orphanedFromGroupName: groupName } : {}),
            orphanedAt: FieldValue.serverTimestamp(),
            updatedAt: FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
      }
      await batch.commit();
      preserved += snapshot.size;
    }
  }

  return preserved;
}

export const cleanupDeletedGroupLedger = onDocumentDeleted(
  {
    document: 'splitGroups/{groupId}',
    region: 'us-central1',
    retry: true,
  },
  async (event) => {
    const groupId = String(event.params.groupId ?? '');
    if (!groupId) return;

    // The deleted document as it was — the only place left to learn the
    // roster and whether the group simplified debts.
    const group = (event.data?.data() ?? {}) as Record<string, unknown>;
    const memberUids = Array.isArray(group.memberUids)
      ? (group.memberUids as unknown[]).filter((x): x is string => typeof x === 'string')
      : [];
    const simplifyDebts = group.simplifyDebts === true;
    const groupName = text(group.name);

    const db = getFirestore();
    const decisionRef = db.doc(`${CASCADE_DECISIONS}/${groupId}`);

    // ------------------------------------------------------------------
    // DECIDE ONCE, THEN ACT. This function is `retry: true` and its two
    // action paths are not atomic — `deleteGroupLedger` drains
    // splitExpenses BEFORE settlements. If it died in between and the retry
    // re-scanned, it would see settlements with no offsetting expenses: a
    // ledger that now reads as UNSETTLED. The retry would then take the
    // *preserve* branch and orphan those settlements as standalone pairwise
    // credits — phantom balances, the exact bug this cascade exists to
    // prevent, manufactured by its own retry.
    //
    // So the verdict is recorded before anything is mutated, and every
    // subsequent attempt replays that verdict instead of re-deriving it from
    // a half-mutated ledger. The scan only ever runs against an untouched
    // one.
    // ------------------------------------------------------------------
    const existing = await decisionRef.get();
    let decision: 'delete' | 'preserve';
    let reason: string;

    if (existing.exists && typeof existing.data()?.decision === 'string') {
      decision = existing.data()!.decision === 'delete' ? 'delete' : 'preserve';
      reason = String(existing.data()?.reason ?? 'replayed');
      console.log(
        `[integrity] group ${groupId} — replaying recorded decision "${decision}" (${reason})`
      );
    } else {
      const scan = await scanGroupLedger(groupId);
      if (scan.docCount === 0) {
        console.log(`[integrity] group ${groupId} deleted — no ledger docs to clean up`);
        return;
      }

      // No roster means no way to reproduce the app's judgement (the deleted
      // doc was unreadable or malformed). Preserve rather than guess.
      const canJudge = memberUids.length > 0 && !scan.tooLarge;
      const settled = canJudge && ledgerIsSettled(scan.nets, memberUids, simplifyDebts);

      decision = settled ? 'delete' : 'preserve';
      reason = scan.tooLarge
        ? 'ledger-too-large'
        : !canJudge
          ? 'roster-unavailable'
          : settled
            ? 'verified-settled'
            : 'open-balances';

      await decisionRef.set({
        decision,
        reason,
        groupName,
        simplifyDebts,
        memberUids,
        docCount: scan.docCount,
        decidedAt: FieldValue.serverTimestamp(),
      });
    }

    if (decision === 'delete') {
      const deleted = await deleteGroupLedger(groupId);
      await decisionRef.set(
        { completedAt: FieldValue.serverTimestamp(), affectedDocs: deleted },
        { merge: true }
      );
      console.log(
        `[integrity] group ${groupId} deleted and SETTLED — cascaded ${deleted} ledger doc(s)`
      );
      return;
    }

    const preserved = await preserveGroupLedger(groupId, groupName);
    await decisionRef.set(
      { completedAt: FieldValue.serverTimestamp(), affectedDocs: preserved },
      { merge: true }
    );
    console.warn(
      `[integrity] group ${groupId} deleted while UNSETTLED ` +
        `(reason=${reason}, simplify=${simplifyDebts}) — ` +
        `preserved ${preserved} ledger doc(s) as pairwise balances instead of deleting them`
    );
  }
);
