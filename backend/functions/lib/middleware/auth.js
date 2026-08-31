"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.authMiddleware = authMiddleware;
const auth_1 = require("firebase-admin/auth");
async function authMiddleware(req, res, next) {
    const authHeader = req.headers.authorization;
    if (!authHeader || !authHeader.startsWith('Bearer ')) {
        res.status(401).json({ error: 'Missing or invalid Authorization header' });
        return;
    }
    const idToken = authHeader.split('Bearer ')[1];
    if (!idToken) {
        res.status(401).json({ error: 'Missing Firebase ID token' });
        return;
    }
    try {
        const decoded = await (0, auth_1.getAuth)().verifyIdToken(idToken);
        const bodyUserId = req.body?.userId;
        if (!bodyUserId || decoded.uid !== bodyUserId) {
            res.status(401).json({ error: 'Token UID does not match request userId' });
            return;
        }
        res.locals.uid = decoded.uid;
        // The verified address from the ID token. Routes that act on an email
        // (support replies) must use this rather than anything in the body — see
        // routes/support.ts.
        res.locals.tokenEmail = typeof decoded.email === 'string' ? decoded.email : undefined;
        next();
    }
    catch {
        // Generic on the wire — a raw Firebase Auth message can hint at token
        // internals. The detail isn't needed by the client (it just re-auths).
        res.status(401).json({ error: 'Invalid or expired authentication token' });
    }
}
//# sourceMappingURL=auth.js.map