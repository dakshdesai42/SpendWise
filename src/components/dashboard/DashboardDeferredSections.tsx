import { format } from 'date-fns';
import { HiPlus, HiShare } from 'react-icons/hi2';
import type { Expense, Goal, MonthlySummary, UpcomingBill, WeeklyReview } from '../../types/models';
import { formatCurrency } from '../../utils/formatters';
import { CATEGORY_MAP } from '../../utils/constants';
import { parseLocalDate } from '../../utils/date';
import Button from '../ui/Button';
import ExpenseList from '../expense/ExpenseList';
import SectionContainer from './SectionContainer';
import DashboardCard from './DashboardCard';
import MetricRow from './MetricRow';

type DashboardDeferredSectionsProps = {
  hostCurrency: string;
  currentMonth: string;
  summary: MonthlySummary | null;
  upcoming30Total: number;
  upcomingBills: UpcomingBill[];
  upcomingBillsLoading: boolean;
  upcoming7: UpcomingBill[];
  weeklyReview: WeeklyReview | null;
  goals: Goal[];
  topCategoryLabel: string;
  totalSpent: number;
  recentExpenses: Expense[];
  onApplyUnderspend: () => void;
  onAddGoal: () => void;
  onShareMonthlySummary: () => void;
  onDownloadMonthlySummary: () => void;
};

function safeDueDate(bill: UpcomingBill): Date {
  if (bill.dueDate instanceof Date && !isNaN(bill.dueDate.getTime())) return bill.dueDate;
  const parsed = new Date(bill.dueDate);
  return isNaN(parsed.getTime()) ? new Date() : parsed;
}

const Divider = () => <div className="h-px bg-white/[0.06] mx-6" />;

