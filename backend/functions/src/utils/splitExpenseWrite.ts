// Pure contract for the server-authoritative Split expense write path.
//
// Keep Firestore out of this file. Routes validate the complete request here
// before opening a transaction, then feed the relationship documents read in
// that transaction into `validateSplitExpenseAuthorization` before writing.

export const SPLIT_EXPENSE_LIMITS = {
  maxAmountExclusive: 1_000_000_000,
  maxFxRateExclusive: 100_000,
  maxDescriptionLength: 120,
  maxCurrencyLength: 12,
  maxIdLength: 128,
  minParticipants: 2,
  maxParticipants: 10,
  maxImportExpenses: 400,
  maxImportFutureSkewMillis: 5 * 60 * 1000,
} as const;

export type SplitExpenseWriteErrorCode =
  | 'INVALID_ARGUMENT'
  | 'FORBIDDEN'
  | 'NOT_FOUND'
  | 'DOCUMENT_CONFLICT'
  | 'REVISION_CONFLICT';

export class SplitExpenseWriteError extends Error {
  constructor(
    public readonly code: SplitExpenseWriteErrorCode,
    message: string,
    public readonly status: number,
    public readonly currentRevision?: number
  ) {
    super(message);
    this.name = 'SplitExpenseWriteError';
  }
}

export interface ValidatedSplitExpense {
  description: string;
  amount: number;
  currency: string;
  settlementCurrency: string;
  fxRateToSettlement: number;
  paidBy: string;
  participants: string[];
  splitAmounts: Record<string, number>;
  createdBy: string;
  groupId?: string;
  /** Original activity time for imports/offline retries; create-only. */
  createdAtMillis?: number;
}

export interface ValidatedSplitExpenseWriteRequest {
  userId: string;
  operation: 'create' | 'update';
  expenseId: string;
  expectedRevision?: number;
  expense: ValidatedSplitExpense;
}

export interface ValidatedSplitExpenseImportItem {
  expenseId: string;
  expense: ValidatedSplitExpense & { createdAtMillis: number };
}

export interface ValidatedSplitExpenseImportRequest {
  userId: string;
  expenses: ValidatedSplitExpenseImportItem[];
}

export type SplitExpenseAuthorizationContext =
  | {
      kind: 'group';
      exists: boolean;
      isOpen: boolean;
      memberUids: readonly string[];
    }
  | {
      kind: 'adHoc';
      /** Participants whose own friend edge to the creator is accepted. */
      acceptedFriendUids: ReadonlySet<string>;
    };

const REQUEST_KEYS = new Set([
  'userId',
  'operation',
  'expenseId',
  'expectedRevision',
  'expense',
]);

const EXPENSE_KEYS = new Set([
  'description',
  'amount',
  'currency',
  'settlementCurrency',
  'fxRateToSettlement',
  'paidBy',
  'participants',
  'splitAmounts',
  'createdBy',
  'groupId',
  'createdAtMillis',
]);

const IMPORT_REQUEST_KEYS = new Set(['userId', 'expenses']);
const IMPORT_ITEM_KEYS = new Set(['expenseId', 'expense']);

function invalid(message: string): never {
  throw new SplitExpenseWriteError('INVALID_ARGUMENT', message, 400);
}

function forbidden(message: string): never {
  throw new SplitExpenseWriteError('FORBIDDEN', message, 403);
}

function record(value: unknown, label: string): Record<string, unknown> {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    invalid(`${label} must be an object.`);
  }
  return value as Record<string, unknown>;
}

function rejectUnknownKeys(value: Record<string, unknown>, allowed: ReadonlySet<string>, label: string): void {
  const unknown = Object.keys(value).find((key) => !allowed.has(key));
  if (unknown) invalid(`${label} contains unsupported field "${unknown}".`);
}

function boundedId(value: unknown, label: string): string {
  if (typeof value !== 'string') invalid(`${label} must be a string.`);
  const trimmed = value.trim();
  if (
    trimmed !== value ||
    trimmed.length === 0 ||
    trimmed.length > SPLIT_EXPENSE_LIMITS.maxIdLength ||
    trimmed.includes('/') ||
    trimmed === '.' ||
    trimmed === '..'
  ) {
    invalid(`${label} is invalid.`);
  }
  return trimmed;
}

