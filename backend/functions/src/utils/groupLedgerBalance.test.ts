// Tests for the server-side Split balance mirror.
//
// This module decides whether a deleted group's expenses and payments are
// DESTROYED or preserved, so both directions of a wrong answer are expensive:
//   • wrongly "settled"   → real records of money owed are deleted forever
//   • wrongly "unsettled" → a genuinely square group leaves orphans behind,
//                           which is the phantom-balance bug the cascade exists
//                           to prevent
//
// The cases below are the ones where the two failure modes actually live:
// simplified vs pairwise groups, the closed-debt ring, foreign currency,
// frozen FX rates, integrity-flagged docs, and members who left the roster.
//
// Run: npx tsc --noEmit && node lib/utils/groupLedgerBalance.test.js

import {
  applyExpenseToNets,
  applySettlementToNets,
  createLedgerNets,
  type LedgerNets,
  ledgerIsSettled,
} from './groupLedgerBalance';

let failures = 0;
let checks = 0;

function check(name: string, actual: unknown, expected: unknown): void {
  checks += 1;
  const ok = actual === expected;
  if (!ok) {
    failures += 1;
    console.error(`  FAIL  ${name}\n        expected ${expected}, got ${actual}`);
  } else {
    console.log(`  ok    ${name}`);
  }
}

