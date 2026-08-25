// splitExpenses/{id} — the shared ledger.
//
// A splitExpense is a claim that someone owes someone else money. Anyone who
// can write one into your ledger can invent debt in your name; anyone who can
// read one sees who you eat dinner with, how often, and for how much. Both
// halves matter.
//
// The rules defend three separate things here and each gets its own section:
//   1. WHO CAN SEE a bill (participants + the group room, nobody else)
//   2. WHAT A VALID BILL LOOKS LIKE (amount/participant/FX bounds, and the
//      consent check that stops you naming a stranger as a debtor)
//   3. WHAT MAY CHANGE AFTER THE FACT (scope immutability, above all)

import { afterAll, beforeAll, beforeEach, describe, it } from 'vitest';
import type { RulesTestEnvironment } from '@firebase/rules-unit-testing';
import { deleteDoc, doc, getDoc, setDoc, updateDoc } from 'firebase/firestore';

import {
  ALICE,
  BOB,
  CAROL,
  DAN,
  MALLORY,
  as,
  assertFails,
  assertSucceeds,
  befriend,
  chars,
  createEnv,
  guest,
  makeGroup,
  seed,
} from '../helpers';

let env: RulesTestEnvironment;

const GROUP = 'group_thailand';
const OTHER_GROUP = 'group_ski';
const BIG_GROUP = 'group_wedding'; // 11 members, seeded past the create rule

beforeAll(async () => {
  env = await createEnv();
});
afterAll(async () => {
  await env.cleanup();
});

/** Everyone who should legitimately be able to transact with ALICE. */
const CROWD = Array.from({ length: 10 }, (_, i) => `uid_crowd_${i}`);

beforeEach(async () => {
  await env.clearFirestore();
  await seed(env, async (db) => {
    await befriend(db, ALICE, BOB);
    await befriend(db, ALICE, CAROL);
    await befriend(db, ALICE, DAN);
    await makeGroup(db, GROUP, ALICE, [ALICE, BOB, CAROL]);
    await makeGroup(db, OTHER_GROUP, ALICE, [ALICE, BOB, CAROL, DAN]);
    // 11 members — more than the rules would ever let a client create. Seeded
    // with rules off so the participant-count boundary tests below isolate the
    // size clamp itself rather than tripping the consent helper's own cap.
    await makeGroup(db, BIG_GROUP, ALICE, [ALICE, ...CROWD]);
  });
});

/** A well-formed, honest bill: ALICE fronts $40 for herself and BOB. */
function bill(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    description: 'Dinner',
    amount: 40,
    currency: 'USD',
    paidBy: ALICE,
    participants: [ALICE, BOB],
    splitAmounts: { [ALICE]: 20, [BOB]: 20 },
    createdBy: ALICE,
    createdAt: new Date(),
    ...overrides,
  };
}

/** The same bill, scoped to the Thailand group. */
function groupBill(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return bill({ groupId: GROUP, ...overrides });
}

// ---------------------------------------------------------------------------
// 1. WHO CAN SEE A BILL
// ---------------------------------------------------------------------------

describe('splitExpenses — read access', () => {
  it('a participant can read a bill they are on', async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), bill()));
    await assertSucceeds(getDoc(doc(as(env, BOB), 'splitExpenses', 'e1')));
  });

  it('a group member who is NOT a participant can read a group bill', async () => {
    // Splitwise semantics, and load-bearing: members compute group balances
    // from the full expense set. If CAROL could only see bills she is on, her
    // screen would disagree with everyone else's about who owes what.
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), groupBill()));
    await assertSucceeds(getDoc(doc(as(env, CAROL), 'splitExpenses', 'e1')));
  });

  it('a stranger who guessed the document id cannot read a group bill', async () => {
    // ATTACK: MALLORY enumerates or guesses expense ids and reads other
    // people's spending — who they were with, where, and how much.
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), groupBill()));
    await assertFails(getDoc(doc(as(env, MALLORY), 'splitExpenses', 'e1')));
  });

  it('a stranger cannot read an ad-hoc (non-group) bill', async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), bill()));
    await assertFails(getDoc(doc(as(env, MALLORY), 'splitExpenses', 'e1')));
  });

  it('a member of a DIFFERENT group cannot read this group\'s bills', async () => {
    // ATTACK: DAN shares the ski group with ALICE, so he has a legitimate
    // relationship — but the Thailand ledger is none of his business. Group
    // membership must not be transitive.
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), groupBill()));
    await assertFails(getDoc(doc(as(env, DAN), 'splitExpenses', 'e1')));
  });

  it('an unauthenticated client cannot read any bill', async () => {
    // ATTACK: the app's Firebase web API key is public. Without auth checks it
    // alone would be enough to read the entire shared ledger.
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), groupBill()));
    await assertFails(getDoc(doc(guest(env), 'splitExpenses', 'e1')));
  });
});

