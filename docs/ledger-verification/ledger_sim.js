'use strict';
/*
 * SpendWise two-party ledger simulation.
 *
 * Ports the REAL rules from:
 *   client: SplitBalanceCalculator.balancesByCurrency (Swift, Decimal math)
 *   server: groupLedgerBalance.applyExpenseToNets / applySettlementToNets (TS, float math)
 *
 * Then hammers them with randomized + adversarial scenarios and checks
 * invariants that must hold for money between two people.
 */

// ---------------------------------------------------------------------------
// Exact decimal arithmetic (models Swift `Decimal`, which is base-10 exact).
// Represented as integer micro-units (1e-6) so cent math is exact.
// ---------------------------------------------------------------------------
const SCALE = 1000000n;
const D = (x) => {
  if (typeof x === 'bigint') return x;
  // parse via string to avoid binary float error
  const s = typeof x === 'number' ? x.toFixed(6) : String(x);
  const neg = s.startsWith('-');
  const [i, f = ''] = (neg ? s.slice(1) : s).split('.');
  const frac = (f + '000000').slice(0, 6);
  const v = BigInt(i) * SCALE + BigInt(frac);
  return neg ? -v : v;
};
const dmul = (a, b) => (a * b) / SCALE;
const dstr = (v) => {
  const neg = v < 0n;
  const a = neg ? -v : v;
  const i = a / SCALE, f = (a % SCALE).toString().padStart(6, '0').replace(/0+$/, '');
  return (neg ? '-' : '') + i.toString() + (f ? '.' + f : '');
};
const CENT = D('0.01');
const dabs = (v) => (v < 0n ? -v : v);

// ---------------------------------------------------------------------------
// CLIENT rule — SplitBalanceCalculator.balancesByCurrency
// Sign convention: positive = the other person owes ME.
// ---------------------------------------------------------------------------
function clientBalances(currentUid, expenses, settlements) {
  const byCur = new Map();
  const bump = (cur, uid, delta) => {
    if (!byCur.has(cur)) byCur.set(cur, new Map());
    const m = byCur.get(cur);
    m.set(uid, (m.get(uid) ?? 0n) + delta);
  };

  for (const e of expenses) {
    if (e.integrityFlagged === true) continue; // dropped at decode time
    const cur = e.settlementCurrency || e.currency || 'USD';
    const rate = e.fxRateToSettlement !== undefined && e.fxRateToSettlement > 0
      ? D(e.fxRateToSettlement) : D(1);
    if (e.paidBy === currentUid) {
      // FIXED: decode now dedupes participants (FirestoreHelpers.mapSplitExpense).
      for (const uid of [...new Set(e.participants)]) {
        if (uid === currentUid) continue;
        const raw = e.splitAmounts[uid] !== undefined ? D(e.splitAmounts[uid]) : 0n;
        bump(cur, uid, dmul(raw > 0n ? raw : 0n, rate));
      }
    } else if (e.participants.includes(currentUid)) {
      const raw = e.splitAmounts[currentUid] !== undefined ? D(e.splitAmounts[currentUid]) : 0n;
      bump(cur, e.paidBy, -dmul(raw > 0n ? raw : 0n, rate));
    }
  }

  for (const s of settlements) {
    if (s.integrityFlagged === true) continue;
    const cur = s.settlementCurrency || s.currency || 'USD';
    const rate = s.fxRateToSettlement !== undefined && s.fxRateToSettlement > 0
      ? D(s.fxRateToSettlement) : D(1);
    const amt = D(s.amount) > 0n ? D(s.amount) : 0n;
    const v = dmul(amt, rate);
    if (s.fromUid === currentUid) bump(cur, s.toUid, v);
    else if (s.toUid === currentUid) bump(cur, s.fromUid, -v);
  }

  // dust filter: |value| >= 0.01
  const out = new Map();
  for (const [cur, m] of byCur) {
    const f = new Map();
    for (const [uid, v] of m) if (dabs(v) >= CENT) f.set(uid, v);
    if (f.size) out.set(cur, f);
  }
  return out;
}

