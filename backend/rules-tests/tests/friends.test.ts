// users/{uid}/friends/{friendUid} — the consent graph.
//
// This collection is included in the suite because it is LOAD-BEARING for
// everything else: `splitExpenses`, `settlements` and `splitGroups` all ask
// "did the victim accept this person?" by reading an edge out of the VICTIM's
// own friends list. If an attacker can forge an accepted edge in somebody
// else's list, every consent check downstream collapses at once and they can
// bill that person freely.
//
// It is also the only place in the database where a stranger's text and URLs
// are written into your document — so the bounds on those fields are not
// cosmetic, they are anti-phishing and anti-tracking controls.

import { afterAll, beforeAll, beforeEach, describe, it } from 'vitest';
import type { RulesTestEnvironment } from '@firebase/rules-unit-testing';
import { collection, deleteDoc, doc, getDoc, getDocs, setDoc, updateDoc } from 'firebase/firestore';

import {
  ALICE,
  BOB,
  CAROL,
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
});

/** The shape the app writes when someone sends YOU a request. */
function incomingEdge(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    displayName: 'Bob',
    status: 'incoming',
    addedAt: new Date(),
    ...overrides,
  };
}

describe('friends — reading the graph', () => {
  beforeEach(async () => {
    await seed(env, (db) => befriend(db, ALICE, BOB));
  });

  it('the owner can read their own friends list', async () => {
    await assertSucceeds(getDocs(collection(as(env, ALICE), 'users', ALICE, 'friends')));
  });

  it('a stranger cannot read your friends list', async () => {
    // ATTACK: your friends list is your social graph. It is also the map an
    // attacker would use to pick a convincing person to impersonate.
    await assertFails(getDocs(collection(as(env, MALLORY), 'users', ALICE, 'friends')));
  });

  it('even the friend on the other side cannot read your copy of the edge', async () => {
    // BOB is allowed to WRITE this specific document (that is how requests and
    // accepts work) but not to read it back — so he cannot use write access as
    // a probe to learn what ALICE has stored about him or about anyone else.
    await assertFails(getDoc(doc(as(env, BOB), 'users', ALICE, 'friends', BOB)));
  });

  it('an unauthenticated client cannot read a friends list', async () => {
    await assertFails(getDocs(collection(guest(env), 'users', ALICE, 'friends')));
  });
});