// ---------------------------------------------------------------------------
// 2. WHAT A VALID BILL LOOKS LIKE (create)
// ---------------------------------------------------------------------------

describe.skip('splitExpenses — legacy direct-create contract (now enforced by /split/expenses)', () => {
  it('a friend can create an honest ad-hoc bill', async () => {
    await assertSucceeds(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill()));
  });

  it('you cannot create a bill claiming somebody else wrote it', async () => {
    // ATTACK: MALLORY writes a bill stamped `createdBy: ALICE` so the debt
    // looks like it came from a person the victim trusts — and so that ALICE,
    // not MALLORY, appears responsible for it in the audit trail.
    await assertFails(setDoc(doc(as(env, MALLORY), 'splitExpenses', 'e1'), bill()));
  });

  it('you cannot create an ad-hoc bill you are not part of', async () => {
    // ATTACK: DAN invents a bill between ALICE and BOB. He is a friend of
    // ALICE, so he is not a total outsider — but a debt between two other
    // people is still not his to create outside a shared group.
    await assertFails(
      setDoc(doc(as(env, DAN), 'splitExpenses', 'e1'), bill({ createdBy: DAN }))
    );
  });

  it('a group member CAN log a bill between two other members', async () => {
    // Legitimate: importing trip history, or "I remember Bob paid for the taxi".
    // Allowed only inside a group, where everyone can see and dispute it.
    await assertSucceeds(
      setDoc(
        doc(as(env, CAROL), 'splitExpenses', 'e1'),
        groupBill({ createdBy: CAROL, paidBy: ALICE, participants: [ALICE, BOB] })
      )
    );
  });

  it('a non-member cannot log a bill into a group they are not in', async () => {
    // ATTACK: MALLORY learns a groupId (they are not secret — they leak into
    // deep links and share sheets) and injects debt into a stranger's trip.
    await assertFails(
      setDoc(
        doc(as(env, MALLORY), 'splitExpenses', 'e1'),
        groupBill({ createdBy: MALLORY, paidBy: ALICE, participants: [ALICE, BOB] })
      )
    );
  });
});

