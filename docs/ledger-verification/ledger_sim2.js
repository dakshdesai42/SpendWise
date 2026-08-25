'use strict';
/*
 * SpendWise ledger simulation, part 2 — settle-up plan + merge/sync.
 * Covers the scope of the two agents that were killed by the spend limit.
 *
 * Ports:
 *   SettlementSuggestionCalculator.suggestTransfers / optimalZeroSumPockets
 *     / matchWithinPocket   (SplitBalanceCalculator.swift:123-317)
 *   SplitLedger.canonical / mergeLiveDelivery  (SplitLedger.swift:69-109)
 */

const SCALE = 1000000n;
const D = (x) => {
  const s = typeof x === 'number' ? x.toFixed(6) : String(x);
  const neg = s.startsWith('-');
  const [i, f = ''] = (neg ? s.slice(1) : s).split('.');
  const v = BigInt(i) * SCALE + BigInt((f + '000000').slice(0, 6));
  return neg ? -v : v;
};
const dstr = (v) => {
  const neg = v < 0n; const a = neg ? -v : v;
  const i = a / SCALE, f = (a % SCALE).toString().padStart(6, '0').replace(/0+$/, '');
  return (neg ? '-' : '') + i.toString() + (f ? '.' + f : '');
};
const dnum = (v) => Number(dstr(v));           // models Decimal → .doubleValue
const dabs = (v) => (v < 0n ? -v : v);
const PENNY = D('0.01');

const failures = [];
const check = (name, cond, detail) => { if (!cond) failures.push({ name, detail }); return cond; };

// ---------------------------------------------------------------------------
// PORT: matchWithinPocket  (SplitBalanceCalculator.swift:238-317)
// ---------------------------------------------------------------------------
function matchWithinPocket(positions, currency) {
  let creditors = positions.filter(p => p.net > 0n).map(p => ({ uid: p.uid, remaining: p.net }));
  let debtors   = positions.filter(p => p.net < 0n).map(p => ({ uid: p.uid, remaining: -p.net }));
  const sortDesc = (pool) => pool.sort((x, y) =>
    x.remaining === y.remaining ? (x.uid < y.uid ? -1 : 1) : (y.remaining > x.remaining ? 1 : -1));

  const transfers = [];
  let guard = 0;
  while (true) {
    if (++guard > 10000) return { transfers, nonTerminating: true };
    creditors = creditors.filter(c => !(c.remaining < PENNY));
    debtors   = debtors.filter(d => !(d.remaining < PENNY));
    if (!creditors.length || !debtors.length) break;
    sortDesc(creditors); sortDesc(debtors);

    // Phase 1 — exact twins within a rounding penny (Double comparison)
    let matchedTwin = false;
    outer:
    for (let di = 0; di < debtors.length; di++) {
      for (let ci = 0; ci < creditors.length; ci++) {
        const diff = debtors[di].remaining - creditors[ci].remaining;
        if (Math.abs(dnum(diff)) < 0.01) {
          const amount = debtors[di].remaining < creditors[ci].remaining
            ? debtors[di].remaining : creditors[ci].remaining;
          transfers.push({ from: debtors[di].uid, to: creditors[ci].uid, amount, currency });
          creditors.splice(ci, 1); debtors.splice(di, 1);
          matchedTwin = true; break outer;
        }
      }
    }
    if (matchedTwin) continue;

    // Phase 2 — smallest clears in full against the largest opposite
    const smallestDebtor = debtors[debtors.length - 1];
    const smallestCreditor = creditors[creditors.length - 1];
    if (smallestDebtor.remaining <= smallestCreditor.remaining) {
      transfers.push({ from: smallestDebtor.uid, to: creditors[0].uid, amount: smallestDebtor.remaining, currency });
      creditors[0].remaining -= smallestDebtor.remaining;
      debtors.pop();
    } else {
      transfers.push({ from: debtors[0].uid, to: smallestCreditor.uid, amount: smallestCreditor.remaining, currency });
      debtors[0].remaining -= smallestCreditor.remaining;
      creditors.pop();
    }
  }
  return { transfers, nonTerminating: false };
}

