import { Request, Response, NextFunction } from 'express';
import { getAppCheck } from 'firebase-admin/app-check';

// App Check enforcement.
//
// The client registers an App Attest provider, but that attestation is only
// meaningful if the server VERIFIES it. This middleware requires a valid
// `X-Firebase-AppCheck` token on every API request, so calls that don't come
// from a genuine, unmodified build of the app (curl, scripts, tampered
// binaries) are rejected before they touch auth or the database.
//
// Rollout safety:
//   - Skipped automatically under the Functions emulator (local dev).
//   - Can be disabled with APP_CHECK_ENFORCED=false while the client build
//     that sends tokens is still rolling out. Turn it on (default) once the
//     FirebaseAppCheck SPM product is shipping in the app AND App Check is
//     enforced for Firestore/Storage in the console.
export async function appCheckMiddleware(
  req: Request,
  res: Response,
  next: NextFunction
): Promise<void> {
  // Emulator: App Check tokens aren't minted locally — don't lock dev out.
  if (process.env.FUNCTIONS_EMULATOR === 'true') {
    next();
    return;
  }

  // ⚠️ CURRENTLY DISABLED IN DEPLOYED CONFIG (APP_CHECK_ENFORCED=false).
  //
  // While this is off, App Check provides NO protection, and two other
  // controls in this codebase name it as their backstop:
  //   • the comment at the top of this file ("calls that don't come from a
  //     genuine, unmodified build ... are rejected")
  //   • middleware/rateLimit.ts ("App Check is the primary defense against
  //     non-app callers")
  // Neither statement is true until this is flipped. Every route is reachable
  // from curl with any valid ID token, including /split/lookup-email, which is
  // an email-existence oracle by design.
  //
  // TO ENABLE: confirm the App Check-enabled client build is broadly live
  // (check the Firebase console's App Check metrics for unverified request
  // volume), then set APP_CHECK_ENFORCED=true and redeploy. Flipping it while
  // older builds are still in the wild returns 401 on every API call for those
  // users. A log line is emitted on each skipped request so the gap is visible
  // in Cloud Logging rather than only in this comment.
  if (process.env.APP_CHECK_ENFORCED === 'false') {
    console.warn(
      '[appcheck] ENFORCEMENT DISABLED — request allowed without attestation. ' +
        'Set APP_CHECK_ENFORCED=true once the App Check client build has rolled out.'
    );
    next();
    return;
  }

  const token = req.header('X-Firebase-AppCheck');
  if (!token) {
    res.status(401).json({ error: 'Missing App Check token' });
    return;
  }

  try {
    await getAppCheck().verifyToken(token);
    next();
  } catch {
    // Never echo verification internals — a bad/expired/forged token is just
    // "unauthorized" to the caller.
    res.status(401).json({ error: 'Invalid App Check token' });
  }
}
