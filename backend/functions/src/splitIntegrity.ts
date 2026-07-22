import { getFirestore } from 'firebase-admin/firestore';
import { onDocumentDeleted, onDocumentWritten } from 'firebase-functions/v2/firestore';

// MARK: - Split integrity guard
//
// Firestore rules can bound a single number, but they CANNOT sum a map — so
// the one monetary vector they can't close is `splitAmounts` that don't add
// up to `amount`. A forged client could write shares that total more or less
// than the bill and silently move another participant's debt.
//
// This trigger is the server-side backstop: on every splitExpenses write it
// recomputes, and if the shares don't reconcile with the amount (within a
// rounding penny), it FLAGS the doc (`integrityFlagged: true` +
// `integrityReason`). The app already ignores flagged docs in balance math,
// so a bad write can't poison anyone's ledger even if it slips past rules.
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
// The client only allows deleting a SETTLED group, so its ledger nets to
// zero — deleting the docs destroys no live debt. This trigger is the
// server-side cascade: group doc gone → its ledger goes with it, in
// batches, for every member at once.
export const cleanupDeletedGroupLedger = onDocumentDeleted(
  {
    document: 'splitGroups/{groupId}',
    region: 'us-central1',
  },
  async (event) => {
    const groupId = String(event.params.groupId ?? '');
    if (!groupId) return;

    const db = getFirestore();
    let deleted = 0;
    for (const collection of ['splitExpenses', 'settlements']) {
      // Loop until empty: one group can hold more docs than a single
      // batch's 500-write limit.
      for (;;) {
        const snapshot = await db
          .collection(collection)
          .where('groupId', '==', groupId)
          .limit(400)
          .get();
        if (snapshot.empty) break;
        const batch = db.batch();
        snapshot.docs.forEach((doc) => batch.delete(doc.ref));
        await batch.commit();
        deleted += snapshot.size;
      }
    }
    console.log(
      `[integrity] group ${groupId} deleted — cascaded ${deleted} ledger doc(s)`
    );
  }
);
