import { Link } from 'react-router-dom';
import GlassCard from '../components/ui/GlassCard';

function Section({
  title,
  children,
}: {
  title: string;
  children: React.ReactNode;
}) {
  return (
    <section className="space-y-3">
      <h2 className="text-lg font-semibold text-text-primary">{title}</h2>
      <div className="space-y-3 text-sm leading-7 text-text-secondary">{children}</div>
    </section>
  );
}

export default function PrivacyPage() {
  return (
    <div
      className="min-h-screen bg-bg-primary text-text-primary"
      style={{
        paddingTop: 'max(2rem, var(--safe-area-top))',
        paddingBottom: 'max(2rem, var(--safe-area-bottom))',
      }}
    >
      <div className="fixed inset-0 overflow-hidden pointer-events-none">
        <div className="absolute top-24 left-12 h-72 w-72 rounded-full bg-accent-primary/10 blur-3xl" />
        <div className="absolute bottom-16 right-12 h-72 w-72 rounded-full bg-accent-secondary/10 blur-3xl" />
      </div>

      <main className="relative z-10 mx-auto flex w-full max-w-4xl flex-col gap-6 px-4 md:px-6">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <p className="text-xs font-semibold uppercase tracking-[0.24em] text-text-tertiary">
              SpendWise Legal
            </p>
            <h1 className="mt-2 text-3xl font-semibold tracking-tight text-text-primary md:text-4xl">
              Privacy Policy
            </h1>
            <p className="mt-3 max-w-2xl text-sm leading-7 text-text-secondary">
              This policy explains what SpendWise stores, why we store it, how notifications and
              profile photos work, and what happens when you delete your account.
            </p>
          </div>

          <Link
            to="/login"
            className="rounded-full border border-white/10 bg-white/[0.04] px-4 py-2 text-sm font-medium text-text-secondary transition hover:border-white/20 hover:text-text-primary"
          >
            Back to SpendWise
          </Link>
        </div>

        <GlassCard animate={false} className="space-y-8 p-6 md:p-8">
          <Section title="What we collect">
            <p>
              SpendWise stores the account details you provide, including your display name, email
              address, chosen currency, profile photo URL, and the budgeting data you create in the
              app such as expenses, budgets, recurring bills, goals, categories, and monthly
              summaries.
            </p>
            <p>
              If you enable notifications, SpendWise also stores device registration details such as
              your push token, app version, locale, time zone, and notification preferences so it
              can send the reminders and nudges you request.
            </p>
          </Section>

          <Section title="Why we store it">
            <p>
              Your data is used to authenticate you, sync your financial planning information across
              sessions, generate dashboards and summaries, send local and remote notifications, and
              personalize the app with your preferred categories, budget settings, goals, and
              profile information.
            </p>
          </Section>

          <Section title="Where your data is stored">
            <p>
              SpendWise stores account and app data in Firebase services, including Firebase Auth,
              Cloud Firestore, Cloud Storage, and Firebase Cloud Messaging. Profile photos are
              stored in Firebase Storage. Support requests submitted through the support page are
              stored in Firestore so the SpendWise team can review and respond to them.
            </p>
          </Section>

          <Section title="Notifications">
            <p>
              SpendWise can send both local notifications on your device and remote push
              notifications through Firebase Cloud Messaging. Notification data is used only to
              deliver reminders, bill alerts, budget warnings, and engagement nudges you have
              enabled.
            </p>
            <p>
              SpendWise is not used for advertising or cross-app tracking, and your notification
              data is not sold to third parties.
            </p>
          </Section>

          <Section title="Profile photos">
            <p>
              If you choose to upload a profile photo, SpendWise stores the image in Firebase
              Storage and saves the associated photo URL in your user profile so the app can display
              it on Home and in Settings.
            </p>
          </Section>

          <Section title="Support requests">
            <p>
              When you use the support form, SpendWise stores the email address you provide, your
              issue category, message, optional app version, optional user ID, platform
              information, request status, and submission time. This information is used only to
              review and respond to your request and to improve product reliability.
            </p>
          </Section>

          <Section title="Account deletion">
            <p>
              Deleting your account from inside the app removes your SpendWise account, profile,
              expenses, budgets, recurring bills, recurring skips, goals, categories, monthly
              summaries, linked bank connection metadata, saved push device registrations, queued
              notifications, and stored profile photo.
            </p>
            <p>
              Support requests you previously submitted may be retained for operational,
              troubleshooting, or legal record-keeping purposes.
            </p>
          </Section>

          <Section title="Tracking">
            <p>
              SpendWise does not use your personal data for third-party tracking or advertising.
              Data collected by the app is used to operate SpendWise itself.
            </p>
          </Section>
        </GlassCard>
      </main>
    </div>
  );
}
