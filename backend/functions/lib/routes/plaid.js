"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.plaidRouter = void 0;
const express_1 = require("express");
const plaid_1 = require("plaid");
const firestore_1 = require("firebase-admin/firestore");
const plaid_2 = require("../config/plaid");
const plaidSync_1 = require("../services/plaidSync");
const safeError_1 = require("../utils/safeError");
exports.plaidRouter = (0, express_1.Router)();
exports.plaidRouter.post('/create-link-token', async (_req, res) => {
    try {
        const userId = res.locals.uid;
        const plaid = (0, plaid_2.getPlaidClient)();
        const redirectUri = configuredPlaidURL('PLAID_REDIRECT_URI');
        const webhook = configuredPlaidURL('PLAID_WEBHOOK_URL');
        const response = await plaid.linkTokenCreate({
            user: { client_user_id: userId },
            client_name: 'SpendWise',
            products: [plaid_1.Products.Transactions],
            country_codes: configuredCountryCodes(),
            language: 'en',
            transactions: { days_requested: 730 },
            ...(redirectUri ? { redirect_uri: redirectUri } : {}),
            ...(webhook ? { webhook } : {}),
        });
        res.json({
            linkToken: response.data.link_token,
            expiration: response.data.expiration,
        });
    }
    catch (error) {
        console.error('create-link-token error:', (0, safeError_1.safeError)(error));
        res.status(502).json({ error: 'Could not start bank linking right now. Please try again.' });
    }
});
exports.plaidRouter.post('/create-update-link-token', async (req, res) => {
    try {
        const userId = res.locals.uid;
        const connectionId = req.body?.connectionId;
        if (!(0, plaidSync_1.isValidPlaidConnectionId)(connectionId)) {
            res.status(400).json({ error: 'A valid connectionId is required' });
            return;
        }
        const tokenDocument = await (0, firestore_1.getFirestore)()
            .doc(`users/${userId}/plaidTokens/${connectionId}`)
            .get();
        const accessToken = tokenDocument.data()?.accessToken;
        if (typeof accessToken !== 'string' || accessToken.length === 0) {
            res.status(404).json({ error: 'That bank connection is no longer available.' });
            return;
        }
        const redirectUri = configuredPlaidURL('PLAID_REDIRECT_URI');
        const response = await (0, plaid_2.getPlaidClient)().linkTokenCreate({
            user: { client_user_id: userId },
            client_name: 'SpendWise',
            country_codes: configuredCountryCodes(),
            language: 'en',
            access_token: accessToken,
            ...(redirectUri ? { redirect_uri: redirectUri } : {}),
        });
        res.json({
            linkToken: response.data.link_token,
            expiration: response.data.expiration,
        });
    }
    catch (error) {
        console.error('create-update-link-token error:', (0, safeError_1.safeError)(error));
        res.status(502).json({ error: 'Could not reopen that bank connection. Please try again.' });
    }
});
exports.plaidRouter.post('/exchange-public-token', async (req, res) => {
    try {
        const userId = res.locals.uid;
        const publicToken = req.body?.publicToken;
        const linkSessionId = cleanIdentifier(req.body?.linkSessionId, 200);
        if (typeof publicToken !== 'string' || publicToken.length === 0 || publicToken.length > 500) {
            res.status(400).json({ error: 'A valid publicToken is required' });
            return;
        }
        const plaid = (0, plaid_2.getPlaidClient)();
        const exchange = await plaid.itemPublicTokenExchange({ public_token: publicToken });
        const accessToken = exchange.data.access_token;
        const itemId = exchange.data.item_id;
        if (!(0, plaidSync_1.isValidPlaidConnectionId)(itemId)) {
            throw new Error('Plaid returned an invalid Item identifier');
        }
        const db = (0, firestore_1.getFirestore)();
        const tokenRef = db.doc(`users/${userId}/plaidTokens/${itemId}`);
        await tokenRef.set({
            accessToken,
            itemId,
            ...(linkSessionId ? { linkSessionId } : {}),
            createdAt: firestore_1.FieldValue.serverTimestamp(),
            updatedAt: firestore_1.FieldValue.serverTimestamp(),
        }, { merge: true });
        const accountsResponse = await plaid.accountsGet({ access_token: accessToken });
        const institutionId = accountsResponse.data.item.institution_id ?? null;
        const institution = institutionId
            ? await trustedInstitution(institutionId)
            : null;
        const accounts = accountsResponse.data.accounts.map(plaidSync_1.publicAccountData);
        const connectionRef = db.doc(`users/${userId}/bankConnections/${itemId}`);
        await Promise.all([
            tokenRef.set({ institutionId, updatedAt: firestore_1.FieldValue.serverTimestamp() }, { merge: true }),
            connectionRef.set({
                provider: 'plaid',
                itemId,
                institutionId,
                institutionName: institution?.name ?? 'Linked institution',
                institutionLogo: institution?.logo ?? null,
                institutionPrimaryColor: institution?.primary_color ?? null,
                institutionURL: institution?.url ?? null,
                accounts,
                accountCount: accounts.length,
                status: 'active',
                syncState: 'waiting',
                createdAt: firestore_1.FieldValue.serverTimestamp(),
                updatedAt: firestore_1.FieldValue.serverTimestamp(),
                lastSyncedAt: null,
            }, { merge: true }),
        ]);
        const sync = await (0, plaidSync_1.syncPlaidConnection)(userId, itemId);
        res.json({
            connectionId: itemId,
            institutionName: institution?.name ?? 'Linked institution',
            accountCount: accounts.length,
            sync,
        });
    }
    catch (error) {
        console.error('exchange-public-token error:', (0, safeError_1.safeError)(error));
        res.status(502).json({ error: 'Could not finish linking that account. Please try again.' });
    }
});
exports.plaidRouter.post('/sync-transactions', async (req, res) => {
    try {
        const userId = res.locals.uid;
        const requestedConnection = req.body?.connectionId;
        if (requestedConnection !== undefined && !(0, plaidSync_1.isValidPlaidConnectionId)(requestedConnection)) {
            res.status(400).json({ error: 'A valid connectionId is required' });
            return;
        }
        const db = (0, firestore_1.getFirestore)();
        const connectionIds = requestedConnection
            ? [requestedConnection]
            : (await db.collection(`users/${userId}/bankConnections`)
                .where('status', 'in', ['active', 'requires_action'])
                .get()).docs.map((document) => document.id);
        const results = [];
        let errorCount = 0;
        for (const connectionId of connectionIds) {
            try {
                results.push({ connectionId, ...(await (0, plaidSync_1.syncPlaidConnection)(userId, connectionId)) });
            }
            catch (error) {
                console.error(`sync error for connection ${connectionId}:`, (0, safeError_1.safeError)(error));
                errorCount += 1;
            }
        }
        res.json({
            importedCount: sum(results, 'importedCount'),
            updatedCount: sum(results, 'updatedCount'),
            removedCount: sum(results, 'removedCount'),
            skippedCount: sum(results, 'skippedCount'),
            errorCount,
            results,
            lastSyncAt: results.map((result) => result.lastSyncAt).find(Boolean) ?? null,
        });
    }
    catch (error) {
        console.error('sync-transactions error:', (0, safeError_1.safeError)(error));
        res.status(500).json({ error: 'Could not sync transactions right now. Please try again.' });
    }
});
exports.plaidRouter.post('/disconnect', async (req, res) => {
    try {
        const userId = res.locals.uid;
        const connectionId = req.body?.connectionId;
        if (!(0, plaidSync_1.isValidPlaidConnectionId)(connectionId)) {
            res.status(400).json({ error: 'A valid connectionId is required' });
            return;
        }
        const db = (0, firestore_1.getFirestore)();
        const tokenRef = db.doc(`users/${userId}/plaidTokens/${connectionId}`);
        const connectionRef = db.doc(`users/${userId}/bankConnections/${connectionId}`);
        const tokenDocument = await tokenRef.get();
        const accessToken = tokenDocument.data()?.accessToken;
        // Do not discard the only revocation credential if Plaid cannot confirm
        // removal. The user can retry rather than leaving an invisible live Item.
        if (typeof accessToken === 'string' && accessToken.length > 0) {
            await (0, plaid_2.getPlaidClient)().itemRemove({ access_token: accessToken });
        }
        await Promise.all([
            tokenRef.delete(),
            connectionRef.set({
                status: 'disconnected',
                syncState: 'disconnected',
                disconnectedAt: firestore_1.FieldValue.serverTimestamp(),
                updatedAt: firestore_1.FieldValue.serverTimestamp(),
            }, { merge: true }),
        ]);
        res.json({ success: true });
    }
    catch (error) {
        console.error('disconnect error:', (0, safeError_1.safeError)(error));
        res.status(500).json({ error: 'Could not disconnect that account right now. Please try again.' });
    }
});
function configuredCountryCodes() {
    const values = (process.env.PLAID_COUNTRY_CODES || 'US,CA,GB')
        .split(',')
        .map((value) => value.trim().toUpperCase())
        .filter(Boolean);
    const valid = new Set(Object.values(plaid_1.CountryCode));
    const countries = values.filter((value) => valid.has(value));
    const invalid = values.filter((value) => !valid.has(value));
    if ((0, plaid_2.getPlaidEnvironment)() === 'production' && invalid.length > 0) {
        throw new Error(`PLAID_COUNTRY_CODES contains unsupported values: ${invalid.join(', ')}`);
    }
    if ((0, plaid_2.getPlaidEnvironment)() === 'production' && countries.length === 0) {
        throw new Error('PLAID_COUNTRY_CODES must include at least one supported country');
    }
    return countries.length > 0 ? countries : [plaid_1.CountryCode.Us];
}
function configuredPlaidURL(name) {
    const raw = process.env[name]?.trim();
    if (!raw) {
        if ((0, plaid_2.getPlaidEnvironment)() === 'production') {
            throw new Error(`${name} must be configured when PLAID_ENV=production`);
        }
        return undefined;
    }
    try {
        const url = new URL(raw);
        if (url.protocol !== 'https:' || url.username || url.password || url.hash) {
            throw new Error('URL must be HTTPS and cannot contain credentials or a fragment');
        }
        return url.href;
    }
    catch (error) {
        const reason = error instanceof Error ? error.message : 'invalid URL';
        throw new Error(`${name} is invalid: ${reason}`);
    }
}
async function trustedInstitution(institutionId) {
    try {
        const response = await (0, plaid_2.getPlaidClient)().institutionsGetById({
            institution_id: institutionId,
            country_codes: configuredCountryCodes(),
            options: { include_optional_metadata: true },
        });
        return response.data.institution;
    }
    catch (error) {
        console.warn('Could not load trusted institution metadata:', (0, safeError_1.safeError)(error));
        return null;
    }
}
function cleanIdentifier(value, maxLength) {
    if (typeof value !== 'string')
        return undefined;
    const cleaned = value.trim();
    return cleaned.length > 0 && cleaned.length <= maxLength ? cleaned : undefined;
}
function sum(values, key) {
    return values.reduce((total, value) => {
        const number = value[key];
        return total + (typeof number === 'number' ? number : 0);
    }, 0);
}
//# sourceMappingURL=plaid.js.map