function currencyCode(value: unknown, label: string): string {
  if (typeof value !== 'string') invalid(`${label} must be a string.`);
  const normalized = value.trim().toUpperCase();
  if (
    normalized.length === 0 ||
    normalized.length > SPLIT_EXPENSE_LIMITS.maxCurrencyLength ||
    !/^[A-Z0-9_-]+$/.test(normalized)
  ) {
    invalid(`${label} is invalid.`);
  }
  return normalized;
}

/** Convert a JSON number to exact integer cents; reject hidden fractions. */
export function exactCents(value: unknown, label: string): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    invalid(`${label} must be a finite number.`);
  }
  const scaled = value * 100;
  const cents = Math.round(scaled);
  if (!Number.isSafeInteger(cents) || Math.abs(scaled - cents) > 1e-7) {
    invalid(`${label} must use at most two decimal places.`);
  }
  return cents;
}

export function validateSplitExpenseWriteRequest(
  value: unknown,
  authenticatedUid: string
): ValidatedSplitExpenseWriteRequest {
  const body = record(value, 'Request body');
  rejectUnknownKeys(body, REQUEST_KEYS, 'Request body');

  const userId = boundedId(body.userId, 'userId');
  if (userId !== authenticatedUid) forbidden('The authenticated user does not match userId.');

  const operation = body.operation;
  if (operation !== 'create' && operation !== 'update') {
    invalid('operation must be "create" or "update".');
  }

  const expenseId = boundedId(body.expenseId, 'expenseId');
  let expectedRevision: number | undefined;
  if (operation === 'update') {
    if (
      typeof body.expectedRevision !== 'number' ||
      !Number.isSafeInteger(body.expectedRevision) ||
      body.expectedRevision < 0
    ) {
      invalid('expectedRevision must be a nonnegative safe integer for updates.');
    }
    expectedRevision = body.expectedRevision;
  } else if (body.expectedRevision !== undefined) {
    invalid('expectedRevision is only valid for updates.');
  }

  const input = record(body.expense, 'expense');
  rejectUnknownKeys(input, EXPENSE_KEYS, 'expense');

  if (typeof input.description !== 'string') invalid('description must be a string.');
  const description = input.description.trim();
  if (
    description.length === 0 ||
    description.length > SPLIT_EXPENSE_LIMITS.maxDescriptionLength
  ) {
    invalid(`description must be 1–${SPLIT_EXPENSE_LIMITS.maxDescriptionLength} characters.`);
  }

  const amountCents = exactCents(input.amount, 'amount');
  if (amountCents <= 0 || (input.amount as number) >= SPLIT_EXPENSE_LIMITS.maxAmountExclusive) {
    invalid(`amount must be positive and below ${SPLIT_EXPENSE_LIMITS.maxAmountExclusive}.`);
  }

  const currency = currencyCode(input.currency, 'currency');
  const settlementCurrency =
    input.settlementCurrency === undefined
      ? currency
      : currencyCode(input.settlementCurrency, 'settlementCurrency');

  let fxRateToSettlement: number;
  if (input.fxRateToSettlement === undefined) {
    if (settlementCurrency !== currency) {
      invalid('fxRateToSettlement is required when currencies differ.');
    }
    fxRateToSettlement = 1;
  } else {
    if (
      typeof input.fxRateToSettlement !== 'number' ||
      !Number.isFinite(input.fxRateToSettlement) ||
      input.fxRateToSettlement <= 0 ||
      input.fxRateToSettlement >= SPLIT_EXPENSE_LIMITS.maxFxRateExclusive
    ) {
      invalid(`fxRateToSettlement must be positive and below ${SPLIT_EXPENSE_LIMITS.maxFxRateExclusive}.`);
    }
    fxRateToSettlement = input.fxRateToSettlement;
  }
  if (settlementCurrency === currency && fxRateToSettlement !== 1) {
    invalid('fxRateToSettlement must be 1 when currencies match.');
  }

  if (!Array.isArray(input.participants)) invalid('participants must be an array.');
  if (
    input.participants.length < SPLIT_EXPENSE_LIMITS.minParticipants ||
    input.participants.length > SPLIT_EXPENSE_LIMITS.maxParticipants
  ) {
    invalid(
      `participants must contain ${SPLIT_EXPENSE_LIMITS.minParticipants}–${SPLIT_EXPENSE_LIMITS.maxParticipants} users.`
    );
  }
  const participants = input.participants.map((uid, index) =>
    boundedId(uid, `participants[${index}]`)
  );
  if (new Set(participants).size !== participants.length) {
    invalid('participants must be unique.');
  }

  const paidBy = boundedId(input.paidBy, 'paidBy');
  if (!participants.includes(paidBy)) invalid('paidBy must be a participant.');

  const createdBy = boundedId(input.createdBy, 'createdBy');
  if (createdBy !== authenticatedUid) forbidden('createdBy must match the authenticated user.');

  let groupId: string | undefined;
  if (input.groupId !== undefined && input.groupId !== null && input.groupId !== '') {
    groupId = boundedId(input.groupId, 'groupId');
  }

  let createdAtMillis: number | undefined;
  if (input.createdAtMillis !== undefined) {
    if (operation !== 'create') {
      invalid('createdAtMillis is only valid when creating an expense.');
    }
    if (
      typeof input.createdAtMillis !== 'number' ||
      !Number.isSafeInteger(input.createdAtMillis) ||
      input.createdAtMillis < 0
    ) {
      invalid('createdAtMillis must be a nonnegative integer timestamp.');
    }
    createdAtMillis = input.createdAtMillis;
  }

  const rawShares = record(input.splitAmounts, 'splitAmounts');
  const shareKeys = Object.keys(rawShares);
  if (
    shareKeys.length !== participants.length ||
    shareKeys.some((uid) => !participants.includes(uid)) ||
    participants.some((uid) => !Object.prototype.hasOwnProperty.call(rawShares, uid))
  ) {
    invalid('splitAmounts must contain exactly one share for every participant.');
  }

  let shareTotalCents = 0;
  const normalizedShares: Array<[string, number]> = [];
  for (const uid of participants) {
    const cents = exactCents(rawShares[uid], `splitAmounts.${uid}`);
    if (cents < 0) invalid(`splitAmounts.${uid} must be nonnegative.`);
    if (cents > amountCents) invalid(`splitAmounts.${uid} cannot exceed amount.`);
    shareTotalCents += cents;
    normalizedShares.push([uid, cents / 100]);
  }
  if (shareTotalCents !== amountCents) {
    invalid('splitAmounts cent total must equal amount exactly.');
  }

  return {
    userId,
    operation,
    expenseId,
    ...(expectedRevision === undefined ? {} : { expectedRevision }),
    expense: {
      description,
      amount: amountCents / 100,
      currency,
      settlementCurrency,
      fxRateToSettlement,
      paidBy,
      participants,
      splitAmounts: Object.fromEntries(normalizedShares),
      createdBy,
      ...(groupId ? { groupId } : {}),
      ...(createdAtMillis === undefined ? {} : { createdAtMillis }),
    },
  };
}

