import {
  collection,
  doc,
  addDoc,
  deleteDoc,
  getDocs,
  query,
  where,
  orderBy,
  serverTimestamp,
} from 'firebase/firestore';
import { SplitExpense, Settlement } from '../types/models';
import { getDb } from './firebase';

function splitExpensesCol() {
  return collection(getDb(), 'splitExpenses');
}

function settlementsCol() {
  return collection(getDb(), 'settlements');
}

export async function addSplitExpense(
  data: Omit<SplitExpense, 'id' | 'createdAt' | 'updatedAt'>
): Promise<string> {
  const docRef = await addDoc(splitExpensesCol(), {
    ...data,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  });
  return docRef.id;
}

export async function getSplitExpenses(userId: string): Promise<SplitExpense[]> {
  const q = query(
    splitExpensesCol(),
    where('participants', 'array-contains', userId),
    orderBy('createdAt', 'desc')
  );
  const snapshot = await getDocs(q);
  return snapshot.docs.map((d) => {
    const data = d.data();
    return {
      ...data,
      id: d.id,
      createdAt: data.createdAt?.toDate?.() ?? data.createdAt,
      updatedAt: data.updatedAt?.toDate?.() ?? data.updatedAt,
    } as SplitExpense;
  });
}

export async function deleteSplitExpense(splitExpenseId: string): Promise<void> {
  await deleteDoc(doc(getDb(), 'splitExpenses', splitExpenseId));
}

export async function addSettlement(
  data: Omit<Settlement, 'id' | 'createdAt'>
): Promise<string> {
  const docRef = await addDoc(settlementsCol(), {
    ...data,
    createdAt: serverTimestamp(),
  });
  return docRef.id;
}

export async function getSettlements(userId: string): Promise<Settlement[]> {
  // Firestore doesn't support OR queries across different fields,
  // so we run two queries and merge client-side.
  const [fromSnap, toSnap] = await Promise.all([
    getDocs(query(settlementsCol(), where('fromUid', '==', userId), orderBy('createdAt', 'desc'))),
    getDocs(query(settlementsCol(), where('toUid', '==', userId), orderBy('createdAt', 'desc'))),
  ]);

  const seen = new Set<string>();
  const results: Settlement[] = [];

  for (const snap of [fromSnap, toSnap]) {
    for (const d of snap.docs) {
      if (seen.has(d.id)) continue;
      seen.add(d.id);
      const data = d.data();
      results.push({
        ...data,
        id: d.id,
        createdAt: data.createdAt?.toDate?.() ?? data.createdAt,
      } as Settlement);
    }
  }

  results.sort((a, b) => {
    const da = a.createdAt instanceof Date ? a.createdAt.getTime() : 0;
    const db = b.createdAt instanceof Date ? b.createdAt.getTime() : 0;
    return db - da;
  });

  return results;
}

export async function deleteSettlement(settlementId: string): Promise<void> {
  await deleteDoc(doc(getDb(), 'settlements', settlementId));
}