// PORT: optimalZeroSumPockets (line 184-233)
function optimalZeroSumPockets(positions) {
  const count = positions.length;
  const cents = positions.map(p => Math.round(dnum(p.net) * 100));
  const full = (1 << count) - 1;
  const sum = new Array(full + 1).fill(0);
  for (let mask = 1; mask <= full; mask++) {
    const low = 31 - Math.clz32(mask & -mask);
    sum[mask] = sum[mask & (mask - 1)] + cents[low];
  }
  const best = new Array(full + 1).fill(-1);
  const choice = new Array(full + 1).fill(0);
  best[0] = 0;
  for (let mask = 1; mask <= full; mask++) {
    const lowBit = mask & -mask;
    let sub = mask;
    while (sub > 0) {
      if ((sub & lowBit) !== 0 && sum[sub] === 0 && best[mask ^ sub] >= 0) {
        const cand = best[mask ^ sub] + 1;
        if (cand > best[mask]) { best[mask] = cand; choice[mask] = sub; }
      }
      sub = (sub - 1) & mask;
    }
  }
  if (!(best[full] > 0)) return null;
  const pockets = []; let mask = full;
  while (mask !== 0) {
    const sub = choice[mask]; const pocket = [];
    for (let i = 0; i < count; i++) if (sub & (1 << i)) pocket.push(positions[i]);
    pockets.push(pocket); mask ^= sub;
  }
  return pockets;
}

const MAX_EXACT = 14;
function suggestTransfers(netPositions, currency = '') {
  let positions = Object.entries(netPositions)
    .map(([uid, net]) => ({ uid, net }))
    .filter(p => Math.abs(dnum(p.net)) >= 0.01);   // FIXED: one shared dust threshold
  positions.sort((a, b) => {
    const l = Math.abs(dnum(a.net)), r = Math.abs(dnum(b.net));
    return l === r ? (a.uid < b.uid ? -1 : 1) : r - l;
  });
  if (positions.length <= 1) return { transfers: [], nonTerminating: false };
  if (positions.length <= MAX_EXACT) {
    const pockets = optimalZeroSumPockets(positions);
    if (pockets) {
      let all = [], nt = false;
      for (const p of pockets) { const r = matchWithinPocket(p, currency); all = all.concat(r.transfers); nt = nt || r.nonTerminating; }
      return { transfers: all, nonTerminating: nt };
    }
  }
  return matchWithinPocket(positions, currency);
}

// ---------------------------------------------------------------------------
let seed = 20260730;
const rnd = () => { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; };

console.log('='.repeat(72));
console.log('Part 2 — settle-up plan + ledger merge');
console.log('='.repeat(72));

// === T13: conservation + no overpayment, randomized zero-sum groups ======
console.log('\n[13] Settle-up plan: conservation & overpayment (30,000 groups, 2-8 people)');
let consFail = 0, overFail = 0, countFail = 0, ntFail = 0;
let firstOver = null, firstCons = null;
for (let iter = 0; iter < 30000; iter++) {
  const n = 2 + Math.floor(rnd() * 7);
  const pos = {}; let running = 0n;
  for (let i = 0; i < n - 1; i++) {
    const v = D((Math.round((rnd() * 200 - 100) * 100) / 100).toFixed(2));
    pos['u' + i] = v; running += v;
  }
  pos['u' + (n - 1)] = -running;               // exact zero-sum by construction
  const { transfers, nonTerminating } = suggestTransfers(pos, 'USD');
  if (nonTerminating) { ntFail++; continue; }

  // conservation: net movement per person must equal their position
  const moved = {};
  for (const t of transfers) {
    moved[t.from] = (moved[t.from] ?? 0n) - t.amount;
    moved[t.to]   = (moved[t.to]   ?? 0n) + t.amount;
  }
  for (const uid of Object.keys(pos)) {
    const want = pos[uid], got = moved[uid] ?? 0n;
    if (dabs(want) < D('0.005')) continue;      // filtered out by design
    if (dabs(want - got) > PENNY) {
      consFail++; if (!firstCons) firstCons = { uid, want: dstr(want), got: dstr(got) };
      break;
    }
  }
  // no debtor pays more than they owe
  for (const uid of Object.keys(pos)) {
    if (pos[uid] >= 0n) continue;
    const owes = -pos[uid];
    const paid = transfers.filter(t => t.from === uid).reduce((a, t) => a + t.amount, 0n);
    if (paid - owes > PENNY) {
      overFail++; if (!firstOver) firstOver = { uid, owes: dstr(owes), paid: dstr(paid) };
      break;
    }
  }
  const active = Object.values(pos).filter(v => Math.abs(dnum(v)) >= 0.005).length;
  if (active > 1 && transfers.length > active - 1) countFail++;
}
console.log(`    conservation violations : ${consFail}${firstCons ? '  e.g. ' + JSON.stringify(firstCons) : ''}`);
console.log(`    overpayment violations  : ${overFail}${firstOver ? '  e.g. ' + JSON.stringify(firstOver) : ''}`);
console.log(`    plans exceeding n-1     : ${countFail}`);
console.log(`    non-terminating         : ${ntFail}`);
check('T13 conservation', consFail === 0, firstCons);
check('T13 no overpayment', overFail === 0, firstOver);
check('T13 <= n-1 transfers', countFail === 0, null);
check('T13 terminates', ntFail === 0, null);

