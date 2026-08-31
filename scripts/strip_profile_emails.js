#!/usr/bin/env node
/**
 * One-time migration: remove the `email` field from every users/{uid} profile
 * document.
 *
 * WHY: profile docs are readable by any signed-in user (needed for name/photo
 * in the social graph). A readable `email` field can be range-queried to
 * harvest the entire user base's addresses. Email now lives only in Firebase
 * Auth; add-by-email resolves through the backend /split/lookup-email endpoint.
 *
 * This script does NOT touch Firebase Auth — nobody's login email changes. It
 * only deletes the denormalized copy from Firestore profile docs.
 *
 * RUN (from backend/functions, where firebase-admin is installed):
 *
 *   # Auth with a service account that can write Firestore:
 *   export GOOGLE_APPLICATION_CREDENTIALS=/absolute/path/serviceAccount.json
 *   export GCLOUD_PROJECT=spendwise-5f4ed
 *
 *   node ../../scripts/strip_profile_emails.js            # dry run (counts only)
 *   node ../../scripts/strip_profile_emails.js --apply    # actually delete
 *
 * Note: friend-edge docs under users/{uid}/friends may still carry a private
 * denormalized email; those are owner-only readable and are not a leak, so
 * they are intentionally left alone.
 */
const admin = require('firebase-admin');

const APPLY = process.argv.includes('--apply');

admin.initializeApp();
const db = admin.firestore();

async function main() {
  const snap = await db.collection('users').get();
  let withEmail = 0;
  let cleaned = 0;

  // Batches are capped at 500 writes.
  let batch = db.batch();
  let pending = 0;

  for (const doc of snap.docs) {
    if (!('email' in (doc.data() || {}))) continue;
    withEmail++;
    if (!APPLY) continue;

    batch.update(doc.ref, { email: admin.firestore.FieldValue.delete() });
    pending++;
    cleaned++;

    if (pending >= 450) {
      await batch.commit();
      batch = db.batch();
      pending = 0;
    }
  }

  if (APPLY && pending > 0) {
    await batch.commit();
  }

  console.log(`users scanned:        ${snap.size}`);
  console.log(`docs with 'email':    ${withEmail}`);
  if (APPLY) {
    console.log(`docs cleaned:         ${cleaned}`);
  } else {
    console.log(`\nDry run only. Re-run with --apply to delete the field.`);
  }
}

main()
  .then(() => process.exit(0))
  .catch((err) => {
    console.error('migration failed:', err);
    process.exit(1);
  });
