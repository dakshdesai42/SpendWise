import { initializeApp } from 'firebase-admin/app';
import { getFirestore, FieldValue, Timestamp } from 'firebase-admin/firestore';
import { onRequest } from 'firebase-functions/v2/https';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import app from './app';
import {
  buildQueuedNotificationData,
  canReceivePush,
  sendNotificationToDeviceDocs,
  sendNotificationToUser,
} from './utils/pushNotifications';
export { cleanupDeletedGroupLedger, validateSplitExpenseIntegrity } from './splitIntegrity';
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
    // Secrets are read from process.env at runtime.
    // For deployed functions: firebase functions:secrets:set PLAID_CLIENT_ID / PLAID_SECRET
    // For local emulator: set values in functions/.env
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
    const snapshot = await db
      .collectionGroup('notificationQueue')
      .where('status', '==', 'queued')
      .limit(100)
      .get();

    const dueDocs = snapshot.docs
      .filter((doc) => {
        const sendAt = doc.data().sendAt?.toDate?.() as Date | undefined;
        return sendAt ? sendAt <= now : true;
      })
      .sort((lhs, rhs) => {
        const left = lhs.data().sendAt?.toDate?.()?.getTime?.() ?? 0;
        const right = rhs.data().sendAt?.toDate?.()?.getTime?.() ?? 0;
        return left - right;
      });

    for (const doc of dueDocs) {
      const data = doc.data();
      const userId = doc.ref.parent.parent?.id ?? data.userId;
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
            errorMessage: result.tokenCount == 0 ? 'No active push devices registered.' : null,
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
    const snapshot = await db
      .collectionGroup('devices')
      .where('pushEnabled', '==', true)
      .get();

    for (const doc of snapshot.docs) {
      const device = doc.data();
      const userId = doc.ref.parent.parent?.id;
      if (!userId || !canReceivePush(device) || device.nudgesEnabled === false) {
        continue;
      }

      const timeZone = typeof device.timeZone === 'string' && device.timeZone.length > 0
        ? device.timeZone
        : 'UTC';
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
