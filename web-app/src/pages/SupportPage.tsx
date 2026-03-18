import { useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { HiChatBubbleLeftRight, HiDevicePhoneMobile, HiQuestionMarkCircle } from 'react-icons/hi2';
import GlassCard from '../components/ui/GlassCard';
import Button from '../components/ui/Button';
import Input from '../components/ui/Input';
import Select from '../components/ui/Select';
import {
  currentSupportIdentity,
  detectSupportPlatform,
  submitSupportRequest,
} from '../services/support';

const categoryOptions = [
  { value: 'notifications', label: 'Notifications' },
  { value: 'account', label: 'Account and sign-in' },
  { value: 'profile', label: 'Profile or settings' },
  { value: 'budgeting', label: 'Budget, bills, or goals' },
  { value: 'data', label: 'Activity or transaction data' },
  { value: 'bug', label: 'Bug report' },
  { value: 'other', label: 'Other' },
];

const faqs = [
  {
    title: 'Notifications are not arriving',
    body:
      'Open Settings in SpendWise and confirm the relevant reminder toggles are enabled. Then check iPhone Settings for notification permission and make sure you are signed in on the device you expect to receive alerts on.',
  },
  {
    title: 'My profile photo is not updating',
    body:
      'Try reopening the app after the upload completes. If it still does not update, submit a support request and mention whether the photo fails immediately or appears with a delay.',
  },
  {
    title: 'My bills, budget, or goals look out of sync',
    body:
      'Use Refresh Data in Settings first. If the issue persists, describe which screen is stale and what you expected to see so it can be investigated quickly.',
  },
];

function Banner({
  tone,
  message,
}: {
  tone: 'success' | 'error';
  message: string;
}) {
  const styles =
    tone === 'success'
      ? 'border-accent-tertiary/30 bg-accent-tertiary/10 text-accent-tertiary'
      : 'border-danger/30 bg-danger/10 text-danger';

  return (
    <div className={`rounded-2xl border px-4 py-3 text-sm ${styles}`}>
      {message}
    </div>
  );
}

export default function SupportPage() {
  const identity = useMemo(() => currentSupportIdentity(), []);
  const [form, setForm] = useState({
    email: identity.email ?? '',
    category: 'other',
    message: '',
    appVersion: '',
    userId: identity.userId ?? '',
  });
  const [submitting, setSubmitting] = useState(false);
  const [feedback, setFeedback] = useState<{ tone: 'success' | 'error'; message: string } | null>(
    null
  );

  function update(field: keyof typeof form, value: string) {
    setForm((prev) => ({ ...prev, [field]: value }));
  }

  async function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    setFeedback(null);

    if (!form.email.trim()) {
      setFeedback({ tone: 'error', message: 'Enter an email address so we can identify your request.' });
      return;
    }

    if (form.message.trim().length < 10) {
      setFeedback({
        tone: 'error',
        message: 'Add a little more detail so we can understand the issue.',
      });
      return;
    }

    setSubmitting(true);
    try {
      await submitSupportRequest({
        email: form.email.trim(),
        category: form.category,
        message: form.message.trim(),
        appVersion: form.appVersion.trim() || undefined,
        userId: form.userId.trim() || undefined,
        platform: detectSupportPlatform(),
      });
      setFeedback({
        tone: 'success',
        message: 'Support request sent. We review new requests on a best-effort basis, usually within 3 business days.',
      });
      setForm((prev) => ({
        ...prev,
        category: 'other',
        message: '',
      }));
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Could not send support request.';
      setFeedback({
        tone: 'error',
        message: `${message} If this keeps happening, refresh the page and try again when you have a stable connection.`,
      });
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div
      className="min-h-screen bg-bg-primary text-text-primary"
      style={{
        paddingTop: 'max(2rem, var(--safe-area-top))',
        paddingBottom: 'max(2rem, var(--safe-area-bottom))',
      }}
    >
      <div className="fixed inset-0 overflow-hidden pointer-events-none">
        <div className="absolute top-20 right-10 h-72 w-72 rounded-full bg-accent-primary/10 blur-3xl" />
        <div className="absolute bottom-20 left-10 h-72 w-72 rounded-full bg-accent-tertiary/10 blur-3xl" />
      </div>

      <main className="relative z-10 mx-auto flex w-full max-w-5xl flex-col gap-6 px-4 md:px-6">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <p className="text-xs font-semibold uppercase tracking-[0.24em] text-text-tertiary">
              SpendWise Support
            </p>
            <h1 className="mt-2 text-3xl font-semibold tracking-tight text-text-primary md:text-4xl">
              Help and contact support
            </h1>
            <p className="mt-3 max-w-2xl text-sm leading-7 text-text-secondary">
              Use the tips below for common issues or send a support request if you need help with
              notifications, account access, profile changes, or your financial data.
            </p>
          </div>

          <Link
            to="/login"
            className="rounded-full border border-white/10 bg-white/[0.04] px-4 py-2 text-sm font-medium text-text-secondary transition hover:border-white/20 hover:text-text-primary"
          >
            Back to SpendWise
          </Link>
        </div>

        <div className="grid gap-6 lg:grid-cols-[1.05fr_0.95fr]">
          <GlassCard animate={false} className="space-y-6 p-6 md:p-8">
            <div className="space-y-2">
              <h2 className="text-xl font-semibold text-text-primary">Send a support request</h2>
              <p className="text-sm leading-7 text-text-secondary">
                Include enough detail for us to reproduce the issue. We review new requests on a
                best-effort basis, usually within 3 business days.
              </p>
            </div>

            {feedback ? <Banner tone={feedback.tone} message={feedback.message} /> : null}

            <form onSubmit={handleSubmit} className="space-y-4">
              <Input
                label="Email"
                type="email"
                placeholder="you@example.com"
                value={form.email}
                onChange={(event) => update('email', event.target.value)}
              />

              <Select
                label="Issue category"
                value={form.category}
                onChange={(event) => update('category', event.target.value)}
                options={categoryOptions}
              />

              <div className="space-y-2">
                <label className="block text-sm font-semibold tracking-wide text-text-secondary">
                  What happened?
                </label>
                <textarea
                  value={form.message}
                  onChange={(event) => update('message', event.target.value)}
                  rows={6}
                  placeholder="Tell us what you expected, what happened instead, and which screen or action you were using."
                  className="w-full rounded-2xl border border-white/[0.10] bg-white/[0.05] px-4 py-3 text-base text-text-primary placeholder:text-text-tertiary/85 transition-all duration-200 focus:border-accent-primary/55 focus:outline-none focus:ring-2 focus:ring-accent-primary/20"
                />
              </div>

              <div className="grid gap-4 md:grid-cols-2">
                <Input
                  label="App version (optional)"
                  placeholder="2.0"
                  value={form.appVersion}
                  onChange={(event) => update('appVersion', event.target.value)}
                />
                <Input
                  label="User ID (optional)"
                  placeholder="Auto-filled if available"
                  value={form.userId}
                  onChange={(event) => update('userId', event.target.value)}
                />
              </div>

              <div className="rounded-2xl border border-white/8 bg-white/[0.03] px-4 py-3 text-sm leading-7 text-text-secondary">
                If the form does not go through, refresh this page and try again once you have a
                stable connection.
              </div>

              <Button type="submit" size="lg" className="w-full" loading={submitting}>
                Send support request
              </Button>
            </form>
          </GlassCard>

          <div className="space-y-6">
            <GlassCard animate={false} className="space-y-4 p-6">
              <div className="flex items-center gap-3">
                <span className="rounded-2xl bg-accent-primary/10 p-3 text-accent-primary">
                  <HiQuestionMarkCircle className="h-5 w-5" />
                </span>
                <div>
                  <h2 className="text-lg font-semibold text-text-primary">Common issues</h2>
                  <p className="text-sm text-text-secondary">Quick checks before you submit a request.</p>
                </div>
              </div>

              <div className="space-y-4">
                {faqs.map((item) => (
                  <div key={item.title} className="rounded-2xl border border-white/8 bg-white/[0.03] p-4">
                    <h3 className="text-sm font-semibold text-text-primary">{item.title}</h3>
                    <p className="mt-2 text-sm leading-7 text-text-secondary">{item.body}</p>
                  </div>
                ))}
              </div>
            </GlassCard>

            <GlassCard animate={false} className="space-y-4 p-6">
              <div className="flex items-center gap-3">
                <span className="rounded-2xl bg-accent-tertiary/10 p-3 text-accent-tertiary">
                  <HiDevicePhoneMobile className="h-5 w-5" />
                </span>
                <div>
                  <h2 className="text-lg font-semibold text-text-primary">Helpful details to include</h2>
                </div>
              </div>
              <ul className="space-y-3 text-sm leading-7 text-text-secondary">
                <li>The screen you were on when the issue happened</li>
                <li>Whether you were signed in, offline, or changing account settings</li>
                <li>Any error message shown in SpendWise</li>
                <li>Whether the issue happens every time or only occasionally</li>
              </ul>
            </GlassCard>

            <GlassCard animate={false} className="space-y-4 p-6">
              <div className="flex items-center gap-3">
                <span className="rounded-2xl bg-accent-secondary/10 p-3 text-accent-secondary">
                  <HiChatBubbleLeftRight className="h-5 w-5" />
                </span>
                <div>
                  <h2 className="text-lg font-semibold text-text-primary">Privacy first</h2>
                </div>
              </div>
              <p className="text-sm leading-7 text-text-secondary">
                Support requests are stored so the SpendWise team can review and respond to them.
                If you need details about how your data is stored or how account deletion works,
                read the{' '}
                <Link to="/privacy" className="text-accent-primary hover:underline">
                  Privacy Policy
                </Link>
                .
              </p>
            </GlassCard>
          </div>
        </div>
      </main>
    </div>
  );
}
