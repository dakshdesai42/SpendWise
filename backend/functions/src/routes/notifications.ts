import { Router } from 'express';
import { getFirestore } from 'firebase-admin/firestore';
import {
  buildQueuedNotificationData,
  PushNotificationPayload,
  sendNotificationToUser,
} from '../utils/pushNotifications';

const router = Router();

router.post('/send-now', async (req, res, next) => {
  try {
    const userId = requiredString(req.body?.userId, 'userId');
    const payload = parsePayload(req.body);
    const result = await sendNotificationToUser(userId, payload);

    res.json({
      ok: true,
      sent: result.successCount,
      failed: result.failureCount,
      devices: result.tokenCount,
    });
  } catch (error) {
    next(error);
  }
});

router.post('/queue', async (req, res, next) => {
  try {
    const userId = requiredString(req.body?.userId, 'userId');
    const payload = parsePayload(req.body);
    const sendAt = parseSendAt(req.body?.sendAt);

    const ref = await getFirestore()
      .collection('users')
      .doc(userId)
      .collection('notificationQueue')
      .add(buildQueuedNotificationData(userId, payload, sendAt));

    res.status(201).json({
      ok: true,
      notificationId: ref.id,
      sendAt: sendAt.toISOString(),
    });
  } catch (error) {
    next(error);
  }
});

export { router as notificationsRouter };

function parsePayload(body: Record<string, unknown>): PushNotificationPayload {
  const title = requiredString(body?.title, 'title');
  const messageBody = requiredString(body?.body, 'body');
  const type = optionalString(body?.type) ?? 'custom';
  const destination = optionalString(body?.destination);
  const deepLink = optionalString(body?.deepLink);

  return {
    title,
    body: messageBody,
    type,
    destination,
    deepLink,
    data: sanitizeCustomData(body?.data),
  };
}

function parseSendAt(rawValue: unknown): Date {
  if (typeof rawValue !== 'string' || rawValue.trim().length === 0) {
    return new Date();
  }

  const parsed = new Date(rawValue);
  if (Number.isNaN(parsed.getTime())) {
    throw new Error('sendAt must be a valid ISO-8601 date string.');
  }

  return parsed;
}

function sanitizeCustomData(
  rawValue: unknown
): Record<string, string | number | boolean | null | undefined> {
  if (!rawValue || typeof rawValue !== 'object' || Array.isArray(rawValue)) {
    return {};
  }

  const entries = Object.entries(rawValue as Record<string, unknown>).filter(([, value]) => {
    return (
      value === null ||
      value === undefined ||
      typeof value === 'string' ||
      typeof value === 'number' ||
      typeof value === 'boolean'
    );
  });

  return Object.fromEntries(entries) as Record<
    string,
    string | number | boolean | null | undefined
  >;
}

function requiredString(value: unknown, fieldName: string): string {
  const parsed = optionalString(value);
  if (!parsed) {
    throw new Error(`${fieldName} is required.`);
  }
  return parsed;
}

function optionalString(value: unknown): string | undefined {
  if (typeof value !== 'string') {
    return undefined;
  }

  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}
