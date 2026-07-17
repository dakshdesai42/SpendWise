"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = __importDefault(require("express"));
const cors_1 = __importDefault(require("cors"));
const auth_1 = require("./middleware/auth");
const errorHandler_1 = require("./middleware/errorHandler");
const notifications_1 = require("./routes/notifications");
const plaid_1 = require("./routes/plaid");
const support_1 = require("./routes/support");
const app = (0, express_1.default)();
app.use((0, cors_1.default)({ origin: true }));
app.use(express_1.default.json());
app.use('/support', support_1.supportRouter);
app.use(auth_1.authMiddleware);
app.use('/notifications', notifications_1.notificationsRouter);
app.use('/plaid', plaid_1.plaidRouter);
app.use(errorHandler_1.errorHandler);
exports.default = app;
//# sourceMappingURL=app.js.map