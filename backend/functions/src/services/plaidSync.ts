import { createHash } from 'crypto';
import {
  AccountBase,
  RemovedTransaction,
  Transaction,
} from 'plaid';
import {
  DocumentReference,
  FieldValue,
  Timestamp,
  getFirestore,
} from 'firebase-admin/firestore';
import { getPlaidClient } from '../config/plaid';
import { mapPlaidCategory } from '../utils/categoryMapper';
import { updateMonthlySummary } from '../utils/monthlySummary';
import { safeError } from '../utils/safeError';

const SYNC_LEASE_MS = 5 * 60 * 1000;
const MAX_PAGINATION_RESTARTS = 3;

export interface PlaidSyncResult {
  importedCount: number;
  updatedCount: number;
  removedCount: number;
  skippedCount: number;
  busy: boolean;
  lastSyncAt: string | null;
}

interface PlaidChanges {
  added: Transaction[];
  modified: Transaction[];
  removed: RemovedTransaction[];
  accounts: AccountBase[];
  nextCursor: string;
}

interface ExistingExpense {
  ref: DocumentReference;
  data: Record<string, unknown>;
}

export function isValidPlaidConnectionId(value: unknown): value is string {
  return typeof value === 'string'
    && value.length > 0
    && value.length <= 200
    && /^[A-Za-z0-9_-]+$/.test(value);
}

