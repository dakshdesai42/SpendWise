// Precision tests for the server-side balance mirror.
//
// The client does money in `Decimal`. The server cannot: Firestore has no
// decimal type, so every amount arrives as a float64 and `groupLedgerBalance`
// sums them as `number`. That is a deliberate constraint, not an oversight —
// but it means the "is this group settled?" gate, which decides whether a
// deleted group's ledger is DESTROYED, runs on floating point.
//
// These tests pin how much drift that actually produces, and where the
// SETTLED_EPSILON boundary sits.
//
// Run: npx tsc && node lib/utils/moneyPrecision.test.js

import {
  SETTLED_EPSILON,
  applyExpenseToNets,
  applySettlementToNets,
  createLedgerNets,
  ledgerIsSettled,
} from './groupLedgerBalance';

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

function checkNear(name: string, actual: number, expected: number, tolerance: number): void {
  checks += 1;
  if (Math.abs(actual - expected) <= tolerance) {
    console.log(`  ok    ${name} (${actual})`);
  } else {
    failures += 1;
    console.error(`  FAIL  ${name}\n        expected ~${expected} ±${tolerance}, got ${actual}`);
  }
}

const A = 'alice';
const B = 'bob';
const C = 'carol';

function expense(
  payer: string,
  amount: number,
  uids: string[],
  splitAmounts?: Record<string, number>,
  extra: Record<string, unknown> = {}
): Record<string, unknown> {
  const shares = splitAmounts ?? Object.fromEntries(uids.map((u) => [u, amount / uids.length]));
  return {
    paidBy: payer,
    amount,
    currency: 'USD',
    participants: uids,
    splitAmounts: shares,
    ...extra,
  };
}

function settlement(
  fromUid: string,
  toUid: string,
  amount: number,
  extra: Record<string, unknown> = {}
): Record<string, unknown> {
  return { fromUid, toUid, amount, currency: 'USD', ...extra };
}

function netOf(nets: ReturnType<typeof createLedgerNets>): number {
  let total = 0;
  for (const pair of nets.values()) total += pair.net;
  return total;
}

// --- The classic float shape ------------------------------------------------

console.log('\nfloating point, the classic cases');
{
  // 0.1 + 0.2 !== 0.3 in float64. If the ledger summed naively this is where
  // it would show.
  const nets = createLedgerNets();
  applyExpenseToNets(nets, expense(A, 0.3, [A, B], { [A]: 0.1, [B]: 0.2 }));
  applySettlementToNets(nets, settlement(B, A, 0.2));

  const residue = Math.abs(netOf(nets));
  checkNear('a 0.1/0.2 split settles to zero within float noise', residue, 0, 1e-12);
  check('and reads as settled', ledgerIsSettled(nets, [A, B], false), true);
}

// --- Drift across a long ledger --------------------------------------------

console.log('\ndrift across a long ledger');
{
  // A year of small shared bills, then paid off exactly. Each row is a
  // two-decimal value, which float64 represents to ~1e-16 relative error, so
  // 500 of them cannot approach the 0.01 threshold.
  const nets = createLedgerNets();
  let owed = 0;
  for (let i = 0; i < 500; i += 1) {
    applyExpenseToNets(nets, expense(A, 0.07, [A, B], { [A]: 0.03, [B]: 0.04 }));
    owed += 0.04;
  }
  applySettlementToNets(nets, settlement(B, A, owed));

  const residue = Math.abs(netOf(nets));
  checkNear('500 rows leave far less than a cent of drift', residue, 0, 1e-9);
  check('a fully repaid ledger reads settled', ledgerIsSettled(nets, [A, B], false), true);
}

// --- Where the epsilon actually sits ---------------------------------------

console.log('\nthe settled threshold');
{
  check('the threshold is one cent', SETTLED_EPSILON, 0.01);

  // Exactly a cent open: NOT settled. This is the boundary that protects a
  // real debt from being deleted with the group.
  const oneCent = createLedgerNets();
  applyExpenseToNets(oneCent, expense(A, 0.02, [A, B], { [A]: 0.01, [B]: 0.01 }));
  check('a one-cent debt is not settled', ledgerIsSettled(oneCent, [A, B], false), false);

  // Just under: treated as dust and discarded along with the group.
  const subCent = createLedgerNets();
  applyExpenseToNets(subCent, expense(A, 0.02, [A, B], { [A]: 0.011, [B]: 0.009 }));
  check('sub-cent dust is settled', ledgerIsSettled(subCent, [A, B], false), true);
}

