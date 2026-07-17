"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.getPlaidClient = getPlaidClient;
const plaid_1 = require("plaid");
let cachedClient = null;
function getPlaidClient() {
    if (cachedClient)
        return cachedClient;
    const clientId = process.env.PLAID_CLIENT_ID;
    const secret = process.env.PLAID_SECRET;
    const env = (process.env.PLAID_ENV || 'sandbox');
    if (!clientId || !secret) {
        throw new Error('PLAID_CLIENT_ID and PLAID_SECRET must be configured');
    }
    const configuration = new plaid_1.Configuration({
        basePath: plaid_1.PlaidEnvironments[env] || plaid_1.PlaidEnvironments.sandbox,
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