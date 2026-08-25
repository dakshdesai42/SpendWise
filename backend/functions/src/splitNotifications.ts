import { getFirestore } from 'firebase-admin/firestore';
import {
  onDocumentCreated,
  onDocumentDeleted,
  onDocumentUpdated,
} from 'firebase-functions/v2/firestore';
import {
  PushNotificationPayload,
  runNotificationFanOut,
  sendNotificationToUser,
} from './utils/pushNotifications';
import { storedSplitExpensePassesMoneyValidation } from './utils/splitExpenseWrite';

type Data = Record<string, unknown>;

const splitDestination = 'split';
const splitDeepLink = 'spendwise://split';
const splitTypesWithoutAccessibleGroup = new Set([
  'split_group_deleted',
  'split_group_member_removed',
]);

export const notifySplitFriendRequestCreated = onDocumentCreated(
  {
    document: 'users/{recipientId}/friends/{senderId}',
    region: 'us-central1',
  },
  async (event) => {
    const data = event.data?.data() as Data | undefined;
    const recipientId = String(event.params.recipientId ?? '');
    const senderId = String(event.params.senderId ?? '');
    if (!recipientId || !senderId || recipientId === senderId || data?.status !== 'incoming') {
      return;
    }

    const sender = await profile(senderId);
    await sendSplitNotification(recipientId, {
      title: 'New Split friend request',
      body: `${sender.displayName} wants to split expenses with you.`,
      type: 'split_friend_request',
      data: {
        senderUid: senderId,
      },
    });
  }
);

export const notifySplitFriendRequestAccepted = onDocumentUpdated(
  {
    document: 'users/{requesterId}/friends/{accepterId}',
    region: 'us-central1',
  },
  async (event) => {
    const before = event.data?.before.data() as Data | undefined;
    const after = event.data?.after.data() as Data | undefined;
    const requesterId = String(event.params.requesterId ?? '');
    const accepterId = String(event.params.accepterId ?? '');
    if (
      !requesterId ||
      !accepterId ||
      requesterId === accepterId ||
      before?.status !== 'outgoing' ||
      after?.status !== 'accepted'
    ) {
      return;
    }

    const accepter = await profile(accepterId);
    await sendSplitNotification(requesterId, {
      title: 'Friend request accepted',
      body: `${accepter.displayName} is now your Split friend.`,
      type: 'split_friend_accepted',
      data: {
        friendUid: accepterId,
      },
    });
  }
);

export const notifySplitExpenseCreated = onDocumentCreated(
  {
    document: 'splitExpenses/{expenseId}',
    region: 'us-central1',
  },
  async (event) => {
    const data = event.data?.data() as Data | undefined;
    const expenseId = String(event.params.expenseId ?? '');
    if (!data || !expenseId) {
      return;
    }
    // Never notify from a malformed money vector. The normal write route
    // validates before commit; this guard also covers a future/internal Admin
    // writer, which bypasses rules and could otherwise reintroduce the old
    // trigger race.
    if (!storedSplitExpensePassesMoneyValidation(data)) {
      console.warn(`[split] notification suppressed for invalid expense=${expenseId}`);
      return;
    }

    const participants = stringArray(data.participants);
    const createdBy = stringValue(data.createdBy);
    const paidBy = stringValue(data.paidBy);
    const description = stringValue(data.description) ?? 'a shared expense';
    const currency = stringValue(data.currency) ?? 'USD';
    const amount = numberValue(data.amount) ?? 0;
    const splitAmounts = numberMap(data.splitAmounts);
    const groupId = stringValue(data.groupId);
    const recipients = unique(participants).filter((uid) => uid && uid !== createdBy);
    // Counts only — never log the amount or the participant uids. Financial
    // values and the social graph don't belong in Cloud Logging.
    console.log(
      `[split] notifySplitExpenseCreated fired expense=${expenseId} ` +
        `participants=${participants.length} recipients=${recipients.length}`
    );
    if (!createdBy || !paidBy || participants.length === 0 || amount <= 0) {
      console.log(`[split] notifySplitExpenseCreated bailed expense=${expenseId} (missing fields / invalid amount)`);
      return;
    }

    const [actor, payer, groupName] = await Promise.all([
      profile(createdBy),
      profile(paidBy),
      groupId ? splitGroupName(groupId) : Promise.resolve(undefined),
    ]);

    await runNotificationFanOut(
      'split-expense-created',
      unique(participants)
        .filter((uid) => uid && uid !== createdBy)
        .map((uid) => () => {
          const share = splitAmounts[uid] ?? 0;
          const title = groupName ? `${groupName}: new split` : 'New split expense';
          return sendSplitNotification(uid, {
            title,
            body: splitExpenseBody({
              actorName: actor.displayName,
              payerName: payer.displayName,
              recipientUid: uid,
              paidBy,
              description,
              share,
              amount,
              currency,
            }),
            type: 'split_expense_added',
            data: {
              expenseId,
              groupId,
              createdBy,
              paidBy,
              amount: amount.toFixed(2),
              currency,
            },
          });
        })
    );
  }
);