describe('friends — sending a request', () => {
  it('the counterpart can write an INCOMING request into your list', async () => {
    // The legitimate flow: BOB asks to be ALICE's friend, which means writing
    // a pending row into ALICE's list.
    await assertSucceeds(
      setDoc(doc(as(env, BOB), 'users', ALICE, 'friends', BOB), incomingEdge())
    );
  });

  it('the counterpart CANNOT write an ACCEPTED edge into your list', async () => {
    // ATTACK: THE master key. An accepted edge in ALICE's list is exactly what
    // `consentedTo()` looks for, so forging one here would let BOB bill ALICE,
    // settle with her, and be added to groups alongside her — all without her
    // ever tapping accept. Only ALICE may write "accepted" into her own list.
    await assertFails(
      setDoc(
        doc(as(env, BOB), 'users', ALICE, 'friends', BOB),
        incomingEdge({ status: 'accepted' })
      )
    );
  });

  it('a third party cannot write an edge into your list at all', async () => {
    // ATTACK: MALLORY writes users/ALICE/friends/BOB, forging a request that
    // appears to come from ALICE's real friend BOB. The rule keys write access
    // to the DOCUMENT ID, so only BOB can write the BOB edge.
    await assertFails(
      setDoc(doc(as(env, MALLORY), 'users', ALICE, 'friends', BOB), incomingEdge())
    );
  });

  it('a request with an oversized display name is denied', async () => {
    // ATTACK: in-app phishing. This name renders in ALICE's friend-requests
    // list; unbounded, it becomes a banner — "SpendWise Security: tap to
    // verify your account" — sitting inside the trusted UI.
    await assertFails(
      setDoc(
        doc(as(env, BOB), 'users', ALICE, 'friends', BOB),
        incomingEdge({ displayName: chars(200) })
      )
    );
  });

  it('a request with no display name is denied', async () => {
    await assertFails(
      setDoc(doc(as(env, BOB), 'users', ALICE, 'friends', BOB), {
        status: 'incoming',
        addedAt: new Date(),
      })
    );
  });

  it('a request with an attacker-hosted photo URL is denied', async () => {
    // ATTACK: a tracking beacon. ALICE's device FETCHES this URL the moment
    // the request row renders, so an arbitrary host learns her IP address and
    // the exact moment she opened the app — from a person she has not even
    // accepted yet.
    await assertFails(
      setDoc(
        doc(as(env, BOB), 'users', ALICE, 'friends', BOB),
        incomingEdge({ photoURL: 'https://tracker.attacker.example/beacon.png' })
      )
    );
  });

  it('a request with a Firebase Storage photo URL is accepted', async () => {
    // The control case: real avatars live on the hosts we serve them from.
    await assertSucceeds(
      setDoc(
        doc(as(env, BOB), 'users', ALICE, 'friends', BOB),
        incomingEdge({
          photoURL: 'https://firebasestorage.googleapis.com/v0/b/spendwise/o/profilePhotos%2Fbob.jpg',
        })
      )
    );
  });

  it('a request carrying an unexpected field is denied', async () => {
    // ATTACK: smuggling. The key set is closed precisely so a stranger cannot
    // drop arbitrary content into a document the victim's app will render or
    // that some future code path might trust.
    await assertFails(
      setDoc(
        doc(as(env, BOB), 'users', ALICE, 'friends', BOB),
        incomingEdge({ isAdmin: true, payload: 'anything' })
      )
    );
  });

  it('the owner can write whatever they like in their own list', async () => {
    // You are trusted with your own data — the bounds above exist only because
    // the writer is a stranger.
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'users', ALICE, 'friends', BOB), {
        status: 'outgoing',
        displayName: 'Bob',
        nickname: 'roommate',
      })
    );
  });
});

describe('friends — accepting a request', () => {
  beforeEach(async () => {
    // ALICE sent BOB a request: her list holds an OUTGOING edge for him.
    await seed(env, (db) =>
      setDoc(doc(db, 'users', ALICE, 'friends', BOB), {
        status: 'outgoing',
        displayName: 'Bob',
        addedAt: new Date(),
      })
    );
  });

  it('the counterpart can flip an outgoing request to accepted', async () => {
    await assertSucceeds(
      updateDoc(doc(as(env, BOB), 'users', ALICE, 'friends', BOB), { status: 'accepted' })
    );
  });

  it('accepting is not a licence to rewrite the name on file', async () => {
    // ATTACK: accept and rename in one write. ALICE saved BOB under the name
    // she knows him by; BOB flipping that to "SpendWise Support" at accept
    // time is the same phishing move as the oversized-name case, just later.
    await assertFails(
      updateDoc(doc(as(env, BOB), 'users', ALICE, 'friends', BOB), {
        status: 'accepted',
        displayName: 'SpendWise Support',
      })
    );
  });

  it('accepting is not a licence to change the photo on file', async () => {
    await assertFails(
      updateDoc(doc(as(env, BOB), 'users', ALICE, 'friends', BOB), {
        status: 'accepted',
        photoURL: 'https://tracker.attacker.example/beacon.png',
      })
    );
  });

  it('an INCOMING edge cannot be self-accepted by the sender', async () => {
    // ATTACK: BOB writes himself an incoming request (allowed) and then
    // "accepts" it on ALICE's behalf. The rule only permits outgoing →
    // accepted, i.e. only a request ALICE actually sent.
    await seed(env, (db) =>
      setDoc(doc(db, 'users', ALICE, 'friends', BOB), {
        status: 'incoming',
        displayName: 'Bob',
      })
    );
    await assertFails(
      updateDoc(doc(as(env, BOB), 'users', ALICE, 'friends', BOB), { status: 'accepted' })
    );
  });

  it('a third party cannot accept on your behalf', async () => {
    await assertFails(
      updateDoc(doc(as(env, MALLORY), 'users', ALICE, 'friends', BOB), { status: 'accepted' })
    );
  });
});

