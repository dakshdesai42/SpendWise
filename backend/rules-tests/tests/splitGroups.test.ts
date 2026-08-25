// splitGroups/{id} — the room, and its roster.
//
// The roster is the key that unlocks everything else: `splitExpenses` and
// `settlements` both fall back to "is this uid in the group's memberUids?"
// when deciding who may read and write. So membership is not a convenience
// field — it is an authorisation table, and anyone who can edit it can grant
// themselves read access to a stranger's ledger.
//
// Two directions of attack matter here:
//   • getting YOURSELF into a group you were not invited to (read access)
//   • getting SOMEONE ELSE into a group they never agreed to join, so they can
//     be billed inside it (write access to their ledger)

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

beforeAll(async () => {
  env = await createEnv();
});
afterAll(async () => {
  await env.cleanup();
});

beforeEach(async () => {
  await env.clearFirestore();
  await seed(env, async (db) => {
    // ALICE is the hub: BOB, CAROL and DAN have all accepted her.
    await befriend(db, ALICE, BOB);
    await befriend(db, ALICE, CAROL);
    await befriend(db, ALICE, DAN);
  });
});

function group(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    name: 'Thailand 2026',
    createdBy: ALICE,
    memberUids: [ALICE, BOB, CAROL],
    createdAt: new Date(),
    ...overrides,
  };
}

describe('splitGroups — read access', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitGroups', GROUP), group()));
  });

  it('a member can read the group', async () => {
    await assertSucceeds(getDoc(doc(as(env, BOB), 'splitGroups', GROUP)));
  });

  it('a non-member cannot read the group', async () => {
    // ATTACK: the group doc is the map of a social circle — who is in it, what
    // the trip is called, what the budget is. A stranger with the id must get
    // nothing, because the id is the only thing standing in the way.
    await assertFails(getDoc(doc(as(env, MALLORY), 'splitGroups', GROUP)));
  });

  it('an accepted friend of the creator who is not a member cannot read it', async () => {
    // DAN is ALICE's friend but was not invited on this trip. Friendship does
    // not imply membership.
    await assertFails(getDoc(doc(as(env, DAN), 'splitGroups', GROUP)));
  });

  it('an unauthenticated client cannot read it', async () => {
    await assertFails(getDoc(doc(guest(env), 'splitGroups', GROUP)));
  });
});

describe('splitGroups — create', () => {
  it('the creator can create a group of people who accepted them', async () => {
    await assertSucceeds(setDoc(doc(as(env, ALICE), 'splitGroups', GROUP), group()));
  });

  it('you cannot create a group naming somebody else as the creator', async () => {
    // ATTACK: a group stamped `createdBy: ALICE` inherits ALICE's roster
    // powers in every later update — the attacker would be handing themselves
    // creator privileges over a room ALICE never made.
    await assertFails(setDoc(doc(as(env, MALLORY), 'splitGroups', GROUP), group()));
  });

  it('you cannot create a group you are not a member of', async () => {
    // A creator outside the roster can never be held to the group's ledger
    // while still controlling it.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitGroups', GROUP), group({ memberUids: [BOB, CAROL] }))
    );
  });

  it('you cannot pull a stranger into a group', async () => {
    // ATTACK: THE core consent check. If MALLORY could be named in ALICE's
    // roster, ALICE could then bill her inside it — and conversely, a hostile
    // creator could add a victim purely to inject debt into their ledger. The
    // victim must have already accepted the creator as a friend.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitGroups', GROUP),
        group({ memberUids: [ALICE, BOB, MALLORY] })
      )
    );
  });

  it('a PENDING friend request is not enough to add someone', async () => {
    // ATTACK: send a friend request, then immediately build a group around the
    // person before they have decided.
    await seed(env, (db) =>
      setDoc(doc(db, 'users', MALLORY, 'friends', ALICE), { status: 'incoming', displayName: 'A' })
    );
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitGroups', GROUP), group({ memberUids: [ALICE, MALLORY] }))
    );
  });

  it('a solo group (just the creator) is allowed', async () => {
    // Legitimate: you make the room first and invite people afterwards.
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'splitGroups', GROUP), group({ memberUids: [ALICE] }))
    );
  });

  it('a group name of exactly 80 characters is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'splitGroups', GROUP), group({ name: chars(80) }))
    );
  });

  it('a group name of 81 characters is denied', async () => {
    // The name renders in every member's UI and in push notifications.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'splitGroups', GROUP), group({ name: chars(81) }))
    );
  });

  it('an empty group name is denied', async () => {
    await assertFails(setDoc(doc(as(env, ALICE), 'splitGroups', GROUP), group({ name: '' })));
  });

  it('a non-string group name is denied', async () => {
    await assertFails(setDoc(doc(as(env, ALICE), 'splitGroups', GROUP), group({ name: 42 })));
  });

  it('a roster of eleven is denied', async () => {
    // The consent helper is an unrolled ten-way check (rules cannot loop), so
    // an eleventh member is a name nobody verified. Denying is the only safe
    // answer; silently ignoring the eleventh would be the dangerous one.
    const extras = Array.from({ length: 10 }, (_, i) => `uid_extra_${i}`);
    await seed(env, async (db) => {
      for (const uid of extras) await befriend(db, ALICE, uid);
    });
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'splitGroups', GROUP),
        group({ memberUids: [ALICE, ...extras] })
      )
    );
  });

  it('an unauthenticated client cannot create a group', async () => {
    await assertFails(setDoc(doc(guest(env), 'splitGroups', GROUP), group()));
  });
});

