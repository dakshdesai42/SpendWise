// settlements/{id} — records that money actually moved.
//
// A settlement is the counterweight to a splitExpense: it CANCELS debt. That
// makes forging one the cheapest attack in the whole ledger — you do not need
// to touch the bill at all, you just write "I already paid you $400" and the
// balance screen agrees with you.
//
// The rules therefore care about four things, each with its own section:
// who may create one, that the two sides are real and distinct, that the
// numbers are sane, and who may destroy one afterwards.

import { afterAll, beforeAll, beforeEach, describe, it } from 'vitest';
import type { RulesTestEnvironment } from '@firebase/rules-unit-testing';
import { deleteDoc, doc, getDoc, serverTimestamp, setDoc, updateDoc } from 'firebase/firestore';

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

beforeAll(async () => {
  env = await createEnv();
});
afterAll(async () => {
  await env.cleanup();
});

beforeEach(async () => {
  await env.clearFirestore();
  await seed(env, async (db) => {
    await befriend(db, ALICE, BOB);
    await befriend(db, ALICE, CAROL);
    await befriend(db, ALICE, DAN);
    await makeGroup(db, GROUP, ALICE, [ALICE, BOB, CAROL]);
  });
});

/**
 * An honest payment: BOB settles up $20 with ALICE.
 *
 * `createdAt` MUST be `serverTimestamp()`, not `new Date()`. The create rule
 * requires `request.resource.data.createdAt == request.time`, and a
 * client-chosen date never equals that — so a `new Date()` fixture makes
 * every "this should be allowed" test fail for a reason that has nothing to
 * do with what it is testing.
 *
 * The rule exists because the server-side duplicate guard picks a canonical
 * payment by "earliest createdAt wins" within a 6-hour window. A client free
 * to stamp its own time could backdate to 1970 and switch the duplicate
 * defence off for itself. `serverTimestamp()` resolves to `request.time`
 * during rule evaluation, which is exactly what the app already sends.
 */
function payment(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    fromUid: BOB,
    toUid: ALICE,
    amount: 20,
    currency: 'USD',
    createdBy: BOB,
    createdAt: serverTimestamp(),
    ...overrides,
  };
}

describe('settlements — read access', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'settlements', 's1'), payment({ groupId: GROUP })));
  });

  it('the payer can read the payment', async () => {
    await assertSucceeds(getDoc(doc(as(env, BOB), 'settlements', 's1')));
  });

  it('the payee can read the payment', async () => {
    await assertSucceeds(getDoc(doc(as(env, ALICE), 'settlements', 's1')));
  });

  it('another member of the group can read the payment', async () => {
    // Splitwise behaviour: the whole room sees "Bob paid Alice", because
    // otherwise the group's balances stop reconciling across members' screens.
    await assertSucceeds(getDoc(doc(as(env, CAROL), 'settlements', 's1')));
  });

  it('a stranger cannot read the payment', async () => {
    // ATTACK: payment records reveal who owes whom, how much, and when they
    // squared up — a running feed of a stranger's financial relationships.
    await assertFails(getDoc(doc(as(env, MALLORY), 'settlements', 's1')));
  });

  it('a friend who is not a party and not in the group cannot read it', async () => {
    // DAN is an accepted friend of ALICE. Friendship is not a season ticket to
    // every payment ALICE makes with other people.
    await assertFails(getDoc(doc(as(env, DAN), 'settlements', 's1')));
  });

  it('an unauthenticated client cannot read it', async () => {
    await assertFails(getDoc(doc(guest(env), 'settlements', 's1')));
  });

  it('the recorder of a third-party payment can read it', async () => {
    // CAROL records "Alice paid Bob"; she is neither party but must still be
    // able to see the record she entered.
    await seed(env, (db) =>
      setDoc(doc(db, 'settlements', 's2'), payment({ fromUid: ALICE, toUid: BOB, createdBy: CAROL }))
    );
    await assertSucceeds(getDoc(doc(as(env, CAROL), 'settlements', 's2')));
  });
});