export const notifySplitExpenseDeleted = onDocumentDeleted(
  {
    document: 'splitExpenses/{expenseId}',
    region: 'us-central1',
  },
  async (event) => {
    const data = event.data?.data() as Data | undefined;
    const expenseId = String(event.params.expenseId ?? '');
    if (!data || !expenseId) {
      return;
    }

    const participants = stringArray(data.participants);
    const createdBy = stringValue(data.createdBy);
    const description = stringValue(data.description) ?? 'a split expense';
    const groupId = stringValue(data.groupId);
    if (!createdBy || participants.length === 0) {
      return;
    }

    // Group-teardown cascade: if the group doc is already gone, this delete
    // came from `cleanupDeletedGroupLedger`. Members got exactly one
    // "group was removed" push — don't follow it with one per bill.
    if (groupId) {
      const group = await getFirestore().collection('splitGroups').doc(groupId).get();
      if (!group.exists) {
        return;
      }
    }

    const [actor, groupName] = await Promise.all([
      profile(createdBy),
      groupId ? splitGroupName(groupId) : Promise.resolve(undefined),
    ]);

    await runNotificationFanOut(
      'split-expense-deleted',
      unique(participants)
        .filter((uid) => uid && uid !== createdBy)
        .map((uid) => () =>
          sendSplitNotification(uid, {
            title: groupName ? `${groupName}: split removed` : 'Split expense removed',
            body: `${actor.displayName} removed "${description}".`,
            type: 'split_expense_deleted',
            data: {
              expenseId,
              groupId,
              createdBy,
            },
          })
        )
    );
  }
);

export const notifySplitSettlementCreated = onDocumentCreated(
  {
    document: 'settlements/{settlementId}',
    region: 'us-central1',
  },
  async (event) => {
    const data = event.data?.data() as Data | undefined;
    const settlementId = String(event.params.settlementId ?? '');
    if (!data || !settlementId) {
      return;
    }

    const fromUid = stringValue(data.fromUid);
    const toUid = stringValue(data.toUid);
    const createdBy = stringValue(data.createdBy);
    const amount = numberValue(data.amount) ?? 0;
    const currency = stringValue(data.currency) ?? 'USD';
    const groupId = stringValue(data.groupId);
    if (!fromUid || !toUid || !createdBy || fromUid === toUid || amount <= 0) {
      return;
    }

    const recipientId = createdBy === fromUid ? toUid : fromUid;
    if (recipientId === createdBy) {
      return;
    }

    const [fromUser, toUser, groupName] = await Promise.all([
      profile(fromUid),
      profile(toUid),
      groupId ? splitGroupName(groupId) : Promise.resolve(undefined),
    ]);

    await sendSplitNotification(recipientId, {
      title: groupName ? `${groupName}: payment recorded` : 'Split payment recorded',
      body:
        createdBy === fromUid
          ? `${fromUser.displayName} paid you ${formatMoney(amount, currency)}.`
          : `${toUser.displayName} recorded your ${formatMoney(amount, currency)} payment.`,
      type: 'split_settlement_recorded',
      data: {
        settlementId,
        groupId,
        fromUid,
        toUid,
        amount: amount.toFixed(2),
        currency,
      },
    });
  }
);

