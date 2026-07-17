"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.notificationsRouter = void 0;
const express_1 = require("express");
const firestore_1 = require("firebase-admin/firestore");
const pushNotifications_1 = require("../utils/pushNotifications");
const router = (0, express_1.Router)();
exports.notificationsRouter = router;
router.post('/send-now', async (req, res, next) => {
    try {
        const userId = requiredString(req.body?.userId, 'userId');
        const payload = parsePayload(req.body);
        const result = await (0, pushNotifications_1.sendNotificationToUser)(userId, payload);
        res.json({
            ok: true,
            sent: result.successCount,
            failed: result.failureCount,
            devices: result.tokenCount,
        });
    }
    catch (error) {
        next(error);
    }
});
router.post('/queue', async (req, res, next) => {
    try {
        const userId = requiredString(req.body?.userId, 'userId');
        const payload = parsePayload(req.body);
        const sendAt = parseSendAt(req.body?.sendAt);
        const ref = await (0, firestore_1.getFirestore)()
            .collection('users')
            .doc(userId)
            .collection('notificationQueue')
            .add((0, pushNotifications_1.buildQueuedNotificationData)(userId, payload, sendAt));
        res.status(201).json({
            ok: true,
            notificationId: ref.id,
            sendAt: sendAt.toISOString(),
        });
    }
    catch (error) {
        next(error);
    }
});
function parsePayload(body) {
    const title = requiredString(body?.title, 'title');
    const messageBody = requiredString(body?.body, 'body');
    const type = optionalString(body?.type) ?? 'custom';
    const destination = optionalString(body?.destination);
    const deepLink = optionalString(body?.deepLink);
    return {
        title,
        body: messageBody,
        type,
        destination,
        deepLink,
        data: sanitizeCustomData(body?.data),
    };
}
function parseSendAt(rawValue) {
    if (typeof rawValue !== 'string' || rawValue.trim().length === 0) {
        return new Date();
    }
    const parsed = new Date(rawValue);
    if (Number.isNaN(parsed.getTime())) {
        throw new Error('sendAt must be a valid ISO-8601 date string.');
    }
    return parsed;
}
function sanitizeCustomData(rawValue) {
    if (!rawValue || typeof rawValue !== 'object' || Array.isArray(rawValue)) {
        return {};
    }
    const entries = Object.entries(rawValue).filter(([, value]) => {
        return (value === null ||
            value === undefined ||
            typeof value === 'string' ||
            typeof value === 'number' ||
            typeof value === 'boolean');
    });
    return Object.fromEntries(entries);
}
function requiredString(value, fieldName) {
    const parsed = optionalString(value);
    if (!parsed) {
        throw new Error(`${fieldName} is required.`);
    }
    return parsed;
}
function optionalString(value) {
    if (typeof value !== 'string') {
        return undefined;
    }
    const trimmed = value.trim();
    return trimmed.length > 0 ? trimmed : undefined;
}
//# sourceMappingURL=notifications.js.map