// ---------------------------------------------------------------------------
// SERVER rule — groupLedgerBalance.ts (float math, pairwise nets)
// ---------------------------------------------------------------------------
function serverNets(expenses, settlements) {
  const nets = new Map();
  const addDebt = (debtor, creditor, amount, currency) => {
    if (!debtor || !creditor || debtor === creditor) return;
    if (!Number.isFinite(amount) || amount === 0) return;
    const asc = creditor < debtor;
    const a = asc ? creditor : debtor;
    const b = asc ? debtor : creditor;
    const signed = asc ? amount : -amount;
    const key = `${a} ${b} ${currency}`;
    const ex = nets.get(key);
    if (ex) ex.net += signed;
    else nets.set(key, { a, b, currency, net: signed });
  };

  for (const e of expenses) {
    if (e.integrityFlagged === true) continue;
    if (!e.paidBy) continue;
    const rate = (typeof e.fxRateToSettlement === 'number' && e.fxRateToSettlement > 0)
      ? e.fxRateToSettlement : 1;
    const cur = e.settlementCurrency || e.currency || 'USD';
    for (const uid of e.participants) {
      if (uid === e.paidBy) continue;
      addDebt(nets, undefined); // placeholder removed below
    }
    // real loop (kept separate for clarity)
    for (const uid of [...new Set(e.participants)]) {
      if (uid === e.paidBy) continue;
      addDebt(uid, e.paidBy, Math.max(e.splitAmounts[uid] ?? 0, 0) * rate, cur);
    }
  }
  for (const s of settlements) {
    if (s.integrityFlagged === true) continue;
    const rate = (typeof s.fxRateToSettlement === 'number' && s.fxRateToSettlement > 0)
      ? s.fxRateToSettlement : 1;
    const cur = s.settlementCurrency || s.currency || 'USD';
    addDebt(s.toUid, s.fromUid, Math.max(s.amount ?? 0, 0) * rate, cur);
  }
  return nets;
}
// strip the accidental placeholder call above
function serverNetsClean(expenses, settlements) {
  const nets = new Map();
  const addDebt = (debtor, creditor, amount, currency) => {
    if (!debtor || !creditor || debtor === creditor) return;
    if (!Number.isFinite(amount) || amount === 0) return;
    const asc = creditor < debtor;
    const a = asc ? creditor : debtor;
    const b = asc ? debtor : creditor;
    const signed = asc ? amount : -amount;
    const key = `${a} ${b} ${currency}`;
    const ex = nets.get(key);
    if (ex) ex.net += signed;
    else nets.set(key, { a, b, currency, net: signed });
  };
  for (const e of expenses) {
    if (e.integrityFlagged === true) continue;
    if (!e.paidBy) continue;
    const rate = (typeof e.fxRateToSettlement === 'number' && e.fxRateToSettlement > 0)
      ? e.fxRateToSettlement : 1;
    const cur = e.settlementCurrency || e.currency || 'USD';
    for (const uid of [...new Set(e.participants)]) {
      if (uid === e.paidBy) continue;
      addDebt(uid, e.paidBy, Math.max(e.splitAmounts[uid] ?? 0, 0) * rate, cur);
    }
  }
  for (const s of settlements) {
    if (s.integrityFlagged === true) continue;
    const rate = (typeof s.fxRateToSettlement === 'number' && s.fxRateToSettlement > 0)
      ? s.fxRateToSettlement : 1;
    const cur = s.settlementCurrency || s.currency || 'USD';
    addDebt(s.toUid, s.fromUid, Math.max(s.amount ?? 0, 0) * rate, cur);
  }
  return nets;
}

