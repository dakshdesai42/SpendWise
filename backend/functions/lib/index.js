"use strict";
var __createBinding = (this && this.__createBinding) || (Object.create ? (function(o, m, k, k2) {
    if (k2 === undefined) k2 = k;
    var desc = Object.getOwnPropertyDescriptor(m, k);
    if (!desc || ("get" in desc ? !m.__esModule : desc.writable || desc.configurable)) {
      desc = { enumerable: true, get: function() { return m[k]; } };
    }
    Object.defineProperty(o, k2, desc);
}) : (function(o, m, k, k2) {
    if (k2 === undefined) k2 = k;
    o[k2] = m[k];
}));
var __exportStar = (this && this.__exportStar) || function(m, exports) {
    for (var p in m) if (p !== "default" && !Object.prototype.hasOwnProperty.call(exports, p)) __createBinding(exports, m, p);
};
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
exports.sendDailyInactivityNudges = exports.deliverQueuedPushNotifications = exports.api = exports.notifySplitSettlementCreated = exports.notifySplitGroupMembersChanged = exports.notifySplitGroupDeleted = exports.notifySplitGroupCreated = exports.notifySplitFriendRequestCreated = exports.notifySplitFriendRequestAccepted = exports.notifySplitExpenseDeleted = exports.notifySplitExpenseCreated = exports.syncRequestedPlaidConnection = exports.plaidWebhook = exports.repairSplitLedger = exports.unflagSettlementOnCanonicalDelete = exports.guardSettlementDuplicates = exports.validateSplitExpenseIntegrity = exports.cleanupDeletedGroupLedger = void 0;
const app_1 = require("firebase-admin/app");
const firestore_1 = require("firebase-admin/firestore");
const https_1 = require("firebase-functions/v2/https");
const scheduler_1 = require("firebase-functions/v2/scheduler");
const app_2 = __importDefault(require("./app"));
const pushNotifications_1 = require("./utils/pushNotifications");
var splitIntegrity_1 = require("./splitIntegrity");
Object.defineProperty(exports, "cleanupDeletedGroupLedger", { enumerable: true, get: function () { return splitIntegrity_1.cleanupDeletedGroupLedger; } });
Object.defineProperty(exports, "validateSplitExpenseIntegrity", { enumerable: true, get: function () { return splitIntegrity_1.validateSplitExpenseIntegrity; } });
var splitLedgerGuard_1 = require("./splitLedgerGuard");
Object.defineProperty(exports, "guardSettlementDuplicates", { enumerable: true, get: function () { return splitLedgerGuard_1.guardSettlementDuplicates; } });
// The counterpart. Without it a `suspected_duplicate` flag is permanent,
// and deleting the copy chosen as canonical strands a real payment —
// invisible in every app and excluded from every balance.
Object.defineProperty(exports, "unflagSettlementOnCanonicalDelete", { enumerable: true, get: function () { return splitLedgerGuard_1.unflagSettlementOnCanonicalDelete; } });
var repairSplitLedger_1 = require("./repairSplitLedger");
Object.defineProperty(exports, "repairSplitLedger", { enumerable: true, get: function () { return repairSplitLedger_1.repairSplitLedger; } });
var plaidWebhook_1 = require("./plaidWebhook");
Object.defineProperty(exports, "plaidWebhook", { enumerable: true, get: function () { return plaidWebhook_1.plaidWebhook; } });
Object.defineProperty(exports, "syncRequestedPlaidConnection", { enumerable: true, get: function () { return plaidWebhook_1.syncRequestedPlaidConnection; } });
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
    secrets: ['PLAID_CLIENT_ID', 'PLAID_SECRET'],
}, app_2.default);
exports.deliverQueuedPushNotifications = (0, scheduler_1.onSchedule)({
    schedule: 'every 5 minutes',
    region: 'us-central1',
    timeZone: 'UTC',
}, async () => {
    const db = (0, firestore_1.getFirestore)();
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
        .where('sendAt', '<=', firestore_1.Timestamp.fromDate(now))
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
                errorMessage: pushDeliveryErrorMessage(result),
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
    let cursor;
    const deviceDocs = [];
    for (let page = 0; page < MAX_NUDGE_PAGES; page += 1) {
        let query = db
            .collectionGroup('devices')
            .where('pushEnabled', '==', true)
            .orderBy(firestore_1.FieldPath.documentId())
            .limit(NUDGE_PAGE_SIZE);
        if (cursor)
            query = query.startAfter(cursor);
        const page_ = await query.get();
        if (page_.empty)
            break;
        deviceDocs.push(...page_.docs);
        cursor = page_.docs[page_.docs.length - 1];
        if (page_.size < NUDGE_PAGE_SIZE)
            break;
    }
    for (const doc of deviceDocs) {
        const device = doc.data();
        const userId = doc.ref.parent.parent?.id;
        if (!userId || !(0, pushNotifications_1.canReceivePush)(device) || device.nudgesEnabled === false) {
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
function pushDeliveryErrorMessage(result) {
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
function validatedTimeZone(value) {
    const candidate = typeof value === 'string' && value.length > 0 ? value : 'UTC';
    try {
        new Intl.DateTimeFormat('en-US', { timeZone: candidate }).format();
        return candidate;
    }
    catch {
        return 'UTC';
    }
}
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
__exportStar(require("./splitEvents"), exports);
//# sourceMappingURL=index.js.map