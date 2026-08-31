"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.getPlaidEnvironment = getPlaidEnvironment;
exports.getPlaidClient = getPlaidClient;
const plaid_1 = require("plaid");
let cachedClient = null;
function getPlaidEnvironment() {
    const value = (process.env.PLAID_ENV || 'sandbox').trim().toLowerCase();
    if (value === 'sandbox' || value === 'development' || value === 'production') {
        return value;
    }
    // Never silently fall back to Sandbox. A typo during a production rollout
    // would otherwise make real institutions disappear while appearing healthy.
    throw new Error(`Unsupported PLAID_ENV "${value}". Expected sandbox, development, or production.`);
}
function getPlaidClient() {
    if (cachedClient)
        return cachedClient;
    const clientId = process.env.PLAID_CLIENT_ID;
    const secret = process.env.PLAID_SECRET;
    const env = getPlaidEnvironment();
    if (!clientId || !secret) {
        throw new Error('PLAID_CLIENT_ID and PLAID_SECRET must be configured');
    }
    const configuration = new plaid_1.Configuration({
        basePath: plaid_1.PlaidEnvironments[env],
        baseOptions: {
            headers: {
                'PLAID-CLIENT-ID': clientId,
                'PLAID-SECRET': secret,
            },
        },
    });
    cachedClient = new plaid_1.PlaidApi(configuration);
    return cachedClient;
}
//# sourceMappingURL=plaid.js.map