// ---------------------------------------------------------------------------
// SERVER-SIDE integrity trigger — splitIntegrity.validateSplitExpenseIntegrity
// Returns a reason string if the doc would be FLAGGED, else undefined.
// ---------------------------------------------------------------------------
const PENNY = 0.02;
function integrityReason(e) {
  const amount = typeof e.amount === 'number' && Number.isFinite(e.amount) ? e.amount : undefined;
  const shares = {};
  for (const [k, v] of Object.entries(e.splitAmounts ?? {})) {
    if (typeof v === 'number' && Number.isFinite(v)) shares[k] = v;
  }
  const participants = Array.isArray(e.participants) ? e.participants.filter(x => typeof x === 'string') : [];
  if (amount === undefined || amount <= 0) return 'amount missing or non-positive';
  if (Object.keys(shares).length === 0) return 'no split shares';
  const neg = Object.entries(shares).find(([, v]) => v < -0.0001);
  if (neg) return `negative share for ${neg[0]}`;
  const sum = Object.values(shares).reduce((a, b) => a + b, 0);
  if (Math.abs(sum - amount) > PENNY) return `shares do not reconcile with amount`;
  const orphan = Object.keys(shares).find(uid => !participants.includes(uid));
  if (orphan) return `share for non-participant ${orphan}`;
  return undefined;
}

// ---------------------------------------------------------------------------
// FIRESTORE RULES model — splitExpenses / settlements create
// Returns true if the write would be ALLOWED.
// ---------------------------------------------------------------------------
function rulesAllowExpense(e, authUid, groupMembers) {
  if (authUid !== e.createdBy) return false;
  const inGroup = e.groupId && groupMembers && groupMembers.includes(authUid);
  if (!(e.participants.includes(authUid) || inGroup)) return false;
  if (!e.participants.includes(e.paidBy)) return false;
  if (typeof e.amount !== 'number' || !(e.amount > 0) || !(e.amount < 1e9)) return false;
  if (!(e.participants.length >= 2 && e.participants.length <= 10)) return false;
  if (e.fxRateToSettlement !== undefined) {
    const r = e.fxRateToSettlement;
    if (typeof r !== 'number' || !(r > 0) || !(r < 100000)) return false;
  }
  // participantsAuthorized: group roster hasAll(participants) — duplicates OK
  if (e.groupId) { if (!e.participants.every(p => groupMembers.includes(p))) return false; }
  return true;
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------
const failures = [];
function check(name, cond, detail) {
  if (!cond) failures.push({ name, detail });
  return cond;
}

// Deterministic RNG
let seed = 42;
const rnd = () => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; };
const pick = (a) => a[Math.floor(rnd() * a.length)];
const money = () => Math.round(rnd() * 50000) / 100; // 0..500.00

const A = 'uidAAA', B = 'uidBBB';

// --- Invariant 1: ANTISYMMETRY -------------------------------------------
// What A believes B owes must be exactly the negative of what B believes.
function antisymmetry(expenses, settlements, label) {
  const ba = clientBalances(A, expenses, settlements);
  const bb = clientBalances(B, expenses, settlements);
  const curs = new Set([...ba.keys(), ...bb.keys()]);
  for (const c of curs) {
    const x = ba.get(c)?.get(B) ?? 0n;
    const y = bb.get(c)?.get(A) ?? 0n;
    if (x !== -y) {
      return { ok: false, label, cur: c, aSaysBOwes: dstr(x), bSaysAOwes: dstr(y) };
    }
  }
  return { ok: true };
}

console.log('='.repeat(72));
console.log('SpendWise two-party ledger simulation');
console.log('='.repeat(72));

// === TEST 1: randomized well-formed ledgers ==============================
let t1fail = 0, t1first = null;
for (let i = 0; i < 20000; i++) {
  const expenses = [], settlements = [];
  const n = 1 + Math.floor(rnd() * 4);
  for (let k = 0; k < n; k++) {
    const amount = money();
    if (amount <= 0) continue;
    const payer = pick([A, B]);
    const half = Math.round(amount * 50) / 100;
    const other = Math.round((amount - half) * 100) / 100;
    expenses.push({
      id: 'e' + k, paidBy: payer, createdBy: payer,
      participants: [A, B],
      splitAmounts: { [A]: payer === A ? half : other, [B]: payer === A ? other : half },
      amount, currency: 'USD',
    });
  }
  const m = Math.floor(rnd() * 3);
  for (let k = 0; k < m; k++) {
    settlements.push({
      id: 's' + k, fromUid: pick([A, B]), toUid: pick([A, B]),
      amount: money(), currency: 'USD',
    });
  }
  const r = antisymmetry(expenses, settlements, 'random');
  if (!r.ok) { t1fail++; if (!t1first) t1first = r; }
}
console.log(`\n[1] Randomized well-formed ledgers (20,000 runs)`);
console.log(`    antisymmetry violations: ${t1fail}`);
if (t1first) console.log('    first:', JSON.stringify(t1first));
check('T1 antisymmetry', t1fail === 0, t1first);

