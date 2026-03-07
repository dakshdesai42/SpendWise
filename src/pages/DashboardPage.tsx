import { lazy, Suspense, useState, useEffect, useMemo, useCallback } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { useFAB } from '../context/FABContext';
import {
  addDays,
  differenceInCalendarDays,
  endOfMonth,
  format,
  startOfMonth,
} from 'date-fns';
import { HiArrowTrendingDown, HiArrowTrendingUp, HiHome as HiHomeIcon, HiFire } from 'react-icons/hi2';
import { useAuth } from '../context/AuthContext';
import { useCurrency } from '../context/CurrencyContext';

import { getCurrentMonth, formatCurrency } from '../utils/formatters';
import { containerVariants, itemVariants } from '../utils/animations';
import { useDashboardData } from '../hooks/useDashboardData';
import { useUpcomingBills } from '../hooks/useUpcomingBills';
import { useAddExpense } from '../hooks/useExpenses';
import { useAddGoal, useApplyUnderspendToGoals } from '../hooks/useGoals';
import { useAutoPostRecurringForMonth } from '../hooks/useRecurring';
import { markOnboardingComplete } from '../services/auth';
import { CATEGORY_MAP } from '../utils/constants';
import Header from '../components/layout/Header';
import LoadingSpinner from '../components/ui/LoadingSpinner';
import PullToRefresh from '../components/ui/PullToRefresh';
import Modal from '../components/ui/Modal';
import Input from '../components/ui/Input';
import Button from '../components/ui/Button';
import ExpenseForm from '../components/expense/ExpenseForm';
import AddEntrySheet from '../components/ui/AddEntrySheet';
import OnboardingModal from '../components/onboarding/OnboardingModal';
import toast from 'react-hot-toast';
import { parseLocalDate } from '../utils/date';

import SectionContainer from '../components/dashboard/SectionContainer';
import DashboardCard from '../components/dashboard/DashboardCard';
import MetricRow from '../components/dashboard/MetricRow';
import InsightCard from '../components/dashboard/InsightCard';

const DashboardDeferredSections = lazy(() => import('../components/dashboard/DashboardDeferredSections'));
const prefetchDashboardChunks = [
  () => import('../components/charts/SpendingDonut'),
  () => import('../components/charts/MonthlyTrend'),
  () => import('../components/budget/BudgetOverview'),
  () => import('../components/dashboard/DashboardDeferredSections'),
];

