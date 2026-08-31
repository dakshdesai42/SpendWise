"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = __importDefault(require("express"));
const cors_1 = __importDefault(require("cors"));
const appCheck_1 = require("./middleware/appCheck");
const auth_1 = require("./middleware/auth");
const errorHandler_1 = require("./middleware/errorHandler");
const icons_1 = require("./routes/icons");
const rateLimit_1 = require("./middleware/rateLimit");
const notifications_1 = require("./routes/notifications");
const plaid_1 = require("./routes/plaid");
const split_1 = require("./routes/split");
const support_1 = require("./routes/support");
const app = (0, express_1.default)();
app.use((0, cors_1.default)({ origin: true }));
// Bound every body: an unauthenticated route must not accept megabytes.
// A history import can contain 400 complete Split expenses (including ten
// participant IDs and share-map keys each), so it gets a larger but still
// hard-capped parser. The general parser sees an already-parsed body and
// leaves it alone.
app.use('/split/expenses/import', express_1.default.json({ limit: '2mb' }));
app.use(express_1.default.json({ limit: '50kb' }));
// APP CHECK FIRST. Reject anything that isn't a genuine build of the app
// before we spend a token verification or a database read on it.
app.use(appCheck_1.appCheckMiddleware);
// ICONS SIT BETWEEN APP CHECK AND AUTH, DELIBERATELY.
//
// This serves public brand favicons and reads nothing about the caller, so it
// does not need a user token — and it must not require one: the image is
// fetched by URLSession as a plain image load, carrying no auth header. App
// Check still gates it to genuine builds of the app.
//
// Its whole purpose is to keep users' IP addresses away from Google (see
// routes/icons), so putting a token wall in front of it would defeat the
// point by pushing the client back to fetching Google directly.
app.use('/icons', (0, rateLimit_1.rateLimit)({ name: 'icons', limit: 120, windowMs: 60000 }), icons_1.iconsRouter);
// AUTH SECOND. /support was mounted before authMiddleware, so anyone on the
// internet could hit it unauthenticated and unthrottled — a free spam relay
// and cost sink. Support requests come from the signed-in app; require the
// same token as everything else.
app.use(auth_1.authMiddleware);
// Throttle the write-heavy routes per user (see rateLimit for scope/limits).
app.use('/support', (0, rateLimit_1.rateLimit)({ name: 'support', limit: 5, windowMs: 60000 }), support_1.supportRouter);
app.use('/notifications', (0, rateLimit_1.rateLimit)({ name: 'notifications', limit: 30, windowMs: 60000 }), notifications_1.notificationsRouter);
app.use('/plaid', (0, rateLimit_1.rateLimit)({ name: 'plaid', limit: 20, windowMs: 60000 }), plaid_1.plaidRouter);
// /split/lookup-email is an EMAIL EXISTENCE ORACLE by design — it answers
// "does this address have a SpendWise account?" and that is the whole point.
// At the shared /split budget (30/min) one account could confirm ~43k
// addresses a day against a breach list, mapping our user base and turning it
// into a targeted-phishing target list. Adding a friend by email is a handful
// of attempts, not thousands, so this route gets its own much tighter bucket.
// (It is declared BEFORE the general /split limiter so it wins the match.)
app.use('/split/lookup-email', (0, rateLimit_1.rateLimit)({ name: 'split-lookup-email', limit: 8, windowMs: 60000 }));
app.use('/split', (0, rateLimit_1.rateLimit)({ name: 'split', limit: 30, windowMs: 60000 }), split_1.splitRouter);
app.use(errorHandler_1.errorHandler);
exports.default = app;
//# sourceMappingURL=app.js.map