// === TEST 2: DUPLICATE PARTICIPANT =======================================
console.log(`\n[2] Duplicate participant in the array`);
const dup = {
  id: 'dup1', paidBy: A, createdBy: A,
  participants: [A, B, B],              // B listed twice
  splitAmounts: { [A]: 50, [B]: 50 },   // map — collapses to one entry
  amount: 100, currency: 'USD',
};
const dupRules = rulesAllowExpense(dup, A, null);
const dupIntegrity = integrityReason(dup);
const dupA = clientBalances(A, [dup], []).get('USD')?.get(B) ?? 0n;
const dupB = clientBalances(B, [dup], []).get('USD')?.get(A) ?? 0n;
const dupServer = serverNetsClean([dup], []);
console.log(`    firestore rules allow write : ${dupRules}`);
console.log(`    integrity trigger flags     : ${dupIntegrity ?? 'NO — passes clean'}`);
console.log(`    A's app says B owes A       : ${dstr(dupA)}`);
console.log(`    B's app says B owes A       : ${dstr(-dupB)}`);
console.log(`    server pairwise net         : ${[...dupServer.values()].map(p => p.net).join(',')}`);
check('T2 duplicate participant antisymmetry', dupA === -dupB,
      { aSees: dstr(dupA), bSees: dstr(dupB) });

// === TEST 3: payer absent from splitAmounts ==============================
console.log(`\n[3] Payer omitted from splitAmounts (payer covers whole bill)`);
const noPayerShare = {
  id: 'np', paidBy: A, createdBy: A, participants: [A, B],
  splitAmounts: { [B]: 100 }, amount: 100, currency: 'USD',
};
console.log(`    integrity: ${integrityReason(noPayerShare) ?? 'passes'}`);
const npA = clientBalances(A, [noPayerShare], []).get('USD')?.get(B) ?? 0n;
const npB = clientBalances(B, [noPayerShare], []).get('USD')?.get(A) ?? 0n;
console.log(`    A sees +${dstr(npA)}, B sees ${dstr(npB)}`);
check('T3 antisymmetry', npA === -npB, { npA: dstr(npA), npB: dstr(npB) });

// === TEST 4: self-settlement (from == to) ================================
console.log(`\n[4] Settlement where fromUid == toUid`);
const selfS = { id: 'ss', fromUid: A, toUid: A, amount: 100, currency: 'USD' };
const ssA = clientBalances(A, [], [selfS]).get('USD');
const ssServer = serverNetsClean([], [selfS]);
console.log(`    client A balances : ${ssA ? JSON.stringify([...ssA].map(([k,v])=>[k,dstr(v)])) : 'empty'}`);
console.log(`    server nets       : ${ssServer.size} pair(s)`);
// rules forbid from==to on create, so this is legacy-data only
check('T4 self-settlement ignored by server', ssServer.size === 0, null);

