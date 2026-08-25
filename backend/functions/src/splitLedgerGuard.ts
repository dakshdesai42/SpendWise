import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { onDocumentCreated, onDocumentDeleted } from 'firebase-functions/v2/firestore';

// ---------------------------------------------------------------------------
// Split ledger guard — SERVER-AUTHORITATIVE duplicate defense
//
// The client has a duplicate guard, but it only protects the device doing
// the tap. The double that actually corrupts a ledger is cross-device: you
// record a payment, your friend records the SAME handover from their phone a
// minute later. Two docs, the balance overshoots and FLIPS. No client can
// stop a write on another device — only the server sits above all of them.
//
// On every settlement CREATE this recomputes the doc's "signature" (parties,
// amount, currency, scope) and, if an earlier settlement with the same
// signature already exists inside a short window, flags the LATER one:
//
//   integrityFlagged: true
//   integrityReason: 'suspected_duplicate'
//
// The apps already drop integrityFlagged docs from balance math (settlements
// and expenses alike), so a flagged duplicate stops corrupting balances the
// instant it lands — without deleting anyone's record. Deletion stays the
// user's decision (the in-app "Recorded twice?" card); the server's job is
// only to stop the bleeding automatically and leave an auditable trail.
//
// CANONICAL CHOICE is deterministic and race-safe: among all same-signature
// docs, the earliest createdAt wins (docId breaks ties). A doc flags ITSELF
// only when it isn't canonical — so whichever of two concurrently-created
// docs is non-canonical flags, and the canonical one never does, regardless
// of which trigger runs first. `onDocumentCreated` (not `onWritten`) means
// the flag-update can't re-trigger this function.
// ---------------------------------------------------------------------------

type Data = Record<string, unknown>;

// Shared with the repair sweep so write-time and after-the-fact detection
// use the EXACT same notion of "the same payment".
export const DUPLICATE_WINDOW_MS = 6 * 60 * 60 * 1000;

const str = (v: unknown): string => (typeof v === 'string' ? v : '');
const numOf = (v: unknown): number | undefined =>
  typeof v === 'number' && Number.isFinite(v) ? v : undefined;

export function toMillis(v: unknown): number | undefined {
  if (v && typeof v === 'object' && typeof (v as { toMillis?: () => number }).toMillis === 'function') {
    return (v as { toMillis: () => number }).toMillis();
  }
  return undefined;
}

/** cents-precise money key so 62.5 and 62.50 collide. */
function cents(v: unknown): number {
  return Math.round((numOf(v) ?? 0) * 100);
}

function settlementCurrency(data: Data): string {
  return str(data.settlementCurrency) || str(data.currency) || 'USD';
}

/**
 * The note, normalised for comparison: trimmed, collapsed whitespace,
 * lower-cased. "Coffee" and " coffee " are the same note; "coffee" and
 * "cinema" are not.
 */
function normalisedNote(data: Data): string {
  return str(data.note).trim().replace(/\s+/g, ' ').toLowerCase();
}

/**
 * Same real-world handover ⇒ same signature. Scope-aware.
 *
 * THE NOTE IS PART OF THE IDENTITY. Without it the signature was just
 * (parties, amount, currency, scope), so two DIFFERENT payments that happened
 * to match — £20 to your flatmate for coffee at 09:00 and £20 for cinema
 * tickets at 14:00 — collided inside the 6-hour window and the second was
 * flagged as a duplicate and dropped from balance math. The payer's debt then
 * silently persisted. People settle repeatedly in round numbers, so that
 * collision is common, not exotic. Two payments the user bothered to describe
 * differently are, by the user's own account, different payments.
 */
export function settlementSignature(data: Data): string {
  return [
    str(data.fromUid),
    str(data.toUid),
    cents(data.amount),
    settlementCurrency(data),
    str(data.groupId),
    normalisedNote(data),
  ].join('|');
}