export const notifySplitGroupCreated = onDocumentCreated(
  {
    document: 'splitGroups/{groupId}',
    region: 'us-central1',
  },
  async (event) => {
    const data = event.data?.data() as Data | undefined;
    const groupId = String(event.params.groupId ?? '');
    if (!data || !groupId) {
      return;
    }

    const createdBy = stringValue(data.createdBy);
    const memberUids = stringArray(data.memberUids);
    const groupName = stringValue(data.name) ?? 'Split group';
    if (!createdBy || memberUids.length === 0) {
      return;
    }

    const creator = await profile(createdBy);
    await runNotificationFanOut(
      'split-group-created',
      unique(memberUids)
        .filter((uid) => uid && uid !== createdBy)
        .map((uid) => () =>
          sendSplitNotification(uid, {
            title: `Added to ${groupName}`,
            body: `${creator.displayName} added you to a Split group with ${memberUids.length} members.`,
            type: 'split_group_created',
            data: {
              groupId,
              createdBy,
            },
          })
        )
    );
  }
);

export const notifySplitGroupDeleted = onDocumentDeleted(
  {
    document: 'splitGroups/{groupId}',
    region: 'us-central1',
  },
  async (event) => {
    const data = event.data?.data() as Data | undefined;
    const groupId = String(event.params.groupId ?? '');
    if (!data || !groupId) {
      return;
    }

    const createdBy = stringValue(data.createdBy);
    const memberUids = stringArray(data.memberUids);
    const groupName = stringValue(data.name) ?? 'Split group';
    if (!createdBy || memberUids.length === 0) {
      return;
    }

    const creator = await profile(createdBy);
    await runNotificationFanOut(
      'split-group-deleted',
      unique(memberUids)
        .filter((uid) => uid && uid !== createdBy)
        .map((uid) => () =>
          sendSplitNotification(uid, {
            title: `${groupName} was removed`,
            body: `${creator.displayName} deleted the Split group.`,
            type: 'split_group_deleted',
            data: {
              groupId,
              createdBy,
            },
          })
        )
    );
  }
);

export const notifySplitGroupMembersChanged = onDocumentUpdated(
  {
    document: 'splitGroups/{groupId}',
    region: 'us-central1',
  },
  async (event) => {
    const before = event.data?.before.data() as Data | undefined;
    const after = event.data?.after.data() as Data | undefined;
    const groupId = String(event.params.groupId ?? '');
    if (!before || !after || !groupId) {
      return;
    }

    // Roster edits are owner-only, so the creator is the actor for every
    // change here. createdBy is preserved across merge-updates.
    const actorUid = stringValue(after.createdBy);
    const groupName = stringValue(after.name) ?? 'Split group';
    const beforeName = stringValue(before.name);

    const beforeMembers = new Set(stringArray(before.memberUids));
    const afterMembers = new Set(stringArray(after.memberUids));
    const addedMembers = [...afterMembers].filter((uid) => !beforeMembers.has(uid));
    const removedMembers = [...beforeMembers].filter((uid) => !afterMembers.has(uid));

    const actor = actorUid ? await profile(actorUid) : { displayName: 'Someone' };
    const tasks: Array<() => Promise<unknown>> = [];

    for (const uid of unique(addedMembers)) {
      if (!uid || uid === actorUid) {
        continue;
      }
      tasks.push(() =>
        sendSplitNotification(uid, {
          title: `Added to ${groupName}`,
          body: `${actor.displayName} added you to "${groupName}".`,
          type: 'split_group_member_added',
          data: {
            groupId,
            createdBy: actorUid ?? '',
          },
        })
      );
    }

    for (const uid of unique(removedMembers)) {
      if (!uid || uid === actorUid) {
        continue;
      }
      tasks.push(() =>
        sendSplitNotification(uid, {
          title: `Removed from ${groupName}`,
          body: `${actor.displayName} removed you from "${groupName}".`,
          type: 'split_group_member_removed',
          data: {
            groupId,
            createdBy: actorUid ?? '',
          },
        })
      );
    }

    // Only announce a rename when the roster is otherwise unchanged, so members
    // who were just added/removed don't get a second, redundant ping.
    if (
      addedMembers.length === 0 &&
      removedMembers.length === 0 &&
      beforeName &&
      beforeName !== groupName
    ) {
      for (const uid of unique(stringArray(after.memberUids))) {
        if (!uid || uid === actorUid) {
          continue;
        }
        tasks.push(() =>
          sendSplitNotification(uid, {
            title: 'Group renamed',
            body: `${actor.displayName} renamed "${beforeName}" to "${groupName}".`,
            type: 'split_group_renamed',
            data: {
              groupId,
              createdBy: actorUid ?? '',
            },
          })
        );
      }
    }

    await runNotificationFanOut('split-group-members-changed', tasks);
  }
);