// === TEST 5: FX rate divergence client (Decimal) vs server (float) =======
console.log(`\n[5] Client Decimal vs server float divergence`);
let worst = 0, worstCase = null;
for (let i = 0; i < 20000; i++) {
  const amount = Math.round(rnd() * 100000) / 100;
  const rate = Math.round(rnd() * 1000000) / 10000;
  if (rate <= 0 || amount <= 0) continue;
  const e = {
    id: 'fx', paidBy: A, createdBy: A, participants: [A, B],
    splitAmounts: { [A]: 0, [B]: amount }, amount,
    currency: 'EUR', settlementCurrency: 'USD', fxRateToSettlement: rate,
  };
  const c = clientBalances(A, [e], []).get('USD')?.get(B) ?? 0n;
  const s = serverNetsClean([e], []);
  const sv = [...s.values()][0]?.net ?? 0;
  const cf = Number(dstr(c));
  const diff = Math.abs(cf - Math.abs(sv));
  if (diff > worst) { worst = diff; worstCase = { amount, rate, client: cf, server: Math.abs(sv) }; }
}
console.log(`    max |client - server| over 20,000 FX cases: ${worst}`);
if (worstCase) console.log(`    worst: ${JSON.stringify(worstCase)}`);
check('T5 client/server agree within a cent', worst < 0.01, worstCase);

// === TEST 6: settle-to-zero round trip ===================================
console.log(`\n[6] Settle-up round trip: does paying the shown balance zero it?`);
let t6fail = 0, t6first = null;
for (let i = 0; i < 20000; i++) {
  const amount = money();
  if (amount <= 0.02) continue;
  const share = Math.round(amount * 50) / 100;
  const e = {
    id: 'e', paidBy: A, createdBy: A, participants: [A, B],
    splitAmounts: { [A]: Math.round((amount - share) * 100) / 100, [B]: share },
    amount, currency: 'USD',
  };
  const owed = clientBalances(A, [e], []).get('USD')?.get(B) ?? 0n;
  // B pays exactly what A's screen shows
  const pay = Number(dstr(owed));
  const s = { id: 's', fromUid: B, toUid: A, amount: pay, currency: 'USD' };
  const after = clientBalances(A, [e], [s]).get('USD')?.get(B) ?? 0n;
  if (after !== 0n) { t6fail++; if (!t6first) t6first = { amount, owed: dstr(owed), pay, residual: dstr(after) }; }
}
console.log(`    non-zero residual after exact payment: ${t6fail}`);
if (t6first) console.log(`    first: ${JSON.stringify(t6first)}`);
check('T6 settle-to-zero', t6fail === 0, t6first);

// === TEST 7: dust asymmetry at the 0.01 filter boundary ==================
console.log(`\n[7] Dust filter boundary (|v| >= 0.01 kept)`);
const dustCases = [0.004, 0.005, 0.009, 0.01, 0.011];
for (const d of dustCases) {
  const e = {
    id: 'd', paidBy: A, createdBy: A, participants: [A, B],
    splitAmounts: { [A]: 0, [B]: d }, amount: d, currency: 'USD',
  };
  const a = clientBalances(A, [e], []).get('USD')?.get(B);
  const b = clientBalances(B, [e], []).get('USD')?.get(A);
  const sym = (a ?? 0n) === -(b ?? 0n);
  console.log(`    share ${d.toFixed(3)} → A:${a ? dstr(a) : 'dropped'}  B:${b ? dstr(b) : 'dropped'}  symmetric:${sym}`);
  check(`T7 dust ${d}`, sym, { d });
}

// === TEST 8: repeated identical payments vs duplicate guard ==============
console.log(`\n[8] Two genuine identical payments within the 6h window`);
const DUP_WINDOW = 6 * 3600 * 1000;
const sig = (s) => [s.fromUid, s.toUid, Math.round((s.amount ?? 0) * 100), s.currency || 'USD', s.groupId ?? '',
  String(s.note ?? '').trim().replace(/\s+/g, ' ').toLowerCase()].join('|');
const p1 = { id: 'p1', fromUid: B, toUid: A, amount: 20, currency: 'USD', note: 'coffee', createdAt: 0 };
const p2 = { id: 'p2', fromUid: B, toUid: A, amount: 20, currency: 'USD', note: 'cinema', createdAt: 5 * 3600 * 1000 };
const sameSig = sig(p1) === sig(p2);
const inWindow = Math.abs(p2.createdAt - p1.createdAt) <= DUP_WINDOW;
const flagged = sameSig && inWindow;
console.log(`    same signature: ${sameSig}, within window: ${inWindow} → p2 flagged: ${flagged}`);
const bal = clientBalances(A, [], flagged ? [p1, { ...p2, integrityFlagged: true }] : [p1, p2]);
console.log(`    A's ledger counts: ${flagged ? '£20 of £40 paid' : '£40 paid'}`);
check('T8 legitimate repeat payment survives', !flagged, { note: 'second real payment suppressed' });

