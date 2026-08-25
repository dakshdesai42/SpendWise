import {
  createHash,
  createPublicKey,
  timingSafeEqual,
  verify,
} from 'crypto';
import { FieldValue, Timestamp, getFirestore } from 'firebase-admin/firestore';
import { onDocumentUpdated } from 'firebase-functions/v2/firestore';
import { onRequest } from 'firebase-functions/v2/https';
import { getPlaidClient } from './config/plaid';
import {
  isValidPlaidConnectionId,
  syncPlaidConnection,
} from './services/plaidSync';
import { safeError } from './utils/safeError';

const PLAID_SECRETS = ['PLAID_CLIENT_ID', 'PLAID_SECRET'];
const MAX_WEBHOOK_AGE_SECONDS = 5 * 60;

// ---- Verification-key cache -------------------------------------------------
//
// `plaidWebhook` is a PUBLIC, unauthenticated endpoint, and the key fetch has
// to happen BEFORE the signature can be checked — so `kid` is attacker-chosen
// on every request. Uncached, anyone who knows the URL turns each POST into an
// outbound Plaid API call: a free amplifier that burns our Plaid rate limit and
// Cloud Functions egress, and can get the project throttled by Plaid itself.
//
// Caching collapses the real traffic (Plaid rotates through a handful of keys)
// to near-zero fetches, and the negative cache means a flood of INVENTED kids
// costs one lookup each instead of one per request. The cap keeps a
// random-kid flood from growing the map without bound.
const KEY_CACHE_TTL_MS = 60 * 60 * 1000;
const KEY_NEGATIVE_TTL_MS = 5 * 60 * 1000;
const KEY_CACHE_MAX_ENTRIES = 200;

interface CachedKey {
  key: Awaited<ReturnType<typeof fetchVerificationKey>>;
  expiresAt: number;
}

const keyCache = new Map<string, CachedKey>();

async function fetchVerificationKey(kid: string) {
  const response = await getPlaidClient().webhookVerificationKeyGet({ key_id: kid });
  return response.data.key;
}

async function verificationKey(kid: string) {
  const now = Date.now();
  const cached = keyCache.get(kid);
  if (cached && cached.expiresAt > now) {
    return cached.key;
  }

  let key: Awaited<ReturnType<typeof fetchVerificationKey>> | null = null;
  try {
    key = await fetchVerificationKey(kid);
  } catch (error) {
    // Unknown/rejected kid — remember that briefly so a flood of made-up kids
    // can't keep hammering Plaid.
    console.warn('Plaid webhook key lookup failed:', safeError(error));
  }

  if (keyCache.size >= KEY_CACHE_MAX_ENTRIES) {
    for (const [entryKid, entry] of keyCache) {
      if (entry.expiresAt <= now) keyCache.delete(entryKid);
    }
    if (keyCache.size >= KEY_CACHE_MAX_ENTRIES) {
      keyCache.clear();
    }
  }

  keyCache.set(kid, {
    key: key as Awaited<ReturnType<typeof fetchVerificationKey>>,
    expiresAt: now + (key ? KEY_CACHE_TTL_MS : KEY_NEGATIVE_TTL_MS),
  });

  return key;
}

interface PlaidWebhookBody {
  webhook_type?: string;
  webhook_code?: string;
  item_id?: string;
  account_id?: string;
  consent_expiration_time?: string;
  disconnect_time?: string;
  reason?: string;
  error?: { error_code?: string };
}

interface WebhookJWTHeader {
  alg?: string;
  kid?: string;
}

interface WebhookJWTPayload {
  iat?: number;
  request_body_sha256?: string;
}