describe.skip('splitExpenses — legacy direct-create consent contract', () => {
  it('naming a stranger as a debtor is denied', async () => {
    // ATTACK: the core "you owe me" injection. MALLORY has never met ALICE.
    // Without the consent check she could write bills naming ALICE all day and
    // ALICE's ledger would show debts to a person she has never heard of.
    await assertFails(
      setDoc(
        doc(as(env, MALLORY), 'splitExpenses', 'e1'),
        bill({
          createdBy: MALLORY,
          paidBy: MALLORY,
          participants: [MALLORY, ALICE],
          splitAmounts: { [MALLORY]: 20, [ALICE]: 20 },
        })
      )
    );
  });

  it('a PENDING friend request is not consent', async () => {
    // ATTACK: MALLORY sends ALICE a friend request (which she is allowed to
    // do) and immediately starts billing her, betting that "an edge exists"
    // is treated as "an edge was accepted".
    await seed(env, async (db) => {
      await setDoc(doc(db, 'users', ALICE, 'friends', MALLORY), {
        status: 'incoming',
        displayName: 'Mallory',
      });
      await setDoc(doc(db, 'users', MALLORY, 'friends', ALICE), {
        status: 'outgoing',
        displayName: 'Alice',
      });
    });
    await assertFails(
      setDoc(
        doc(as(env, MALLORY), 'splitExpenses', 'e1'),
        bill({
          createdBy: MALLORY,
          paidBy: MALLORY,
          participants: [MALLORY, ALICE],
          splitAmounts: { [MALLORY]: 20, [ALICE]: 20 },
        })
      )
    );
  });

  it('forging consent in your OWN friends list does not work', async () => {
    // ATTACK: the obvious bypass. You can write freely into your own friends
    // list, so MALLORY writes herself an "accepted" edge for ALICE and tries
    // to cash it in. The rules deliberately read the VICTIM's list, never the
    // writer's — this test is what proves that direction is right.
    await seed(env, (db) =>
      setDoc(doc(db, 'users', MALLORY, 'friends', ALICE), {
        status: 'accepted',
        displayName: 'Alice',
      })
    );
    await assertFails(
      setDoc(
        doc(as(env, MALLORY), 'splitExpenses', 'e1'),
        bill({
          createdBy: MALLORY,
          paidBy: MALLORY,
          participants: [MALLORY, ALICE],
          splitAmounts: { [MALLORY]: 20, [ALICE]: 20 },
        })
      )
    );
  });

  it('a group bill may only name people on that group\'s roster', async () => {
    // ATTACK: ALICE really is in the Thailand group, so she can write to it —
    // but she drags MALLORY (a non-member) onto a bill, creating a debt in a
    // ledger MALLORY cannot even see to dispute.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        groupBill({
          participants: [ALICE, MALLORY],
          splitAmounts: { [ALICE]: 20, [MALLORY]: 20 },
        })
      )
    );
  });

  it('a group bill naming only roster members is accepted', async () => {
    await assertSucceeds(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        groupBill({
          participants: [ALICE, BOB, CAROL],
          splitAmounts: { [ALICE]: 14, [BOB]: 13, [CAROL]: 13 },
        })
      )
    );
  });

  it('a group bill pointing at a group that does not exist is denied', async () => {
    // ATTACK: dangling-reference probing. If a missing group made the roster
    // check vacuously true, inventing a groupId would bypass consent entirely.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        bill({ groupId: 'group_does_not_exist' })
      )
    );
  });
});

describe.skip('splitExpenses — legacy direct-create payer contract', () => {
  it('paidBy inside participants is accepted', async () => {
    await assertSucceeds(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill()));
  });

  it('paidBy outside participants is denied', async () => {
    // ATTACK: recording that a person who is not on the bill "paid" it makes
    // every participant owe money to someone who was never involved — a
    // creditor conjured from nothing.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ paidBy: DAN }))
    );
  });
});

describe.skip('splitExpenses — legacy direct-create amount contract', () => {
  it('a normal positive amount is accepted', async () => {
    await assertSucceeds(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ amount: 40 })));
  });

  it('a zero amount is denied', async () => {
    await assertFails(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ amount: 0 })));
  });

  it('a negative amount is denied', async () => {
    // ATTACK: a negative bill inverts the arithmetic — "I paid -$500 for you"
    // reads as the victim owing the creator $500, or wipes out a real debt.
    await assertFails(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ amount: -500 })));
  });

  it('just under one billion is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ amount: 999_999_999.99 }))
    );
  });

  it('exactly one billion is denied', async () => {
    // The clamp is `< 1e9`, so the boundary itself must fail. An astronomic
    // bill poisons every balance screen it touches and can push the client's
    // money math into ranges it was never meant to render.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ amount: 1_000_000_000 }))
    );
  });

  it('an amount sent as a string is denied', async () => {
    // ATTACK: type confusion. A string sails past a naive `> 0` comparison in
    // some engines; the rules require `is number` precisely to kill this.
    await assertFails(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ amount: '40' })));
  });

  it('a missing amount is denied', async () => {
    const { amount: _dropped, ...noAmount } = bill();
    await assertFails(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), noAmount));
  });
});