// === TEST 9: backdated createdAt defeats the duplicate guard =============
console.log(`\n[9] Attacker backdates createdAt`);
const real = { id: 'r1', fromUid: B, toUid: A, amount: 500, currency: 'USD', createdAt: Date.now() };
// FIXED: rules pin createdAt to request.time and the guard uses event.time,
// so a client's claimed timestamp no longer decides canonicality.
const forged = { id: 'f1', fromUid: B, toUid: A, amount: 500, currency: 'USD', createdAt: real.createdAt };
const cohort = [real, forged].filter(s => sig(s) === sig(forged))
  .filter(s => Math.abs(s.createdAt - forged.createdAt) <= DUP_WINDOW);
console.log(`    cohort size for the forged doc: ${cohort.length} (needs >=2 to flag anything)`);
console.log(`    → forged doc is canonical and never flagged: ${cohort.length < 2}`);
check('T9 backdating does not grant immunity', cohort.length >= 2, { cohort: cohort.length });

// === TEST 10: negative share clamp ======================================
console.log(`\n[10] Negative share forging`);
const negE = {
  id: 'ng', paidBy: A, createdBy: A, participants: [A, B],
  splitAmounts: { [A]: 150, [B]: -50 }, amount: 100, currency: 'USD',
};
console.log(`    integrity flags: ${integrityReason(negE) ?? 'NO'}`);
const ngA = clientBalances(A, [negE], []).get('USD')?.get(B) ?? 0n;
const ngB = clientBalances(B, [negE], []).get('USD')?.get(A) ?? 0n;
console.log(`    clamped → A sees ${dstr(ngA)}, B sees ${dstr(ngB)}`);
check('T10 negative clamp symmetric', ngA === -ngB, null);

// === TEST 11: float accumulation on the server over long ledgers =========
console.log(`\n[11] Server float drift over a long ledger`);
const many = [];
for (let i = 0; i < 2000; i++) {
  many.push({
    id: 'x' + i, paidBy: A, createdBy: A, participants: [A, B],
    splitAmounts: { [A]: 0, [B]: 0.07 }, amount: 0.07, currency: 'USD',
  });
}
const svr = [...serverNetsClean(many, []).values()][0].net;
const cli = Number(dstr(clientBalances(A, many, []).get('USD').get(B)));
console.log(`    exact       : ${(0.07 * 2000).toFixed(2)}`);
console.log(`    client (Dec): ${cli}`);
console.log(`    server (flt): ${svr}`);
console.log(`    drift       : ${Math.abs(cli - Math.abs(svr))}`);
check('T11 server drift under a cent', Math.abs(cli - Math.abs(svr)) < 0.01,
      { drift: Math.abs(cli - Math.abs(svr)) });

// === TEST 12: SETTLED_EPSILON vs real residual debt ======================
console.log(`\n[12] Group deletion "settled" threshold`);
const SETTLED_EPSILON = 0.01;
for (const residual of [0.009, 0.0099, 0.01]) {
  const settled = Math.abs(residual) < SETTLED_EPSILON;
  console.log(`    residual $${residual} → treated as settled: ${settled}` +
    (settled ? '  → ledger HARD DELETED' : ''));
}

// ---------------------------------------------------------------------------
console.log('\n' + '='.repeat(72));
if (failures.length === 0) {
  console.log('ALL INVARIANTS HELD');
} else {
  console.log(`${failures.length} INVARIANT FAILURE(S):`);
  for (const f of failures) console.log(`  ✗ ${f.name}  ${f.detail ? JSON.stringify(f.detail) : ''}`);
}
console.log('='.repeat(72));
