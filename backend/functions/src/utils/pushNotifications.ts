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
}

const authorizedStatuses = new Set(['authorized', 'provisional', 'ephemeral']);

export async function sendNotificationToUser(
  userId: string,
  payload: PushNotificationPayload
): Promise<PushSendResult> {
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
  const eligibleDocs = docs.filter((doc) => canReceivePush(doc.data() as PushDeviceDocument));
  const tokens = eligibleDocs
    .map((doc) => (doc.data() as PushDeviceDocument).fcmToken ?? '')
    .filter((token) => token.length > 0);

  if (tokens.length === 0) {
    return { successCount: 0, failureCount: 0, tokenCount: 0 };
  }

  const message: MulticastMessage = {
    tokens,
    notification: {
      title: payload.title,
      body: payload.body,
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
  await cleanupInvalidTokens(eligibleDocs, response);

  return {
    successCount: response.successCount,
    failureCount: response.failureCount,
    tokenCount: tokens.length,
  };
}

export function buildQueuedNotificationData(
  userId: string,
  payload: PushNotificationPayload,
  sendAt: Date
): Record<string, unknown> {
  return {
    userId,
    title: payload.title,
    body: payload.body,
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
      device.nudgesEnabled !== false &&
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
    data[key] = String(value);
  }

  return data;
}

async function cleanupInvalidTokens(
  docs: QueryDocumentSnapshot[],
  response: BatchResponse
): Promise<void> {
  const invalidCodes = new Set([
    'messaging/registration-token-not-registered',
    'messaging/invalid-argument',
  ]);

  await Promise.all(
    response.responses.map(async (result, index) => {
      if (result.success) {
        return;
      }

      const code = result.error?.code;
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
