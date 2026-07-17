"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.sendNotificationToUser = sendNotificationToUser;
exports.sendNotificationToDeviceDocs = sendNotificationToDeviceDocs;
exports.buildQueuedNotificationData = buildQueuedNotificationData;
exports.canReceivePush = canReceivePush;
const firestore_1 = require("firebase-admin/firestore");
const messaging_1 = require("firebase-admin/messaging");
const authorizedStatuses = new Set(['authorized', 'provisional', 'ephemeral']);
async function sendNotificationToUser(userId, payload) {
    const snapshot = await (0, firestore_1.getFirestore)()
        .collection('users')
        .doc(userId)
        .collection('devices')
        .where('pushEnabled', '==', true)
        .get();
    // Diagnostic: how many device docs even have pushEnabled=true. If this is 0,
    // the recipient never registered for push (old build / declined prompt).
    const eligibility = snapshot.docs.map((doc) => {
        const d = doc.data();
        return {
            platform: d.platform,
            authorizationStatus: d.authorizationStatus,
            hasToken: Boolean(d.fcmToken),
            nudgesEnabled: d.nudgesEnabled,
            canReceive: canReceivePush(d),
        };
    });
    console.log(`[push] user=${userId} type=${payload.type} pushEnabledDocs=${snapshot.size} ` +
        `eligible=${eligibility.filter((e) => e.canReceive).length} ` +
        `detail=${JSON.stringify(eligibility)}`);
    const result = await sendNotificationToDeviceDocs(snapshot.docs, payload);
    console.log(`[push] user=${userId} type=${payload.type} sent ` +
        `tokens=${result.tokenCount} success=${result.successCount} failure=${result.failureCount}`);
    return result;
}
async function sendNotificationToDeviceDocs(docs, payload) {
    const eligibleDocs = docs.filter((doc) => canReceivePush(doc.data()));
    const tokens = eligibleDocs
        .map((doc) => doc.data().fcmToken ?? '')
        .filter((token) => token.length > 0);
    if (tokens.length === 0) {
        return { successCount: 0, failureCount: 0, tokenCount: 0 };
    }
    const message = {
        tokens,
        notification: {
            title: payload.title,
            body: payload.body,
        },
        data: normalizeData(payload),
        apns: {
            headers: {
                'apns-priority': '10',
            },
            payload: {
                aps: {
                    sound: 'default',
                },
            },
        },
    };
    const response = await (0, messaging_1.getMessaging)().sendEachForMulticast(message);
    await cleanupInvalidTokens(eligibleDocs, response);
    return {
        successCount: response.successCount,
        failureCount: response.failureCount,
        tokenCount: tokens.length,
    };
}
function buildQueuedNotificationData(userId, payload, sendAt) {
    return {
        userId,
        title: payload.title,
        body: payload.body,
        type: payload.type,
        destination: payload.destination ?? null,
        deepLink: payload.deepLink ?? null,
        data: normalizeData(payload),
        status: 'queued',
        sendAt,
        createdAt: firestore_1.FieldValue.serverTimestamp(),
        updatedAt: firestore_1.FieldValue.serverTimestamp(),
    };
}
function canReceivePush(device) {
    return Boolean(device.platform === 'ios' &&
        device.pushEnabled &&
        device.fcmToken &&
        device.nudgesEnabled !== false &&
        authorizedStatuses.has(device.authorizationStatus ?? ''));
}
function normalizeData(payload) {
    const data = {
        type: payload.type,
    };
    if (payload.destination) {
        data.destination = payload.destination;
    }
    if (payload.deepLink) {
        data.deepLink = payload.deepLink;
    }
    for (const [key, value] of Object.entries(payload.data ?? {})) {
        if (value === null || value === undefined) {
            continue;
        }
        data[key] = String(value);
    }
    return data;
}
async function cleanupInvalidTokens(docs, response) {
    const invalidCodes = new Set([
        'messaging/registration-token-not-registered',
        'messaging/invalid-argument',
    ]);
    await Promise.all(response.responses.map(async (result, index) => {
        if (result.success) {
            return;
        }
        const code = result.error?.code;
        if (!code || !invalidCodes.has(code)) {
            return;
        }
        try {
            await docs[index]?.ref.delete();
        }
        catch (error) {
            console.error('Failed to remove invalid device token:', error);
        }
    }));
}
//# sourceMappingURL=pushNotifications.js.map