describe.skip('splitExpenses — legacy direct-create participant contract', () => {
  it('a single participant is denied', async () => {
    // A "split" with one person is not a split. It is also the shape you would
    // use to write a debt record that names only the victim.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        bill({ participants: [ALICE], splitAmounts: { [ALICE]: 40 } })
      )
    );
  });

  it('two participants — the minimum — are accepted', async () => {
    await assertSucceeds(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill()));
  });

  it('ten participants — the maximum — are accepted', async () => {
    const ten = [ALICE, ...CROWD.slice(0, 9)];
    await assertSucceeds(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        bill({
          groupId: BIG_GROUP,
          participants: ten,
          splitAmounts: Object.fromEntries(ten.map((u) => [u, 4])),
        })
      )
    );
  });

  it('eleven participants are denied', async () => {
    // The cap is not cosmetic: the consent helper is an unrolled 10-way check
    // because rules cannot loop, and each entry costs a document read against
    // a hard per-request budget. Eleven names would silently outrun the
    // verification the rules can actually perform.
    const eleven = [ALICE, ...CROWD];
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        bill({
          groupId: BIG_GROUP,
          participants: eleven,
          splitAmounts: Object.fromEntries(eleven.map((u) => [u, 3])),
        })
      )
    );
  });
});

describe.skip('splitExpenses — legacy direct-create FX contract', () => {
  // fxRateToSettlement multiplies a participant's share when the bill's
  // currency differs from the ledger's. A forged multiplier is the quietest
  // way to inflate somebody else's debt: the amount on screen still looks
  // like the receipt.
  it('omitting the rate entirely is fine (it is optional)', async () => {
    await assertSucceeds(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill()));
  });

  it('a realistic rate is accepted', async () => {
    await assertSucceeds(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        bill({ currency: 'INR', settlementCurrency: 'USD', fxRateToSettlement: 0.012 })
      )
    );
  });

  it('a rate just under the ceiling is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ fxRateToSettlement: 99_999 }))
    );
  });

  it('a rate at the ceiling is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ fxRateToSettlement: 100_000 }))
    );
  });

  it('an absurd rate is denied', async () => {
    // ATTACK: ×1e9. A $40 dinner becomes a forty-billion-unit debt without the
    // `amount` field ever looking wrong.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ fxRateToSettlement: 1e9 }))
    );
  });

  it('a zero rate is denied', async () => {
    // ATTACK in the other direction: rate 0 erases a debt you owe.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ fxRateToSettlement: 0 }))
    );
  });

  it('a negative rate is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ fxRateToSettlement: -1.5 }))
    );
  });

  it('a rate sent as a string is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), bill({ fxRateToSettlement: '1.5' }))
    );
  });
});

// ---------------------------------------------------------------------------
// 3. WHAT MAY CHANGE AFTER THE FACT (update / delete)
// ---------------------------------------------------------------------------

describe('splitExpenses — server-authoritative write boundary', () => {
  it('denies a well-formed direct client create', async () => {
    await assertFails(setDoc(doc(as(env, ALICE), 'splitExpenses', 'direct-create'), bill()));
  });

  it('denies a creator direct client update', async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'direct-update'), groupBill()));
    await assertFails(updateDoc(
      doc(as(env, ALICE), 'splitExpenses', 'direct-update'),
      { amount: 44 }
    ));
  });
});

