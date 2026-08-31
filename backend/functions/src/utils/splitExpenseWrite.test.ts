import {
  SplitExpenseAuthorizationContext,
  SplitExpenseWriteError,
  idempotentCreateRevision,
  idempotentImportRevision,
  nextSplitExpenseRevision,
  storedSplitExpensePassesMoneyValidation,
  storedExpenseMatches,
  validateSplitExpenseAuthorization,
  validateSplitExpenseImportRequest,
  validateSplitExpenseWriteRequest,
} from './splitExpenseWrite';

const ALICE = 'alice';
const BOB = 'bob';
const CAROL = 'carol';

let checks = 0;
let failures = 0;

function check(name: string, condition: boolean): void {
  checks += 1;
  if (condition) {
    console.log(`  ok    ${name}`);
  } else {
    failures += 1;
    console.error(`  FAIL  ${name}`);
  }
}

function body(): Record<string, unknown> {
  return {
    userId: ALICE,
    operation: 'create',
    expenseId: 'expense-1',
    expense: {
      description: 'Dinner',
      amount: 40,
      currency: 'usd',
      settlementCurrency: 'USD',
      fxRateToSettlement: 1,
      paidBy: ALICE,
      participants: [ALICE, BOB],
      splitAmounts: { [ALICE]: 20, [BOB]: 20 },
      createdBy: ALICE,
    },
  };
}

function copyBody(): Record<string, unknown> {
  return JSON.parse(JSON.stringify(body())) as Record<string, unknown>;
}

function expense(value: Record<string, unknown>): Record<string, unknown> {
  return value.expense as Record<string, unknown>;
}

function importRequest(count: number = 2): Record<string, unknown> {
  return {
    userId: ALICE,
    expenses: Array.from({ length: count }, (_, index) => {
      const create = copyBody();
      const payload = expense(create);
      payload.createdAtMillis = 1_700_000_000_000 + index;
      return {
        expenseId: `import-${index}`,
        expense: payload,
      };
    }),
  };
}

function expectWriteError(
  name: string,
  mutate: (value: Record<string, unknown>) => void,
  expectedCode: SplitExpenseWriteError['code'] = 'INVALID_ARGUMENT'
): void {
  const value = copyBody();
  mutate(value);
  try {
    validateSplitExpenseWriteRequest(value, ALICE);
    check(name, false);
  } catch (error) {
    check(name, error instanceof SplitExpenseWriteError && error.code === expectedCode);
  }
}

function expectAuthorizationError(
  name: string,
  context: SplitExpenseAuthorizationContext,
  mutate?: (value: ReturnType<typeof validateSplitExpenseWriteRequest>['expense']) => void,
  expectedCode: SplitExpenseWriteError['code'] = 'FORBIDDEN'
): void {
  const parsed = validateSplitExpenseWriteRequest(body(), ALICE).expense;
  mutate?.(parsed);
  try {
    validateSplitExpenseAuthorization(parsed, ALICE, context);
    check(name, false);
  } catch (error) {
    check(name, error instanceof SplitExpenseWriteError && error.code === expectedCode);
  }
}

console.log('\nsplit expense request validation');
{
  const parsed = validateSplitExpenseWriteRequest(body(), ALICE);
  check('accepts a valid create', parsed.operation === 'create');
  check('normalizes currency', parsed.expense.currency === 'USD');
  check('normalizes exact cents', parsed.expense.splitAmounts[ALICE] === 20);

  const historicalCreate = copyBody();
  expense(historicalCreate).createdAtMillis = 1_700_000_000_000;
  check(
    'accepts a stable historical timestamp on create',
    validateSplitExpenseWriteRequest(historicalCreate, ALICE).expense.createdAtMillis === 1_700_000_000_000
  );

  const crossCurrency = copyBody();
  expense(crossCurrency).currency = 'EUR';
  expense(crossCurrency).settlementCurrency = 'USD';
  expense(crossCurrency).fxRateToSettlement = 1.08;
  check(
    'accepts a bounded frozen cross-currency rate',
    validateSplitExpenseWriteRequest(crossCurrency, ALICE).expense.fxRateToSettlement === 1.08
  );

  const update = copyBody();
  update.operation = 'update';
  update.expectedRevision = 0;
  check(
    'accepts revision zero for a legacy-document update',
    validateSplitExpenseWriteRequest(update, ALICE).expectedRevision === 0
  );
}