describe('settlements — create: who may record a payment', () => {
  it('a party to the payment can record it', async () => {
    await assertSucceeds(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment()));
  });

  it('you cannot record a payment stamped with someone else\'s name', async () => {
    // ATTACK: MALLORY writes a payment `createdBy: BOB` so the forgery is
    // attributed to a person the victim trusts.
    await assertFails(setDoc(doc(as(env, MALLORY), 'settlements', 's1'), payment()));
  });

  it('a stranger cannot record a payment between two other people', async () => {
    // ATTACK: the headline forgery. MALLORY writes "Bob paid Alice $500" and
    // $500 of real debt evaporates from Alice's books. Outside a shared group
    // there is nobody to witness or dispute it, so it is flatly denied.
    await assertFails(
      setDoc(doc(as(env, MALLORY), 'settlements', 's1'), payment({ createdBy: MALLORY }))
    );
  });

  it('a group member CAN record a payment between two other members', async () => {
    // Legitimate: "I watched Alice hand Bob the cash." Allowed only inside a
    // group, where every member sees it and the creator can be asked about it.
    await assertSucceeds(
      setDoc(
        doc(as(env, CAROL), 'settlements', 's1'),
        payment({ fromUid: ALICE, toUid: BOB, createdBy: CAROL, groupId: GROUP })
      )
    );
  });

  it('a non-member cannot record a payment into a group', async () => {
    // ATTACK: same forgery as above, dressed up with a groupId the attacker
    // guessed or scraped from a share link.
    await assertFails(
      setDoc(
        doc(as(env, MALLORY), 'settlements', 's1'),
        payment({ fromUid: ALICE, toUid: BOB, createdBy: MALLORY, groupId: GROUP })
      )
    );
  });

  it('a group payment naming someone outside the roster is denied', async () => {
    // ATTACK: ALICE is a legitimate member, but she writes a payment claiming
    // MALLORY paid into the group — dropping a phantom party into a ledger
    // MALLORY cannot see.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'settlements', 's1'),
        payment({ fromUid: ALICE, toUid: MALLORY, createdBy: ALICE, groupId: GROUP })
      )
    );
  });

  it('a friend-level payment to someone who never accepted you is denied', async () => {
    // ATTACK: MALLORY claims she paid ALICE. Even naming herself as the payer
    // (which looks generous) it seeds a relationship and a record in ALICE's
    // ledger without ALICE ever consenting to transact with her.
    await assertFails(
      setDoc(
        doc(as(env, MALLORY), 'settlements', 's1'),
        payment({ fromUid: MALLORY, toUid: ALICE, createdBy: MALLORY })
      )
    );
  });

  it('a group payment pointing at a group that does not exist is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ groupId: 'group_nope' }))
    );
  });

  it('an unauthenticated client cannot record a payment', async () => {
    await assertFails(setDoc(doc(guest(env), 'settlements', 's1'), payment()));
  });
});

describe('settlements — create: the two sides must be distinct', () => {
  it('a payment between two different people is accepted', async () => {
    await assertSucceeds(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment()));
  });

  it('a payment from a user to themselves is denied', async () => {
    // ATTACK: a self-payment moves no money but is still a settlement record.
    // Depending on how the balance math normalises pairs, a stream of them is
    // a way to inject noise into (or cancel entries out of) a ledger without
    // any counterparty ever being involved.
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ fromUid: BOB, toUid: BOB }))
    );
  });
});

describe('settlements — create: amount bounds', () => {
  it('a normal amount is accepted', async () => {
    await assertSucceeds(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ amount: 20 })));
  });

  it('a zero amount is denied', async () => {
    await assertFails(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ amount: 0 })));
  });

  it('a negative amount is denied', async () => {
    // ATTACK: a negative payment runs the arithmetic backwards — "Bob paid
    // Alice -$500" INCREASES what Alice owes Bob. Debt created out of a
    // payment record.
    await assertFails(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ amount: -500 })));
  });

  it('just under one billion is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ amount: 999_999_999 }))
    );
  });

  it('exactly one billion is denied', async () => {
    // ATTACK: one astronomic "payment" swamps every other entry and leaves the
    // victim looking like they are owed (or owe) a fortune forever.
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ amount: 1_000_000_000 }))
    );
  });

  it('an amount sent as a string is denied', async () => {
    await assertFails(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ amount: '20' })));
  });
});