describe.skip('splitExpenses — legacy direct-update authorship contract', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), groupBill()));
  });

  it('the creator can correct the amount', async () => {
    await assertSucceeds(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        groupBill({ amount: 44, splitAmounts: { [ALICE]: 22, [BOB]: 22 } })
      )
    );
  });

  it('a participant who did not create it cannot edit it', async () => {
    // ATTACK: BOB owes ALICE $20 and quietly edits the bill down to $2. The
    // person who entered a record is the only one who may change it; everyone
    // else has to ask, which leaves a conversation instead of a silent rewrite.
    await assertFails(
      setDoc(
        doc(as(env, BOB), 'splitExpenses', 'e1'),
        groupBill({ createdBy: ALICE, amount: 2, splitAmounts: { [ALICE]: 1, [BOB]: 1 } })
      )
    );
  });

  it('another group member cannot edit someone else\'s bill', async () => {
    await assertFails(updateDoc(doc(as(env, CAROL), 'splitExpenses', 'e1'), { amount: 4 }));
  });

  it('a stranger cannot edit a bill', async () => {
    await assertFails(updateDoc(doc(as(env, MALLORY), 'splitExpenses', 'e1'), { amount: 4 }));
  });

  it('an unauthenticated client cannot edit a bill', async () => {
    await assertFails(updateDoc(doc(guest(env), 'splitExpenses', 'e1'), { amount: 4 }));
  });

  it('the creator cannot hand authorship to somebody else', async () => {
    // ATTACK: rewriting `createdBy` after the fact makes the record look like
    // it was entered by the victim, and transfers edit/delete rights away from
    // the person who is actually accountable for it.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), groupBill({ createdBy: MALLORY }))
    );
  });

  it('the creator cannot remove themselves from the bill they are editing', async () => {
    // The update rule requires the editor to still be a participant, so a
    // creator cannot edit their way out of a bill while leaving the debt on
    // everybody else.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        groupBill({ participants: [BOB, CAROL], paidBy: BOB, splitAmounts: { [BOB]: 20, [CAROL]: 20 } })
      )
    );
  });
});

describe.skip('splitExpenses — legacy direct-update scope contract', () => {
  // This is the subtlest rule in the file and the one most likely to be
  // "simplified away" by a future edit, so it gets its own section.
  //
  // Editing what a bill COSTS is normal. Editing which LEDGER it belongs to
  // is not: re-homing a bill silently rewrites the balances of two separate
  // sets of people at once — one group suddenly owes money it never agreed
  // to, and the other's books change with no visible event.

  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), groupBill()));
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'adhoc1'), bill()));
  });

  it('the creator CANNOT move a bill into a different group', async () => {
    // ATTACK: ALICE created a $40 bill in the Thailand group. She edits it to
    // point at the ski group — whose members (including DAN, who was never on
    // the Thailand trip) now see a debt appear in their ledger retroactively.
    // Both rosters contain the participants, so nothing else in the rule
    // objects; only the scope-immutability clause stops this.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), groupBill({ groupId: OTHER_GROUP }))
    );
  });

  it('the creator CANNOT move a bill out of its group', async () => {
    // ATTACK: strip `groupId` and the bill vanishes from the group's shared
    // history — the other members stop being able to see or dispute it — while
    // the debt between the participants stays alive as an ad-hoc claim.
    const { groupId: _dropped, ...withoutGroup } = groupBill();
    await assertFails(setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), withoutGroup));
  });

  it('the creator CANNOT move an ad-hoc bill into a group', async () => {
    // ATTACK: the reverse direction. A private bill between ALICE and BOB is
    // re-homed into a group, exposing it to every member of that group and
    // dragging it into the group's balance math.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'adhoc1'), bill({ groupId: GROUP }))
    );
  });

  it('editing the amount while leaving the group alone still works', async () => {
    // The control case. If this ever fails, the immutability clause has been
    // written too tightly and ordinary corrections are broken.
    await assertSucceeds(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        groupBill({ amount: 60, splitAmounts: { [ALICE]: 30, [BOB]: 30 } })
      )
    );
  });
});