export async function syncPlaidConnection(
  userId: string,
  connectionId: string
): Promise<PlaidSyncResult> {
  if (!isValidPlaidConnectionId(connectionId)) {
    throw new Error('Invalid bank connection identifier');
  }

  const db = getFirestore();
  const tokenRef = db.doc(`users/${userId}/plaidTokens/${connectionId}`);
  const connectionRef = db.doc(`users/${userId}/bankConnections/${connectionId}`);

  const leaseAcquired = await acquireSyncLease(tokenRef);
  if (!leaseAcquired) {
    return emptyResult(true);
  }

  try {
    const [tokenDoc, userDoc] = await Promise.all([
      tokenRef.get(),
      db.doc(`users/${userId}`).get(),
    ]);
    if (!tokenDoc.exists) {
      throw new Error('Bank connection credentials are missing');
    }

    const tokenData = tokenDoc.data() ?? {};
    const accessToken = tokenData.accessToken;
    if (typeof accessToken !== 'string' || accessToken.length === 0) {
      throw new Error('Bank connection credentials are invalid');
    }

    const initialCursor = typeof tokenData.syncCursor === 'string'
      ? tokenData.syncCursor
      : '';
    const changes = await fetchPlaidChanges(accessToken, initialCursor);
    const accountCurrencies = currencyByAccount(changes.accounts);
    const accountIds = changes.accounts.map((account) => account.account_id);
    const existing = await loadExistingExpenses(
      userId,
      connectionId,
      [...changes.added, ...changes.modified],
      changes.removed,
      accountIds
    );

    const homeCurrency = normalizedCurrency(userDoc.data()?.currency) ?? 'USD';
    const affectedMonths = new Set<string>();
    let importedCount = 0;
    let updatedCount = 0;
    let removedCount = 0;
    let skippedCount = 0;

    let batch = db.batch();
    let batchSize = 0;
    const commitIfNeeded = async (force = false): Promise<void> => {
      if (batchSize === 0 || (!force && batchSize < 425)) return;
      await batch.commit();
      batch = db.batch();
      batchSize = 0;
    };

    const removeExisting = async (item: ExistingExpense): Promise<void> => {
      const month = stringValue(item.data.month);
      if (month) affectedMonths.add(month);

      // A split linked to this personal record must remain auditable even if
      // the bank later retracts its transaction.
      if (stringValue(item.data.splitExpenseId)) {
        batch.set(item.ref, {
          bankTransactionStatus: 'removed',
          bankRemovedAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        }, { merge: true });
      } else {
        batch.delete(item.ref);
      }
      batchSize += 1;
      removedCount += 1;
      await commitIfNeeded();
    };

    for (const removed of changes.removed) {
      const item = existing.byTransactionId.get(removed.transaction_id);
      if (item) {
        await removeExisting(item);
      } else {
        skippedCount += 1;
      }
    }

    const latestTransactions = new Map<string, { transaction: Transaction; isModified: boolean }>();
    for (const transaction of changes.added) {
      latestTransactions.set(transaction.transaction_id, { transaction, isModified: false });
    }
    for (const transaction of changes.modified) {
      latestTransactions.set(transaction.transaction_id, { transaction, isModified: true });
    }

    for (const { transaction, isModified } of latestTransactions.values()) {
      const fingerprint = transactionFingerprint(transaction);
      const item = existing.byTransactionId.get(transaction.transaction_id)
        ?? existing.byFingerprint.get(fingerprint);

      if (transaction.pending || transaction.amount === 0) {
        if (item) {
          await removeExisting(item);
        } else {
          skippedCount += 1;
        }
        continue;
      }

      const dateString = transaction.authorized_date || transaction.date;
      const month = dateString.slice(0, 7);
      affectedMonths.add(month);
      if (item) {
        const oldMonth = stringValue(item.data.month);
        if (oldMonth) affectedMonths.add(oldMonth);

        // Preserve category, merchant, and note because users may have edited
        // those fields after import. Only bank-owned facts are reconciled.
        batch.set(item.ref, transactionUpdateData(
          transaction,
          connectionId,
          homeCurrency,
          accountCurrencies.get(transaction.account_id)
        ), { merge: true });
        batchSize += 1;
        updatedCount += 1;
      } else {
        const expenseRef = db
          .collection(`users/${userId}/expenses`)
          .doc(expenseDocumentId(connectionId, transaction.transaction_id));
        batch.set(expenseRef, transactionCreateData(
          transaction,
          connectionId,
          homeCurrency,
          accountCurrencies.get(transaction.account_id)
        ));
        batchSize += 1;
        importedCount += 1;
      }
      if (isModified && !item) {
        // A modified record can legitimately be the first version SpendWise
        // sees after a cursor reset; count it as an import, not an error.
      }
      await commitIfNeeded();
    }

    await commitIfNeeded(true);

    for (const month of affectedMonths) {
      await updateMonthlySummary(userId, month);
    }

    const now = new Date();
    const accounts = changes.accounts.map(publicAccountData);
    await Promise.all([
      tokenRef.set({
        syncCursor: changes.nextCursor,
        syncLeaseUntil: FieldValue.delete(),
        lastSyncedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true }),
      connectionRef.set({
        accounts,
        accountCount: accounts.length,
        status: 'active',
        syncState: 'ready',
        lastSyncErrorCode: FieldValue.delete(),
        attentionReason: FieldValue.delete(),
        actionDueAt: FieldValue.delete(),
        revokedAccountId: FieldValue.delete(),
        lastSyncedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true }),
    ]);

    return {
      importedCount,
      updatedCount,
      removedCount,
      skippedCount,
      busy: false,
      lastSyncAt: now.toISOString(),
    };
  } catch (error) {
    const errorCode = plaidErrorCode(error);
    console.error(`Plaid sync failed for ${connectionId}:`, safeError(error));
    await Promise.allSettled([
      tokenRef.set({
        syncLeaseUntil: FieldValue.delete(),
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true }),
      connectionRef.set({
        status: itemNeedsAttention(errorCode) ? 'requires_action' : 'active',
        syncState: 'error',
        lastSyncErrorCode: errorCode || 'SYNC_FAILED',
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true }),
    ]);
    throw error;
  }
}

async function acquireSyncLease(tokenRef: DocumentReference): Promise<boolean> {
  const db = getFirestore();
  const now = Date.now();
  return db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(tokenRef);
    if (!snapshot.exists) throw new Error('Bank connection credentials are missing');

    const leaseUntil = snapshot.data()?.syncLeaseUntil;
    if (leaseUntil instanceof Timestamp && leaseUntil.toMillis() > now) {
      return false;
    }

    transaction.set(tokenRef, {
      syncLeaseUntil: Timestamp.fromMillis(now + SYNC_LEASE_MS),
      syncStartedAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    }, { merge: true });
    return true;
  });
}

