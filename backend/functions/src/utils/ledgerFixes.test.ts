// Regression tests for the 2026-07 ledger fixes.
//
// Every case here corresponds to a bug that was live in this repo. They are
// written to FAIL against the old code, so if one of these ever goes green in
// the wrong direction the regression is real, not theoretical.
//
// Run: npx tsc && node lib/utils/ledgerFixes.test.js

import {
  applyExpenseToNets,
  applySettlementToNets,
  createLedgerNets,
  type LedgerNets,
  ledgerIsSettled,
} from './groupLedgerBalance';
import { settlementSignature } from '../splitLedgerGuard';
import { rateLimitDocId } from '../middleware/rateLimit';

let failures = 0;
let checks = 0;

function check(name: string, actual: unknown, expected: unknown): void {
  checks += 1;
  if (actual === expected) {
    console.log(`  ok    ${name}`);
  } else {
    failures += 1;
    console.error(`  FAIL  ${name}\n        expected ${expected}, got ${actual}`);
  }
}

const A = 'uidA';
const B = 'uidB';
const C = 'uidC';

function expense(
  payer: string,
  amount: number,
  uids: string[],
  extra: Record<string, unknown> = {}
): Record<string, unknown> {
  const share = amount / uids.length;
  const splitAmounts: Record<string, number> = {};
  for (const uid of uids) splitAmounts[uid] = share;
  return { paidBy: payer, amount, currency: 'USD', participants: uids, splitAmounts, ...extra };
}

function netFor(nets: LedgerNets, x: string, y: string): number {
  for (const pair of nets.values()) {
    if ((pair.a === x && pair.b === y) || (pair.a === y && pair.b === x)) return pair.net;
  }
  return 0;
}

// ---------------------------------------------------------------------------
// F1 — a duplicated participant must not be charged twice
// ---------------------------------------------------------------------------
console.log('\nF1 duplicate participant');
{
  // ["A","B","B"] with splitAmounts {A:50,B:50}. `participants` is an array so
  // the repeat survives; `splitAmounts` is a map so it does not. The old loop
  // charged B once per array element — 100 instead of 50 — and the payer's
  // device then disagreed with the victim's about the size of the debt.
  const nets = createLedgerNets();
  applyExpenseToNets(nets, {
    paidBy: A,
    amount: 100,
    currency: 'USD',
    participants: [A, B, B],
    splitAmounts: { [A]: 50, [B]: 50 },
  });
  check('duplicated uid charged exactly once', Math.abs(netFor(nets, A, B)), 50);

  // A triple, and a duplicate of the PAYER (which must stay skipped).
  const nets2 = createLedgerNets();
  applyExpenseToNets(nets2, {
    paidBy: A,
    amount: 90,
    currency: 'USD',
    participants: [A, A, B, B, B],
    splitAmounts: { [A]: 45, [B]: 45 },
  });
  check('repeated payer + triple participant', Math.abs(netFor(nets2, A, B)), 45);

  // The honest case must be unaffected.
  const nets3 = createLedgerNets();
  applyExpenseToNets(nets3, expense(A, 100, [A, B]));
  check('ordinary two-party expense unchanged', Math.abs(netFor(nets3, A, B)), 50);
}

// ---------------------------------------------------------------------------
// H3 — debt between two people who BOTH left must still block deletion
// ---------------------------------------------------------------------------
console.log('\nH3 departed-member debt');
{
  // A owes B; both have since left, so the roster is [C] alone. The old
  // pairwise branch asked "does this pair touch a CURRENT member?", answered
  // no, declared the group settled — and the deletion cascade then destroyed
  // the record of money A still owed B.
  const nets = createLedgerNets();
  applyExpenseToNets(nets, expense(B, 200, [A, B]));
  check('pairwise: debt between two leavers blocks delete', ledgerIsSettled(nets, [C], false), false);
  check('simplified: same ledger also blocks delete', ledgerIsSettled(nets, [C], true), false);

  // Genuinely settled must still be deletable — the fix must not make the
  // cascade permanently refuse to clean up.
  const squared = createLedgerNets();
  applyExpenseToNets(squared, expense(B, 200, [A, B]));
  applySettlementToNets(squared, { fromUid: A, toUid: B, amount: 100, currency: 'USD' });
  check('settled leaver ledger still deletable', ledgerIsSettled(squared, [C], false), true);

  // And a debt involving a current member is unchanged.
  const withMember = createLedgerNets();
  applyExpenseToNets(withMember, expense(C, 100, [C, A]));
  check('debt touching a current member still blocks', ledgerIsSettled(withMember, [C], false), false);
}

