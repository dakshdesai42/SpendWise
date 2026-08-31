import { Router, Request, Response } from 'express';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, Timestamp, getFirestore } from 'firebase-admin/firestore';
import { safeError } from '../utils/safeError';
import {
  SplitExpenseAuthorizationContext,
  SplitExpenseWriteError,
  idempotentCreateRevision,
  idempotentImportRevision,
  nextSplitExpenseRevision,
  validateSplitExpenseAuthorization,
  validateSplitExpenseImportRequest,
  validateSplitExpenseWriteRequest,
  ValidatedSplitExpense,
  ValidatedSplitExpenseImportItem,
} from '../utils/splitExpenseWrite';

export const splitRouter = Router();

// ---------------------------------------------------------------------------
// POST /split/lookup-email
//
// Resolve an EXACT email address to a single SpendWise account, so "add a
// friend by email" keeps working without email ever living in the public
// user profile documents.
//
// Why this exists: profile docs are readable by any signed-in user (needed
// for name/photo in the social graph). If `email` sits on that doc, anyone
// can range-query it and harvest the whole user base's email list. Email now
// lives ONLY in Firebase Auth; this endpoint looks it up server-side with the
// Admin SDK and returns at most one match — no enumeration, no list access.
//
// Auth: enforced by authMiddleware (Bearer ID token + body.userId === uid).
// ---------------------------------------------------------------------------
splitRouter.post('/lookup-email', async (req: Request, res: Response) => {
  try {
    const requesterUid: string = res.locals.uid;
    const rawEmail = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';

    // Basic shape check — a malformed string never reaches Auth.
    if (!rawEmail || rawEmail.length > 320 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(rawEmail)) {
      res.status(400).json({ error: 'A valid email address is required.' });
      return;
    }

    let uid: string;
    try {
      const userRecord = await getAuth().getUserByEmail(rawEmail);
      uid = userRecord.uid;
    } catch {
      // getUserByEmail throws auth/user-not-found for unknown addresses.
      // Return a neutral 404 — never echo internal auth error details.
      res.status(404).json({ error: 'No SpendWise account uses that email yet.' });
      return;
    }

    if (uid === requesterUid) {
      res.status(400).json({ error: "That's your own email." });
      return;
    }

    // Public profile fields only (never the email back out).
    //
    // READ publicProfiles, NOT users. The `users` document is owner-only and
    // deliberately private — name and photo are mirrored into publicProfiles
    // for exactly this kind of cross-account read. Reading `users` worked only
    // because the Admin SDK bypasses rules, and for any account created after
    // the split it returns nothing, so add-by-email answered "SpendWise user"
    // with no photo for real, findable people.
    const profileSnap = await getFirestore().collection('publicProfiles').doc(uid).get();
    const profile = profileSnap.data() ?? {};
    const displayName =
      typeof profile.displayName === 'string' && profile.displayName.trim().length > 0
        ? profile.displayName.trim()
        : 'SpendWise user';
    const photoURL = typeof profile.photoURL === 'string' ? profile.photoURL : null;

    res.json({ uid, displayName, photoURL });
  } catch (err) {
    console.error('lookup-email error:', safeError(err));
    res.status(500).json({ error: 'Could not look up that email right now.' });
  }
});