console.log('\nnotification validation boundary');
{
  const valid = expense(body());
  check('allows notifications for a valid stored money vector', storedSplitExpensePassesMoneyValidation(valid));
  check(
    'suppresses notifications when shares do not reconcile',
    !storedSplitExpensePassesMoneyValidation({
      ...valid,
      splitAmounts: { [ALICE]: 10, [BOB]: 10 },
    })
  );
}

console.log('\namount, text, and currency bounds');
for (const [name, value] of [
  ['rejects zero amount', 0],
  ['rejects negative amount', -1],
  ['rejects amount ceiling', 1_000_000_000],
  ['rejects non-cent amount', 1.001],
  ['rejects NaN amount', Number.NaN],
  ['rejects infinite amount', Number.POSITIVE_INFINITY],
] as const) {
  expectWriteError(name, (request) => {
    expense(request).amount = value;
  });
}
expectWriteError('rejects blank description', (request) => {
  expense(request).description = '   ';
});
expectWriteError('rejects overlong description', (request) => {
  expense(request).description = 'x'.repeat(121);
});
expectWriteError('rejects blank currency', (request) => {
  expense(request).currency = '';
});
expectWriteError('rejects overlong currency', (request) => {
  expense(request).currency = 'X'.repeat(13);
});
expectWriteError('rejects malformed currency', (request) => {
  expense(request).currency = 'US D';
});

console.log('\nparticipants, payer, and creator');
expectWriteError('rejects one participant', (request) => {
  expense(request).participants = [ALICE];
  expense(request).splitAmounts = { [ALICE]: 40 };
});
expectWriteError('rejects eleven participants', (request) => {
  const participants = Array.from({ length: 11 }, (_, index) => `u${index}`);
  expense(request).participants = participants;
  expense(request).paidBy = participants[0];
  expense(request).splitAmounts = Object.fromEntries(
    participants.map((uid, index) => [uid, index === 0 ? 30 : 1])
  );
});
expectWriteError('rejects duplicate participants', (request) => {
  expense(request).participants = [ALICE, BOB, BOB];
});
expectWriteError('rejects an empty participant id', (request) => {
  expense(request).participants = [ALICE, ''];
  expense(request).splitAmounts = { [ALICE]: 20, '': 20 };
});
expectWriteError('rejects payer outside participants', (request) => {
  expense(request).paidBy = CAROL;
});
expectWriteError(
  'rejects a forged creator',
  (request) => {
    expense(request).createdBy = CAROL;
  },
  'FORBIDDEN'
);
expectWriteError(
  'rejects a mismatched body user',
  (request) => {
    request.userId = CAROL;
  },
  'FORBIDDEN'
);

console.log('\nshare-vector exactness');
expectWriteError('rejects a missing share key', (request) => {
  expense(request).splitAmounts = { [ALICE]: 40 };
});
expectWriteError('rejects an extra share key', (request) => {
  expense(request).splitAmounts = { [ALICE]: 20, [BOB]: 10, [CAROL]: 10 };
});
expectWriteError('rejects a negative share', (request) => {
  expense(request).splitAmounts = { [ALICE]: 41, [BOB]: -1 };
});
expectWriteError('rejects an individual share above the amount', (request) => {
  expense(request).splitAmounts = { [ALICE]: 40.01, [BOB]: 0 };
});
expectWriteError('rejects a fractional-cent share', (request) => {
  expense(request).splitAmounts = { [ALICE]: 20.001, [BOB]: 19.999 };
});
expectWriteError('rejects a one-cent-short total', (request) => {
  expense(request).splitAmounts = { [ALICE]: 20, [BOB]: 19.99 };
});
expectWriteError('rejects a non-finite share', (request) => {
  expense(request).splitAmounts = { [ALICE]: Number.NaN, [BOB]: 40 };
});

console.log('\nfrozen FX validation');
expectWriteError('requires FX when currencies differ', (request) => {
  expense(request).currency = 'EUR';
  expense(request).settlementCurrency = 'USD';
  delete expense(request).fxRateToSettlement;
});
for (const [name, value] of [
  ['rejects zero FX', 0],
  ['rejects negative FX', -1],
  ['rejects non-finite FX', Number.POSITIVE_INFINITY],
  ['rejects FX ceiling', 100_000],
] as const) {
  expectWriteError(name, (request) => {
    expense(request).currency = 'EUR';
    expense(request).settlementCurrency = 'USD';
    expense(request).fxRateToSettlement = value;
  });
}
expectWriteError('requires unit FX for matching currencies', (request) => {
  expense(request).fxRateToSettlement = 2;
});