export default function DashboardPage() {
  const { user, profile, demoMode, refreshProfile } = useAuth();
  const { hostCurrency, homeCurrency } = useCurrency();
  const { setFABAction } = useFAB();
  const [showExpenseForm, setShowExpenseForm] = useState(false);
  const [showAddEntrySheet, setShowAddEntrySheet] = useState(false);
  const [entryType, setEntryType] = useState<'expense' | 'income'>('expense');
  const [showOnboarding, setShowOnboarding] = useState(false);

  const [showGoalModal, setShowGoalModal] = useState(false);
  const [goalTitle, setGoalTitle] = useState('');
  const [goalAmount, setGoalAmount] = useState('');
  const [goalDate, setGoalDate] = useState('');
  const [savingGoal, setSavingGoal] = useState(false);
  const [loadingTimedOut, setLoadingTimedOut] = useState(false);
  const [retryingData, setRetryingData] = useState(false);
  const [showDeferredSections, setShowDeferredSections] = useState(false);
  const currentMonth = getCurrentMonth();

  // Show onboarding for first-time users
  useEffect(() => {
    if (profile && !profile.hasSeenOnboarding && !demoMode) {
      setShowOnboarding(true);
    }
  }, [profile, demoMode]);

  const handleOnboardingComplete = useCallback(async () => {
    setShowOnboarding(false);
    if (user?.uid && !demoMode) {
      try {
        await markOnboardingComplete(user.uid);
        await refreshProfile();
      } catch {
        // Non-blocking — onboarding still dismissed locally
      }
    }
  }, [user?.uid, demoMode, refreshProfile]);

  const {
    recentExpenses, summary, budget, goals,
    weeklyReview, trendData,
    isLoading: loading, hasError, refetchAll
  } = useDashboardData(user?.uid, currentMonth, demoMode);

  const {
    bills: upcomingBills,
    loading: upcomingBillsLoading,
    refetch: refetchUpcomingBills,
  } = useUpcomingBills(user?.uid, demoMode);

  const { mutateAsync: addExpenseMutate } = useAddExpense();
  const { mutateAsync: addGoalMutate } = useAddGoal();
  const { mutateAsync: applyUnderspendMutate } = useApplyUnderspendToGoals();
  const { mutateAsync: autoPostRecurring } = useAutoPostRecurringForMonth();

  useEffect(() => {
    if (user?.uid && !demoMode) {
      autoPostRecurring({ userId: user.uid, month: currentMonth }).catch(() => { });
    }
  }, [user?.uid, currentMonth, demoMode, autoPostRecurring]);

  useEffect(() => {
    if (!loading) {
      setLoadingTimedOut(false);
      return;
    }
    const timer = setTimeout(() => setLoadingTimedOut(true), 12000);
    return () => clearTimeout(timer);
  }, [loading]);

  useEffect(() => {
    setShowDeferredSections(false);
  }, [user?.uid, currentMonth, demoMode]);

  useEffect(() => {
    let canceled = false;
    const warmup = () => {
      if (canceled) return;
      prefetchDashboardChunks.forEach((load) => {
        load().catch(() => { });
      });
    };

    if ('requestIdleCallback' in window) {
      const id = (window as Window & { requestIdleCallback: (cb: () => void) => number }).requestIdleCallback(warmup);
      return () => {
        canceled = true;
        if ('cancelIdleCallback' in window) {
          (window as Window & { cancelIdleCallback: (id: number) => void }).cancelIdleCallback(id);
        }
      };
    }

    const timeout = window.setTimeout(warmup, 300);
    return () => {
      canceled = true;
      window.clearTimeout(timeout);
    };
  }, []);

  useEffect(() => {
    if (loading) return;
    const timer = window.setTimeout(() => {
      setShowDeferredSections(true);
    }, 50);
    return () => window.clearTimeout(timer);
  }, [loading, user?.uid, currentMonth, demoMode]);

  const openAddEntrySheet = useCallback(() => {
    setShowAddEntrySheet(true);
  }, []);

  const startAddExpenseFlow = useCallback(() => {
    setEntryType('expense');
    setShowAddEntrySheet(false);
    setShowExpenseForm(true);
  }, []);

  const startAddIncomeFlow = useCallback(() => {
    setEntryType('income');
    setShowAddEntrySheet(false);
    setShowExpenseForm(true);
  }, []);

  useEffect(() => {
    setFABAction(() => openAddEntrySheet());
    return () => setFABAction(null);
  }, [openAddEntrySheet, setFABAction]);

  async function handleRetryDataLoad() {
    setRetryingData(true);
    try {
      await Promise.allSettled([refetchAll(), refetchUpcomingBills()]);
    } finally {
      setRetryingData(false);
    }
  }

  async function handleAddExpense(data: any) {
    if (demoMode) {
      toast.success(data?.type === 'income' ? 'Income added! (Demo mode)' : 'Expense added! (Demo mode)');
      return;
    }
    try {
      await addExpenseMutate({ userId: user!.uid, data });
      toast.success(data?.type === 'income' ? 'Income added!' : 'Expense added!');
    } catch (err) {
      toast.error(data?.type === 'income' ? 'Failed to add income' : 'Failed to add expense');
    }
  }

  async function handleCreateGoal(e: React.FormEvent) {
    e.preventDefault();
    if (!goalTitle.trim() || !goalAmount || parseFloat(goalAmount) <= 0) return;

    if (demoMode) {
      toast.success('Goal created! (Demo mode)');
      setGoalTitle('');
      setGoalAmount('');
      setGoalDate('');
      setShowGoalModal(false);
      return;
    }

    setSavingGoal(true);
    try {
      await addGoalMutate({
        userId: user!.uid,
        goalData: {
          title: goalTitle.trim(),
          targetAmount: parseFloat(goalAmount),
          targetDate: goalDate || null,
        }
      });
      toast.success('Goal created');
      setGoalTitle('');
      setGoalAmount('');
      setGoalDate('');
      setShowGoalModal(false);
    } catch (err) {
      toast.error('Failed to create goal');
    } finally {
      setSavingGoal(false);
    }
  }

  async function handleApplyUnderspend() {
    const available = Math.max(budgetRemaining || 0, 0);
    if (available <= 0) {
      toast.error('No underspend available to allocate');
      return;
    }

    if (demoMode) {
      toast.success('Applied this month underspend to goals (Demo mode)');
      return;
    }

    try {
      await applyUnderspendMutate({ userId: user!.uid, amount: available });
      toast.success('Applied underspend to your active goals');
    } catch (err) {
      toast.error('Failed to apply underspend');
    }
  }

  async function handleShareMonthlySummary() {
    const report = `SpendWise Monthly Summary (${currentMonth})
Spent: ${formatCurrency(totalSpent, hostCurrency)}
Transactions: ${summary?.transactionCount || 0}
Top category: ${topCategory.label}
Budget: ${budget ? `${Math.round(budgetPercent)}% used of ${formatCurrency(budget.overall, hostCurrency)}` : 'No budget set'}
Upcoming 30 days: ${formatCurrency(upcoming30Total, hostCurrency)}`;

    try {
      if (navigator.share) {
        await navigator.share({ title: 'SpendWise Monthly Summary', text: report });
      } else {
        await navigator.clipboard.writeText(report);
        toast.success('Monthly summary copied to clipboard');
      }
    } catch {
      toast('Share canceled');
    }
  }

  function handleDownloadMonthlySummary() {
    const content = `SpendWise Monthly Summary (${currentMonth})

- Total spent: ${formatCurrency(totalSpent, hostCurrency)}
- Transactions: ${summary?.transactionCount || 0}
- Top category: ${topCategory.label}
- Budget status: ${budget ? `${Math.round(budgetPercent)}% used` : 'No budget set'}
- Upcoming recurring (30 days): ${formatCurrency(upcoming30Total, hostCurrency)}
`;
    const blob = new Blob([content], { type: 'text/plain;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `spendwise-summary-${currentMonth}.txt`;
    a.click();
    URL.revokeObjectURL(url);
  }

  const totalSpent = summary?.totalSpent || 0;
  const totalSpentHome = summary?.totalSpentHome || 0;
  const streak = profile?.currentStreak || 0;

  const {
    budgetRemaining,
    budgetPercent,
    burnRateLevel,
    elapsedPct,
    upcoming7,
    upcoming30Total,
    topCategory,
  } = useMemo(() => {
    const now = new Date();
    const monthStart = startOfMonth(now);
    const monthEnd = endOfMonth(now);
    const elapsedDays = Math.max(differenceInCalendarDays(now, monthStart) + 1, 1);
    const totalDays = differenceInCalendarDays(monthEnd, monthStart) + 1;
    const elapsedPercent = (elapsedDays / totalDays) * 100;

    const budgetPct = budget && budget.overall > 0 ? (totalSpent / budget.overall) * 100 : 0;
    const paceDiff = budget ? budgetPct - elapsedPercent : 0;
    const burn = paceDiff > 12 ? 'high' : paceDiff > 4 ? 'medium' : 'normal';

    const safeBills = Array.isArray(upcomingBills) ? upcomingBills : [];
    const weekAhead = addDays(now, 7);
    const upcomingWeek = safeBills.filter((bill) => {
      const due = bill.dueDate instanceof Date ? bill.dueDate : new Date(bill.dueDate);
      return !isNaN(due.getTime()) && due <= weekAhead;
    });
    const next30Total = safeBills.reduce((sum, bill) => sum + (bill.amount || 0), 0);

    const categoryEntry = Object.entries(summary?.categoryTotals || {}).sort(([, a], [, b]) => b - a)[0];
    const category = CATEGORY_MAP[categoryEntry?.[0] || 'other'];

    return {
      budgetRemaining: budget ? budget.overall - totalSpent : null,
      budgetPercent: budgetPct,
      burnRateLevel: burn,
      elapsedPct: elapsedPercent,
      upcoming7: upcomingWeek,
      upcoming30Total: next30Total,
      topCategory: category,
    };
  }, [budget, totalSpent, upcomingBills, summary?.categoryTotals]);

  const todayStr = format(new Date(), 'yyyy-MM-dd');
  const loggedToday = recentExpenses.some(
    (e: any) => format(parseLocalDate(e.date), 'yyyy-MM-dd') === todayStr
  );

  if (loading && !loadingTimedOut) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[60vh] gap-3">
        <LoadingSpinner size="lg" />
      </div>
    );
  }

  // Divider helper
  const Divider = () => <div className="h-px bg-white/[0.06] mx-6" />;

  return (
    <PullToRefresh onRefresh={handleRetryDataLoad}>
      <div>
        <Header onAddExpense={openAddEntrySheet} />

        <motion.div
          variants={containerVariants}
          initial="initial"
          animate="animate"
          className="app-page-content space-y-8 md:space-y-10"
        >
          {/* Status badges */}
          {(demoMode || streak > 0 || (!loggedToday && !demoMode && recentExpenses.length > 0)) && (
            <motion.div variants={itemVariants} className="flex flex-wrap items-center gap-2.5">
              {demoMode && (
                <span className="text-xs px-2.5 py-1 rounded-full border border-accent-secondary/25 bg-accent-secondary/10 text-accent-secondary">
                  Demo mode
                </span>
              )}
              {streak > 0 && (
                <span className="inline-flex items-center gap-1 text-xs px-2.5 py-1 rounded-full border border-orange-400/25 bg-orange-400/10 text-orange-300">
                  <HiFire className="w-3.5 h-3.5" />
                  {streak} day streak
                </span>
              )}
              {!loggedToday && !demoMode && recentExpenses.length > 0 && (
                <button
                  onClick={openAddEntrySheet}
                  className="text-xs px-2.5 py-1 rounded-full border border-accent-primary/25 bg-accent-primary/10 text-accent-primary hover:bg-accent-primary/15 transition-colors"
                >
                  Nothing logged today
                </button>
              )}
            </motion.div>
          )}

          {/* Error banner */}
          {(hasError || loadingTimedOut) && !demoMode && (
            <motion.div variants={itemVariants} className="rounded-2xl border border-warning/30 bg-warning/10 px-5 py-4">
              <p className="text-sm text-warning">
                Some data could not be loaded.
              </p>
              <div className="mt-3">
                <Button size="sm" onClick={handleRetryDataLoad} loading={retryingData}>
                  Retry
                </Button>
              </div>
            </motion.div>
          )}

          {/* Greeting Header */}
          <motion.div variants={itemVariants} className="px-2 pt-2">
            <h1 className="text-3xl font-bold text-white tracking-tight">
              Good {new Date().getHours() < 12 ? 'morning' : new Date().getHours() < 18 ? 'afternoon' : 'evening'}, {profile?.displayName?.split(' ')[0] || 'there'}
            </h1>
            <p className="text-[15px] text-white/50 mt-1 font-medium">Here&apos;s your spending overview</p>
          </motion.div>

          {/* ── MONEY SECTION ── */}
          <SectionContainer>
            {/* Primary spend card */}
            <DashboardCard
              label="SPENT THIS MONTH"
              value={formatCurrency(totalSpent, hostCurrency)}
              secondary={
                <>
                  &asymp; {formatCurrency(totalSpentHome, homeCurrency)} &middot; {summary?.transactionCount || 0} transactions
                </>
              }
              inlineButtons={
                <div className="flex gap-3 px-2">
                  <Button
                    className="flex-1 py-3.5 !rounded-full !bg-white/10 hover:!bg-white/15 !text-white !font-bold text-[15px] backdrop-blur-md border border-white/5"
                    onClick={startAddIncomeFlow}
                  >
                    Add Income
                  </Button>
                  <Button
                    className="flex-1 py-3.5 !rounded-full !bg-accent-primary hover:!bg-accent-primary/90 !text-white !font-bold text-[15px] shadow-[0_0_20px_rgba(10,132,255,0.3)]"
                    onClick={startAddExpenseFlow}
                  >
                    + Add Expense
                  </Button>
                </div>
              }
              actions={
                budget ? (
                  <div className="space-y-3 px-2">
                    {/* Budget progress bar */}
                    <div className="flex items-center justify-between mb-1.5">
                      <span className={`text-[13px] font-semibold px-3 py-1 rounded-full ${budgetPercent > 100
                          ? 'bg-danger/20 text-danger'
                          : budgetPercent > 85
                            ? 'bg-warning/20 text-warning'
                            : 'bg-success/20 text-success'
                        }`}>
                        {budgetPercent > 100 ? 'Over budget' : budgetPercent > 85 ? 'Watch it' : 'On track'}
                      </span>
                      <span className="text-[13px] font-medium text-white/40">
                        {Math.round(budgetPercent)}% of {formatCurrency(budget.overall, hostCurrency)}
                      </span>
                    </div>
                    <div className="h-2 rounded-full bg-white/[0.06] overflow-hidden">
                      <motion.div
                        className={`h-full rounded-full ${budgetPercent > 100 ? 'bg-danger' : budgetPercent > 85 ? 'bg-warning' : 'bg-success'
                          }`}
                        initial={{ width: 0 }}
                        animate={{ width: `${Math.min(budgetPercent, 100)}%` }}
                        transition={{ duration: 0.8, ease: 'easeOut', delay: 0.2 }}
                      />
                    </div>
                  </div>
                ) : (
                  <span className="text-xs text-white/25 px-3 py-1.5 rounded-full border border-white/[0.06]">
                    No budget set
                  </span>
                )
              }
            />

            <Divider />

            {/* Inline metric rows */}
            <MetricRow
              icon={<HiHomeIcon className="w-4 h-4 text-accent-secondary" />}
              label="Home Currency"
              value={formatCurrency(totalSpentHome, homeCurrency)}
              sublabel="Based on rates at time of entry"
            />

            <Divider />

            <MetricRow
              icon={
                burnRateLevel === 'high'
                  ? <HiArrowTrendingUp className="w-4 h-4 text-danger" />
                  : <HiArrowTrendingDown className="w-4 h-4 text-success" />
              }
              label="Burn Rate"
              value={<span className="capitalize">{burnRateLevel}</span>}
              valueColor={
                burnRateLevel === 'high' ? 'text-danger' : burnRateLevel === 'medium' ? 'text-warning' : 'text-success'
              }
              sublabel={`${Math.round(elapsedPct)}% of month elapsed`}
            />
          </SectionContainer>

          {/* ── INSIGHTS SECTION ── */}
          <SectionContainer title="Insights">
            <InsightCard
              trendData={trendData}
              categoryTotals={summary?.categoryTotals || {}}
              totalSpent={totalSpent}
              budget={budget}
              currentMonth={currentMonth}
            />
          </SectionContainer>

          {/* ── EXPLORE SECTION (deferred) ── */}
          <Suspense
            fallback={
              <motion.div variants={itemVariants} className="space-y-3">
                <div className="flex items-center justify-between px-1">
                  <h2 className="text-[13px] font-semibold uppercase tracking-[0.12em] text-white/40">Explore</h2>
                </div>
                <div className="rounded-[28px] bg-[#121214] border border-white/[0.04] shadow-[0_8px_32px_rgba(0,0,0,0.5)] p-8">
                  <div className="h-28 flex items-center justify-center">
                    <LoadingSpinner size="md" />
                  </div>
                </div>
              </motion.div>
            }
          >
            {showDeferredSections ? (
              <DashboardDeferredSections
                hostCurrency={hostCurrency}
                currentMonth={currentMonth}
                summary={summary}
                upcoming30Total={upcoming30Total}
                upcomingBills={upcomingBills}
                upcomingBillsLoading={upcomingBillsLoading}
                upcoming7={upcoming7}
                weeklyReview={weeklyReview}
                goals={goals}
                topCategoryLabel={topCategory.label}
                totalSpent={totalSpent}
                recentExpenses={recentExpenses}
                onApplyUnderspend={handleApplyUnderspend}
                onAddGoal={() => setShowGoalModal(true)}
                onShareMonthlySummary={handleShareMonthlySummary}
                onDownloadMonthlySummary={handleDownloadMonthlySummary}
              />
            ) : (
              <motion.div variants={itemVariants} className="space-y-3">
                <div className="flex items-center justify-between px-1">
                  <h2 className="text-[13px] font-semibold uppercase tracking-[0.12em] text-white/40">Explore</h2>
                </div>
                <div className="rounded-[28px] bg-[#121214] border border-white/[0.04] shadow-[0_8px_32px_rgba(0,0,0,0.5)] p-8">
                  <div className="h-28 flex items-center justify-center">
                    <LoadingSpinner size="md" />
                  </div>
                </div>
              </motion.div>
            )}
          </Suspense>
        </motion.div>

        {showExpenseForm && (
          <ExpenseForm
            isOpen={showExpenseForm}
            onClose={() => {
              setShowExpenseForm(false);
              setEntryType('expense');
            }}
            onSubmit={handleAddExpense}
            entryType={entryType}
          />
        )}

        <AddEntrySheet
          isOpen={showAddEntrySheet}
          onClose={() => setShowAddEntrySheet(false)}
          onAddExpense={startAddExpenseFlow}
          onAddIncome={startAddIncomeFlow}
        />

        <Modal isOpen={showGoalModal} onClose={() => setShowGoalModal(false)} title="Create Savings Goal">
          <form onSubmit={handleCreateGoal} className="space-y-4">
            <Input
              label="Goal Name"
              placeholder="e.g. Summer Trip"
              value={goalTitle}
              onChange={(e: any) => setGoalTitle(e.target.value)}
            />
            <Input
              label="Target Amount"
              type="number"
              min="1"
              step="0.01"
              placeholder="0.00"
              value={goalAmount}
              onChange={(e: any) => setGoalAmount(e.target.value)}
            />
            <Input
              label="Target Date (optional)"
              type="date"
              value={goalDate}
              onChange={(e: any) => setGoalDate(e.target.value)}
            />
            <Button
              type="submit"
              className="w-full"
              loading={savingGoal}
              disabled={!goalTitle.trim() || !goalAmount || parseFloat(goalAmount) <= 0}
            >
              Save Goal
            </Button>
          </form>
        </Modal>

        <AnimatePresence>
          {showOnboarding && (
            <OnboardingModal onComplete={handleOnboardingComplete} />
          )}
        </AnimatePresence>
      </div>
    </PullToRefresh>
  );
}
