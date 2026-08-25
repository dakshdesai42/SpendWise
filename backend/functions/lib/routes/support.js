"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.supportRouter = void 0;
const express_1 = require("express");
const firestore_1 = require("firebase-admin/firestore");
const router = (0, express_1.Router)();
exports.supportRouter = router;
const allowedCategories = new Set([
    'notifications',
    'account',
    'profile',
    'budgeting',
    'data',
    'bug',
    'other',
]);
router.post('/request', async (req, res) => {
    const email = optionalString(req.body?.email);
    // The address a support agent will reply to must be the one attached to the
    // authenticated account, not one supplied in the body. `authMiddleware`
    // already pins `userId` to the verified token; leaving `email` free-form let
    // a signed-in user file a ticket carrying someone else's address, and the
    // reply — with whatever account detail it contains — goes to them.
    const tokenEmail = optionalString(res.locals.tokenEmail);
    const category = optionalString(req.body?.category);
    const message = optionalString(req.body?.message);
    const appVersion = optionalString(req.body?.appVersion);
    const platform = optionalString(req.body?.platform) ?? 'web';
    const userId = optionalString(req.body?.userId);
    // Length BEFORE shape. `isLikelyEmail` runs a regex with adjacent quantified
    // classes; handing it a 40KB string (the body limit allows one) makes the
    // engine backtrack over the whole thing. 320 is the RFC 5321 maximum, so no
    // real address is turned away.
    if (!email || email.length > 320 || !isLikelyEmail(email)) {
        res.status(400).json({ error: 'A valid email address is required.' });
        return;
    }
    if (!category || !allowedCategories.has(category)) {
        res.status(400).json({ error: 'Choose a valid support category.' });
        return;
    }
    if (!message || message.length < 10) {
        res.status(400).json({ error: 'Please include a little more detail in your message.' });
        return;
    }
    if (message.length > 4000) {
        res.status(400).json({ error: 'Support messages must be 4000 characters or fewer.' });
        return;
    }
    if (appVersion && appVersion.length > 64) {
        res.status(400).json({ error: 'App version must be 64 characters or fewer.' });
        return;
    }
    if (platform.length > 64) {
        res.status(400).json({ error: 'Platform must be 64 characters or fewer.' });
        return;
    }
    if (userId && userId.length > 128) {
        res.status(400).json({ error: 'User ID must be 128 characters or fewer.' });
        return;
    }
    const ref = await (0, firestore_1.getFirestore)().collection('supportRequests').add({
        // Verified address wins; the submitted one is retained separately so a
        // genuine "reply to me here instead" is not lost, but it is never the
        // address support acts on by default.
        email: tokenEmail ?? email,
        claimedEmail: tokenEmail && tokenEmail !== email ? email : null,
        emailVerified: tokenEmail != null,
        category,
        message,
        appVersion: appVersion ?? null,
        platform,
        userId: userId ?? null,
        status: 'open',
        createdAt: firestore_1.FieldValue.serverTimestamp(),
        updatedAt: firestore_1.FieldValue.serverTimestamp(),
    });
    res.status(201).json({
        ok: true,
        requestId: ref.id,
    });
});
function optionalString(value) {
    if (typeof value !== 'string')
        return undefined;
    const trimmed = value.trim();
    return trimmed.length > 0 ? trimmed : undefined;
}
function isLikelyEmail(value) {
    return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}
//# sourceMappingURL=support.js.map