describe('splitGroups — update: presentation fields', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitGroups', GROUP), group()));
  });

  it('any member can rename the group', async () => {
    // Deliberately not creator-only: groups are collaborative.
    await assertSucceeds(updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { name: 'Thailand!' }));
  });

  it('a non-member cannot rename the group', async () => {
    // ATTACK: writing into a stranger's group at all. Renaming is the mildest
    // thing you could do with that access; the denial is what matters.
    await assertFails(updateDoc(doc(as(env, MALLORY), 'splitGroups', GROUP), { name: 'Pwned' }));
  });

  it('a member cannot rename the group to an oversized name', async () => {
    await assertFails(updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { name: chars(200) }));
  });

  it('nobody can rewrite createdBy', async () => {
    // ATTACK: `createdBy` is what grants roster control. A member who could
    // set it to themselves would promote themselves to owner of the room and
    // could then add or remove anyone.
    await assertFails(updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { createdBy: BOB }));
  });

  it('even the creator cannot rewrite createdBy', async () => {
    await assertFails(updateDoc(doc(as(env, ALICE), 'splitGroups', GROUP), { createdBy: BOB }));
  });

  it('an unauthenticated client cannot update the group', async () => {
    await assertFails(updateDoc(doc(guest(env), 'splitGroups', GROUP), { name: 'x' }));
  });
});

