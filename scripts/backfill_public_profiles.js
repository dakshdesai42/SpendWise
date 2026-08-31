#!/usr/bin/env node
/**
 * One-time migration: create/refresh a `publicProfiles/{uid}` document for
 * every existing user, mirroring ONLY their display name + photo.
 *
 * WHY: the `users/{uid}` doc is now owner-only (it holds private fields —
 * currency, streaks, achievements, timestamps). Other users read a person's
 * name/photo from `publicProfiles` instead. New accounts write this at signup;
 * this backfills everyone who existed before the change.
 *
 * RUN IT BEFORE (or at the same time as) deploying the new rules, so nobody's
 * friend list / group roster / search goes blank in the gap.
 *
 * Names are sanitized to match the rules: single line, trimmed, <= 80 chars.
 *
 * RUN (from backend/functions, where firebase-admin is installed):
 *
 *   export GOOGLE_APPLICATION_CREDENTIALS=/absolute/path/serviceAccount.json
 *   export GCLOUD_PROJECT=spendwise-5f4ed
 *
 *   node ../../scripts/backfill_public_profiles.js            # dry run
 *   node ../../scripts/backfill_public_profiles.js --apply    # write
 */
const admin = require('firebase-admin');

const APPLY = process.argv.includes('--apply');

admin.initializeApp();
const db = admin.firestore();

// Strip control characters (0x00-0x1F and 0x7F), collapse whitespace, bound
// to 80 chars — matching the security-rules cap and blocking multi-line names.
const CONTROL_CHARS = /[\u0000-\u001F\u007F]+/g;

function sanitizeName(raw) {
  const collapsed = String(raw || '')
    .replace(CONTROL_CHARS, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  const bounded = collapsed.slice(0, 80);
  return bounded.length > 0 ? bounded : 'SpendWise User';
}

async function main() {
  const snap = await db.collection('users').get();
  let written = 0;

  let batch = db.batch();
  let pending = 0;

  for (const doc of snap.docs) {
    const data = doc.data() || {};
    const payload = {
      displayName: sanitizeName(data.displayName),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    };
    if (typeof data.photoURL === 'string' && data.photoURL.length > 0) {
      payload.photoURL = data.photoURL.slice(0, 2000);
    }

    if (!APPLY) {
      written++;
      continue;
    }

    batch.set(db.collection('publicProfiles').doc(doc.id), payload, { merge: true });
    pending++;
    written++;

    if (pending >= 450) {
      await batch.commit();
      batch = db.batch();
      pending = 0;
    }
  }

  if (APPLY && pending > 0) {
    await batch.commit();
  }

  console.log(`users scanned:         ${snap.size}`);
  console.log(`publicProfiles ${APPLY ? 'written' : 'to write'}: ${written}`);
  if (!APPLY) console.log('\nDry run only. Re-run with --apply to write.');
}

main()
  .then(() => process.exit(0))
  .catch((err) => {
    console.error('backfill failed:', err);
    process.exit(1);
  });