async function sendSplitNotification(
  userId: string,
  payload: Omit<PushNotificationPayload, 'destination' | 'deepLink'>
): Promise<void> {
  const groupId = typeof payload.data?.groupId === 'string'
    ? payload.data.groupId.trim()
    : '';
  const opensGroup = groupId.length > 0 && !splitTypesWithoutAccessibleGroup.has(payload.type);

  await sendNotificationToUser(userId, {
    ...payload,
    destination: opensGroup ? `group:${groupId}` : splitDestination,
    deepLink: opensGroup
      ? `spendwise://group/${encodeURIComponent(groupId)}`
      : splitDeepLink,
  });
}

async function profile(uid: string): Promise<{ displayName: string }> {
  const snapshot = await getFirestore().collection('users').doc(uid).get();
  const data = snapshot.data() as Data | undefined;
  return {
    displayName: stringValue(data?.displayName) ?? stringValue(data?.email) ?? 'Someone',
  };
}

async function splitGroupName(groupId: string): Promise<string | undefined> {
  const snapshot = await getFirestore().collection('splitGroups').doc(groupId).get();
  const data = snapshot.data() as Data | undefined;
  return stringValue(data?.name);
}

function splitExpenseBody(input: {
  actorName: string;
  payerName: string;
  recipientUid: string;
  paidBy: string;
  description: string;
  share: number;
  amount: number;
  currency: string;
}): string {
  if (input.recipientUid === input.paidBy) {
    return `${input.actorName} added "${input.description}". You paid ${formatMoney(
      input.amount,
      input.currency
    )}.`;
  }
  if (input.share > 0) {
    return `${input.actorName} added "${input.description}". You owe ${input.payerName} ${formatMoney(
      input.share,
      input.currency
    )}.`;
  }
  return `${input.actorName} added "${input.description}" to Split.`;
}

function stringValue(value: unknown): string | undefined {
  return typeof value === 'string' && value.trim().length > 0 ? value.trim() : undefined;
}

function stringArray(value: unknown): string[] {
  return Array.isArray(value)
    ? value.filter((item): item is string => typeof item === 'string' && item.trim().length > 0)
    : [];
}

function numberValue(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined;
}

function numberMap(value: unknown): Record<string, number> {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return {};
  }

  return Object.fromEntries(
    Object.entries(value as Record<string, unknown>)
      .map(([key, rawValue]) => [key, numberValue(rawValue)] as const)
      .filter((entry): entry is [string, number] => typeof entry[1] === 'number')
  );
}

function unique(values: string[]): string[] {
  return Array.from(new Set(values));
}

function formatMoney(amount: number, currency: string): string {
  try {
    return new Intl.NumberFormat('en-US', {
      style: 'currency',
      currency,
      currencyDisplay: 'narrowSymbol',
      maximumFractionDigits: 2,
    }).format(amount);
  } catch {
    return `${currency} ${amount.toFixed(2)}`;
  }
}