/// Defense-in-depth for document-trigger consumers. Admin SDK writers bypass
/// Firestore rules, so notifications independently refuse any stored shape
/// that would not pass the authoritative create contract.
export function storedSplitExpensePassesMoneyValidation(value: unknown): boolean {
  try {
    const data = record(value, 'stored expense');
    const createdBy = typeof data.createdBy === 'string' ? data.createdBy : '';
    const expense: Record<string, unknown> = {
      description: data.description,
      amount: data.amount,
      currency: data.currency,
      settlementCurrency: data.settlementCurrency,
      fxRateToSettlement: data.fxRateToSettlement,
      paidBy: data.paidBy,
      participants: data.participants,
      splitAmounts: data.splitAmounts,
      createdBy,
    };
    if (data.groupId !== undefined) expense.groupId = data.groupId;
    validateSplitExpenseWriteRequest(
      {
        userId: createdBy,
        operation: 'create',
        expenseId: 'notification-validation',
        expense,
      },
      createdBy
    );
    return true;
  } catch {
    return false;
  }
}

export function validateSplitExpenseImportRequest(
  value: unknown,
  authenticatedUid: string,
  nowMillis: number = Date.now()
): ValidatedSplitExpenseImportRequest {
  const body = record(value, 'Request body');
  rejectUnknownKeys(body, IMPORT_REQUEST_KEYS, 'Request body');

  const userId = boundedId(body.userId, 'userId');
  if (userId !== authenticatedUid) forbidden('The authenticated user does not match userId.');
  if (!Array.isArray(body.expenses)) invalid('expenses must be an array.');
  if (
    body.expenses.length === 0 ||
    body.expenses.length > SPLIT_EXPENSE_LIMITS.maxImportExpenses
  ) {
    invalid(`expenses must contain 1–${SPLIT_EXPENSE_LIMITS.maxImportExpenses} items.`);
  }
  if (!Number.isSafeInteger(nowMillis) || nowMillis < 0) {
    throw new Error('nowMillis must be a nonnegative safe integer.');
  }

  const seenIds = new Set<string>();
  const expenses = body.expenses.map((rawItem, index) => {
    const item = record(rawItem, `expenses[${index}]`);
    rejectUnknownKeys(item, IMPORT_ITEM_KEYS, `expenses[${index}]`);
    const parsed = validateSplitExpenseWriteRequest(
      {
        userId,
        operation: 'create',
        expenseId: item.expenseId,
        expense: item.expense,
      },
      authenticatedUid
    );
    if (seenIds.has(parsed.expenseId)) {
      invalid(`expenses contains duplicate expenseId "${parsed.expenseId}".`);
    }
    seenIds.add(parsed.expenseId);

    const createdAtMillis = parsed.expense.createdAtMillis;
    if (createdAtMillis === undefined) {
      invalid(`expenses[${index}].expense.createdAtMillis is required.`);
    }
    if (createdAtMillis > nowMillis + SPLIT_EXPENSE_LIMITS.maxImportFutureSkewMillis) {
      invalid(`expenses[${index}].expense.createdAtMillis is too far in the future.`);
    }

    return {
      expenseId: parsed.expenseId,
      expense: parsed.expense as ValidatedSplitExpense & { createdAtMillis: number },
    };
  });

  return { userId, expenses };
}

