import { Request, Response, NextFunction } from 'express';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';

// Per-user rate limiter, backed by Firestore so the quota is GLOBAL.
//
// WHY THIS IS NOT AN IN-MEMORY MAP ANY MORE
//
// It used to be a module-level `Map` in the function instance. Cloud Functions
// v2 scales horizontally, so each warm instance held its own counter and the
// effective limit was (configured limit × number of live instances). Issuing
// requests concurrently — the exact shape of an abuse loop — spread them
// across instances and sailed past the cap.
//
// That mattered most for the tightest bucket. `/split/lookup-email` is an
// email-existence oracle by design, and its 8/min budget was sized to stop a
// breach list being replayed against the user base. A limit a caller can
// multiply just by opening parallel connections was not providing that.
//
// The counter now lives in one document per (bucket, user, window) and is
// incremented in a transaction, so every instance contends on the same row.
//
// FAIL-OPEN, DELIBERATELY. If Firestore is unreachable the request is allowed
// through rather than rejected: this is a cost-and-abuse guard, not an
// authorization control (App Check and auth are), and a datastore blip should
// degrade throttling rather than take the whole API down.

interface RateLimitOptions {
  /** Bucket name so different route groups don't share a counter. */
  name: string;
  /** Max requests allowed per window. */
  limit: number;
  /** Window length in milliseconds. */
  windowMs: number;
}

/** Server-only collection; no client rule grants access to it. */
export const RATE_LIMIT_COLLECTION = 'rateLimits';

/**
 * Fixed-window document id.
 *
 * Flooring the timestamp to the window means the id CHANGES when the window
 * rolls, so counters reset without needing a sweep — an expired document is
 * simply never read again. A TTL policy on `expiresAt` reclaims the storage
 * (configure it on the `rateLimits` collection in the Firebase console).
 */
export function rateLimitDocId(
  name: string,
  uid: string,
  now: number,
  windowMs: number
): string {
  const windowStart = Math.floor(now / windowMs) * windowMs;
  // Firebase uids are [A-Za-z0-9], but sanitise anyway: a '/' would change the
  // document PATH rather than the id, silently writing somewhere else.
  const safeUid = uid.replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 128);
  return `${name}__${safeUid}__${windowStart}`;
}

export function rateLimit(options: RateLimitOptions) {
  const { name, limit, windowMs } = options;

  return (req: Request, res: Response, next: NextFunction): void => {
    const uid = (res.locals.uid as string | undefined) ?? 'anonymous';
    const now = Date.now();
    const windowStart = Math.floor(now / windowMs) * windowMs;
    const resetAt = windowStart + windowMs;
    const docId = rateLimitDocId(name, uid, now, windowMs);

    void (async () => {
      let allowed = true;
      try {
        const db = getFirestore();
        const ref = db.collection(RATE_LIMIT_COLLECTION).doc(docId);
        allowed = await db.runTransaction(async (tx) => {
          const snap = await tx.get(ref);
          const count = (snap.exists ? (snap.data()?.count as number | undefined) : 0) ?? 0;
          if (count >= limit) return false;
          tx.set(
            ref,
            {
              count: count + 1,
              bucket: name,
              uid,
              windowStart: Timestamp.fromMillis(windowStart),
              expiresAt: Timestamp.fromMillis(resetAt + windowMs),
            },
            { merge: true }
          );
          return true;
        });
      } catch {
        // See the fail-open note above: throttling degrades, the API does not.
        allowed = true;
      }

      if (!allowed) {
        const retryAfter = Math.max(1, Math.ceil((resetAt - Date.now()) / 1000));
        res.set('Retry-After', String(retryAfter));
        res
          .status(429)
          .json({ error: 'Too many requests — please slow down and try again shortly.' });
        return;
      }
      next();
    })();
  };
}