export default function DashboardDeferredSections({
  hostCurrency,
  currentMonth,
  summary,
  upcoming30Total,
  upcomingBills,
  upcomingBillsLoading,
  upcoming7,
  weeklyReview,
  goals,
  topCategoryLabel,
  totalSpent,
  recentExpenses,
  onApplyUnderspend,
  onAddGoal,
  onShareMonthlySummary,
  onDownloadMonthlySummary,
}: DashboardDeferredSectionsProps) {
  return (
    <>
      {/* ── UPCOMING BILLS SECTION ── */}
      <SectionContainer
        title="Upcoming"
        rightElement={
          !upcomingBillsLoading && upcomingBills.length > 0 ? (
            <span className="text-[11px] text-white/30 font-medium">
              {formatCurrency(upcoming30Total, hostCurrency)} next 30d
            </span>
          ) : undefined
        }
      >
        {upcomingBillsLoading ? (
          <div className="px-6 py-5 space-y-3">
            {[1, 2, 3].map((i) => (
              <div key={i} className="h-12 rounded-2xl bg-white/[0.03] animate-pulse" />
            ))}
          </div>
        ) : upcomingBills.length === 0 ? (
          <div className="px-6 py-8">
            <p className="text-sm text-white/30 text-center">No upcoming recurring bills</p>
          </div>
        ) : (
          <>
            {upcomingBills.slice(0, 6).map((bill, idx) => {
              const cat = CATEGORY_MAP[bill.category as keyof typeof CATEGORY_MAP] || CATEGORY_MAP.other;
              const dueDate = safeDueDate(bill);
              const rowKey = `${bill.recurringId || 'bill'}:${dueDate.toISOString()}:${bill.amount}:${bill.note || bill.category}:${idx}`;
              return (
                <div key={rowKey}>
                  {idx > 0 && <Divider />}
                  <MetricRow
                    label={bill.note || cat.label}
                    sublabel={`${format(dueDate, 'EEE, MMM d')} \u00B7 ${bill.frequency}`}
                    value={formatCurrency(bill.amount, hostCurrency)}
                  />
                </div>
              );
            })}
            {upcoming7.length > 0 && (
              <div className="px-6 pb-4 pt-1">
                <p className="text-xs text-warning">
                  {upcoming7.length} bill{upcoming7.length > 1 ? 's' : ''} due in the next 7 days
                </p>
              </div>
            )}
          </>
        )}
      </SectionContainer>

      {/* ── WEEKLY REVIEW & GOALS SECTION ── */}
      <SectionContainer title="Activity">
        {/* Weekly Review */}
        <DashboardCard label="Weekly Review">
          {weeklyReview ? (
            <div className="space-y-1.5 mt-1">
              <p className="text-[15px] text-white/80">
                {weeklyReview.count} expense{weeklyReview.count !== 1 ? 's' : ''} totaling{' '}
                <span className="text-white font-semibold">{formatCurrency(weeklyReview.total, hostCurrency)}</span>
              </p>
              <p className="text-[12px] text-white/35">
                Top: {weeklyReview.topCategory?.label || 'Other'}
                {weeklyReview.biggest
                  ? ` \u00B7 Biggest: ${weeklyReview.biggest.note || 'Expense'} (${formatCurrency(weeklyReview.biggest.amount, hostCurrency)})`
                  : ''}
              </p>
              {weeklyReview.action && (
                <p className="text-[12px] text-accent-secondary mt-1">{weeklyReview.action}</p>
              )}
            </div>
          ) : (
            <p className="text-sm text-white/30 mt-1">Not enough data yet</p>
          )}
        </DashboardCard>

        <Divider />

        {/* Savings Goals */}
        <div className="px-6 py-5">
          <div className="flex items-center justify-between mb-4">
            <p className="text-[11px] font-semibold uppercase tracking-[0.18em] text-white/35">
              Savings Goals
            </p>
            <div className="flex gap-2">
              <Button size="sm" variant="secondary" onClick={onApplyUnderspend}>
                Apply Underspend
              </Button>
              <Button size="sm" onClick={onAddGoal} icon={<HiPlus className="w-3.5 h-3.5" />}>
                Add
              </Button>
            </div>
          </div>

          {goals.length === 0 ? (
            <p className="text-sm text-white/30">No goals yet. Create your first goal.</p>
          ) : (
            <div className="space-y-3">
              {goals.map((goal) => {
                const currentSaved = goal.currentSaved || 0;
                const targetAmount = goal.targetAmount || 0;
                const progress = targetAmount > 0 ? Math.min((currentSaved / targetAmount) * 100, 100) : 0;
                const circumference = 2 * Math.PI * 20;
                const strokeDashoffset = circumference - (progress / 100) * circumference;

                return (
                  <div key={goal.id || goal.title} className="flex items-center gap-4 p-4 rounded-2xl bg-white/[0.03] border border-white/[0.04]">
                    <div className="relative w-12 h-12 flex items-center justify-center shrink-0">
                      <svg className="w-full h-full transform -rotate-90">
                        <circle cx="24" cy="24" r="20" fill="transparent" stroke="white" strokeOpacity="0.06" strokeWidth="4" />
                        <circle
                          cx="24" cy="24" r="20"
                          fill="transparent" stroke="#2D8CFF" strokeWidth="4"
                          strokeDasharray={circumference}
                          strokeDashoffset={strokeDashoffset}
                          className="transition-all duration-1000 drop-shadow-[0_0_8px_rgba(45,140,255,0.6)]"
                          strokeLinecap="round"
                        />
                      </svg>
                      <span className="absolute text-[10px] font-semibold text-white">{Math.round(progress)}%</span>
                    </div>
                    <div className="flex-1 min-w-0">
                      <p className="text-[15px] font-medium text-white truncate">{goal.title}</p>
                      <p className="text-[12px] text-white/40 mt-0.5">
                        {formatCurrency(currentSaved, hostCurrency)}{' '}
                        <span className="text-white/20">/ {formatCurrency(targetAmount, hostCurrency)}</span>
                        {goal.targetDate ? ` \u00B7 ${format(parseLocalDate(goal.targetDate), 'MMM d, yyyy')}` : ''}
                      </p>
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      </SectionContainer>

      {/* ── MONTHLY SUMMARY SECTION ── */}
      <SectionContainer title="Summary">
        <DashboardCard label={currentMonth}>
          <p className="text-[15px] text-white/70 mt-2 leading-relaxed">
            You spent{' '}
            <span className="text-white font-semibold">{formatCurrency(totalSpent, hostCurrency)}</span>{' '}
            across {summary?.transactionCount || 0} transactions.
            Top category was <span className="text-white/90">{topCategoryLabel}</span>.
          </p>
          <div className="flex gap-2 mt-4">
            <Button size="sm" onClick={onShareMonthlySummary} icon={<HiShare className="w-3.5 h-3.5" />}>
              Share
            </Button>
            <Button size="sm" variant="secondary" onClick={onDownloadMonthlySummary}>
              Download
            </Button>
          </div>
        </DashboardCard>
      </SectionContainer>

      {/* ── RECENT EXPENSES SECTION ── */}
      <SectionContainer title="Recent">
        <div className="px-6 py-5">
          <ExpenseList expenses={recentExpenses} emptyMessage="No expenses yet - add your first one." />
        </div>
      </SectionContainer>
    </>
  );
}