export const guardSettlementDuplicates = onDocumentCreated(
  {
    document: 'settlements/{settlementId}',
    region: 'us-central1',
    // Same reasoning as validateSplitExpenseIntegrity: this is the only
    // cross-device duplicate defense, and a dropped invocation means a double
    // payment silently overshoots and FLIPS a balance. Flagging is idempotent
    // (canonical choice is deterministic), so retrying cannot double-flag.
    retry: true,
  },
  async (event) => {
    const snap = event.data;
    if (!snap) return;
    const data = snap.data() as Data;
    const settlementId = event.params.settlementId as string;

    // Never re-judge a doc already flagged (e.g. a client that wrote the
    // field itself) or one missing the fields we key on.
    if (data.integrityFlagged === true) return;
    const fromUid = str(data.fromUid);
    const toUid = str(data.toUid);
    if (!fromUid || !toUid || (numOf(data.amount) ?? 0) <= 0) return;

    const db = getFirestore();
    // Query the narrow pair (fromUid+toUid); filter the rest in memory. A
    // single pair's settlement count is small, so no composite index needed.
    const pairSnap = await db
      .collection('settlements')
      .where('fromUid', '==', fromUid)
      .where('toUid', '==', toUid)
      .get();

    const mySignature = settlementSignature(data);
    // SERVER TIME, NOT THE DOCUMENT'S OWN CLAIM. `createdAt` arrives on the
    // write, and the canonical choice below is "earliest wins". Reading this
    // doc's own createdAt let a tampered client backdate itself to 1970: its
    // copy became canonical (so it was never flagged) AND no genuine later
    // payment fell inside the 6-hour window of it, so the duplicate defense
    // silently switched itself off for that attacker. `event.time` is the
    // Firestore commit time and is not client-writable.
    //
    // Cohort members still use their stored createdAt, which rules now pin to
    // `request.time` on create — see the settlements rule in firestore.rules.
    const myCreated = Date.parse(event.time) || toMillis(data.createdAt) || Date.now();

    // Gather same-signature docs (including this one) that are live and
    // unflagged, within the window of this doc.
    const cohort: Array<{ id: string; created: number }> = [];
    for (const doc of pairSnap.docs) {
      const other = doc.data() as Data;
      if (other.integrityFlagged === true) continue;
      if (settlementSignature(other) !== mySignature) continue;
      const created = toMillis(other.createdAt) ?? myCreated;
      // Only docs within the window on either side count as the same event.
      if (Math.abs(created - myCreated) > DUPLICATE_WINDOW_MS) continue;
      cohort.push({ id: doc.id, created });
    }

    // Alone in its signature ⇒ nothing to do.
    if (cohort.length < 2) return;

    // Canonical = earliest createdAt, docId as deterministic tiebreak.
    cohort.sort((a, b) => (a.created !== b.created ? a.created - b.created : a.id.localeCompare(b.id)));
    const canonicalId = cohort[0].id;

    // This doc flags itself ONLY when it isn't canonical — so exactly the
    // later copies get flagged, never the original, and never both.
    if (settlementId === canonicalId) return;

    console.warn(
      `[ledger-guard] flagging duplicate settlement ${settlementId} ` +
        `(canonical=${canonicalId}, sig=${mySignature})`
    );
    await snap.ref.set(
      { integrityFlagged: true, integrityReason: 'suspected_duplicate' },
      { merge: true }
    );
  }
);

// ---------------------------------------------------------------------------
// THE OTHER HALF: un-flagging when the canonical copy goes away.
//
// `guardSettlementDuplicates` only ever ADDS `integrityFlagged`. There was no
// path anywhere that removed it: `splitIntegrity`'s clear-the-flag branch is
// scoped to splitExpenses, `repairSplitLedger` only adds, and `firestore.rules`
// grants no `allow update` on settlements at all — so no client could clear it
// either. A flag was permanent.
//
// That turned a reasonable safety measure into a way to erase a real payment.
// Both sides exclude flagged settlements from balance math and the app drops
// them at decode, so a flagged doc is invisible everywhere. Delete the copy
// that was chosen as canonical and the genuine payment behind it stayed
// flagged forever: the debt came back and the record vanished from the payer's
// own app, with nothing on screen to say so.
//
// It did not need an attacker. Two honest same-amount payments to the same
// person inside the six-hour window — "here's ₹500", "here's ₹500 for the
// cab" — collide on the signature, and the client's own duplicate guard only
// covers ten minutes. But it enabled one: any group member may record a
// payment between two OTHER members, so a decoy matching a payment someone is
// about to make would flag THEIR copy, and deleting the decoy left it
// stranded. That handed a third party the effect of a deletion the rules
// deliberately deny them.
//
// Re-running the cohort on delete closes it. Note this must consider FLAGGED
// docs too, unlike the create path: they are exactly the candidates that may
// now deserve to be canonical.
// ---------------------------------------------------------------------------

