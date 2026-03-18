import { auth } from './firebase';

export type SupportRequestPayload = {
  email: string;
  category: string;
  message: string;
  appVersion?: string;
  userId?: string;
  platform?: string;
};

type SupportRequestResponse = {
  ok: boolean;
  requestId: string;
};

function getFunctionsApiBaseUrl(): string {
  const explicit = (import.meta.env.VITE_SUPPORT_API_BASE_URL as string | undefined)?.trim();
  if (explicit) {
    return explicit.replace(/\/+$/, '');
  }

  const projectId = (import.meta.env.VITE_FIREBASE_PROJECT_ID as string | undefined)?.trim();
  if (!projectId) {
    throw new Error('Support API is not configured. Set VITE_SUPPORT_API_BASE_URL or VITE_FIREBASE_PROJECT_ID.');
  }

  return `https://us-central1-${projectId}.cloudfunctions.net/api`;
}

function parseApiError(payload: unknown, fallback: string): string {
  if (typeof payload === 'object' && payload !== null) {
    const typed = payload as { error?: unknown; message?: unknown };
    if (typeof typed.error === 'string' && typed.error.trim()) return typed.error;
    if (typeof typed.message === 'string' && typed.message.trim()) return typed.message;
  }
  return fallback;
}

export function currentSupportIdentity(): { email?: string; userId?: string } {
  const user = auth?.currentUser;
  return {
    email: user?.email ?? undefined,
    userId: user?.uid ?? undefined,
  };
}

export function detectSupportPlatform(): string {
  const platform = navigator.userAgent.toLowerCase();
  if (platform.includes('iphone') || platform.includes('ipad') || platform.includes('ios')) {
    return 'ios';
  }
  if (platform.includes('android')) {
    return 'android';
  }
  if (platform.includes('mac os')) {
    return 'mac';
  }
  if (platform.includes('windows')) {
    return 'windows';
  }
  return 'web';
}

export async function submitSupportRequest(payload: SupportRequestPayload): Promise<SupportRequestResponse> {
  const response = await fetch(`${getFunctionsApiBaseUrl()}/support/request`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(payload),
  });

  const contentType = response.headers.get('content-type') || '';
  const parsed = contentType.includes('application/json')
    ? await response.json()
    : await response.text();

  if (!response.ok) {
    throw new Error(parseApiError(parsed, `Support request failed (${response.status})`));
  }

  return parsed as SupportRequestResponse;
}