console.log('\nclosed request shape and revisions');
expectWriteError('rejects unknown request fields', (request) => {
  request.admin = true;
});
expectWriteError('rejects unknown expense fields', (request) => {
  expense(request).integrityFlagged = false;
});
expectWriteError('rejects expectedRevision on create', (request) => {
  request.expectedRevision = 1;
});
expectWriteError('requires expectedRevision on update', (request) => {
  request.operation = 'update';
});
expectWriteError('rejects fractional expectedRevision', (request) => {
  request.operation = 'update';
  request.expectedRevision = 1.5;
});
expectWriteError('rejects a historical timestamp on update', (request) => {
  request.operation = 'update';
  request.expectedRevision = 0;
  expense(request).createdAtMillis = 1_700_000_000_000;
});
expectWriteError('rejects a fractional historical timestamp', (request) => {
  expense(request).createdAtMillis = 1.5;
});

console.log('\nrelationship authorization');
{
  const adHoc = validateSplitExpenseWriteRequest(body(), ALICE).expense;
  validateSplitExpenseAuthorization(adHoc, ALICE, {
    kind: 'adHoc',
    acceptedFriendUids: new Set([BOB]),
  });
  check('accepts consented ad-hoc participants', true);
}
expectAuthorizationError('rejects an unconsented ad-hoc participant', {
  kind: 'adHoc',
  acceptedFriendUids: new Set(),
});
expectAuthorizationError(
  'requires the creator on an ad-hoc bill',
  { kind: 'adHoc', acceptedFriendUids: new Set([BOB, CAROL]) },
  (value) => {
    value.participants = [BOB, CAROL];
    value.paidBy = BOB;
    value.splitAmounts = { [BOB]: 20, [CAROL]: 20 };
  }
);

const validGroupContext: SplitExpenseAuthorizationContext = {
  kind: 'group',
  exists: true,
  isOpen: true,
  memberUids: [ALICE, BOB, CAROL],
};
{
  const groupBody = body();
  expense(groupBody).groupId = 'group-1';
  const groupExpense = validateSplitExpenseWriteRequest(groupBody, ALICE).expense;
  validateSplitExpenseAuthorization(groupExpense, ALICE, validGroupContext);
  check('accepts an open group roster', true);
}
expectAuthorizationError(
  'rejects a missing group',
  { kind: 'group', exists: false, isOpen: false, memberUids: [] },
  (value) => {
    value.groupId = 'group-1';
  },
  'NOT_FOUND'
);
expectAuthorizationError(
  'rejects a closed group',
  { ...validGroupContext, isOpen: false },
  (value) => {
    value.groupId = 'group-1';
  }
);
expectAuthorizationError(
  'rejects a creator outside the group roster',
  { ...validGroupContext, memberUids: [BOB, CAROL] },
  (value) => {
    value.groupId = 'group-1';
  }
);
expectAuthorizationError(
  'rejects participants outside the group roster',
  { ...validGroupContext, memberUids: [ALICE] },
  (value) => {
    value.groupId = 'group-1';
  }
);

console.log('\nidempotent-create comparison');
{
  const parsed = validateSplitExpenseWriteRequest(body(), ALICE).expense;
  const stored = {
    ...parsed,
    participants: [BOB, ALICE],
    revision: 1,
  };
  check('matches the same semantic expense regardless of participant order', storedExpenseMatches(stored, parsed));
  check('does not match a document with a different amount', !storedExpenseMatches({ ...stored, amount: 41 }, parsed));
  check('does not match malformed stored shares', !storedExpenseMatches({ ...stored, splitAmounts: null }, parsed));
  check('returns the original revision for a retry', idempotentCreateRevision(stored, parsed, ALICE) === 1);
  try {
    idempotentCreateRevision({ ...stored, description: 'Collision' }, parsed, ALICE);
    check('rejects an ID collision with different content', false);
  } catch (error) {
    check(
      'rejects an ID collision with different content',
      error instanceof SplitExpenseWriteError && error.code === 'DOCUMENT_CONFLICT'
    );
  }
}