/// One surviving same-signature settlement, as the un-flag decision sees it.
export interface DuplicateCohortEntry {
  id: string;
  created: number;
  flagged: boolean;
  reason: string;
}

/// Which settlement (if any) should have its duplicate flag cleared once the
/// deleted document is out of the cohort.
///
/// Ordering matches the create path exactly — earliest `createdAt`, docId as
/// tiebreak — so the two halves never disagree about who is canonical.
///
/// Returns null when nothing should change: an empty cohort, a canonical that
/// was never flagged, or a flag some OTHER check set. That last guard matters:
/// `repairSplitLedger` and the expense-integrity trigger flag documents for
/// unrelated reasons, and clearing those would overturn a verdict this guard
/// did not make.
export function settlementToUnflag(cohort: DuplicateCohortEntry[]): string | null {
  if (cohort.length === 0) return null;
  if (!cohort.some((entry) => entry.flagged)) return null;

  const ordered = [...cohort].sort((a, b) =>
    a.created !== b.created ? a.created - b.created : a.id.localeCompare(b.id)
  );
  const canonical = ordered[0];
  if (!canonical.flagged || canonical.reason !== 'suspected_duplicate') return null;
  return canonical.id;
}

export const unflagSettlementOnCanonicalDelete = onDocumentDeleted(
  {
    document: 'settlements/{settlementId}',
    region: 'us-central1',
    // A dropped invocation leaves a real payment invisible and a settled debt
    // reopened. Re-running is safe: the canonical choice is deterministic, so
    // a retry reaches the same answer and clearing an already-clear flag is a
    // no-op.
    retry: true,
  },
  async (event) => {
    const snap = event.data;
    if (!snap) return;
    const deleted = snap.data() as Data;
    const deletedId = event.params.settlementId as string;

    const fromUid = str(deleted.fromUid);
    const toUid = str(deleted.toUid);
    if (!fromUid || !toUid) return;

    const db = getFirestore();
    const pairSnap = await db
      .collection('settlements')
      .where('fromUid', '==', fromUid)
      .where('toUid', '==', toUid)
      .get();

    const signature = settlementSignature(deleted);
    const deletedCreated = toMillis(deleted.createdAt) ?? Date.now();

    // Every surviving same-signature doc in the window — INCLUDING flagged
    // ones. The create path skips flagged docs because it is choosing among
    // live records; here they are the whole point.
    const cohort: DuplicateCohortEntry[] = [];
    for (const doc of pairSnap.docs) {
      if (doc.id === deletedId) continue;
      const other = doc.data() as Data;
      if (settlementSignature(other) !== signature) continue;
      const created = toMillis(other.createdAt) ?? deletedCreated;
      if (Math.abs(created - deletedCreated) > DUPLICATE_WINDOW_MS) continue;
      cohort.push({
        id: doc.id,
        created,
        flagged: other.integrityFlagged === true,
        reason: str(other.integrityReason),
      });
    }

    const target = settlementToUnflag(cohort);
    if (!target) return;

    console.warn(
      `[ledger-guard] unflagging ${target} — its canonical copy ` +
        `${deletedId} was deleted (sig=${signature})`
    );
    await db.doc(`settlements/${target}`).set(
      { integrityFlagged: FieldValue.delete(), integrityReason: FieldValue.delete() },
      { merge: true }
    );
  }
);
