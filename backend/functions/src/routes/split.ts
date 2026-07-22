import { Router, Request, Response } from 'express';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { safeError } from '../utils/safeError';

export const splitRouter = Router();

// ---------------------------------------------------------------------------
// POST /split/lookup-email
//
// Resolve an EXACT email address to a single SpendWise account, so "add a
// friend by email" keeps working without email ever living in the public
// user profile documents.
//
// Why this exists: profile docs are readable by any signed-in user (needed
// for name/photo in the social graph). If `email` sits on that doc, anyone
// can range-query it and harvest the whole user base's email list. Email now
// lives ONLY in Firebase Auth; this endpoint looks it up server-side with the
// Admin SDK and returns at most one match — no enumeration, no list access.
//
// Auth: enforced by authMiddleware (Bearer ID token + body.userId === uid).
// ---------------------------------------------------------------------------
splitRouter.post('/lookup-email', async (req: Request, res: Response) => {
  try {
    const requesterUid: string = res.locals.uid;
    const rawEmail = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';

    // Basic shape check — a malformed string never reaches Auth.
    if (!rawEmail || rawEmail.length > 320 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(rawEmail)) {
      res.status(400).json({ error: 'A valid email address is required.' });
      return;
    }

    let uid: string;
    try {
      const userRecord = await getAuth().getUserByEmail(rawEmail);
      uid = userRecord.uid;
    } catch {
      // getUserByEmail throws auth/user-not-found for unknown addresses.
      // Return a neutral 404 — never echo internal auth error details.
      res.status(404).json({ error: 'No SpendWise account uses that email yet.' });
      return;
    }

    if (uid === requesterUid) {
      res.status(400).json({ error: "That's your own email." });
      return;
    }

    // Public profile fields only (never the email back out).
    const profileSnap = await getFirestore().collection('users').doc(uid).get();
    const profile = profileSnap.data() ?? {};
    const displayName =
      typeof profile.displayName === 'string' && profile.displayName.trim().length > 0
        ? profile.displayName.trim()
        : 'SpendWise user';
    const photoURL = typeof profile.photoURL === 'string' ? profile.photoURL : null;

    res.json({ uid, displayName, photoURL });
  } catch (err) {
    console.error('lookup-email error:', safeError(err));
    res.status(500).json({ error: 'Could not look up that email right now.' });
  }
});