console.log('\nupdate ownership, scope, and revision');
{
  const parsed = validateSplitExpenseWriteRequest(body(), ALICE).expense;
  const stored = { ...parsed, revision: 4, createdAt: new Date() };
  check('increments an exact expected revision', nextSplitExpenseRevision(stored, parsed, ALICE, 4) === 5);
  check(
    'upgrades a legacy revision zero to one',
    nextSplitExpenseRevision(({ ...stored, revision: undefined }), parsed, ALICE, 0) === 1
  );
  for (const [name, changedStored, expected, code] of [
    ['rejects stale expected revision', stored, 3, 'REVISION_CONFLICT'],
    ['rejects immutable creator changes', { ...stored, createdBy: BOB }, 4, 'FORBIDDEN'],
    ['rejects immutable scope changes', { ...stored, groupId: 'group-1' }, 4, 'DOCUMENT_CONFLICT'],
    [
      'rejects a revision that cannot increment safely',
      { ...stored, revision: Number.MAX_SAFE_INTEGER },
      Number.MAX_SAFE_INTEGER,
      'DOCUMENT_CONFLICT',
    ],
  ] as const) {
    try {
      nextSplitExpenseRevision(changedStored, parsed, ALICE, expected);
      check(name, false);
    } catch (error) {
      check(name, error instanceof SplitExpenseWriteError && error.code === code);
    }
  }
}

console.log('\nhistory-import request validation');
{
  const parsed = validateSplitExpenseImportRequest(
    importRequest(),
    ALICE,
    1_700_000_100_000
  );
  check('accepts complete historical creates', parsed.expenses.length === 2);
  check(
    'preserves each historical millisecond timestamp',
    parsed.expenses[1].expense.createdAtMillis === 1_700_000_000_001
  );
  check(
    'accepts the full 400-item atomic batch limit',
    validateSplitExpenseImportRequest(importRequest(400), ALICE, 1_700_000_100_000)
      .expenses.length === 400
  );
}

function expectImportError(
  name: string,
  mutate: (value: Record<string, unknown>) => void,
  expectedCode: SplitExpenseWriteError['code'] = 'INVALID_ARGUMENT'
): void {
  const value = importRequest();
  mutate(value);
  try {
    validateSplitExpenseImportRequest(value, ALICE, 1_700_000_100_000);
    check(name, false);
  } catch (error) {
    check(name, error instanceof SplitExpenseWriteError && error.code === expectedCode);
  }
}

expectImportError('rejects an empty import', (request) => {
  request.expenses = [];
});
expectImportError('rejects more than 400 items', (request) => {
  request.expenses = (importRequest(401).expenses as unknown[]);
});
expectImportError('rejects duplicate document IDs', (request) => {
  const items = request.expenses as Array<Record<string, unknown>>;
  items[1].expenseId = items[0].expenseId;
});
expectImportError('requires a historical timestamp on every item', (request) => {
  const item = (request.expenses as Array<Record<string, unknown>>)[1];
  delete (item.expense as Record<string, unknown>).createdAtMillis;
});
expectImportError('rejects a timestamp too far in the future', (request) => {
  const item = (request.expenses as Array<Record<string, unknown>>)[1];
  (item.expense as Record<string, unknown>).createdAtMillis = 1_700_001_000_001;
});
expectImportError('rejects one malformed expense before any route write', (request) => {
  const item = (request.expenses as Array<Record<string, unknown>>)[1];
  (item.expense as Record<string, unknown>).splitAmounts = { [ALICE]: 20, [BOB]: 19 };
});
expectImportError(
  'authenticates the import owner',
  (request) => {
    request.userId = CAROL;
  },
  'FORBIDDEN'
);

console.log('\nhistory-import idempotence');
{
  const item = validateSplitExpenseImportRequest(
    importRequest(1),
    ALICE,
    1_700_000_100_000
  ).expenses[0];
  const { createdAtMillis, ...storedExpense } = item.expense;
  const stored = {
    ...storedExpense,
    createdAt: { toMillis: () => createdAtMillis },
    revision: 1,
  };
  check(
    'accepts an exact imported-document retry',
    idempotentImportRevision(stored, item, ALICE) === 1
  );
  try {
    idempotentImportRevision(
      { ...stored, createdAt: { toMillis: () => createdAtMillis + 1 } },
      item,
      ALICE
    );
    check('rejects an ID retry with a different historical time', false);
  } catch (error) {
    check(
      'rejects an ID retry with a different historical time',
      error instanceof SplitExpenseWriteError && error.code === 'DOCUMENT_CONFLICT'
    );
  }
}

console.log(`\n${failures === 0 ? 'PASS' : 'FAIL'} — ${checks - failures}/${checks} checks passed\n`);
process.exit(failures === 0 ? 0 : 1);