describe('settlements — create: currency and note bounds', () => {
  it('a one-character currency is accepted', async () => {
    await assertSucceeds(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ currency: 'U' })));
  });

  it('an eight-character currency is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ currency: chars(8) }))
    );
  });

  it('a nine-character currency is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ currency: chars(9) }))
    );
  });

  it('an empty currency is denied', async () => {
    await assertFails(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ currency: '' })));
  });

  it('a missing currency is denied', async () => {
    // Without a currency the payment cannot be matched to the debt it clears,
    // and the balance math would have to guess.
    const { currency: _dropped, ...noCurrency } = payment();
    await assertFails(setDoc(doc(as(env, BOB), 'settlements', 's1'), noCurrency));
  });

  it('a 200-character note is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ note: chars(200) }))
    );
  });

  it('a 201-character note is denied', async () => {
    // ATTACK: the note renders in the OTHER person's activity feed. Unbounded,
    // it is storage abuse and a phishing surface in someone else's UI.
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ note: chars(201) }))
    );
  });

  it('a note sent as a number is denied', async () => {
    await assertFails(setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ note: 12345 })));
  });
});

describe('settlements — create: the FX rate clamp', () => {
  it('a realistic rate is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ fxRateToSettlement: 0.012 }))
    );
  });

  it('a rate just under the ceiling is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ fxRateToSettlement: 99_999 }))
    );
  });

  it('a rate at the ceiling is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ fxRateToSettlement: 100_000 }))
    );
  });

  it('an absurd rate is denied', async () => {
    // ATTACK: ×1e9 on a $1 payment "settles" a billion units of someone
    // else's debt while the amount on screen still reads $1.
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ fxRateToSettlement: 1e9 }))
    );
  });

  it('a zero rate is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ fxRateToSettlement: 0 }))
    );
  });

  it('a negative rate is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, BOB), 'settlements', 's1'), payment({ fxRateToSettlement: -2 }))
    );
  });
});

describe('settlements — update: payments are append-only', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'settlements', 's1'), payment({ groupId: GROUP })));
  });

  it('even the creator cannot edit a payment after the fact', async () => {
    // There is deliberately NO `allow update` on settlements. A payment record
    // is a statement about something that happened in the real world; the
    // remedy for a wrong one is to delete it and record the truth, which
    // leaves a visible event instead of a silent rewrite.
    await assertFails(updateDoc(doc(as(env, BOB), 'settlements', 's1'), { amount: 500 }));
  });

  it('the payee cannot edit a payment', async () => {
    // ATTACK: ALICE quietly raises a $20 payment she received to $500 to zero
    // out the rest of what she owes.
    await assertFails(updateDoc(doc(as(env, ALICE), 'settlements', 's1'), { amount: 500 }));
  });

  it('a stranger cannot edit a payment', async () => {
    await assertFails(updateDoc(doc(as(env, MALLORY), 'settlements', 's1'), { amount: 500 }));
  });
});

describe('settlements — delete: recourse for the person who was named', () => {
  beforeEach(async () => {
    await seed(env, (db) =>
      setDoc(
        doc(db, 'settlements', 's1'),
        payment({ fromUid: ALICE, toUid: BOB, createdBy: CAROL, groupId: GROUP })
      )
    );
  });

  it('the creator can delete a record they entered', async () => {
    // CAROL recorded a third-party payment by mistake and takes it back.
    await assertSucceeds(deleteDoc(doc(as(env, CAROL), 'settlements', 's1')));
  });

  it('the named payer can delete a payment they never made', async () => {
    // THIS IS THE RECOURSE CASE. Without it, a forged "Alice paid Bob" record
    // is permanent from Alice's point of view: her name sits on a payment she
    // never made and only the forger can remove it.
    await assertSucceeds(deleteDoc(doc(as(env, ALICE), 'settlements', 's1')));
  });

  it('the named payee can delete it too', async () => {
    // BOB is shown as having received money he never got — which reduces what
    // he is owed. He gets the same escape hatch.
    await assertSucceeds(deleteDoc(doc(as(env, BOB), 'settlements', 's1')));
  });

  it('an uninvolved group member cannot delete it', async () => {
    // DAN-equivalent case inside the group: not a party, did not create it.
    // Deleting other people's payment records is not a group privilege.
    await seed(env, async (db) => {
      await makeGroup(db, GROUP, ALICE, [ALICE, BOB, CAROL, DAN]);
    });
    await assertFails(deleteDoc(doc(as(env, DAN), 'settlements', 's1')));
  });

  it('a stranger cannot delete it', async () => {
    // ATTACK: deleting settlements is how you RE-CREATE debt that was already
    // paid off — arguably more valuable to an attacker than deleting bills.
    await assertFails(deleteDoc(doc(as(env, MALLORY), 'settlements', 's1')));
  });

  it('an unauthenticated client cannot delete it', async () => {
    await assertFails(deleteDoc(doc(guest(env), 'settlements', 's1')));
  });
});