async function fetchPlaidChanges(
  accessToken: string,
  initialCursor: string
): Promise<PlaidChanges> {
  const plaid = getPlaidClient();

  for (let attempt = 0; attempt < MAX_PAGINATION_RESTARTS; attempt += 1) {
    const added: Transaction[] = [];
    const modified: Transaction[] = [];
    const removed: RemovedTransaction[] = [];
    const accounts = new Map<string, AccountBase>();
    let cursor = initialCursor;

    try {
      let hasMore = true;
      while (hasMore) {
        const response = await plaid.transactionsSync({
          access_token: accessToken,
          cursor: cursor || undefined,
          count: 500,
          options: { include_original_description: false },
        });
        added.push(...response.data.added);
        modified.push(...response.data.modified);
        removed.push(...response.data.removed);
        for (const account of response.data.accounts) {
          accounts.set(account.account_id, account);
        }
        cursor = response.data.next_cursor;
        hasMore = response.data.has_more;
      }

      return {
        added,
        modified,
        removed,
        accounts: [...accounts.values()],
        nextCursor: cursor,
      };
    } catch (error) {
      if (plaidErrorCode(error) !== 'TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION'
          || attempt === MAX_PAGINATION_RESTARTS - 1) {
        throw error;
      }
    }
  }

  throw new Error('Unable to obtain a stable transaction snapshot');
}

async function loadExistingExpenses(
  userId: string,
  connectionId: string,
  transactions: Transaction[],
  removed: RemovedTransaction[],
  accountIds: string[]
): Promise<{
  byTransactionId: Map<string, ExistingExpense>;
  byFingerprint: Map<string, ExistingExpense>;
}> {
  const db = getFirestore();
  const collection = db.collection(`users/${userId}/expenses`);
  const transactionIds = unique([
    ...transactions.map((transaction) => transaction.transaction_id),
    ...removed.map((transaction) => transaction.transaction_id),
  ]);
  const fingerprints = unique([
    ...transactions.map(transactionFingerprint),
    ...removed.flatMap((transaction) => accountIds.map(
      (accountId) => `bank:plaid:${accountId}:${transaction.transaction_id}`
    )),
  ]);

  const byTransactionId = new Map<string, ExistingExpense>();
  const byFingerprint = new Map<string, ExistingExpense>();
  const snapshots = [];

  for (const ids of chunks(transactionIds, 30)) {
    snapshots.push(await collection.where('providerTransactionId', 'in', ids).get());
  }
  for (const values of chunks(fingerprints, 30)) {
    snapshots.push(await collection.where('fingerprint', 'in', values).get());
  }

  for (const snapshot of snapshots) {
    for (const document of snapshot.docs) {
      const data = document.data() as Record<string, unknown>;
      if (stringValue(data.bankConnectionId)
          && stringValue(data.bankConnectionId) !== connectionId) {
        continue;
      }
      const item = { ref: document.ref, data };
      const transactionId = stringValue(data.providerTransactionId)
        ?? transactionIdFromFingerprint(stringValue(data.fingerprint));
      const fingerprint = stringValue(data.fingerprint);
      if (transactionId) byTransactionId.set(transactionId, item);
      if (fingerprint) byFingerprint.set(fingerprint, item);
    }
  }

  return { byTransactionId, byFingerprint };
}

function transactionCreateData(
  transaction: Transaction,
  connectionId: string,
  homeCurrency: string,
  accountCurrency?: string
): Record<string, unknown> {
  const merchant = cleanText(transaction.merchant_name, 160);
  const note = merchant || cleanText(transaction.name, 200) || 'Bank transaction';
  return {
    ...transactionUpdateData(transaction, connectionId, homeCurrency, accountCurrency),
    category: transaction.amount < 0
      ? 'other'
      : mapPlaidCategory(transaction.personal_finance_category),
    note,
    merchant: merchant || FieldValue.delete(),
    merchantId: cleanText(transaction.merchant_entity_id, 200) || FieldValue.delete(),
    merchantDomain: cleanText(transaction.website, 500) || FieldValue.delete(),
    merchantIdentitySource: 'plaid',
    merchantIdentityConfidence: transaction.merchant_entity_id ? 1 : 0.9,
    isRecurring: false,
    isAvoidable: false,
    recurringId: null,
    recurringOccurrenceKey: null,
    createdAt: FieldValue.serverTimestamp(),
  };
}