export function validateSplitExpenseAuthorization(
  expense: ValidatedSplitExpense,
  authenticatedUid: string,
  context: SplitExpenseAuthorizationContext
): void {
  if (expense.createdBy !== authenticatedUid) {
    forbidden('Only the expense creator can write this expense.');
  }

  if (context.kind === 'group') {
    if (!expense.groupId) invalid('A group authorization context requires groupId.');
    if (!context.exists) {
      throw new SplitExpenseWriteError('NOT_FOUND', 'The Split group no longer exists.', 404);
    }
    if (!context.isOpen) forbidden('This Split group is closed.');
    const roster = new Set(context.memberUids);
    if (!roster.has(authenticatedUid)) forbidden('Only group members can add or edit expenses.');
    if (expense.participants.some((uid) => !roster.has(uid))) {
      forbidden('Every participant must belong to the Split group.');
    }
    return;
  }

  if (expense.groupId) invalid('An ad-hoc authorization context cannot include groupId.');
  if (!expense.participants.includes(authenticatedUid)) {
    forbidden('The creator must participate in an ad-hoc expense.');
  }
  const unconsented = expense.participants.find(
    (uid) => uid !== authenticatedUid && !context.acceptedFriendUids.has(uid)
  );
  if (unconsented) forbidden('Every participant must be an accepted friend of the creator.');
}

function optionalString(value: unknown): string | undefined {
  return typeof value === 'string' && value.length > 0 ? value : undefined;
}

/** Semantic comparison used only to recognize a lost-response create retry. */
export function storedExpenseMatches(
  stored: Record<string, unknown>,
  requested: ValidatedSplitExpense
): boolean {
  try {
    const storedAmount = exactCents(stored.amount, 'stored amount') / 100;
    const storedCurrency = currencyCode(stored.currency, 'stored currency');
    const storedSettlement =
      stored.settlementCurrency === undefined
        ? storedCurrency
        : currencyCode(stored.settlementCurrency, 'stored settlementCurrency');
    const storedRate = stored.fxRateToSettlement === undefined ? 1 : stored.fxRateToSettlement;
    if (typeof storedRate !== 'number' || !Number.isFinite(storedRate)) return false;

    const storedParticipants = Array.isArray(stored.participants)
      ? stored.participants.filter((uid): uid is string => typeof uid === 'string')
      : [];
    const shares = record(stored.splitAmounts, 'stored splitAmounts');
    const sameParticipants =
      storedParticipants.length === requested.participants.length &&
      new Set(storedParticipants).size === storedParticipants.length &&
      requested.participants.every((uid) => storedParticipants.includes(uid));
    const sameShares =
      Object.keys(shares).length === requested.participants.length &&
      requested.participants.every((uid) => {
        try {
          return exactCents(shares[uid], `stored share ${uid}`) === exactCents(requested.splitAmounts[uid], `requested share ${uid}`);
        } catch {
          return false;
        }
      });

    return (
      stored.description === requested.description &&
      storedAmount === requested.amount &&
      storedCurrency === requested.currency &&
      storedSettlement === requested.settlementCurrency &&
      storedRate === requested.fxRateToSettlement &&
      stored.paidBy === requested.paidBy &&
      stored.createdBy === requested.createdBy &&
      optionalString(stored.groupId) === requested.groupId &&
      (requested.createdAtMillis === undefined ||
        (typeof (stored.createdAt as { toMillis?: () => number } | undefined)?.toMillis === 'function' &&
          (stored.createdAt as { toMillis: () => number }).toMillis() === requested.createdAtMillis)) &&
      sameParticipants &&
      sameShares
    );
  } catch {
    return false;
  }
}

