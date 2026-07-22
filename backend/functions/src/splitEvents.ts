import { getFirestore, FieldValue } from 'firebase-admin/firestore';
import {
  onDocumentDeleted,
  onDocumentUpdated,
} from 'firebase-functions/v2/firestore';
import {
  PushNotificationPayload,
  runNotificationFanOut,
  sendNotificationToUser,
} from './utils/pushNotifications';

// ---------------------------------------------------------------------------
// Split change receipts
//
// Immutable, SERVER-authored events for anything that rewrites group money:
// an expense edited, an expense deleted, a group closed/reopened. Clients can
// only read them (see firestore.rules) — the timeline's amendment slips are
// tamper-proof because the trigger, not the editor's device, writes them.
//
// Event shape (collection: splitEvents):
//   type: 'expense_edited' | 'expense_deleted' | 'group_closed' | 'group_reopened'
//   groupId, expenseId?, actorUid, title,
//   beforeAmount?, afterAmount?, currency,
//   shareDeltas: { uid: number }   // per-viewer "your share +75"
//   participants: [uid]            // read authorization
//   createdAt (server timestamp)
// ---------------------------------------------------------------------------

type Data = Record<string, unknown>;

const str = (value: unknown): string | undefined =>
  typeof value === 'string' && value.length > 0 ? value : undefined;
const num = (value: unknown): number | undefined =>
  typeof value === 'number' && Number.isFinite(value) ? value : undefined;
const numMap = (value: unknown): Record<string, number> => {
  if (typeof value !== 'object' || value === null) return {};
  const out: Record<string, number> = {};
  for (const [key, raw] of Object.entries(value as Record<string, unknown>)) {
    const parsed = num(raw);
    if (parsed !== undefined) out[key] = parsed;
  }
  return out;
};
const strArray = (value: unknown): string[] =>
  Array.isArray(value) ? value.filter((item): item is string => typeof item === 'string') : [];

async function displayName(uid: string): Promise<string> {
  try {
    const snap = await getFirestore().collection('users').doc(uid).get();
    const name = str(snap.data()?.displayName);
    return name ?? 'Someone';
  } catch {
    return 'Someone';
  }
}

async function writeEvent(event: Data): Promise<void> {
  await getFirestore().collection('splitEvents').add({
    ...event,
    createdAt: FieldValue.serverTimestamp(),
  });
}

/** Per-member share movement between two versions of an expense. */
function shareDeltas(before: Data, after: Data): Record<string, number> {
  const beforeShares = numMap(before.splitAmounts);
  const afterShares = numMap(after.splitAmounts);
  const uids = new Set([...Object.keys(beforeShares), ...Object.keys(afterShares)]);
  const deltas: Record<string, number> = {};
  for (const uid of uids) {
    const delta = (afterShares[uid] ?? 0) - (beforeShares[uid] ?? 0);
    if (Math.abs(delta) >= 0.005) deltas[uid] = Math.round(delta * 100) / 100;
  }
  return deltas;
}