export const plaidWebhook = onRequest(
  {
    region: 'us-central1',
    cors: false,
    secrets: PLAID_SECRETS,
  },
  async (request, response) => {
    try {
      const rawBody = request.rawBody;
      const token = request.get('Plaid-Verification');
      if (!token || !rawBody || !(await verifyPlaidWebhook(token, rawBody))) {
        response.status(401).send('Invalid webhook signature');
        return;
      }

      const body = request.body as PlaidWebhookBody;
      const itemId = body?.item_id;
      if (!isValidPlaidConnectionId(itemId)) {
        response.status(200).send('Ignored');
        return;
      }

      const db = getFirestore();
      const snapshot = await db
        .collectionGroup('bankConnections')
        .where('itemId', '==', itemId)
        .limit(25)
        .get();

      const writes = snapshot.docs.map((document) => {
        const common = {
          lastWebhookCode: bounded(body.webhook_code, 100) ?? 'UNKNOWN',
          lastWebhookAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        };

        if (body.webhook_type === 'TRANSACTIONS') {
          return document.ref.set({
            ...common,
            syncRequestedAt: FieldValue.serverTimestamp(),
          }, { merge: true });
        }

        if (body.webhook_type === 'ITEM' && body.webhook_code === 'LOGIN_REPAIRED') {
          return document.ref.set({
            ...common,
            status: 'active',
            syncState: 'waiting',
            lastSyncErrorCode: FieldValue.delete(),
            attentionReason: FieldValue.delete(),
            actionDueAt: FieldValue.delete(),
            revokedAccountId: FieldValue.delete(),
            syncRequestedAt: FieldValue.serverTimestamp(),
          }, { merge: true });
        }

        if (body.webhook_type === 'ITEM' && body.webhook_code === 'ERROR') {
          const errorCode = bounded(body.error?.error_code, 100) ?? 'ITEM_ERROR';
          return document.ref.set({
            ...common,
            status: 'requires_action',
            syncState: 'error',
            lastSyncErrorCode: errorCode,
            attentionReason: errorCode,
          }, { merge: true });
        }

        if (body.webhook_type === 'ITEM'
            && (body.webhook_code === 'PENDING_DISCONNECT'
              || body.webhook_code === 'PENDING_EXPIRATION')) {
          const dueAt = timestampFromISO(
            body.webhook_code === 'PENDING_DISCONNECT'
              ? body.disconnect_time
              : body.consent_expiration_time
          );
          return document.ref.set({
            ...common,
            status: 'requires_action',
            attentionReason: body.webhook_code,
            ...(dueAt ? { actionDueAt: dueAt } : {}),
          }, { merge: true });
        }

        if (body.webhook_type === 'ITEM'
            && (body.webhook_code === 'USER_PERMISSION_REVOKED'
              || body.webhook_code === 'USER_ACCOUNT_REVOKED')) {
          return document.ref.set({
            ...common,
            status: 'requires_action',
            attentionReason: body.webhook_code,
            ...(body.webhook_code === 'USER_ACCOUNT_REVOKED'
              ? { revokedAccountId: bounded(body.account_id, 200) ?? FieldValue.delete() }
              : {}),
          }, { merge: true });
        }

        return document.ref.set(common, { merge: true });
      });

      await Promise.all(writes);
      response.status(200).send('OK');
    } catch (error) {
      console.error('Plaid webhook handling failed:', safeError(error));
      response.status(500).send('Webhook handling failed');
    }
  }
);

export const syncRequestedPlaidConnection = onDocumentUpdated(
  {
    document: 'users/{userId}/bankConnections/{connectionId}',
    region: 'us-central1',
    retry: true,
    secrets: PLAID_SECRETS,
  },
  async (event) => {
    const before = event.data?.before.data();
    const after = event.data?.after.data();
    const beforeRequest = timestampMillis(before?.syncRequestedAt);
    const afterRequest = timestampMillis(after?.syncRequestedAt);
    if (!after || after.status === 'disconnected' || beforeRequest === afterRequest) {
      return;
    }

    const { userId, connectionId } = event.params;
    await syncPlaidConnection(userId, connectionId);
  }
);

async function verifyPlaidWebhook(token: string, rawBody: Buffer): Promise<boolean> {
  const parts = token.split('.');
  if (parts.length !== 3) return false;

  const header = decodeJSON<WebhookJWTHeader>(parts[0]);
  const payload = decodeJSON<WebhookJWTPayload>(parts[1]);
  if (header?.alg !== 'ES256' || !header.kid || header.kid.length > 200) return false;
  if (!payload || typeof payload.iat !== 'number'
      || typeof payload.request_body_sha256 !== 'string') return false;

  const nowSeconds = Math.floor(Date.now() / 1000);
  if (payload.iat > nowSeconds + 30
      || nowSeconds - payload.iat > MAX_WEBHOOK_AGE_SECONDS) return false;

  const key = await verificationKey(header.kid);
  if (!key) return false;
  if (key.alg !== 'ES256' || key.kty !== 'EC' || key.crv !== 'P-256'
      || key.use !== 'sig' || key.kid !== header.kid) return false;
  if (key.expired_at !== null && key.expired_at <= nowSeconds) return false;

  const publicKey = createPublicKey({
    key: {
      kty: key.kty,
      crv: key.crv,
      x: key.x,
      y: key.y,
    },
    format: 'jwk',
  });
  const signatureValid = verify(
    'sha256',
    Buffer.from(`${parts[0]}.${parts[1]}`),
    { key: publicKey, dsaEncoding: 'ieee-p1363' },
    Buffer.from(parts[2], 'base64url')
  );
  if (!signatureValid) return false;

  const actualDigest = Buffer.from(createHash('sha256').update(rawBody).digest('hex'));
  const expectedDigest = Buffer.from(payload.request_body_sha256.toLowerCase());
  return actualDigest.length === expectedDigest.length
    && timingSafeEqual(actualDigest, expectedDigest);
}

function decodeJSON<T>(value: string): T | null {
  try {
    return JSON.parse(Buffer.from(value, 'base64url').toString('utf8')) as T;
  } catch {
    return null;
  }
}

function timestampMillis(value: unknown): number | null {
  return value instanceof Timestamp ? value.toMillis() : null;
}

function bounded(value: unknown, maxLength: number): string | undefined {
  return typeof value === 'string' && value.length > 0
    ? value.slice(0, maxLength)
    : undefined;
}

function timestampFromISO(value: unknown): Timestamp | undefined {
  if (typeof value !== 'string') return undefined;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? undefined : Timestamp.fromDate(date);
}