function transactionUpdateData(
  transaction: Transaction,
  connectionId: string,
  homeCurrency: string,
  accountCurrency?: string
): Record<string, unknown> {
  const dateString = transaction.authorized_date || transaction.date;
  const currency = normalizedCurrency(transaction.iso_currency_code)
    ?? normalizedCurrency(accountCurrency)
    ?? homeCurrency;
  const amount = Math.abs(transaction.amount);
  const sameAsHome = currency === homeCurrency;

  return {
    amount,
    amountHome: sameAsHome ? amount : FieldValue.delete(),
    exchangeRate: sameAsHome ? 1 : FieldValue.delete(),
    currency,
    type: transaction.amount < 0 ? 'income' : 'expense',
    date: timestampForDate(dateString),
    month: dateString.slice(0, 7),
    source: 'plaid',
    bankConnectionId: connectionId,
    bankAccountId: transaction.account_id,
    bankTransactionStatus: 'posted',
    providerTransactionId: transaction.transaction_id,
    fingerprint: transactionFingerprint(transaction),
    providerCategoryPrimary: cleanText(transaction.personal_finance_category?.primary, 100)
      || FieldValue.delete(),
    providerCategoryDetailed: cleanText(transaction.personal_finance_category?.detailed, 160)
      || FieldValue.delete(),
    providerLogoURL: cleanText(transaction.logo_url, 1000) || FieldValue.delete(),
    providerPaymentChannel: transaction.payment_channel,
    bankRemovedAt: FieldValue.delete(),
    updatedAt: FieldValue.serverTimestamp(),
  };
}

export function publicAccountData(account: AccountBase): Record<string, unknown> {
  return {
    id: account.account_id,
    name: cleanText(account.name, 120) || 'Account',
    officialName: cleanText(account.official_name, 160) || null,
    mask: cleanText(account.mask, 8) || null,
    type: String(account.type),
    subtype: account.subtype ? String(account.subtype) : null,
    currency: normalizedCurrency(account.balances.iso_currency_code)
      ?? cleanText(account.balances.unofficial_currency_code, 12)
      ?? null,
  };
}

function currencyByAccount(accounts: AccountBase[]): Map<string, string> {
  return new Map(accounts.flatMap((account) => {
    const currency = normalizedCurrency(account.balances.iso_currency_code)
      ?? cleanText(account.balances.unofficial_currency_code, 12);
    return currency ? [[account.account_id, currency]] : [];
  }));
}

function transactionFingerprint(transaction: Transaction): string {
  return `bank:plaid:${transaction.account_id}:${transaction.transaction_id}`;
}

function transactionIdFromFingerprint(value?: string): string | undefined {
  if (!value?.startsWith('bank:plaid:')) return undefined;
  const parts = value.split(':');
  return parts.length >= 4 ? parts.slice(3).join(':') : undefined;
}

function expenseDocumentId(connectionId: string, transactionId: string): string {
  const digest = createHash('sha256')
    .update(`${connectionId}:${transactionId}`)
    .digest('hex')
    .slice(0, 40);
  return `plaid_${digest}`;
}

function timestampForDate(value: string): Timestamp {
  const parsed = new Date(`${value}T12:00:00.000Z`);
  if (Number.isNaN(parsed.getTime())) {
    throw new Error('Plaid returned an invalid transaction date');
  }
  return Timestamp.fromDate(parsed);
}

function cleanText(value: unknown, maxLength: number): string | undefined {
  if (typeof value !== 'string') return undefined;
  const cleaned = value.replace(/[\u0000-\u001F\u007F]+/g, ' ').trim();
  return cleaned ? cleaned.slice(0, maxLength) : undefined;
}

function normalizedCurrency(value: unknown): string | undefined {
  const cleaned = cleanText(value, 12)?.toUpperCase();
  return cleaned && /^[A-Z0-9]{3,12}$/.test(cleaned) ? cleaned : undefined;
}

function stringValue(value: unknown): string | undefined {
  return typeof value === 'string' && value.length > 0 ? value : undefined;
}

function chunks<T>(values: T[], size: number): T[][] {
  const result: T[][] = [];
  for (let index = 0; index < values.length; index += size) {
    result.push(values.slice(index, index + size));
  }
  return result;
}

function unique(values: string[]): string[] {
  return [...new Set(values.filter(Boolean))];
}

function plaidErrorCode(error: unknown): string | undefined {
  const value = error as { response?: { data?: { error_code?: unknown } } };
  return stringValue(value?.response?.data?.error_code);
}

function itemNeedsAttention(errorCode?: string): boolean {
  return errorCode === 'ITEM_LOGIN_REQUIRED'
    || errorCode === 'ITEM_LOCKED'
    || errorCode === 'USER_PERMISSION_REVOKED';
}

function emptyResult(busy: boolean): PlaidSyncResult {
  return {
    importedCount: 0,
    updatedCount: 0,
    removedCount: 0,
    skippedCount: 0,
    busy,
    lastSyncAt: null,
  };
}
