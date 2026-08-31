import { Configuration, PlaidApi, PlaidEnvironments } from 'plaid';

let cachedClient: PlaidApi | null = null;

export type PlaidEnvironment = 'sandbox' | 'development' | 'production';

export function getPlaidEnvironment(): PlaidEnvironment {
  const value = (process.env.PLAID_ENV || 'sandbox').trim().toLowerCase();
  if (value === 'sandbox' || value === 'development' || value === 'production') {
    return value;
  }

  // Never silently fall back to Sandbox. A typo during a production rollout
  // would otherwise make real institutions disappear while appearing healthy.
  throw new Error(
    `Unsupported PLAID_ENV "${value}". Expected sandbox, development, or production.`
  );
}

export function getPlaidClient(): PlaidApi {
  if (cachedClient) return cachedClient;

  const clientId = process.env.PLAID_CLIENT_ID;
  const secret = process.env.PLAID_SECRET;
  const env = getPlaidEnvironment();

  if (!clientId || !secret) {
    throw new Error('PLAID_CLIENT_ID and PLAID_SECRET must be configured');
  }

  const configuration = new Configuration({
    basePath: PlaidEnvironments[env],
    baseOptions: {
      headers: {
        'PLAID-CLIENT-ID': clientId,
        'PLAID-SECRET': secret,
      },
    },
  });

  cachedClient = new PlaidApi(configuration);
  return cachedClient;
}