describe.skip('splitExpenses — legacy direct-update bounds contract', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), groupBill()));
  });

  it('the creator cannot inflate the amount past the ceiling', async () => {
    // ATTACK: pass a modest bill through create, then raise it afterwards.
    // Validation that only runs on create is validation an attacker skips.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), groupBill({ amount: 5e9 }))
    );
  });

  it('the creator cannot flip the amount negative on edit', async () => {
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), groupBill({ amount: -40 }))
    );
  });

  it('the creator cannot smuggle in an absurd FX rate on edit', async () => {
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'e1'), groupBill({ fxRateToSettlement: 1e6 }))
    );
  });

  it('the creator cannot add a non-member as a participant on edit', async () => {
    // ATTACK: create a clean group bill, then edit MALLORY onto it. Consent
    // is re-checked on update for exactly this reason.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e1'),
        groupBill({
          participants: [ALICE, BOB, MALLORY],
          splitAmounts: { [ALICE]: 13, [BOB]: 13, [MALLORY]: 14 },
        })
      )
    );
  });

  it('the creator cannot grow a bill past ten participants on edit', async () => {
    await seed(env, (db) =>
      setDoc(doc(db, 'splitExpenses', 'e2'), {
        ...bill(),
        groupId: BIG_GROUP,
        participants: [ALICE, ...CROWD.slice(0, 4)],
      })
    );
    const eleven = [ALICE, ...CROWD];
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'e2'),
        bill({
          groupId: BIG_GROUP,
          participants: eleven,
          splitAmounts: Object.fromEntries(eleven.map((u) => [u, 3])),
        })
      )
    );
  });
});

describe('splitExpenses — delete', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitExpenses', 'e1'), groupBill()));
  });

  it('the creator can delete their own bill', async () => {
    await assertSucceeds(deleteDoc(doc(as(env, ALICE), 'splitExpenses', 'e1')));
  });

  it('a participant who did not create it cannot delete it', async () => {
    // ATTACK: BOB owes $20 and simply deletes the evidence. Deletion is the
    // most destructive write in the ledger and there is no undo.
    await assertFails(deleteDoc(doc(as(env, BOB), 'splitExpenses', 'e1')));
  });

  it('another group member cannot delete it', async () => {
    await assertFails(deleteDoc(doc(as(env, CAROL), 'splitExpenses', 'e1')));
  });

  it('a stranger cannot delete it', async () => {
    // ATTACK: pure vandalism — wiping a stranger's trip history by id.
    await assertFails(deleteDoc(doc(as(env, MALLORY), 'splitExpenses', 'e1')));
  });

  it('an unauthenticated client cannot delete it', async () => {
    await assertFails(deleteDoc(doc(guest(env), 'splitExpenses', 'e1')));
  });
});

describe('splitEvents — immutable change receipts', () => {
  // Written only by Cloud Functions (the Admin SDK bypasses rules). They are
  // the audit trail for the ledger, so no client may ever touch them.
  const EVENT = {
    kind: 'expense.updated',
    participants: [ALICE, BOB],
    at: new Date(),
    actor: ALICE,
  };

  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitEvents', 'ev1'), EVENT));
  });

  it('a named participant can read the receipt', async () => {
    await assertSucceeds(getDoc(doc(as(env, BOB), 'splitEvents', 'ev1')));
  });

  it('a stranger cannot read the receipt', async () => {
    await assertFails(getDoc(doc(as(env, MALLORY), 'splitEvents', 'ev1')));
  });

  it('an unauthenticated client cannot read the receipt', async () => {
    await assertFails(getDoc(doc(guest(env), 'splitEvents', 'ev1')));
  });

  it('even a participant cannot rewrite the audit trail', async () => {
    // ATTACK: doctoring history so an edit you made looks like it never
    // happened, or like someone else made it.
    await assertFails(updateDoc(doc(as(env, ALICE), 'splitEvents', 'ev1'), { actor: MALLORY }));
  });

  it('even a participant cannot delete the audit trail', async () => {
    await assertFails(deleteDoc(doc(as(env, ALICE), 'splitEvents', 'ev1')));
  });

  it('no client can forge a receipt', async () => {
    // ATTACK: fabricating "Bob agreed to this" entries in the history feed.
    await assertFails(setDoc(doc(as(env, ALICE), 'splitEvents', 'forged'), EVENT));
  });
});

