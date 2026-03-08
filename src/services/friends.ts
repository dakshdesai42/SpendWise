import {
  collection,
  doc,
  setDoc,
  deleteDoc,
  getDocs,
  query,
  where,
  serverTimestamp,
} from 'firebase/firestore';
import { Friend, UserProfile } from '../types/models';
import { getDb } from './firebase';

function friendsRef(userId: string) {
  return collection(getDb(), 'users', userId, 'friends');
}

export async function lookupUserByEmail(email: string): Promise<UserProfile | null> {
  const q = query(collection(getDb(), 'users'), where('email', '==', email.toLowerCase().trim()));
  const snapshot = await getDocs(q);
  if (snapshot.empty) return null;
  const docSnap = snapshot.docs[0];
  return { id: docSnap.id, uid: docSnap.id, ...docSnap.data() } as UserProfile;
}

export async function addFriend(currentUid: string, currentProfile: { displayName: string; email: string }, friendProfile: UserProfile): Promise<Friend> {
  const friendUid = friendProfile.uid;

  // Add friend to current user's list
  await setDoc(doc(getDb(), 'users', currentUid, 'friends', friendUid), {
    friendUid,
    displayName: friendProfile.displayName || friendProfile.email || '',
    email: friendProfile.email || '',
    addedAt: serverTimestamp(),
  });

  // Add current user to friend's list (bidirectional)
  await setDoc(doc(getDb(), 'users', friendUid, 'friends', currentUid), {
    friendUid: currentUid,
    displayName: currentProfile.displayName || currentProfile.email || '',
    email: currentProfile.email || '',
    addedAt: serverTimestamp(),
  });

  return {
    friendUid,
    displayName: friendProfile.displayName || friendProfile.email || '',
    email: friendProfile.email || '',
  };
}

export async function getFriends(userId: string): Promise<Friend[]> {
  const snapshot = await getDocs(friendsRef(userId));
  return snapshot.docs.map((d) => d.data() as Friend);
}

export async function removeFriend(currentUid: string, friendUid: string): Promise<void> {
  await deleteDoc(doc(getDb(), 'users', currentUid, 'friends', friendUid));
  await deleteDoc(doc(getDb(), 'users', friendUid, 'friends', currentUid));
}