// ---------------------------------------------------------------------------
// M3 — the note distinguishes two genuine payments of the same amount
// ---------------------------------------------------------------------------
console.log('\nM3 duplicate-payment signature');
{
  const base = { fromUid: B, toUid: A, amount: 20, currency: 'USD' };
  const coffee = settlementSignature({ ...base, note: 'coffee' });
  const cinema = settlementSignature({ ...base, note: 'cinema' });
  check('different notes are different payments', coffee === cinema, false);

  // A true double-entry — same note, same everything — must still collide.
  check(
    'identical notes still collide',
    settlementSignature({ ...base, note: 'coffee' }) === coffee,
    true
  );
  // Whitespace and case are presentation, not identity.
  check(
    'note comparison ignores case and padding',
    settlementSignature({ ...base, note: '  Coffee  ' }) === coffee,
    true
  );
  // A missing note must not crash or accidentally match a described payment.
  check(
    'absent note differs from a described payment',
    settlementSignature(base) === coffee,
    false
  );
  // Two undescribed payments still collide, which is the conservative default.
  check(
    'two undescribed payments still collide',
    settlementSignature(base) === settlementSignature({ ...base }),
    true
  );
  // Scope still separates.
  check(
    'group scope still separates',
    settlementSignature({ ...base, note: 'x', groupId: 'g1' }) ===
      settlementSignature({ ...base, note: 'x', groupId: 'g2' }),
    false
  );
}

// ---------------------------------------------------------------------------
// M7 — rate-limit keys are per (bucket, user, window)
// ---------------------------------------------------------------------------
console.log('\nM7 rate limiter keying');
{
  const windowMs = 60_000;
  const t0 = 1_800_000_000_000;
  check(
    'same user+bucket+window shares a counter',
    rateLimitDocId('split', A, t0, windowMs) === rateLimitDocId('split', A, t0 + 5_000, windowMs),
    true
  );
  check(
    'next window is a new counter',
    rateLimitDocId('split', A, t0, windowMs) === rateLimitDocId('split', A, t0 + 61_000, windowMs),
    false
  );
  check(
    'different users never share',
    rateLimitDocId('split', A, t0, windowMs) === rateLimitDocId('split', B, t0, windowMs),
    false
  );
  check(
    'different buckets never share',
    rateLimitDocId('split', A, t0, windowMs) === rateLimitDocId('support', A, t0, windowMs),
    false
  );
  // A uid containing a slash would otherwise change the document PATH.
  check(
    'path separators are neutralised',
    rateLimitDocId('split', 'evil/../../admin', t0, windowMs).includes('/'),
    false
  );
}

// ---------------------------------------------------------------------------
// Guard rails that must survive all of the above
// ---------------------------------------------------------------------------
console.log('\ninvariants that must not regress');
{
  // Negative shares still cannot move money.
  const nets = createLedgerNets();
  applyExpenseToNets(nets, {
    paidBy: A,
    amount: 100,
    currency: 'USD',
    participants: [A, B],
    splitAmounts: { [A]: 150, [B]: -50 },
  });
  check('negative share clamped to zero', netFor(nets, A, B), 0);

  // Integrity-flagged documents stay out of balance math.
  const flagged = createLedgerNets();
  applyExpenseToNets(flagged, expense(A, 100, [A, B], { integrityFlagged: true }));
  check('flagged expense ignored', flagged.size, 0);

  // Currencies never merge.
  const mixed = createLedgerNets();
  applyExpenseToNets(mixed, expense(A, 100, [A, B]));
  applyExpenseToNets(mixed, expense(A, 100, [A, B], { currency: 'EUR' }));
  check('separate currency buckets', mixed.size, 2);
}

console.log(
  `\n${failures === 0 ? 'PASS' : 'FAIL'} — ${checks - failures}/${checks} checks passed\n`
);
process.exit(failures === 0 ? 0 : 1);
