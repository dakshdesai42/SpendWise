// groupLedgerBalance — server-side mirror of the app's Split balance math.
//
// This exists so `cleanupDeletedGroupLedger` can answer one question before it
// destroys anything: does this group still owe anyone money?
//
// It is a deliberate port of SplitViewModel's `pairwiseLedger`,
// `isGroupSettled`, `memberNets` and `ledgerParticipants`. The two MUST agree.
// If the server is stricter, deleting a genuinely settled trip starts leaving
// orphaned docs behind (the phantom-balance bug). If the server is looser, it
// deletes records of money people still owe each other. Any change to the
// balance rules on either side has to be made on both.
//
// Kept free of Firestore imports on purpose: it is pure, so it can be tested
// directly (see the checks in this module's test) without an emulator.

/** Matches the client's settled threshold in `isGroupSettled`. */
export const SETTLED_EPSILON = 0.01;

export interface PairNet {
  a: string;
  b: string;
  currency: string;
  /** Positive ⇒ `b` owes `a`. Mirrors the client's PairKey semantics. */
  net: number;
}

export type LedgerNets = Map<string, PairNet>;

export function createLedgerNets(): LedgerNets {
  return new Map<string, PairNet>();
}

function text(value: unknown): string {
  return typeof value === 'string' ? value : '';
}

function toNumber(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined;
}

function numberMap(value: unknown): Record<string, number> {
  const out: Record<string, number> = {};
  if (value && typeof value === 'object') {
    for (const [key, raw] of Object.entries(value as Record<string, unknown>)) {
      const parsed = toNumber(raw);
      if (parsed !== undefined) out[key] = parsed;
    }
  }
  return out;
}

/** `fxRateToSettlement` clamped exactly like the client's `resolvedRate`. */
function resolvedRate(value: unknown): number {
  const rate = toNumber(value);
  return rate !== undefined && rate > 0 ? rate : 1;
}

/** `settlementCurrency ?? currency`, like the client's resolved currency. */
function resolvedCurrency(data: Record<string, unknown>): string {
  return text(data.settlementCurrency) || text(data.currency) || 'USD';
}

/**
 * Record "debtor owes creditor `amount`", normalising the pair so (a, b) is
 * always in ascending uid order and a positive net always means "b owes a" —
 * identical to the `add(owedBy:to:_:_:)` closure in SplitViewModel.
 */
export function addDebt(
  nets: LedgerNets,
  debtor: string,
  creditor: string,
  amount: number,
  currency: string
): void {
  if (!debtor || !creditor || debtor === creditor) return;
  if (!Number.isFinite(amount) || amount === 0) return;

  const ascending = creditor < debtor;
  const a = ascending ? creditor : debtor;
  const b = ascending ? debtor : creditor;
  const signed = ascending ? amount : -amount;

  const key = `${a} ${b} ${currency}`;
  const existing = nets.get(key);
  if (existing) {
    existing.net += signed;
  } else {
    nets.set(key, { a, b, currency, net: signed });
  }
}

export function applyExpenseToNets(nets: LedgerNets, data: Record<string, unknown>): void {
  // Flagged docs are dropped at decode time on the client, so they never reach
  // its balance math — the server must ignore them for the same reason.
  if (data.integrityFlagged === true) return;

  const paidBy = text(data.paidBy);
  if (!paidBy) return;

  const rate = resolvedRate(data.fxRateToSettlement);
  const currency = resolvedCurrency(data);
  const shares = numberMap(data.splitAmounts);
  // ONE SEAT PER PERSON. `participants` is a raw array and `splitAmounts` is a
  // map, so a duplicated uid ([A, victim, victim]) is invisible to the map but
  // makes this loop charge the victim's share TWICE. The payer's device then
  // shows double what the victim's device shows — the ledger stops being
  // double-entry. Rules can't express set-cardinality and the integrity check
  // only walks map→array, so normalising here (and at the client's decode
  // boundary) is what actually closes it.
  const participants = [
    ...new Set(
      Array.isArray(data.participants)
        ? (data.participants as unknown[]).filter((x): x is string => typeof x === 'string')
        : []
    ),
  ];

  for (const uid of participants) {
    if (uid === paidBy) continue;
    addDebt(nets, uid, paidBy, Math.max(shares[uid] ?? 0, 0) * rate, currency);
  }
}

export function applySettlementToNets(nets: LedgerNets, data: Record<string, unknown>): void {
  if (data.integrityFlagged === true) return;

  // A payment from → to means `to` now "owes" `from` that much: it cancels the
  // debt that prompted it. Same direction the client uses.
  addDebt(
    nets,
    text(data.toUid),
    text(data.fromUid),
    Math.max(toNumber(data.amount) ?? 0, 0) * resolvedRate(data.fxRateToSettlement),
    resolvedCurrency(data)
  );
}

/**
 * Does this ledger still owe anyone anything?
 *
 * Mirrors `isGroupSettled` including its branch on `simplifyDebts`.
 *
 * A simplified group settles on per-PERSON nets: a closed ring (A→B→C→A) nets
 * to zero for everyone and nobody has to move money, so it IS settled even
 * though every individual pair is non-zero. Judging that pairwise would call a
 * genuinely square group unsettled — the Thailand case the client comments
 * describe, four people and $1,658.52 of rows that nobody actually owed.
 */
export function ledgerIsSettled(
  nets: LedgerNets,
  memberUids: string[],
  simplifyDebts: boolean
): boolean {
  // Seat-at-the-table rule from `ledgerParticipants`: the roster PLUS anyone
  // the ledger still references with an open row, so somebody who left the
  // group can't carry a balance out of the calculation.
  //
  // THIS APPLIES TO BOTH BRANCHES. It used to be computed inside the
  // simplify branch only, which left the pairwise branch judging "does this
  // debt matter?" purely against the CURRENT roster. If both sides of an open
  // pair had left the group, the pair touched no member, the ledger was
  // declared settled, and `cleanupDeletedGroupLedger` took its irreversible
  // delete branch — destroying the record of money two people still owed each
  // other. Anyone the ledger still references has a seat, in both modes.
  const wanted = new Set(memberUids);
  for (const pair of nets.values()) {
    if (Math.abs(pair.net) < SETTLED_EPSILON) continue;
    wanted.add(pair.a);
    wanted.add(pair.b);
  }

  if (!simplifyDebts) {
    for (const pair of nets.values()) {
      const touchesParticipant = wanted.has(pair.a) || wanted.has(pair.b);
      if (touchesParticipant && Math.abs(pair.net) >= SETTLED_EPSILON) return false;
    }
    return true;
  }

  const personNets = new Map<string, number>();
  const bump = (uid: string, currency: string, delta: number): void => {
    const key = `${uid} ${currency}`;
    personNets.set(key, (personNets.get(key) ?? 0) + delta);
  };
  for (const pair of nets.values()) {
    if (wanted.has(pair.a)) bump(pair.a, pair.currency, pair.net);
    if (wanted.has(pair.b)) bump(pair.b, pair.currency, -pair.net);
  }

  for (const net of personNets.values()) {
    if (Math.abs(net) >= SETTLED_EPSILON) return false;
  }
  return true;
}
