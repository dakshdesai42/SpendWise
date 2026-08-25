import { getFirestore, FieldValue, QueryDocumentSnapshot } from 'firebase-admin/firestore';
import { BatchResponse, getMessaging, MulticastMessage } from 'firebase-admin/messaging';

type StringMap = Record<string, string>;

export interface PushNotificationPayload {
  title: string;
  body: string;
  type: string;
  destination?: string;
  deepLink?: string;
  data?: Record<string, string | number | boolean | null | undefined>;
}

interface PushDeviceDocument {
  fcmToken?: string;
  pushEnabled?: boolean;
  nudgesEnabled?: boolean;
  authorizationStatus?: string;
  platform?: string;
  timeZone?: string;
  lastNoExpenseNudgeDateKey?: string;
}

export interface PushSendResult {
  successCount: number;
  failureCount: number;
  tokenCount: number;
  failureCodes: string[];
  skippedReason?: 'muted-group';
}

const authorizedStatuses = new Set(['authorized', 'provisional', 'ephemeral']);

// ---- Payload truncation ----
// APNs rejects payloads over 4KB with messaging/invalid-argument — and a
// rejected payload used to get the TOKEN deleted (see cleanupInvalidTokens),
// silently unsubscribing a healthy device because of our own oversized
// message. User-authored text (expense descriptions, group names, notes)
// flows straight into title/body/data, so everything is clamped to sane
// notification lengths before it can sink a send.
const MAX_TITLE_LENGTH = 200;
const MAX_BODY_LENGTH = 512;
const MAX_DATA_VALUE_LENGTH = 1024;

/** Grapheme-safe-enough truncation (code points, so no split surrogates). */
function truncated(value: string, max: number): string {
  const chars = Array.from(value);
  if (chars.length <= max) {
    return value;
  }
  return `${chars.slice(0, Math.max(0, max - 1)).join('').trimEnd()}…`;
}

// ---- Fan-out rate limiting ----
// One document write can fan out to every member of a group, and every
// recipient becomes a multicast to all their devices. An unbounded
// Promise.all turns a large (or malicious) roster into a push storm and an
// FCM quota risk. Fan-outs are capped and run in small concurrent windows.
const MAX_FANOUT_RECIPIENTS = 50;
const FANOUT_CONCURRENCY = 8;

export async function runNotificationFanOut(
  label: string,
  tasks: Array<() => Promise<unknown>>
): Promise<void> {
  if (tasks.length > MAX_FANOUT_RECIPIENTS) {
    console.warn(
      `[push] fan-out capped label=${label} requested=${tasks.length} cap=${MAX_FANOUT_RECIPIENTS}`
    );
  }
  const capped = tasks.slice(0, MAX_FANOUT_RECIPIENTS);
  for (let index = 0; index < capped.length; index += FANOUT_CONCURRENCY) {
    // Settled, not raced-to-failure: one recipient's bad token must not
    // cancel the rest of the window.
    await Promise.allSettled(
      capped.slice(index, index + FANOUT_CONCURRENCY).map((task) => task())
    );
  }
}

export async function sendNotificationToUser(
  userId: string,
  payload: PushNotificationPayload
): Promise<PushSendResult> {
  // Per-group mute: the recipient's own doc lists groups they've silenced.
  // Every group push carries data.groupId, so one check covers them all.
  const groupId = payload.data?.groupId;
  if (typeof groupId === 'string' && groupId.length > 0) {
    try {
      const userDoc = await getFirestore().collection('users').doc(userId).get();
      const muted = userDoc.data()?.mutedGroupIds;
      if (Array.isArray(muted) && muted.includes(groupId)) {
        return {
          successCount: 0,
          failureCount: 0,
          tokenCount: 0,
          failureCodes: [],
          skippedReason: 'muted-group',
        };
      }
    } catch {
      // Mute check is best-effort — never block a notification on it.
    }
  }
  const snapshot = await getFirestore()
    .collection('users')
    .doc(userId)
    .collection('devices')
    .where('pushEnabled', '==', true)
    .get();

  // Diagnostic: how many device docs even have pushEnabled=true. If this is 0,
  // the recipient never registered for push (old build / declined prompt).
  const eligibility = snapshot.docs.map((doc) => {
    const d = doc.data() as PushDeviceDocument;
    return {
      platform: d.platform,
      authorizationStatus: d.authorizationStatus,
      hasToken: Boolean(d.fcmToken),
      nudgesEnabled: d.nudgesEnabled,
      canReceive: canReceivePush(d),
    };
  });
  console.log(
    `[push] user=${userId} type=${payload.type} pushEnabledDocs=${snapshot.size} ` +
      `eligible=${eligibility.filter((e) => e.canReceive).length} ` +
      `detail=${JSON.stringify(eligibility)}`
  );

  const result = await sendNotificationToDeviceDocs(snapshot.docs, payload);
  console.log(
    `[push] user=${userId} type=${payload.type} sent ` +
      `tokens=${result.tokenCount} success=${result.successCount} failure=${result.failureCount}`
  );
  return result;
}

