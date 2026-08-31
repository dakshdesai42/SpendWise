import { initializeApp } from 'firebase-admin/app';
import { FieldPath, FieldValue, getFirestore, Timestamp } from 'firebase-admin/firestore';
import { onRequest } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import app from './app';
import {
  buildQueuedNotificationData,
  canReceivePush,
  type PushSendResult,
  sendNotificationToDeviceDocs,
  sendNotificationToUser,
} from './utils/pushNotifications';
export { cleanupDeletedGroupLedger, validateSplitExpenseIntegrity } from './splitIntegrity';
export {
  guardSettlementDuplicates,
  // The counterpart. Without it a `suspected_duplicate` flag is permanent,
  // and deleting the copy chosen as canonical strands a real payment —
  // invisible in every app and excluded from every balance.
  unflagSettlementOnCanonicalDelete,
} from './splitLedgerGuard';
export { repairSplitLedger } from './repairSplitLedger';
export { plaidWebhook, syncRequestedPlaidConnection } from './plaidWebhook';
export {
  notifySplitExpenseCreated,
  notifySplitExpenseDeleted,
  notifySplitFriendRequestAccepted,
  notifySplitFriendRequestCreated,
  notifySplitGroupCreated,
  notifySplitGroupDeleted,
  notifySplitGroupMembersChanged,
  notifySplitSettlementCreated,
} from './splitNotifications';

initializeApp();

export const api = onRequest(
  {
    cors: true,
    region: 'us-central1',
    secrets: ['PLAID_CLIENT_ID', 'PLAID_SECRET'],
  },
  app
);