// ---------------------------------------------------------------------------
// POST /split/expenses
//
// The only safe ordering for money writes is validate → authorize → commit.
// A post-write trigger cannot prevent a malformed document from briefly
// reaching listeners or firing a create notification. This route validates
// pure fields before opening a transaction, validates group/friend consent
// from documents read inside that transaction, and only then writes with the
// Admin SDK. The existing integrity trigger remains a defense-in-depth audit.
// ---------------------------------------------------------------------------
splitRouter.post('/expenses', async (req: Request, res: Response) => {
  try {
    const authenticatedUid = String(res.locals.uid ?? '');
    const request = validateSplitExpenseWriteRequest(req.body, authenticatedUid);
    const db = getFirestore();
    const expenseRef = db.collection('splitExpenses').doc(request.expenseId);

    const result = await db.runTransaction(async (transaction) => {
      const existingSnapshot = await transaction.get(expenseRef);

      if (request.operation === 'create' && existingSnapshot.exists) {
        const existing = existingSnapshot.data() ?? {};
        const revision = idempotentCreateRevision(
          existing,
          request.expense,
          authenticatedUid
        );
        // The client may have lost the first response. Returning the same
        // revision without another write makes create idempotent and avoids
        // duplicate update/change-event notifications.
        return { expenseId: request.expenseId, outcome: 'unchanged' as const, revision };
      }

      if (request.operation === 'update') {
        if (!existingSnapshot.exists) {
          throw new SplitExpenseWriteError(
            'NOT_FOUND',
            'The expense no longer exists.',
            404
          );
        }
        const existing = existingSnapshot.data() ?? {};
        const nextRevision = nextSplitExpenseRevision(
          existing,
          request.expense,
          authenticatedUid,
          // Request validation makes this present for every update.
          request.expectedRevision!
        );

        const context = await readAuthorizationContext(
          transaction,
          request.expense,
          authenticatedUid
        );
        validateSplitExpenseAuthorization(request.expense, authenticatedUid, context);

        transaction.set(expenseRef, {
          ...request.expense,
          createdAt: existing.createdAt ?? FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
          revision: nextRevision,
        });
        return { expenseId: request.expenseId, outcome: 'updated' as const, revision: nextRevision };
      }

      const context = await readAuthorizationContext(
        transaction,
        request.expense,
        authenticatedUid
      );
      validateSplitExpenseAuthorization(request.expense, authenticatedUid, context);

      const revision = 1;
      const { createdAtMillis, ...storedExpense } = request.expense;
      transaction.create(expenseRef, {
        ...storedExpense,
        // Preserve the activity date for offline writes and history imports.
        // It was validated as a finite integer and removed below so the
        // helper-only field never leaks into the document schema.
        createdAt: createdAtMillis === undefined
          ? FieldValue.serverTimestamp()
          : Timestamp.fromMillis(createdAtMillis),
        updatedAt: FieldValue.serverTimestamp(),
        revision,
      });
      return { expenseId: request.expenseId, outcome: 'created' as const, revision };
    });

    res.status(result.outcome === 'created' ? 201 : 200).json(result);
  } catch (err) {
    if (err instanceof SplitExpenseWriteError) {
      res.status(err.status).json({
        error: err.message,
        code: err.code,
        ...(err.currentRevision === undefined ? {} : { currentRevision: err.currentRevision }),
      });
      return;
    }
    console.error('split expense write error:', safeError(err));
    res.status(500).json({
      error: 'Could not save that shared expense right now.',
      code: 'INTERNAL',
    });
  }
});

// ---------------------------------------------------------------------------
// POST /split/expenses/import
//
// Atomic history import for up to 400 expense creates. Every existing ID must
// be an exact idempotent retry (including its historical timestamp); every
// new expense and every relationship context is validated before the first
// transaction.create call is staged. A collision or invalid item aborts the
// transaction, so an import never leaves a partial expense history behind.
// ---------------------------------------------------------------------------
splitRouter.post('/expenses/import', async (req: Request, res: Response) => {
  try {
    const authenticatedUid = String(res.locals.uid ?? '');
    const request = validateSplitExpenseImportRequest(req.body, authenticatedUid);
    const db = getFirestore();

    const result = await db.runTransaction(async (transaction) => {
      const refs = request.expenses.map((item) =>
        db.collection('splitExpenses').doc(item.expenseId)
      );
      const existingSnapshots = await transaction.getAll(...refs);
      const existingById = new Map(existingSnapshots.map((snapshot) => [snapshot.id, snapshot]));
      const revisionById = new Map<string, number>();
      const newItems: ValidatedSplitExpenseImportItem[] = [];

      for (const item of request.expenses) {
        const snapshot = existingById.get(item.expenseId);
        if (snapshot?.exists) {
          revisionById.set(
            item.expenseId,
            idempotentImportRevision(snapshot.data() ?? {}, item, authenticatedUid)
          );
        } else {
          newItems.push(item);
        }
      }

      // Read and validate every relationship/group document before staging
      // any create. Firestore retries the whole function if these reads race
      // a roster, group-status, or consent change.
      const itemsRequiringBatchAuthorization = newItems.length > 0
        ? request.expenses
        : [];
      const authorization = await readImportAuthorization(
        transaction,
        itemsRequiringBatchAuthorization,
        authenticatedUid
      );
      for (const item of itemsRequiringBatchAuthorization) {
        const context = item.expense.groupId
          ? authorization.groups.get(item.expense.groupId) ?? {
              kind: 'group' as const,
              exists: false,
              isOpen: false,
              memberUids: [],
            }
          : {
              kind: 'adHoc' as const,
              acceptedFriendUids: authorization.acceptedFriendUids,
            };
        validateSplitExpenseAuthorization(item.expense, authenticatedUid, context);
      }

      // All reads and every validation are complete. Only now stage writes.
      for (const item of newItems) {
        const { createdAtMillis, ...storedExpense } = item.expense;
        transaction.create(db.collection('splitExpenses').doc(item.expenseId), {
          ...storedExpense,
          createdAt: Timestamp.fromMillis(createdAtMillis),
          updatedAt: FieldValue.serverTimestamp(),
          revision: 1,
        });
        revisionById.set(item.expenseId, 1);
      }

      return {
        outcome: newItems.length === 0 ? 'unchanged' as const : 'imported' as const,
        createdCount: newItems.length,
        unchangedCount: request.expenses.length - newItems.length,
        expenses: request.expenses.map((item) => ({
          expenseId: item.expenseId,
          revision: revisionById.get(item.expenseId)!,
        })),
      };
    });

    res.status(result.createdCount > 0 ? 201 : 200).json(result);
  } catch (err) {
    if (err instanceof SplitExpenseWriteError) {
      res.status(err.status).json({
        error: err.message,
        code: err.code,
        ...(err.currentRevision === undefined ? {} : { currentRevision: err.currentRevision }),
      });
      return;
    }
    console.error('split expense import error:', safeError(err));
    res.status(500).json({
      error: 'Could not import that shared-expense history right now.',
      code: 'INTERNAL',
    });
  }
});