export async function sendNotificationToDeviceDocs(
  docs: QueryDocumentSnapshot[],
  payload: PushNotificationPayload
): Promise<PushSendResult> {
  // Docs and tokens are built in ONE pass so their indices stay locked
  // together. They have to: `cleanupInvalidTokens` maps FCM's per-token
  // response back to a device doc BY INDEX, and deletes the doc FCM reported
  // as dead. Filtering the two lists separately (docs by eligibility, tokens
  // by non-empty) let any doc that passed eligibility with a blank token shift
  // the alignment — after which a "token not registered" verdict for device N
  // silently deletes device N+1, unsubscribing a perfectly healthy phone.
  const targets: Array<{ doc: QueryDocumentSnapshot; token: string }> = [];
  for (const doc of docs) {
    const device = doc.data() as PushDeviceDocument;
    if (!canReceivePush(device)) continue;
    const token = device.fcmToken ?? '';
    if (token.length === 0) continue;
    targets.push({ doc, token });
  }

  const eligibleDocs = targets.map((target) => target.doc);
  const tokens = targets.map((target) => target.token);

  if (tokens.length === 0) {
    return { successCount: 0, failureCount: 0, tokenCount: 0, failureCodes: [] };
  }

  const message: MulticastMessage = {
    tokens,
    notification: {
      title: truncated(payload.title, MAX_TITLE_LENGTH),
      body: truncated(payload.body, MAX_BODY_LENGTH),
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

  const response = await getMessaging().sendEachForMulticast(message);
  const failureCodes = Array.from(
    new Set(
      response.responses
        .filter((result) => !result.success)
        .map((result) => result.error?.code)
        .filter((code): code is string => Boolean(code))
    )
  );
  await cleanupInvalidTokens(eligibleDocs, response);

  if (failureCodes.length > 0) {
    console.error(
      `[push] FCM delivery failed type=${payload.type} failures=${response.failureCount} ` +
        `codes=${JSON.stringify(failureCodes)}`
    );
  }

  return {
    successCount: response.successCount,
    failureCount: response.failureCount,
    tokenCount: tokens.length,
    failureCodes,
  };
}

export function buildQueuedNotificationData(
  userId: string,
  payload: PushNotificationPayload,
  sendAt: Date
): Record<string, unknown> {
  return {
    userId,
    title: truncated(payload.title, MAX_TITLE_LENGTH),
    body: truncated(payload.body, MAX_BODY_LENGTH),
    type: payload.type,
    destination: payload.destination ?? null,
    deepLink: payload.deepLink ?? null,
    data: normalizeData(payload),
    status: 'queued',
    sendAt,
    createdAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  };
}

export function canReceivePush(device: PushDeviceDocument): boolean {
  return Boolean(
    device.platform === 'ios' &&
      device.pushEnabled &&
      device.fcmToken &&
      authorizedStatuses.has(device.authorizationStatus ?? '')
  );
}

function normalizeData(payload: PushNotificationPayload): StringMap {
  const data: StringMap = {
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
    data[key] = truncated(String(value), MAX_DATA_VALUE_LENGTH);
  }

  return data;
}

async function cleanupInvalidTokens(
  docs: QueryDocumentSnapshot[],
  response: BatchResponse
): Promise<void> {
  // ONLY tokens FCM says are gone. 'messaging/invalid-argument' is NOT a
  // dead token — it usually means the MESSAGE was malformed or oversized
  // (our bug, not the device's), and deleting the token for it silently
  // unsubscribed healthy devices. Payload problems get fixed in code;
  // a token only dies when FCM says "not registered".
  const invalidCodes = new Set(['messaging/registration-token-not-registered']);

  await Promise.all(
    response.responses.map(async (result, index) => {
      if (result.success) {
        return;
      }

      const code = result.error?.code;
      if (code === 'messaging/invalid-argument') {
        // Loud, because this is a payload bug on our side.
        console.error(
          `[push] invalid-argument from FCM (payload bug, token kept): ${result.error?.message ?? ''}`
        );
        return;
      }
      if (!code || !invalidCodes.has(code)) {
        return;
      }

      try {
        await docs[index]?.ref.delete();
      } catch (error) {
        console.error('Failed to remove invalid device token:', error);
      }
    })
  );
}
