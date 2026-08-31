import { Request, Response, NextFunction } from 'express';
import { safeError } from '../utils/safeError';

/**
 * Centralized Express error handler.
 * All error responses include { error: "..." } to match the frontend's parseApiError().
 */
export function errorHandler(
  err: Error,
  _req: Request,
  res: Response,
  _next: NextFunction
): void {
  // Scrubbed: a Plaid/Axios error reaching here still carries request
  // config with our client_id + secret. Never log the raw object.
  console.error('Unhandled error:', safeError(err));

  // Provider (Plaid/Axios) errors surface as 502, everything else 500 — but
  // the RESPONSE body is always generic. Raw provider messages can leak
  // internal endpoints, config hints, and error codes that help map the
  // backend, so the detail stays in the logs (via safeError) and never on the
  // wire. `safeError` already summarizes it for us.
  const isUpstream =
    typeof (err as unknown as Record<string, unknown>).response === 'object' &&
    (err as unknown as Record<string, unknown>).response !== null;

  if (isUpstream) {
    res.status(502).json({ error: 'A required service is temporarily unavailable. Please try again.' });
    return;
  }

  res.status(500).json({ error: 'Something went wrong. Please try again.' });
}
