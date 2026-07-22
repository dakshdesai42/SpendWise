// safeError — log-safe error summaries.
//
// NEVER log a raw provider error object. A Plaid/Axios error carries
// `.config` (the outgoing request), and that request body includes our
// `client_id` + `secret`, plus `access_token` on token calls. `console.error`
// serializes the whole thing, leaking those credentials to Cloud Logging /
// any log sink. This reduces any error to a short, non-sensitive summary:
// HTTP status + Plaid's own error_code/error_type + a plain message —
// enough to debug, nothing to steal.

interface AxiosLikeError {
  response?: {
    status?: number;
    data?: {
      error_code?: string;
      error_type?: string;
      request_id?: string;
    };
  };
  message?: string;
}

const SENSITIVE_KEY = /(secret|access[_-]?token|public[_-]?token|client[_-]?id|authorization|password|api[_-]?key)/i;

/**
 * A one-line, credential-free summary of any error, safe to log.
 * Only allow-listed fields are ever included.
 */
export function safeError(err: unknown): string {
  if (err && typeof err === 'object') {
    const e = err as AxiosLikeError;
    const parts: string[] = [];

    const status = e.response?.status;
    if (typeof status === 'number') parts.push(`status=${status}`);

    const data = e.response?.data;
    if (data?.error_code) parts.push(`plaid_code=${data.error_code}`);
    if (data?.error_type) parts.push(`plaid_type=${data.error_type}`);
    if (data?.request_id) parts.push(`request_id=${data.request_id}`);

    // A plain message is fine ONLY if it doesn't itself contain a secret token.
    if (typeof e.message === 'string' && !SENSITIVE_KEY.test(e.message)) {
      parts.push(`message=${e.message.slice(0, 200)}`);
    }

    return parts.length > 0 ? parts.join(' ') : 'unknown_error';
  }

  if (err instanceof Error) {
    return SENSITIVE_KEY.test(err.message) ? 'redacted_error' : err.message.slice(0, 200);
  }

  return 'unknown_error';
}