function normalizedStoredGroupId(value: unknown): string | undefined {
  return typeof value === 'string' && value.length > 0 ? value : undefined;
}

function storedRevision(data: Record<string, unknown>, allowLegacy: boolean): number {
  if (data.revision === undefined && allowLegacy) return 0;
  if (
    typeof data.revision !== 'number' ||
    !Number.isSafeInteger(data.revision) ||
    data.revision < 0
  ) {
    throw new SplitExpenseWriteError(
      'DOCUMENT_CONFLICT',
      'The stored expense has an invalid revision.',
      409
    );
  }
  return data.revision;
}

/** Validate an existing document as the same lost-response create retry. */
export function idempotentCreateRevision(
  stored: Record<string, unknown>,
  requested: ValidatedSplitExpense,
  authenticatedUid: string
): number {
  const revision = storedRevision(stored, false);
  if (
    revision < 1 ||
    stored.createdBy !== authenticatedUid ||
    !storedExpenseMatches(stored, requested)
  ) {
    throw new SplitExpenseWriteError(
      'DOCUMENT_CONFLICT',
      'That expense ID is already in use for a different expense.',
      409
    );
  }
  return revision;
}

function timestampMillis(value: unknown): number | undefined {
  if (value instanceof Date) return value.getTime();
  if (typeof value !== 'object' || value === null) return undefined;
  const toMillis = (value as { toMillis?: unknown }).toMillis;
  if (typeof toMillis !== 'function') return undefined;
  try {
    const millis = toMillis.call(value) as unknown;
    return typeof millis === 'number' && Number.isSafeInteger(millis) ? millis : undefined;
  } catch {
    return undefined;
  }
}

/** Idempotent import retries must match both content and historical time. */
export function idempotentImportRevision(
  stored: Record<string, unknown>,
  requested: ValidatedSplitExpenseImportItem,
  authenticatedUid: string
): number {
  const revision = idempotentCreateRevision(stored, requested.expense, authenticatedUid);
  if (timestampMillis(stored.createdAt) !== requested.expense.createdAtMillis) {
    throw new SplitExpenseWriteError(
      'DOCUMENT_CONFLICT',
      'That expense ID is already in use with a different creation time.',
      409
    );
  }
  return revision;
}

/** Enforce update ownership, immutable group scope and optimistic revision. */
export function nextSplitExpenseRevision(
  stored: Record<string, unknown>,
  requested: ValidatedSplitExpense,
  authenticatedUid: string,
  expectedRevision: number
): number {
  if (stored.createdBy !== authenticatedUid || requested.createdBy !== stored.createdBy) {
    forbidden('Only the original creator can edit this expense.');
  }
  if (normalizedStoredGroupId(stored.groupId) !== requested.groupId) {
    throw new SplitExpenseWriteError(
      'DOCUMENT_CONFLICT',
      'An expense cannot move into or out of a Split group.',
      409
    );
  }

  const revision = storedRevision(stored, true);
  if (expectedRevision !== revision) {
    throw new SplitExpenseWriteError(
      'REVISION_CONFLICT',
      'This expense changed on another device. Refresh and try again.',
      409,
      revision
    );
  }
  if (revision >= Number.MAX_SAFE_INTEGER) {
    throw new SplitExpenseWriteError(
      'DOCUMENT_CONFLICT',
      'The stored expense revision cannot be incremented safely.',
      409
    );
  }
  return revision + 1;
}