// ---------------------------------------------------------------------------
// KNOWN GAPS — these tests describe the behaviour we WANT, and are skipped
// because the rules do not currently provide it. Do not delete them; if the
// rules are tightened, remove the `.skip` and they become regression guards.
// The rules file was NOT modified as part of writing this suite.
// ---------------------------------------------------------------------------

describe('splitExpenses — KNOWN GAPS (skipped, see comments)', () => {
  it.skip('GAP: splitAmounts that do not add up to `amount` are accepted by the rules', async () => {
    // Rules cannot sum a map, so nothing here checks that the per-person
    // shares reconcile with the total. A creator can write `amount: 1` (well
    // inside the clamp) alongside `splitAmounts: { victim: 900_000_000 }` and
    // the rules allow it — and `splitAmounts`, NOT `amount`, is what both the
    // client and backend/functions/src/utils/groupLedgerBalance.ts use to
    // compute who owes what.
    //
    // MITIGATED, NOT UNPROTECTED: backend/functions/src/splitIntegrity.ts
    // (`validateSplitExpenseIntegrity`) recomputes on every write and sets
    // `integrityFlagged: true` when the shares do not reconcile; flagged docs
    // are excluded from all balance math. The window is the trigger's latency,
    // and the mitigation depends on that function staying deployed.
    //
    // This test asserts the stricter behaviour we would get from a rules-level
    // check. It fails today by design.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitExpenses', 'gap1'),
        bill({ amount: 1, splitAmounts: { [ALICE]: 0, [BOB]: 900_000_000 } })
      )
    );
  });

  it.skip('GAP: an unbounded `description` is accepted', async () => {
    // `note` on a settlement is capped at 200 characters because "it lands in
    // other people's feeds". `description` on a splitExpense lands in exactly
    // the same feeds and has no cap at all — so a 100k-character description
    // (or a phishing string, same as the display-name case) renders in every
    // participant's UI. The two rules should agree.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'gap2'), bill({ description: chars(100_000) }))
    );
  });

  it.skip('GAP: an unbounded `currency` is accepted', async () => {
    // settlements require `currency.size() >= 1 && <= 8`. splitExpenses does
    // not validate `currency` at all, so a 500-character "currency code" is
    // stored and rendered next to the amount on every participant's screen.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'gap3'), bill({ currency: chars(500) }))
    );
  });

  it.skip('GAP: a client can pre-set integrityFlagged on its own bill', async () => {
    // `integrityFlagged` is the server's verdict field, but nothing stops a
    // client writing it. Setting it true on creation makes the bill invisible
    // to all balance math while still appearing in raw reads — a bill that
    // exists but does not count. Low severity (you can only do it to your own
    // records) but the field should be server-owned.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitExpenses', 'gap4'), bill({ integrityFlagged: true }))
    );
  });

  it('FINDING (behaviour asserted as-is): a third-party logger cannot edit the bill they logged', async () => {
    // NOT a security hole — a functional asymmetry worth knowing about.
    // `create` lets any group member log a bill between two OTHER members
    // ("Bob paid for the taxi"), but `update` additionally requires
    // `request.auth.uid in request.resource.data.participants`. So the person
    // who entered the record can DELETE it (delete only checks createdBy) but
    // can never CORRECT it. Asserted here as the current behaviour so a future
    // fix shows up as a deliberate change rather than a surprise.
    await seed(env, (db) =>
      setDoc(doc(db, 'splitExpenses', 'thirdparty'), groupBill({ createdBy: CAROL }))
    );
    await assertFails(
      setDoc(
        doc(as(env, CAROL), 'splitExpenses', 'thirdparty'),
        groupBill({ createdBy: CAROL, amount: 50, splitAmounts: { [ALICE]: 25, [BOB]: 25 } })
      )
    );
    // ...but deleting it is allowed, which is the asymmetry.
    await assertSucceeds(deleteDoc(doc(as(env, CAROL), 'splitExpenses', 'thirdparty')));
  });
});
