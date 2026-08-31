// The duplicate-settlement guard and its un-flag counterpart, running for real.
//
// WHAT THESE COVER THAT NOTHING ELSE DID. `settlementToUnflag` has unit tests,
// but they exercise a pure function over a hand-built cohort. They cannot tell
// you whether the trigger is registered, whether it fires on delete, whether
// the query finds the right documents, or whether the two halves agree about
// who is canonical when Firestore — not a test fixture — supplies the data.
// That is the whole gap between "the logic is right" and "the feature works",
// and it is where both security findings lived.

import { afterAll, describe, expect, test } from 'vitest';
import {
  db,
  flagOf,
  freshPair,
  isFlagged,
  seedSettlement,
  shutdown,
  staysFalse,
  waitUntil,
} from '../src/support/emulator';

afterAll(shutdown);

// Well inside the guard's 6-hour window, so every document in a test is a
// candidate member of the same cohort.
const MINUTE = 60_000;

describe('guardSettlementDuplicates — flagging on create', () => {
  test('a settlement with no twin is left alone', async () => {
    const { from, to } = freshPair('lonely');
    const base = Date.now();
    const id = await seedSettlement({ fromUid: from, toUid: to, amount: 25 }, base);

    // The interesting assertion is the negative one, so it has to wait long
    // enough that "not flagged" means the trigger ran and declined — not that
    // it had yet to start.
    await staysFalse('a lone settlement stays unflagged', () => isFlagged(id));
  });

  test('the later of two identical payments is flagged, the earlier is not', async () => {
    const { from, to } = freshPair('twin');
    const base = Date.now();
    const first = await seedSettlement({ fromUid: from, toUid: to, amount: 40 }, base);
    const second = await seedSettlement(
      { fromUid: from, toUid: to, amount: 40, createdOffsetMs: MINUTE },
      base
    );

    await waitUntil('the later copy is flagged', async () =>
      (await flagOf(second)).reason === 'suspected_duplicate'
    );
    // The original must survive: flagging both would erase the payment
    // entirely, since every balance path skips flagged documents.
    expect(await isFlagged(first)).toBe(false);
  });

  test('payments the user described differently are not twins', async () => {
    // Two £20 handovers to the same flatmate in one afternoon — coffee at
    // 09:00, cinema at 14:00. Same parties, same amount, same window. The note
    // is part of the signature precisely so this pair is not collapsed.
    const { from, to } = freshPair('notes');
    const base = Date.now();
    const coffee = await seedSettlement(
      { fromUid: from, toUid: to, amount: 20, note: 'Coffee' },
      base
    );
    const cinema = await seedSettlement(
      { fromUid: from, toUid: to, amount: 20, note: 'Cinema', createdOffsetMs: 5 * MINUTE },
      base
    );

    await staysFalse('differently-noted payments stay unflagged', async () =>
      (await isFlagged(coffee)) || (await isFlagged(cinema))
    );
  });
});

describe('unflagSettlementOnCanonicalDelete — THE FINDING', () => {
  test('deleting the canonical copy restores the survivor', async () => {
    // The exact reported scenario. A copy lands first and becomes canonical;
    // the second — a real payment — is flagged behind it. The first is then
    // deleted. Before the fix the survivor stayed flagged forever: excluded
    // from every balance, dropped at decode by the app, so the debt came back
    // and the record vanished with nothing on screen to explain it.
    const { from, to } = freshPair('canonical-delete');
    const base = Date.now();
    const canonical = await seedSettlement({ fromUid: from, toUid: to, amount: 500 }, base);
    const survivor = await seedSettlement(
      { fromUid: from, toUid: to, amount: 500, createdOffsetMs: MINUTE },
      base
    );

    await waitUntil('the second copy is flagged', () => isFlagged(survivor));

    await db().doc(`settlements/${canonical}`).delete();

    await waitUntil('the survivor is un-flagged', async () => !(await isFlagged(survivor)));

    // The reason must go with the flag. A document carrying a stale
    // `integrityReason` with no flag is the kind of half-state that the next
    // sweep has to guess about.
    expect((await flagOf(survivor)).reason).toBe('');
  });

  test('deleting a duplicate does not un-flag the others', async () => {
    // Three copies. Deleting the LAST one changes nothing about the first
    // two: the canonical is still canonical and the middle is still a
    // genuine duplicate.
    const { from, to } = freshPair('delete-dupe');
    const base = Date.now();
    const canonical = await seedSettlement({ fromUid: from, toUid: to, amount: 75 }, base);
    const middle = await seedSettlement(
      { fromUid: from, toUid: to, amount: 75, createdOffsetMs: MINUTE },
      base
    );
    const last = await seedSettlement(
      { fromUid: from, toUid: to, amount: 75, createdOffsetMs: 2 * MINUTE },
      base
    );

    await waitUntil('the later copies are flagged', async () =>
      (await isFlagged(middle)) && (await isFlagged(last))
    );

    await db().doc(`settlements/${last}`).delete();

    await staysFalse('the middle copy stays flagged', async () => !(await isFlagged(middle)));
    expect(await isFlagged(canonical)).toBe(false);
  });

  test('a flag set for another reason is never cleared', async () => {
    // `repairSplitLedger` and the expense-integrity trigger flag documents
    // for reasons of their own. This trigger clears `suspected_duplicate`
    // and nothing else — overturning another check's verdict would be a
    // second silent-corruption bug wearing the first one's clothes.
    const { from, to } = freshPair('other-reason');
    const base = Date.now();
    const canonical = await seedSettlement({ fromUid: from, toUid: to, amount: 90 }, base);
    const other = await seedSettlement(
      {
        fromUid: from,
        toUid: to,
        amount: 90,
        createdOffsetMs: MINUTE,
        integrityFlagged: true,
        integrityReason: 'amount_mismatch',
      },
      base
    );

    await db().doc(`settlements/${canonical}`).delete();

    await staysFalse('the foreign flag survives', async () => !(await isFlagged(other)));
    expect((await flagOf(other)).reason).toBe('amount_mismatch');
  });

  test('deleting a settlement that never had a twin does nothing', async () => {
    const { from, to } = freshPair('solo-delete');
    const base = Date.now();
    const solo = await seedSettlement({ fromUid: from, toUid: to, amount: 12 }, base);
    const bystander = await seedSettlement(
      { fromUid: from, toUid: to, amount: 99, createdOffsetMs: MINUTE },
      base
    );

    await db().doc(`settlements/${solo}`).delete();

    // A different amount is a different signature, so the bystander was never
    // part of that cohort and must not be touched in either direction.
    await staysFalse('an unrelated settlement is untouched', () => isFlagged(bystander));
  });
});
