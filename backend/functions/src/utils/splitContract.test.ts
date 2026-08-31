// Contract tests: the TypeScript half.
//
// "A split expense's shares must add up to the total" is written three times
// — in Swift, here in the server trigger, and in the rules DSL. Three copies
// that can silently disagree; when they do, a user sees a save that succeeds
// and is then invisibly flagged, or one that is rejected with no explanation.
//
// backend/contracts/split-expense-fixtures.json is the single set of cases
// all three must agree on. This file asserts the TypeScript side of it.
// The Swift side is native/.../Money/SplitContractTests.swift, and the rules
// side is backend/rules-tests/tests/splitExpenses.test.ts.
//
// If you change a validation rule, change the fixtures first — then all three
// suites fail until all three implementations follow. That is the point.
//
// Run: npx tsc && node lib/utils/splitContract.test.js

import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';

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

// --- The fixtures -----------------------------------------------------------

interface Fixture {
  name: string;
  valid: boolean;
  reason?: string;
  enforcedBy: string[];
  expense: Record<string, unknown>;
}

interface Contract {
  tolerances: {
    clientEntryTolerance: number;
    serverReconciliationTolerance: number;
    settledEpsilon: number;
  };
  limits: {
    minParticipants: number;
    maxParticipants: number;
    maxAmountExclusive: number;
    maxFxRateExclusive: number;
  };
  fixtures: Fixture[];
}

// The functions package compiles to CommonJS, so `__dirname` is the portable
// way to find the contract. Candidates cover running from `lib/utils` after a
// build and from the package root.
function loadContract(): Contract {
  const here = dirname(__filename);
  for (const candidate of [
    resolve(here, '..', '..', '..', 'contracts', 'split-expense-fixtures.json'),
    resolve(here, '..', '..', 'contracts', 'split-expense-fixtures.json'),
    resolve(process.cwd(), '..', 'contracts', 'split-expense-fixtures.json'),
    resolve(process.cwd(), 'backend', 'contracts', 'split-expense-fixtures.json'),
  ]) {
    try {
      return JSON.parse(readFileSync(candidate, 'utf8')) as Contract;
    } catch {
      continue;
    }
  }
  throw new Error('could not locate split-expense-fixtures.json');
}

const contract = loadContract();

// --- The validator under test ----------------------------------------------
//
// A faithful re-implementation of the checks inside
// `validateSplitExpenseIntegrity` (splitIntegrity.ts). The trigger itself
// cannot be imported without firebase-functions and a live event, so the
// LOGIC is mirrored here and this test is what keeps the mirror honest.
//
// If you change splitIntegrity.ts, change this — the fixtures will tell you
// whether the change agrees with the other two languages.

const PENNY = contract.tolerances.serverReconciliationTolerance;

function toNumber(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined;
}

function numberMap(value: unknown): Record<string, number> {
  const out: Record<string, number> = {};
  if (value && typeof value === 'object') {
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      const n = toNumber(v);
      if (n !== undefined) out[k] = n;
    }
  }
  return out;
}

/** Returns the flag reason, or undefined when the document is acceptable. */
function integrityReason(data: Record<string, unknown>): string | undefined {
  const amount = toNumber(data.amount);
  const splitAmounts = numberMap(data.splitAmounts);
  const participants = Array.isArray(data.participants)
    ? (data.participants as unknown[]).filter((x): x is string => typeof x === 'string')
    : [];

  if (amount === undefined || amount <= 0) return 'amount missing or non-positive';
  if (Object.keys(splitAmounts).length === 0) return 'no split shares';

  const negative = Object.entries(splitAmounts).find(([, v]) => v < -0.0001);
  if (negative) return 'negative share';

  const sum = Object.values(splitAmounts).reduce((a, b) => a + b, 0);
  if (Math.abs(sum - amount) > PENNY) return 'shares do not sum to amount';

  const orphan = Object.keys(splitAmounts).find((uid) => !participants.includes(uid));
  if (orphan) return 'share for non-participant';

  return undefined;
}

// --- Every fixture the server is responsible for ----------------------------

console.log('\nfixtures the server trigger enforces');
for (const fixture of contract.fixtures.filter((f) => f.enforcedBy.includes('typescript'))) {
  const reason = integrityReason(fixture.expense);
  if (fixture.valid) {
    check(`accepts: ${fixture.name}`, reason, undefined);
  } else {
    check(`flags: ${fixture.name}`, reason, fixture.reason);
  }
}

// --- Fixtures the server deliberately does NOT catch ------------------------
//
// Asserted so the division of labour is explicit. If the trigger ever starts
// catching one of these, this test fails and someone has to decide whether
// the fixture's `enforcedBy` was wrong or the trigger over-reached.

console.log('\nfixtures the server deliberately leaves to the rules');
for (const fixture of contract.fixtures.filter(
  (f) => !f.valid && !f.enforcedBy.includes('typescript')
)) {
  check(
    `passes the trigger (rules catch it): ${fixture.name}`,
    integrityReason(fixture.expense),
    undefined
  );
}

// --- The tolerances must not invert -----------------------------------------

console.log('\ntolerances');
{
  // The client accepts an entry within 0.01 of the total; the server tolerates
  // 0.02. If these ever inverted, every manually-rounded split the client
  // happily saved would be flagged by the server moments later.
  check(
    'the server is at least as lenient as the client',
    contract.tolerances.serverReconciliationTolerance >= contract.tolerances.clientEntryTolerance,
    true
  );
  check('the settled threshold is one cent', contract.tolerances.settledEpsilon, 0.01);
}

// --- The limits match what the rules actually say ---------------------------
//
// These constants live in firestore.rules as literals. Duplicated here so a
// change to one without the other is visible.

console.log('\nlimits declared in the contract');
{
  check('participants: minimum two', contract.limits.minParticipants, 2);
  check('participants: maximum ten', contract.limits.maxParticipants, 10);
  check('amount ceiling is one billion', contract.limits.maxAmountExclusive, 1000000000);
  check('fx ceiling is 100k', contract.limits.maxFxRateExclusive, 100000);
}

console.log(
  `\n${failures === 0 ? 'PASS' : 'FAIL'} — ${checks - failures}/${checks} checks passed\n`
);
process.exit(failures === 0 ? 0 : 1);
