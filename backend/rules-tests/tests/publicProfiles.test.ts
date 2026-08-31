// publicProfiles/{uid} and supportRequests/{id}.
//
// publicProfiles is the one deliberately-open collection in the database: any
// signed-in user can read any profile, because names and avatars have to
// render across the whole social graph (group rosters, participant lists,
// friend search). That openness is the point — so the tests here are about
// the OTHER half: nobody may write into a profile that is not theirs, and the
// fields that land in other people's screens stay bounded.
//
// supportRequests is the opposite: fully closed, backend-only.

import { afterAll, beforeAll, beforeEach, describe, it } from 'vitest';
import type { RulesTestEnvironment } from '@firebase/rules-unit-testing';
import { deleteDoc, doc, getDoc, setDoc, updateDoc } from 'firebase/firestore';

import {
  ALICE,
  BOB,
  MALLORY,
  as,
  assertFails,
  assertSucceeds,
  chars,
  createEnv,
  guest,
  seed,
} from '../helpers';

let env: RulesTestEnvironment;

beforeAll(async () => {
  env = await createEnv();
});
afterAll(async () => {
  await env.cleanup();
});
beforeEach(async () => {
  await env.clearFirestore();
});

const PROFILE = { displayName: 'Alice', photoURL: 'https://example.com/a.jpg' };

describe('publicProfiles — read', () => {
  beforeEach(async () => {
    await seed(env, (db) => setDoc(doc(db, 'publicProfiles', ALICE), PROFILE));
  });

  it('any signed-in user can read any profile (by design)', async () => {
    // Intentional. Without it, a group roster could not render the names of
    // people you have not personally friended. The mitigation is what is NOT
    // in this document: no email, no currency, no streaks, no timestamps —
    // those stay on the owner-only users/{uid} doc.
    await assertSucceeds(getDoc(doc(as(env, MALLORY), 'publicProfiles', ALICE)));
  });

  it('an unauthenticated client cannot read a profile', async () => {
    // ATTACK: without the auth requirement, the public web API key alone would
    // let anyone scrape every SpendWise display name and avatar.
    await assertFails(getDoc(doc(guest(env), 'publicProfiles', ALICE)));
  });
});

describe('publicProfiles — write', () => {
  it('the owner can create their own profile', async () => {
    await assertSucceeds(setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), PROFILE));
  });

  it('another user cannot create a profile in your name', async () => {
    // ATTACK: impersonation. This document is the name and face other people
    // see next to you in every group and every bill. Writing it means
    // controlling how you appear across the entire product.
    await assertFails(setDoc(doc(as(env, MALLORY), 'publicProfiles', ALICE), PROFILE));
  });

  it('another user cannot edit your profile', async () => {
    await seed(env, (db) => setDoc(doc(db, 'publicProfiles', ALICE), PROFILE));
    await assertFails(
      updateDoc(doc(as(env, MALLORY), 'publicProfiles', ALICE), { displayName: 'Alice (Support)' })
    );
  });

  it('another user cannot delete your profile', async () => {
    // ATTACK: erasing someone's profile makes them render as a blank in every
    // roster they appear in — cheap, targeted harassment.
    await seed(env, (db) => setDoc(doc(db, 'publicProfiles', ALICE), PROFILE));
    await assertFails(deleteDoc(doc(as(env, MALLORY), 'publicProfiles', ALICE)));
  });

  it('the owner can delete their own profile', async () => {
    await seed(env, (db) => setDoc(doc(db, 'publicProfiles', ALICE), PROFILE));
    await assertSucceeds(deleteDoc(doc(as(env, ALICE), 'publicProfiles', ALICE)));
  });

  it('an unauthenticated client cannot write a profile', async () => {
    await assertFails(setDoc(doc(guest(env), 'publicProfiles', ALICE), PROFILE));
  });

  it('a display name of exactly 80 characters is accepted', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), { displayName: chars(80) })
    );
  });

  it('a display name of 81 characters is denied', async () => {
    // ATTACK: your name is rendered inside OTHER people's apps and inside push
    // notifications. Unbounded, it is a phishing canvas — "SpendWise Security:
    // tap to verify" appearing as a person's name in a friend request.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), { displayName: chars(81) })
    );
  });

  it('an empty display name is denied', async () => {
    await assertFails(setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), { displayName: '' }));
  });

  it('a missing display name is denied', async () => {
    await assertFails(setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), { photoURL: 'x' }));
  });

  it('a non-string display name is denied', async () => {
    // ATTACK: type confusion — a map or array where a string is expected can
    // slip past client-side rendering assumptions.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), { displayName: { evil: true } })
    );
  });

  it('a 2000-character photoURL is accepted, 2001 is not', async () => {
    await assertSucceeds(
      setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), {
        displayName: 'Alice',
        photoURL: chars(2000),
      })
    );
    await assertFails(
      setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), {
        displayName: 'Alice',
        photoURL: chars(2001),
      })
    );
  });
});