// === T14: determinism under input reordering =============================
console.log('\n[14] Determinism: same ledger, different map/insertion order');
let detFail = 0, firstDet = null;
for (let iter = 0; iter < 10000; iter++) {
  const n = 2 + Math.floor(rnd() * 6);
  const entries = []; let running = 0n;
  for (let i = 0; i < n - 1; i++) {
    const v = D((Math.round((rnd() * 200 - 100) * 100) / 100).toFixed(2));
    entries.push(['u' + i, v]); running += v;
  }
  entries.push(['u' + (n - 1), -running]);
  const a = suggestTransfers(Object.fromEntries(entries), 'USD').transfers;
  const shuffled = entries.slice().sort(() => rnd() - 0.5);
  const b = suggestTransfers(Object.fromEntries(shuffled), 'USD').transfers;
  const key = (ts) => ts.map(t => `${t.from}>${t.to}:${dstr(t.amount)}`).join('|');
  if (key(a) !== key(b)) { detFail++; if (!firstDet) firstDet = { a: key(a), b: key(b) }; }
}
console.log(`    divergent plans: ${detFail}${firstDet ? '\n    e.g. ' + JSON.stringify(firstDet) : ''}`);
check('T14 determinism', detFail === 0, firstDet);

// === T15: the 0.005 vs 0.01 dust boundary ================================
console.log('\n[15] Dust boundary — entry filter 0.005 vs in-loop prune 0.01');
for (const v of ['0.005', '0.007', '0.009', '0.01']) {
  const pos = { alice: D(v), bob: -D(v) };
  const { transfers } = suggestTransfers(pos, 'USD');
  const survived = Math.abs(Number(v)) >= 0.01;
  console.log(`    position ±${v} → enters plan: ${survived}, transfers produced: ${transfers.length}` +
    (survived && transfers.length === 0 ? '   ← ENTERS BUT IS NEVER PAID' : ''));
  if (survived && transfers.length === 0) {
    check(`T15 stranded ${v}`, false, { note: 'position passes 0.005 filter, pruned by 0.01 loop, no transfer emitted' });
  }
}

// === T16: two-party exactness ============================================
console.log('\n[16] Two-party plan is always a single exact transfer');
let twoFail = 0, firstTwo = null;
for (let i = 0; i < 20000; i++) {
  const v = D((Math.round(rnd() * 100000) / 100).toFixed(2));
  if (dabs(v) < D('0.01')) continue;
  const { transfers } = suggestTransfers({ alice: v, bob: -v }, 'USD');
  if (transfers.length !== 1 || transfers[0].amount !== v) {
    twoFail++; if (!firstTwo) firstTwo = { v: dstr(v), got: transfers.map(t => dstr(t.amount)) };
  }
}
console.log(`    deviations: ${twoFail}${firstTwo ? '  e.g. ' + JSON.stringify(firstTwo) : ''}`);
check('T16 two-party exact', twoFail === 0, firstTwo);