interface ImportAuthorization {
  groups: Map<string, Extract<SplitExpenseAuthorizationContext, { kind: 'group' }>>;
  acceptedFriendUids: Set<string>;
}

async function readImportAuthorization(
  transaction: FirebaseFirestore.Transaction,
  items: readonly ValidatedSplitExpenseImportItem[],
  authenticatedUid: string
): Promise<ImportAuthorization> {
  const db = getFirestore();
  const groupIds = [...new Set(
    items.flatMap((item) => item.expense.groupId ? [item.expense.groupId] : [])
  )];
  const counterpartUids = [...new Set(
    items.flatMap((item) =>
      item.expense.groupId
        ? []
        : item.expense.participants.filter((uid) => uid !== authenticatedUid)
    )
  )];

  const groupSnapshots = groupIds.length > 0
    ? await transaction.getAll(
        ...groupIds.map((groupId) => db.collection('splitGroups').doc(groupId))
      )
    : [];
  const friendSnapshots = counterpartUids.length > 0
    ? await transaction.getAll(
        ...counterpartUids.map((uid) =>
          db.collection('users').doc(uid).collection('friends').doc(authenticatedUid)
        )
      )
    : [];

  const groups = new Map<string, Extract<SplitExpenseAuthorizationContext, { kind: 'group' }>>();
  groupSnapshots.forEach((snapshot) => {
    const group = snapshot.data() ?? {};
    groups.set(snapshot.id, {
      kind: 'group',
      exists: snapshot.exists,
      isOpen: group.status === undefined || group.status === 'active',
      memberUids: Array.isArray(group.memberUids)
        ? group.memberUids.filter((uid): uid is string => typeof uid === 'string')
        : [],
    });
  });

  const acceptedFriendUids = new Set<string>();
  friendSnapshots.forEach((snapshot) => {
    const participantUid = snapshot.ref.parent.parent?.id;
    if (participantUid && snapshot.data()?.status === 'accepted') {
      acceptedFriendUids.add(participantUid);
    }
  });
  return { groups, acceptedFriendUids };
}

async function readAuthorizationContext(
  transaction: FirebaseFirestore.Transaction,
  expense: ValidatedSplitExpense,
  authenticatedUid: string
): Promise<SplitExpenseAuthorizationContext> {
  const db = getFirestore();
  if (expense.groupId) {
    const groupSnapshot = await transaction.get(
      db.collection('splitGroups').doc(expense.groupId)
    );
    const group = groupSnapshot.data() ?? {};
    return {
      kind: 'group',
      exists: groupSnapshot.exists,
      // Missing status is the legacy representation of an active group.
      // Unknown future/corrupt states fail closed rather than accepting a
      // money write into a lifecycle state this server does not understand.
      isOpen: group.status === undefined || group.status === 'active',
      memberUids: Array.isArray(group.memberUids)
        ? group.memberUids.filter((uid): uid is string => typeof uid === 'string')
        : [],
    };
  }

  const counterpartUids = expense.participants.filter((uid) => uid !== authenticatedUid);
  const friendRefs = counterpartUids.map((uid) =>
    // Consent is read from the participant's OWN edge to the creator. The
    // creator's edge is writable by the creator and therefore not authority.
    db.collection('users').doc(uid).collection('friends').doc(authenticatedUid)
  );
  const friendSnapshots = friendRefs.length > 0
    ? await transaction.getAll(...friendRefs)
    : [];
  const acceptedFriendUids = new Set<string>();
  friendSnapshots.forEach((snapshot) => {
    const participantUid = snapshot.ref.parent.parent?.id;
    if (participantUid && snapshot.data()?.status === 'accepted') {
      acceptedFriendUids.add(participantUid);
    }
  });
  return { kind: 'adHoc', acceptedFriendUids };
}