describe('publicProfiles — KNOWN GAP (skipped, see comment)', () => {
  it.skip('GAP: the field set is not closed — arbitrary keys are accepted', async () => {
    // `validForeignFriendEdge` uses `keys().hasOnly([...])` to close the key
    // set on friend edges, and the comment above it explains why: that is the
    // one place a stranger's data lands in your document. publicProfiles has
    // no equivalent, so a user can stash anything they like in their own
    // profile — and EVERY signed-in user can read it.
    //
    // Severity is low (self-inflicted, and it is already a public doc), but
    // two things follow from it: (1) unbounded storage abuse under a doc whose
    // only bounded fields are displayName and photoURL, and (2) if any future
    // code path ever writes something sensitive to publicProfiles, the rules
    // will not object.
    //
    // The fix would be a `hasOnly` allow-list. Un-skip this test if that lands.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), {
        displayName: 'Alice',
        smuggled: chars(50_000),
      })
    );
  });

  it.skip('GAP: photoURL is not host-restricted here, unlike on friend edges', async () => {
    // `validFriendEdgePhotoURL` restricts friend-edge avatars to the Firebase
    // Storage / googleusercontent hosts, because "photoURL is FETCHED by the
    // victim's device as soon as the row renders, so an arbitrary URL is a
    // beacon that leaks IP + app-open time to the sender."
    //
    // A publicProfiles photoURL is fetched by exactly the same devices in
    // exactly the same rosters, and here any https URL (indeed any string) is
    // accepted. Setting it to an attacker-controlled host turns every screen
    // that renders your avatar into a ping-back — a coarse presence tracker
    // for everyone who shares a group with you.
    await assertFails(
      setDoc(doc(as(env, ALICE), 'publicProfiles', ALICE), {
        displayName: 'Alice',
        photoURL: 'https://tracker.attacker.example/beacon.png',
      })
    );
  });
});

describe('supportRequests — backend only, closed to every client', () => {
  beforeEach(async () => {
    await seed(env, (db) =>
      setDoc(doc(db, 'supportRequests', 'req1'), {
        uid: ALICE,
        subject: 'Cannot link bank',
        body: 'Plaid keeps failing',
      })
    );
  });

  it('a signed-in user cannot read a support request, even their own', async () => {
    // Support tickets carry whatever the user pasted in while frustrated —
    // account details, screenshots of balances, sometimes credentials. They
    // are written by the backend and read only by the backend.
    await assertFails(getDoc(doc(as(env, ALICE), 'supportRequests', 'req1')));
  });

  it('a signed-in user cannot read someone else\'s support request', async () => {
    // ATTACK: reading other people's tickets is a direct route to whatever
    // sensitive detail they included in the description.
    await assertFails(getDoc(doc(as(env, MALLORY), 'supportRequests', 'req1')));
  });

  it('an unauthenticated client cannot read support requests', async () => {
    await assertFails(getDoc(doc(guest(env), 'supportRequests', 'req1')));
  });

  it('no client can create a support request directly', async () => {
    // ATTACK: an unbounded, unauthenticated write target is a spam/abuse sink
    // and a way to inject content into whatever tool the support team uses to
    // read these. Everything goes through the authenticated backend endpoint.
    await assertFails(
      setDoc(doc(as(env, BOB), 'supportRequests', 'forged'), { subject: 'x', body: 'y' })
    );
  });

  it('no client can edit a support request', async () => {
    await assertFails(updateDoc(doc(as(env, ALICE), 'supportRequests', 'req1'), { body: 'edited' }));
  });

  it('no client can delete a support request', async () => {
    // ATTACK: destroying the record of an abuse report.
    await assertFails(deleteDoc(doc(as(env, ALICE), 'supportRequests', 'req1')));
  });
});