// ---------------------------------------------------------------------------
// PORT: SplitLedger.canonical / mergeLiveDelivery
// ---------------------------------------------------------------------------
function canonical(items) {
  const seen = new Set(); const out = [];
  for (const it of items) if (!seen.has(it.id)) { seen.add(it.id); out.push(it); }
  return out.sort((a, b) => b.createdAt - a.createdAt);
}
function mergeLiveDelivery(fresh, existing, previouslyLiveIds) {
  const freshIds = new Set(fresh.map(f => f.id));
  const merged = fresh.concat(existing.filter(e => !freshIds.has(e.id) && !previouslyLiveIds.has(e.id)));
  return { merged: canonical(merged), liveIds: freshIds };
}

console.log('\n[17] Live-merge: can a record outside the delivery window vanish?');
// A record was delivered once (so it is in previouslyLiveIds), then the query
// window moves past it (pagination / limit) so it is absent from `fresh`.
const rec = { id: 'e1', createdAt: 1000, amount: 50 };
const r1 = mergeLiveDelivery([rec], [], new Set());
console.log(`    delivery 1: ledger has ${r1.merged.length} record(s), liveIds={${[...r1.liveIds]}}`);
const r2 = mergeLiveDelivery([], r1.merged, r1.liveIds);
console.log(`    delivery 2 (record no longer in query window): ledger has ${r2.merged.length} record(s)`);
console.log(`    → £${rec.amount} ${r2.merged.length === 0 ? 'DROPPED from balances' : 'retained'}`);
// NOT A BUG — a CONTRACT. Verified 2026-07: the splitExpenses listener and
// both settlements listeners carry no .limit, so "absent from the delivery"
// genuinely does mean deleted. The 200-cap is on splitEvents, which never
// touches balances. This block stays as executable documentation of WHY that
// must remain true: add a .limit to either balance-carrying query and the
// output above is what your users get.
console.log('    (contract: only safe because those queries are unbounded — see R12)');

console.log('\n[18] Optimistic insert then server echo — double count?');
const optimistic = { id: 'local-tmp', createdAt: 2000, amount: 50 };
const serverEcho  = { id: 'srv-abc',   createdAt: 2000, amount: 50 };
const bothDifferentIds = canonical([serverEcho, optimistic]);
const sameId = canonical([{ id: 'srv-abc', createdAt: 2000, amount: 50 }, { id: 'srv-abc', createdAt: 1999, amount: 50 }]);
console.log(`    optimistic id != server id → ledger holds ${bothDifferentIds.length} copies (£${bothDifferentIds.reduce((a, x) => a + x.amount, 0)})`);
console.log(`    optimistic id == server id → ledger holds ${sameId.length} copy (£${sameId.reduce((a, x) => a + x.amount, 0)})`);
console.log(`    → dedupe is by id only, so it is correct ONLY if the client pre-generates the doc id`);

console.log('\n[19] canonical() keeps FIRST occurrence — can a stale copy win?');
const fresh_ = { id: 'x', createdAt: 5000, amount: 80, label: 'edited' };
const stale_  = { id: 'x', createdAt: 1000, amount: 50, label: 'original' };
console.log(`    [fresh, stale] → ${canonical([fresh_, stale_])[0].label} (£${canonical([fresh_, stale_])[0].amount})`);
console.log(`    [stale, fresh] → ${canonical([stale_, fresh_])[0].label} (£${canonical([stale_, fresh_])[0].amount})`);
// NOT A BUG — a CONTRACT. canonical() is first-wins by design and all five
// call sites place the authoritative copy first. Recorded here because the
// ordering requirement is invisible at the call site: a future caller that
// passes `existing + fresh` silently makes stale data win.
console.log('    (contract: callers MUST pass the authoritative copy first — see R11)');

console.log('\n' + '='.repeat(72));
if (!failures.length) console.log('ALL PART-2 INVARIANTS HELD');
else {
  console.log(`${failures.length} FAILURE(S):`);
  for (const f of failures) console.log(`  x ${f.name}  ${f.detail ? JSON.stringify(f.detail) : ''}`);
}
console.log('='.repeat(72));
