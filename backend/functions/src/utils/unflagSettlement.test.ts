// The un-flag decision: which settlement stops being a "suspected duplicate"
// once the copy that outranked it is deleted.
//
// THE BUG THIS EXISTS FOR. `guardSettlementDuplicates` only ever ADDED
// `integrityFlagged`. Nothing removed it — the expense-integrity trigger's
// clear branch is scoped to splitExpenses, `repairSplitLedger` only adds, and
// `firestore.rules` grants no `allow update` on settlements at all. So the
// flag was permanent, and both server and client exclude flagged settlements
// from balance math while the app drops them at decode.
//
// Delete the copy chosen as canonical and the genuine payment behind it stayed
// flagged forever: the debt reappeared and the record vanished from the
// payer's own app with nothing on screen to explain it. Two honest same-amount
// payments within six hours were enough to trigger it; a group member
// recording a decoy payment between two OTHER members could cause it
// deliberately, which handed them the effect of a deletion the rules
// deliberately deny them.
//
// Run: npx tsc && node lib/utils/unflagSettlement.test.js

import { settlementToUnflag, type DuplicateCohortEntry } from '../splitLedgerGuard';

let failures = 0;
let checks = 0;

function check(label: string, actual: unknown, expected: unknown): void {
  checks += 1;
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) {
    failures += 1;
    console.error(`  FAIL ${label}\n    expected ${e}\n    actual   ${a}`);
  }
}

const dup = (id: string, created: number): DuplicateCohortEntry => ({
  id,
  created,
  flagged: true,
  reason: 'suspected_duplicate',
});

const live = (id: string, created: number): DuplicateCohortEntry => ({
  id,
  created,
  flagged: false,
  reason: '',
});

// --- The scenario from the finding -----------------------------------------

// A decoy landed first and became canonical; the victim's real payment was
// flagged behind it. The decoy is then deleted, leaving only the real one.
check('a lone flagged survivor is restored', settlementToUnflag([dup('real', 200)]), 'real');

// Same, with the survivor sitting among others: the earliest wins.
check(
  'the earliest survivor is the one restored',
  settlementToUnflag([dup('later', 300), dup('earliest', 100), dup('middle', 200)]),
  'earliest'
);

// --- When nothing should change ---------------------------------------------

check('an empty cohort changes nothing', settlementToUnflag([]), null);

check(
  'a cohort with no flags changes nothing',
  settlementToUnflag([live('a', 100), live('b', 200)]),
  null
);

// The deleted doc was a duplicate, not the canonical: the live original is
// still canonical and the remaining duplicates stay flagged.
check(
  'deleting a duplicate leaves the others flagged',
  settlementToUnflag([live('original', 100), dup('other-dupe', 300)]),
  null
);

// --- Flags this guard did not set are not ours to clear ---------------------

check(
  'a flag from another check is left alone',
  settlementToUnflag([{ id: 'x', created: 100, flagged: true, reason: 'amount_mismatch' }]),
  null
);

check(
  'a flag with no reason is left alone',
  settlementToUnflag([{ id: 'x', created: 100, flagged: true, reason: '' }]),
  null
);

// --- Determinism ------------------------------------------------------------

// Same ordering rule as the create path — earliest createdAt, docId as
// tiebreak — so the two halves can never disagree about who is canonical.
check(
  'ties break on the document id',
  settlementToUnflag([dup('bbb', 100), dup('aaa', 100)]),
  'aaa'
);

check(
  'input order does not matter',
  settlementToUnflag([dup('aaa', 100), dup('bbb', 100)]),
  settlementToUnflag([dup('bbb', 100), dup('aaa', 100)])
);

// The decision must not mutate its input — the caller still needs the cohort.
const input = [dup('later', 300), dup('earlier', 100)];
settlementToUnflag(input);
check('the cohort is not reordered in place', input.map((e) => e.id), ['later', 'earlier']);

// --- Result -----------------------------------------------------------------

if (failures > 0) {
  console.error(`FAIL — ${failures}/${checks} checks failed`);
  process.exit(1);
}
console.log(`PASS — ${checks}/${checks} checks passed`);