export const deliverQueuedPushNotifications = onSchedule(
  {
    schedule: 'every 5 minutes',
    region: 'us-central1',
    timeZone: 'UTC',
  },
  async () => {
    const db = getFirestore();
    const now = new Date();
    // FILTER AND ORDER IN THE QUERY, NOT AFTER IT.
    //
    // This used to take `limit(100)` on "status == queued" with no ordering,
    // then filter for `sendAt <= now` in memory. Firestore returns an
    // arbitrary 100 in index order, so once more than 100 documents sat in
    // the queue with FUTURE send times, a due notification could be absent
    // from that slice on every single run — starved indefinitely while the
    // job looked healthy.
    //
    // Ordering by sendAt and bounding it server-side means the 100 we fetch
    // are the 100 most overdue, so the oldest work always drains first.
    // Requires the (status ASC, sendAt ASC) composite index — see
    // firestore.indexes.json.
    const snapshot = await db
      .collectionGroup('notificationQueue')
      .where('status', '==', 'queued')
      .where('sendAt', '<=', Timestamp.fromDate(now))
      .orderBy('sendAt', 'asc')
      .limit(100)
      .get();

    const dueDocs = snapshot.docs;

    for (const doc of dueDocs) {
      const data = doc.data();
      // THE PATH IS THE ONLY AUTHORITY ON WHO THIS IS FOR. This used to fall
      // back to `data.userId`, a field the owning client can write. No rule
      // currently permits a top-level `notificationQueue` collection, so the
      // fallback was unreachable — but it is a push-spoofing primitive
      // (address a notification to an arbitrary uid) sitting one rule change
      // away from being live. The subcollection's parent document id is
      // structural and cannot be forged.
      const userId = doc.ref.parent.parent?.id;
      if (!userId) {
        await doc.ref.set(
          {
            status: 'failed',
            errorMessage: 'Missing userId on queued notification.',
            updatedAt: FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
        continue;
      }

      const claimed = await db.runTransaction(async (transaction) => {
        const fresh = await transaction.get(doc.ref);
        if (!fresh.exists || fresh.data()?.status !== 'queued') {
          return false;
        }
        transaction.set(
          doc.ref,
          {
            status: 'sending',
            sendingAt: FieldValue.serverTimestamp(),
            updatedAt: FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
        return true;
      });

      if (!claimed) {
        continue;
      }

      try {
        const result = await sendNotificationToUser(userId, {
          title: String(data.title ?? 'SpendWise'),
          body: String(data.body ?? ''),
          type: String(data.type ?? 'custom'),
          destination: typeof data.destination === 'string' ? data.destination : undefined,
          deepLink: typeof data.deepLink === 'string' ? data.deepLink : undefined,
          data: typeof data.data === 'object' && data.data !== null ? (data.data as Record<string, string>) : {},
        });

        await doc.ref.set(
          {
            status: result.successCount > 0 ? 'sent' : 'failed',
            sentAt: FieldValue.serverTimestamp(),
            deliveredCount: result.successCount,
            failedCount: result.failureCount,
            attemptedDeviceCount: result.tokenCount,
            errorMessage: pushDeliveryErrorMessage(result),
            updatedAt: FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
      } catch (error) {
        const message = error instanceof Error ? error.message : 'Unknown push delivery error.';
        await doc.ref.set(
          {
            status: 'failed',
            errorMessage: message,
            updatedAt: FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
      }
    }
  }
);

export const sendDailyInactivityNudges = onSchedule(
  {
    schedule: 'every 60 minutes',
    region: 'us-central1',
    timeZone: 'UTC',
  },
  async () => {
    const db = getFirestore();
    const now = new Date();

    // PAGE, DON'T SLURP. This was an unbounded collection-group read of every
    // push-enabled device in the system, executed once an hour, followed by a
    // per-device Firestore query — and then 23 runs out of 24 threw the whole
    // result away at the `hour !== 20` check below. At any real user count
    // that is both a cost sink and a function timeout waiting to happen, and
    // a timeout part-way through means an arbitrary subset of users silently
    // stops getting nudged.
    //
    // Cursor pagination bounds peak memory to one page and lets the job make
    // forward progress in slices. MAX_NUDGE_PAGES is a safety valve so this
    // can never become an unbounded loop.
    const NUDGE_PAGE_SIZE = 500;
    const MAX_NUDGE_PAGES = 200;

    let cursor: FirebaseFirestore.QueryDocumentSnapshot | undefined;
    const deviceDocs: FirebaseFirestore.QueryDocumentSnapshot[] = [];
    for (let page = 0; page < MAX_NUDGE_PAGES; page += 1) {
      let query = db
        .collectionGroup('devices')
        .where('pushEnabled', '==', true)
        .orderBy(FieldPath.documentId())
        .limit(NUDGE_PAGE_SIZE);
      if (cursor) query = query.startAfter(cursor);

      const page_ = await query.get();
      if (page_.empty) break;
      deviceDocs.push(...page_.docs);
      cursor = page_.docs[page_.docs.length - 1];
      if (page_.size < NUDGE_PAGE_SIZE) break;
    }

    for (const doc of deviceDocs) {
      const device = doc.data();
      const userId = doc.ref.parent.parent?.id;
      if (!userId || !canReceivePush(device) || device.nudgesEnabled === false) {
        continue;
      }

      const timeZone = validatedTimeZone(device.timeZone);
      const localParts = localDateParts(now, timeZone);
      if (localParts.hour !== 20) {
        continue;
      }
      if (device.lastNoExpenseNudgeDateKey === localParts.dateKey) {
        continue;
      }

      const { start, end } = zonedDayRange(localParts, timeZone);
      const expensesSnapshot = await db
        .collection('users')
        .doc(userId)
        .collection('expenses')
        .where('date', '>=', Timestamp.fromDate(start))
        .where('date', '<', Timestamp.fromDate(end))
        .limit(20)
        .get();

      const hasExpenseToday = expensesSnapshot.docs.some((expenseDoc) => {
        const type = expenseDoc.data().type;
        return type !== 'income';
      });

      if (hasExpenseToday) {
        continue;
      }

      const result = await sendNotificationToDeviceDocs([doc], {
        title: 'No expense added today',
        body: 'Log today’s spending to keep your budget and insights accurate.',
        type: 'inactivity_nudge',
        destination: 'add_expense',
        data: {
          localDate: localParts.dateKey,
        },
      });

      if (result.successCount > 0) {
        await doc.ref.set(
          {
            lastNoExpenseNudgeDateKey: localParts.dateKey,
            updatedAt: FieldValue.serverTimestamp(),
          },
          { merge: true }
        );
      }
    }
  }
);

function pushDeliveryErrorMessage(result: PushSendResult): string | null {
  if (result.successCount > 0) {
    return null;
  }
  if (result.skippedReason === 'muted-group') {
    return 'Notification skipped because this group is muted.';
  }
  if (result.tokenCount === 0) {
    return 'No active push devices registered.';
  }

  const code = result.failureCodes[0];
  switch (code) {
    case 'messaging/third-party-auth-error':
      return 'Apple push authentication failed. Replace the APNs key in Firebase.';
    case 'messaging/mismatched-credential':
      return 'The push token belongs to a different Firebase project.';
    case 'messaging/registration-token-not-registered':
      return 'The saved push token expired. Reopen SpendWise to register again.';
    case 'messaging/invalid-argument':
      return 'Firebase rejected the notification payload.';
    default:
      return code ? `Firebase delivery failed (${code}).` : 'Firebase could not deliver the notification.';
  }
}

function validatedTimeZone(value: unknown): string {
  const candidate = typeof value === 'string' && value.length > 0 ? value : 'UTC';
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: candidate }).format();
    return candidate;
  } catch {
    return 'UTC';
  }
}

function localDateParts(date: Date, timeZone: string): {
  year: number;
  month: number;
  day: number;
  hour: number;
  dateKey: string;
} {
  const formatter = new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    hour12: false,
  });

  const map = Object.fromEntries(
    formatter.formatToParts(date).map((part) => [part.type, part.value])
  );

  const year = Number(map.year);
  const month = Number(map.month);
  const day = Number(map.day);
  const hour = Number(map.hour);

  return {
    year,
    month,
    day,
    hour,
    dateKey: `${map.year}-${map.month}-${map.day}`,
  };
}

function zonedDayRange(
  parts: { year: number; month: number; day: number },
  timeZone: string
): { start: Date; end: Date } {
  const start = zonedTimeToUtc(parts.year, parts.month, parts.day, 0, 0, 0, timeZone);
  const end = zonedTimeToUtc(parts.year, parts.month, parts.day + 1, 0, 0, 0, timeZone);
  return { start, end };
}

function zonedTimeToUtc(
  year: number,
  month: number,
  day: number,
  hour: number,
  minute: number,
  second: number,
  timeZone: string
): Date {
  const utcGuess = new Date(Date.UTC(year, month - 1, day, hour, minute, second));
  const offset = timeZoneOffsetMilliseconds(utcGuess, timeZone);
  return new Date(utcGuess.getTime() - offset);
}

function timeZoneOffsetMilliseconds(date: Date, timeZone: string): number {
  const formatter = new Intl.DateTimeFormat('en-US', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hour12: false,
  });

  const map = Object.fromEntries(
    formatter.formatToParts(date).map((part) => [part.type, part.value])
  );
  const asUTC = Date.UTC(
    Number(map.year),
    Number(map.month) - 1,
    Number(map.day),
    Number(map.hour),
    Number(map.minute),
    Number(map.second)
  );

  return asUTC - date.getTime();
}

export * from './splitEvents';