describe('friends — declining and unfriending', () => {
  beforeEach(async () => {
    await seed(env, (db) => befriend(db, ALICE, BOB));
  });

  it('the counterpart can delete the edge (decline / unfriend)', async () => {
    // Symmetry: BOB can always walk away from a relationship, including from
    // ALICE's side of it, so nobody is stuck consenting forever.
    await assertSucceeds(deleteDoc(doc(as(env, BOB), 'users', ALICE, 'friends', BOB)));
  });

  it('the owner can delete edges from their own list', async () => {
    await assertSucceeds(deleteDoc(doc(as(env, ALICE), 'users', ALICE, 'friends', BOB)));
  });

  it('a third party cannot delete your friendships', async () => {
    // ATTACK: severing someone's consent edges is a denial-of-service against
    // their ledger — group writes and settlements involving them start failing.
    await assertFails(deleteDoc(doc(as(env, MALLORY), 'users', ALICE, 'friends', BOB)));
  });
});

describe('friends — auto-friending co-members of a group', () => {
  // The group creator may write accepted edges BETWEEN two other members, so
  // people who travelled together end up connected. It is the only path that
  // creates an accepted edge without the owner's own write — so it is fenced:
  // both people must already have accepted the creator.

  beforeEach(async () => {
    await seed(env, async (db) => {
      await befriend(db, ALICE, BOB);
      await befriend(db, ALICE, CAROL);
      await makeGroup(db, GROUP, ALICE, [ALICE, BOB, CAROL]);
    });
  });

  function autoEdge(friendUid: string, name: string): Record<string, unknown> {
    return {
      displayName: name,
      status: 'accepted',
      source: 'group',
      sourceGroupId: GROUP,
      friendUid,
      addedAt: new Date(),
    };
  }

  it('the group creator can connect two members who both accepted them', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'users', BOB, 'friends', CAROL), autoEdge(CAROL, 'Carol'))
    );
  });

  it('the group creator cannot connect a member to someone who never accepted them', async () => {
    // ATTACK: a hostile "group" as a consent laundering machine. If the
    // creator's own consent were not required from BOTH sides, anyone could
    // spin up a group, name two strangers, and force an accepted friendship
    // onto them — which then unlocks billing them.
    await seed(env, (db) => makeGroup(db, GROUP, ALICE, [ALICE, BOB, CAROL, MALLORY]));
    await assertFails(
      setDoc(doc(as(env, ALICE), 'users', BOB, 'friends', MALLORY), autoEdge(MALLORY, 'Mallory'))
    );
  });

  it('a non-creator member cannot auto-friend people', async () => {
    // ATTACK: BOB is a legitimate member but the consent anchor is the
    // CREATOR. Letting any member do this would let BOB connect CAROL to
    // people CAROL never accepted.
    await assertFails(
      setDoc(doc(as(env, BOB), 'users', CAROL, 'friends', BOB), autoEdge(BOB, 'Bob'))
    );
  });

  it('a stranger cannot auto-friend using a group id they do not own', async () => {
    await assertFails(
      setDoc(doc(as(env, MALLORY), 'users', BOB, 'friends', MALLORY), autoEdge(MALLORY, 'Mallory'))
    );
  });

  it('auto-friending someone who is not in the group is denied', async () => {
    // ATTACK: a real group id used as cover for an edge between people who
    // were never both in it.
    await assertFails(
      setDoc(
        doc(as(env, ALICE), 'users', BOB, 'friends', MALLORY),
        autoEdge(MALLORY, 'Mallory')
      )
    );
  });

  it('an auto-friend edge with an oversized display name is denied', async () => {
    // The same bound as an ordinary request: this name lands in BOB's list.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'users', BOB, 'friends', CAROL), autoEdge(CAROL, chars(200)))
    );
  });
});