/** An equal-split expense: `payer` fronts `amount` for everyone in `uids`. */
function expense(
  payer: string,
  amount: number,
  uids: string[],
  extra: Record<string, unknown> = {}
): Record<string, unknown> {
  const share = amount / uids.length;
  const splitAmounts: Record<string, number> = {};
  for (const uid of uids) splitAmounts[uid] = share;
  return {
    paidBy: payer,
    amount,
    currency: 'USD',
    participants: uids,
    splitAmounts,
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

function build(
  expenses: Array<Record<string, unknown>>,
  settlements: Array<Record<string, unknown>> = []
): LedgerNets {
  const nets = createLedgerNets();
  for (const e of expenses) applyExpenseToNets(nets, e);
  for (const s of settlements) applySettlementToNets(nets, s);
  return nets;
}

const A = 'uidAAAA';
const B = 'uidBBBB';
const C = 'uidCCCC';

console.log('\ngroupLedgerBalance\n');

// --- The basics -------------------------------------------------------------

console.log('unpaid vs repaid');
{
  // A paid $100 for A and B. B owes A $50. Nothing repaid.
  const open = build([expense(A, 100, [A, B])]);
  check('open debt is not settled', ledgerIsSettled(open, [A, B], false), false);

  // B pays A back the $50.
  const closed = build([expense(A, 100, [A, B])], [settlement(B, A, 50)]);
  check('repaid in full is settled', ledgerIsSettled(closed, [A, B], false), true);

  // B pays back only $49.90 — still 10c short, above the 0.01 threshold.
  const partial = build([expense(A, 100, [A, B])], [settlement(B, A, 49.9)]);
  check('partial repayment is not settled', ledgerIsSettled(partial, [A, B], false), false);

  // Sub-cent rounding dust must NOT block a delete.
  const dust = build([expense(A, 100, [A, B])], [settlement(B, A, 49.999)]);
  check('sub-cent dust counts as settled', ledgerIsSettled(dust, [A, B], true), true);

  check('empty ledger is settled', ledgerIsSettled(build([]), [A, B], false), true);
}

// --- The ring: where simplified and pairwise legitimately disagree -----------

console.log('\nclosed debt ring (the Thailand case)');
{
  // A owes B 100, B owes C 100, C owes A 100. Every person nets to zero and
  // nobody has to move money — but no individual PAIR is zero.
  const ring = build([
    expense(B, 200, [A, B]), // A owes B 100
    expense(C, 200, [B, C]), // B owes C 100
    expense(A, 200, [C, A]), // C owes A 100
  ]);

  check('ring: simplified group IS settled', ledgerIsSettled(ring, [A, B, C], true), true);
  check('ring: pairwise group is NOT settled', ledgerIsSettled(ring, [A, B, C], false), false);
}

// --- Currency must not be netted across buckets -----------------------------

console.log('\nmixed currencies');
{
  // B owes A $50; A owes B €50. Numerically these cancel — but they are
  // different currencies and must not offset each other.
  const mixed = build([
    expense(A, 100, [A, B]),
    expense(B, 100, [A, B], { currency: 'EUR' }),
  ]);
  check('different currencies do not cancel', ledgerIsSettled(mixed, [A, B], true), false);

  // Same debt, repaid in its own currency, is settled.
  const paid = build(
    [expense(A, 100, [A, B]), expense(B, 100, [A, B], { currency: 'EUR' })],
    [settlement(B, A, 50), settlement(A, B, 50, { currency: 'EUR' })]
  );
  check('each currency repaid is settled', ledgerIsSettled(paid, [A, B], true), true);
}

// --- Frozen FX rate ---------------------------------------------------------

console.log('\nfrozen FX rate');
{
  // 8000 INR at a frozen rate of 0.012 → 96 USD total, 48 USD each.
  const fx = {
    currency: 'INR',
    settlementCurrency: 'USD',
    fxRateToSettlement: 0.012,
  };
  const open = build([expense(A, 8000, [A, B], fx)]);
  check('FX debt is not settled', ledgerIsSettled(open, [A, B], false), false);

  // Repaid in the settlement currency at the converted value.
  const closed = build([expense(A, 8000, [A, B], fx)], [settlement(B, A, 48)]);
  check('FX debt repaid at converted value', ledgerIsSettled(closed, [A, B], false), true);

  // A rate of 0 must fall back to 1, never collapse the debt to nothing.
  const zeroRate = build([expense(A, 100, [A, B], { fxRateToSettlement: 0 })]);
  check('zero FX rate falls back to 1', ledgerIsSettled(zeroRate, [A, B], false), false);
}

// --- Flagged docs are excluded, exactly as the client excludes them ----------

console.log('\nintegrity-flagged docs');
{
  const flaggedExpense = build([expense(A, 100, [A, B], { integrityFlagged: true })]);
  check('flagged expense is ignored', ledgerIsSettled(flaggedExpense, [A, B], false), true);

  // A flagged SETTLEMENT must not be allowed to cancel a real debt — otherwise
  // writing a bogus flagged payment would make a group look settled.
  const flaggedSettlement = build(
    [expense(A, 100, [A, B])],
    [settlement(B, A, 50, { integrityFlagged: true })]
  );
  check('flagged settlement does not settle', ledgerIsSettled(flaggedSettlement, [A, B], false), false);
}

// --- Someone who left the roster still counts -------------------------------

console.log('\nformer members');
{
  // C left the group but is still owed money by B.
  const owedToLeaver = build([expense(C, 100, [B, C])]);

  check(
    'simplified: debt to a departed member blocks delete',
    ledgerIsSettled(owedToLeaver, [A, B], true),
    false
  );
  check(
    'pairwise: debt touching a current member blocks delete',
    ledgerIsSettled(owedToLeaver, [A, B], false),
    false
  );
}

// --- Direction sanity: a payment the wrong way must not settle --------------

console.log('\npayment direction');
{
  // B owes A $50, but the payment recorded is A → B. That deepens the debt
  // rather than clearing it.
  const backwards = build([expense(A, 100, [A, B])], [settlement(A, B, 50)]);
  check('reversed payment does not settle', ledgerIsSettled(backwards, [A, B], false), false);
}

// --- Pair ordering must be stable regardless of who is named first ----------

console.log('\npair normalisation');
{
  // The same debt expressed with the uids in both orders must collapse into
  // one bucket and cancel, not accumulate in two.
  const nets = createLedgerNets();
  applyExpenseToNets(nets, expense(A, 100, [A, B])); // B owes A 50
  applyExpenseToNets(nets, expense(B, 100, [B, A])); // A owes B 50
  check('symmetric debts collapse to one bucket', nets.size, 1);
  check('symmetric debts cancel', ledgerIsSettled(nets, [A, B], false), true);
}

console.log(
  `\n${failures === 0 ? 'PASS' : 'FAIL'} — ${checks - failures}/${checks} checks passed\n`
);
process.exit(failures === 0 ? 0 : 1);