export const recordSplitExpenseEdited = onDocumentUpdated(
  { document: 'splitExpenses/{expenseId}', region: 'us-central1' },
  async (firestoreEvent) => {
    const before = firestoreEvent.data?.before.data() as Data | undefined;
    const after = firestoreEvent.data?.after.data() as Data | undefined;
    if (!before || !after) return;

    const beforeAmount = num(before.amount) ?? 0;
    const afterAmount = num(after.amount) ?? 0;
    const beforeTitle = str(before.description) ?? '';
    const afterTitle = str(after.description) ?? '';
    const deltas = shareDeltas(before, after);

    // Only money-meaningful edits earn a receipt (renames alone stay quiet
    // in the ledger but still annotate the slip title).
    const amountChanged = Math.abs(afterAmount - beforeAmount) >= 0.005;
    const sharesChanged = Object.keys(deltas).length > 0;
    if (!amountChanged && !sharesChanged && beforeTitle === afterTitle) return;

    const actorUid = str(after.createdBy) ?? '';
    const participants = [...new Set([...strArray(before.participants), ...strArray(after.participants)])];
    const currency = str(after.currency) ?? 'USD';

    await writeEvent({
      type: 'expense_edited',
      groupId: str(after.groupId) ?? null,
      expenseId: firestoreEvent.params.expenseId,
      actorUid,
      title: afterTitle || 'Shared bill',
      previousTitle: beforeTitle !== afterTitle ? beforeTitle : null,
      beforeAmount,
      afterAmount,
      currency,
      shareDeltas: deltas,
      participants,
    });

    // Tell the other participants their money moved.
    if (amountChanged || sharesChanged) {
      const actorName = await displayName(actorUid);
      await runNotificationFanOut(
        'split-expense-edited',
        participants
          .filter((uid) => uid && uid !== actorUid)
          .map((uid) => () => {
            const delta = deltas[uid];
            const deltaText = delta
              ? delta > 0
                ? ` Your share increased by ${currency} ${Math.abs(delta).toFixed(2)}.`
                : ` Your share decreased by ${currency} ${Math.abs(delta).toFixed(2)}.`
              : '';
            const payload: PushNotificationPayload = {
              title: 'Split updated',
              body: `${actorName} changed ${afterTitle || 'a shared bill'} from ${currency} ${beforeAmount.toFixed(2)} to ${currency} ${afterAmount.toFixed(2)}.${deltaText}`,
              type: 'split_expense_updated',
              data: {
                expenseId: firestoreEvent.params.expenseId,
                groupId: str(after.groupId) ?? '',
              },
            };
            return sendNotificationToUser(uid, payload);
          })
      );
    }
  }
);

export const recordSplitExpenseDeleted = onDocumentDeleted(
  { document: 'splitExpenses/{expenseId}', region: 'us-central1' },
  async (firestoreEvent) => {
    const before = firestoreEvent.data?.data() as Data | undefined;
    if (!before) return;

    // Group-teardown cascade: when the group doc is gone, this delete is
    // part of `cleanupDeletedGroupLedger` — the group deletion was already
    // announced once. Per-bill receipts for a hundred cascaded docs would
    // be noise about a room that no longer exists.
    const cascadeGroupId = str(before.groupId);
    if (cascadeGroupId) {
      const group = await getFirestore().doc(`splitGroups/${cascadeGroupId}`).get();
      if (!group.exists) return;
    }

    const shares = numMap(before.splitAmounts);
    const deltas: Record<string, number> = {};
    for (const [uid, share] of Object.entries(shares)) {
      if (share >= 0.005) deltas[uid] = -Math.round(share * 100) / 100;
    }

    await writeEvent({
      type: 'expense_deleted',
      groupId: str(before.groupId) ?? null,
      expenseId: firestoreEvent.params.expenseId,
      actorUid: str(before.createdBy) ?? '',
      title: str(before.description) ?? 'Shared bill',
      beforeAmount: num(before.amount) ?? 0,
      afterAmount: null,
      currency: str(before.currency) ?? 'USD',
      shareDeltas: deltas,
      participants: strArray(before.participants),
    });
  }
);

export const recordSplitGroupClosed = onDocumentUpdated(
  { document: 'splitGroups/{groupId}', region: 'us-central1' },
  async (firestoreEvent) => {
    const before = firestoreEvent.data?.before.data() as Data | undefined;
    const after = firestoreEvent.data?.after.data() as Data | undefined;
    if (!before || !after) return;

    const beforeStatus = str(before.status) ?? 'active';
    const afterStatus = str(after.status) ?? 'active';
    if (beforeStatus === afterStatus) return;

    await writeEvent({
      type: afterStatus === 'closed' ? 'group_closed' : 'group_reopened',
      groupId: firestoreEvent.params.groupId,
      expenseId: null,
      actorUid: str(after.closedBy) ?? str(after.createdBy) ?? '',
      title: str(after.name) ?? 'Group',
      beforeAmount: null,
      afterAmount: null,
      currency: str(after.currency) ?? 'USD',
      shareDeltas: {},
      participants: strArray(after.memberUids),
    });
  }
);