describe('splitGroups — update: roster changes', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitGroups', GROUP), group()));
  });

  it('the creator can add someone who accepted them', async () => {
    await assertSucceeds(
      updateDoc(doc(as(env, ALICE), 'splitGroups', GROUP), { memberUids: [ALICE, BOB, CAROL, DAN] })
    );
  });

  it('the creator cannot add a stranger', async () => {
    // ATTACK: the consent re-check on update. Without it, a creator could pass
    // a clean roster through `create` and then quietly add anyone afterwards —
    // pulling a stranger into a ledger where they can be billed.
    await assertFails(
      updateDoc(doc(as(env, ALICE), 'splitGroups', GROUP), {
        memberUids: [ALICE, BOB, CAROL, MALLORY],
      })
    );
  });

  it('an ordinary member cannot add anyone, even a legitimate friend', async () => {
    // Roster control is the creator's, because the consent check is anchored
    // to the creator: "everyone here accepted the person who built the room".
    // If BOB could add DAN, DAN's consent would be to ALICE, not to BOB.
    await assertFails(
      updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { memberUids: [ALICE, BOB, CAROL, DAN] })
    );
  });

  it('a stranger cannot add themselves to a group', async () => {
    // ATTACK: THE self-service privilege escalation. Adding yourself to a
    // roster grants you read access to every bill and payment in that group.
    // This is the single most valuable write in the database after plaidTokens.
    await assertFails(
      updateDoc(doc(as(env, MALLORY), 'splitGroups', GROUP), {
        memberUids: [ALICE, BOB, CAROL, MALLORY],
      })
    );
  });

  it('a member can remove exactly themselves (leave the group)', async () => {
    await assertSucceeds(
      updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { memberUids: [ALICE, CAROL] })
    );
  });

  it('a member cannot remove somebody else', async () => {
    // ATTACK: kicking a person out of a group cuts off their view of a ledger
    // they are still owed money in. Only the creator manages the roster.
    await assertFails(
      updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { memberUids: [ALICE, BOB] })
    );
  });

  it('a member cannot leave AND take someone with them', async () => {
    // ATTACK: disguising a kick as a leave. The "leave" branch requires the
    // new roster to be exactly the old one minus the writer — one fewer name,
    // nothing else changed.
    await assertFails(
      updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { memberUids: [ALICE] })
    );
  });

  it('a member cannot swap themselves out for a stranger', async () => {
    // ATTACK: same size as a legitimate roster, so a naive size check would
    // pass it. MALLORY gets a seat and BOB pretends to have left.
    await assertFails(
      updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { memberUids: [ALICE, CAROL, MALLORY] })
    );
  });

  it('the creator can remove a member', async () => {
    await assertSucceeds(
      updateDoc(doc(as(env, ALICE), 'splitGroups', GROUP), { memberUids: [ALICE, BOB] })
    );
  });
});

describe('splitGroups — update: lifecycle (close / reopen)', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitGroups', GROUP), group()));
  });

  it('the creator can close the group', async () => {
    await assertSucceeds(
      updateDoc(doc(as(env, ALICE), 'splitGroups', GROUP), {
        status: 'closed',
        closedAt: new Date(),
        closedBy: ALICE,
      })
    );
  });

  it('an ordinary member cannot close the group', async () => {
    // ATTACK: closing a trip is how you stop people adding the bills they were
    // about to add. It is the creator's call, not any member's.
    await assertFails(
      updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), {
        status: 'closed',
        closedAt: new Date(),
        closedBy: BOB,
      })
    );
  });

  it('an ordinary member cannot reopen a closed group', async () => {
    await seed(env, (db) =>
      setDoc(doc(db, 'splitGroups', GROUP), group({ status: 'closed', closedBy: ALICE }))
    );
    await assertFails(updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { status: 'open' }));
  });

  it('a member can still edit presentation fields on a closed group', async () => {
    // Control case: the lifecycle guard must not accidentally freeze the whole
    // document for everyone but the creator.
    await seed(env, (db) =>
      setDoc(doc(db, 'splitGroups', GROUP), group({ status: 'closed', closedBy: ALICE }))
    );
    await assertSucceeds(updateDoc(doc(as(env, BOB), 'splitGroups', GROUP), { emoji: 'palm' }));
  });
});

describe('splitGroups — delete', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'splitGroups', GROUP), group()));
  });

  it('the creator can delete the group', async () => {
    await assertSucceeds(deleteDoc(doc(as(env, ALICE), 'splitGroups', GROUP)));
  });

  it('an ordinary member cannot delete the group', async () => {
    // ATTACK: deleting the group doc detonates access for everyone — every
    // group-scoped bill and payment resolves its readers through this
    // document, so removing it hides a shared ledger from all its members.
    await assertFails(deleteDoc(doc(as(env, BOB), 'splitGroups', GROUP)));
  });

  it('a stranger cannot delete the group', async () => {
    await assertFails(deleteDoc(doc(as(env, MALLORY), 'splitGroups', GROUP)));
  });

  it('an unauthenticated client cannot delete the group', async () => {
    await assertFails(deleteDoc(doc(guest(env), 'splitGroups', GROUP)));
  });
});