// --- Tampered inputs cannot move money -------------------------------------

console.log('\nhostile inputs');
{
  // Rules validate the top-level amount but cannot iterate splitAmounts.
  const negative = createLedgerNets();
  applyExpenseToNets(negative, expense(A, 100, [A, B], { [A]: 100, [B]: -9999 }));
  check('a negative share cannot invent a debt', ledgerIsSettled(negative, [A, B], false), true);

  const negativePayment = createLedgerNets();
  applySettlementToNets(negativePayment, settlement(B, A, -500));
  check('a negative payment cannot invent a credit', ledgerIsSettled(negativePayment, [A, B], false), true);

  // Non-finite values must not poison the map with NaN, which would compare
  // false against every threshold and make a group permanently undeletable.
  const nan = createLedgerNets();
  applyExpenseToNets(nan, expense(A, Number.NaN, [A, B], { [A]: Number.NaN, [B]: Number.NaN }));
  check('NaN shares are ignored rather than stored', nan.size, 0);
  check('and the ledger still reads settled', ledgerIsSettled(nan, [A, B], false), true);

  const infinite = createLedgerNets();
  applyExpenseToNets(infinite, expense(A, 100, [A, B], { [A]: 50, [B]: Number.POSITIVE_INFINITY }));
  check('an infinite share is dropped', infinite.size, 0);
}

// --- Currency and FX --------------------------------------------------------

console.log('\ncurrency handling');
{
  // Two currencies never net against each other, even at equal magnitude.
  const mixed = createLedgerNets();
  applyExpenseToNets(mixed, expense(A, 100, [A, B], { [A]: 50, [B]: 50 }));
  applySettlementToNets(mixed, settlement(B, A, 50, { currency: 'INR' }));
  check('a payment in another currency does not settle a USD debt', ledgerIsSettled(mixed, [A, B], false), false);
  check('and the two live in separate buckets', mixed.size, 2);

  // A frozen rate converts into the settlement currency on both sides.
  const fx = createLedgerNets();
  applyExpenseToNets(
    fx,
    expense(A, 100, [A, B], { [A]: 50, [B]: 50 }, { settlementCurrency: 'INR', fxRateToSettlement: 80 })
  );
  applySettlementToNets(
    fx,
    settlement(B, A, 50, { settlementCurrency: 'INR', fxRateToSettlement: 80 })
  );
  check('a converted payment clears a converted debt', ledgerIsSettled(fx, [A, B], false), true);

  // A zero or missing rate must fall back to 1, never collapse a debt to zero.
  const zeroRate = createLedgerNets();
  applyExpenseToNets(
    zeroRate,
    expense(A, 100, [A, B], { [A]: 50, [B]: 50 }, { fxRateToSettlement: 0 })
  );
  check('a zero rate falls back to 1 rather than erasing the debt', ledgerIsSettled(zeroRate, [A, B], false), false);
}

// --- Rings ------------------------------------------------------------------

console.log('\nclosed rings');
{
  // A owes B owes C owes A, all 30. Every pair is open; nobody owes anything.
  const ring = createLedgerNets();
  applyExpenseToNets(ring, expense(A, 60, [A, B], { [A]: 30, [B]: 30 }));
  applyExpenseToNets(ring, expense(B, 60, [B, C], { [B]: 30, [C]: 30 }));
  applyExpenseToNets(ring, expense(C, 60, [C, A], { [C]: 30, [A]: 30 }));

  check('a ring is unsettled pairwise', ledgerIsSettled(ring, [A, B, C], false), false);
  check('a ring is settled on nets', ledgerIsSettled(ring, [A, B, C], true), true);
}

console.log(
  `\n${failures === 0 ? 'PASS' : 'FAIL'} — ${checks - failures}/${checks} checks passed\n`
);
process.exit(failures === 0 ? 0 : 1);
