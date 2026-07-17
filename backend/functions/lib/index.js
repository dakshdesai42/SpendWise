"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
exports.sendDailyInactivityNudges = exports.deliverQueuedPushNotifications = exports.api = exports.notifySplitSettlementCreated = exports.notifySplitGroupMembersChanged = exports.notifySplitGroupDeleted = exports.notifySplitGroupCreated = exports.notifySplitFriendRequestCreated = exports.notifySplitFriendRequestAccepted = exports.notifySplitExpenseDeleted = exports.notifySplitExpenseCreated = void 0;
const app_1 = require("firebase-admin/app");
const firestore_1 = require("firebase-admin/firestore");
const https_1 = require("firebase-functions/v2/https");
const scheduler_1 = require("firebase-functions/v2/scheduler");
const app_2 = __importDefault(require("./app"));
const pushNotifications_1 = require("./utils/pushNotifications");
var splitNotifications_1 = require("./splitNotifications");
Object.defineProperty(exports, "notifySplitExpenseCreated", { enumerable: true, get: function () { return splitNotifications_1.notifySplitExpenseCreated; } });
Object.defineProperty(exports, "notifySplitExpenseDeleted", { enumerable: true, get: function () { return splitNotifications_1.notifySplitExpenseDeleted; } });
Object.defineProperty(exports, "notifySplitFriendRequestAccepted", { enumerable: true, get: function () { return splitNotifications_1.notifySplitFriendRequestAccepted; } });
Object.defineProperty(exports, "notifySplitFriendRequestCreated", { enumerable: true, get: function () { return splitNotifications_1.notifySplitFriendRequestCreated; } });
Object.defineProperty(exports, "notifySplitGroupCreated", { enumerable: true, get: function () { return splitNotifications_1.notifySplitGroupCreated; } });
Object.defineProperty(exports, "notifySplitGroupDeleted", { enumerable: true, get: function () { return splitNotifications_1.notifySplitGroupDeleted; } });
Object.defineProperty(exports, "notifySplitGroupMembersChanged", { enumerable: true, get: function () { return splitNotifications_1.notifySplitGroupMembersChanged; } });
Object.defineProperty(exports, "notifySplitSettlementCreated", { enumerable: true, get: function () { return splitNotifications_1.notifySplitSettlementCreated; } });
(0, app_1.initializeApp)();
exports.api = (0, https_1.onRequest)({
    cors: true,
    region: 'us-central1',
    // Secrets are read from process.env at runtime.
    // For deployed functions: firebase functions:secrets:set PLAID_CLIENT_ID / PLAID_SECRET
    // For local emulator: set values in functions/.env
}, app_2.default);
exports.deliverQueuedPushNotifications = (0, scheduler_1.onSchedule)({
    schedule: 'every 5 minutes',
    region: 'us-central1',
    timeZone: 'UTC',
}, async () => {
    const db = (0, firestore_1.getFirestore)();
    const now = new Date();
    const snapshot = await db
        .collectionGroup('notificationQueue')
        .where('status', '==', 'queued')
        .limit(100)
        .get();
    const dueDocs = snapshot.docs
        .filter((doc) => {
        const sendAt = doc.data().sendAt?.toDate?.();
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
            await doc.ref.set({
                status: 'failed',
                errorMessage: 'Missing userId on queued notification.',
                updatedAt: firestore_1.FieldValue.serverTimestamp(),
            }, { merge: true });
            continue;
        }
        const claimed = await db.runTransaction(async (transaction) => {
            const fresh = await transaction.get(doc.ref);
            if (!fresh.exists || fresh.data()?.status !== 'queued') {
                return false;
            }
            transaction.set(doc.ref, {
                status: 'sending',
                sendingAt: firestore_1.FieldValue.serverTimestamp(),
                updatedAt: firestore_1.FieldValue.serverTimestamp(),
            }, { merge: true });
            return true;
        });
        if (!claimed) {
            continue;
        }
        try {
            const result = await (0, pushNotifications_1.sendNotificationToUser)(userId, {
                title: String(data.title ?? 'SpendWise'),
                body: String(data.body ?? ''),
                type: String(data.type ?? 'custom'),
                destination: typeof data.destination === 'string' ? data.destination : undefined,
                deepLink: typeof data.deepLink === 'string' ? data.deepLink : undefined,
                data: typeof data.data === 'object' && data.data !== null ? data.data : {},
            });
            await doc.ref.set({
                status: result.successCount > 0 ? 'sent' : 'failed',
                sentAt: firestore_1.FieldValue.serverTimestamp(),
                deliveredCount: result.successCount,
                failedCount: result.failureCount,
                attemptedDeviceCount: result.tokenCount,
                errorMessage: result.tokenCount == 0 ? 'No active push devices registered.' : null,
                updatedAt: firestore_1.FieldValue.serverTimestamp(),
            }, { merge: true });
        }
        catch (error) {
            const message = error instanceof Error ? error.message : 'Unknown push delivery error.';
            await doc.ref.set({
                status: 'failed',
                errorMessage: message,
                updatedAt: firestore_1.FieldValue.serverTimestamp(),
            }, { merge: true });
        }
    }
});
exports.sendDailyInactivityNudges = (0, scheduler_1.onSchedule)({
    schedule: 'every 60 minutes',
    region: 'us-central1',
    timeZone: 'UTC',
}, async () => {
    const db = (0, firestore_1.getFirestore)();
    const now = new Date();
    const snapshot = await db
        .collectionGroup('devices')
        .where('pushEnabled', '==', true)
        .get();
    for (const doc of snapshot.docs) {
        const device = doc.data();
        const userId = doc.ref.parent.parent?.id;
        if (!userId || !(0, pushNotifications_1.canReceivePush)(device) || device.nudgesEnabled === false) {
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
            .where('date', '>=', firestore_1.Timestamp.fromDate(start))
            .where('date', '<', firestore_1.Timestamp.fromDate(end))
            .limit(20)
            .get();
        const hasExpenseToday = expensesSnapshot.docs.some((expenseDoc) => {
            const type = expenseDoc.data().type;
            return type !== 'income';
        });
        if (hasExpenseToday) {
            continue;
        }
        const result = await (0, pushNotifications_1.sendNotificationToDeviceDocs)([doc], {
            title: 'No expense added today',
            body: 'Log today’s spending to keep your budget and insights accurate.',
            type: 'inactivity_nudge',
            destination: 'add_expense',
            data: {
                localDate: localParts.dateKey,
            },
        });
        if (result.successCount > 0) {
            await doc.ref.set({
                lastNoExpenseNudgeDateKey: localParts.dateKey,
                updatedAt: firestore_1.FieldValue.serverTimestamp(),
            }, { merge: true });
        }
    }
});
function localDateParts(date, timeZone) {
    const formatter = new Intl.DateTimeFormat('en-CA', {
        timeZone,
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        hour: '2-digit',
        hour12: false,
    });
    const map = Object.fromEntries(formatter.formatToParts(date).map((part) => [part.type, part.value]));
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
function zonedDayRange(parts, timeZone) {
    const start = zonedTimeToUtc(parts.year, parts.month, parts.day, 0, 0, 0, timeZone);
    const end = zonedTimeToUtc(parts.year, parts.month, parts.day + 1, 0, 0, 0, timeZone);
    return { start, end };
}
function zonedTimeToUtc(year, month, day, hour, minute, second, timeZone) {
    const utcGuess = new Date(Date.UTC(year, month - 1, day, hour, minute, second));
    const offset = timeZoneOffsetMilliseconds(utcGuess, timeZone);
    return new Date(utcGuess.getTime() - offset);
}
function timeZoneOffsetMilliseconds(date, timeZone) {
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
    const map = Object.fromEntries(formatter.formatToParts(date).map((part) => [part.type, part.value]));
    const asUTC = Date.UTC(Number(map.year), Number(map.month) - 1, Number(map.day), Number(map.hour), Number(map.minute), Number(map.second));
    return asUTC - date.getTime();
}
//# sourceMappingURL=index.js.map