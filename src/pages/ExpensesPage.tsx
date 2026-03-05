import { lazy, Suspense, useState, useEffect, useMemo, useCallback } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { useQueryClient } from '@tanstack/react-query';
import { useLocation, useNavigate } from 'react-router-dom';
import { useFAB } from '../context/FABContext';
import { format, addMonths, subMonths } from 'date-fns';
import { HiPlus, HiChevronLeft, HiChevronRight, HiArrowUpTray, HiTrash, HiPause, HiPlay } from 'react-icons/hi2';
import { useAuth } from '../context/AuthContext';
import { useCurrency } from '../context/CurrencyContext';
import {
  getExpensesByMonth,
  addExpense,
  updateExpense,
  deleteExpense,
} from '../services/expenses';
import {
  getRecurringExpenses,
  addRecurringExpense,
  deleteRecurringExpense,
  toggleRecurringExpense,
  autoPostRecurringForMonth,
} from '../services/recurring';
import { getCurrentMonth, formatMonth, formatCurrency } from '../utils/formatters';
import { parseLocalDate, parseMonthKey } from '../utils/date';
import { CATEGORIES, CATEGORY_MAP } from '../utils/constants';
import { DEMO_EXPENSES, DEMO_RECURRING } from '../utils/demoData';
import GlassCard from '../components/ui/GlassCard';
import Button from '../components/ui/Button';
import LoadingSpinner from '../components/ui/LoadingSpinner';
import ExpenseForm from '../components/expense/ExpenseForm';
import ExpenseList from '../components/expense/ExpenseList';
import ConfirmSheet from '../components/ui/ConfirmSheet';
import AddEntrySheet from '../components/ui/AddEntrySheet';
import clsx from 'clsx';
import { Expense, RecurringBill } from '../types/models';
import toast from 'react-hot-toast';

const ImportModal = lazy(() => import('../components/import/ImportModal'));

export default function ExpensesPage() {
  const { user, demoMode } = useAuth();
  const { hostCurrency } = useCurrency();
  const { setFABAction } = useFAB();
  const location = useLocation();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const [tab, setTab] = useState('transactions');
  const [month, setMonth] = useState(getCurrentMonth());
  const [expenses, setExpenses] = useState<Expense[]>([]);
  const [recurring, setRecurring] = useState<RecurringBill[]>([]);
  const [loading, setLoading] = useState(true);
  const [showForm, setShowForm] = useState(false);
  const [showAddEntrySheet, setShowAddEntrySheet] = useState(false);
  const [entryType, setEntryType] = useState<'expense' | 'income'>('expense');
  const [showImport, setShowImport] = useState(false);
  const [editingExpense, setEditingExpense] = useState<Expense | null>(null);
  const [filter, setFilter] = useState('all');
  const [showAllFilters, setShowAllFilters] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState<{ type: 'expense' | 'recurring'; item: Expense | RecurringBill } | null>(null);

  const openAddEntrySheet = useCallback(() => {
    setEditingExpense(null);
    setShowAddEntrySheet(true);
  }, []);

  const openAddExpenseForm = useCallback(() => {
    setEntryType('expense');
    setShowAddEntrySheet(false);
    setEditingExpense(null);
    setShowForm(true);
  }, []);

  const openAddIncomeForm = useCallback(() => {
    setEntryType('income');
    setShowAddEntrySheet(false);
    setEditingExpense(null);
    setShowForm(true);
  }, []);

  // Register FAB.
  useEffect(() => {
    setFABAction(() => openAddEntrySheet());
    return () => setFABAction(null);
  }, [openAddEntrySheet, setFABAction]);

  useEffect(() => {
    const state = location.state as { openAddExpense?: boolean } | null;
    if (!state?.openAddExpense) return;
    openAddEntrySheet();
    navigate(location.pathname, { replace: true, state: null });
  }, [location.pathname, location.state, navigate, openAddEntrySheet]);

  useEffect(() => {
    if (!user) return;
    if (demoMode) {
      setExpenses(DEMO_EXPENSES);
      setRecurring(DEMO_RECURRING);
      setLoading(false);
      return;
    }
    loadAll();
  }, [user, month, demoMode]);

  async function loadAll() {
    setLoading(true);
    try {
      try {
        await autoPostRecurringForMonth(user!.uid, month);
      } catch (err) {
        // Non-blocking: user should still be able to view/manage existing data.
        console.warn('Recurring auto-post failed:', err);
      }
      const [expData, recData] = await Promise.all([
        getExpensesByMonth(user!.uid, month),
        getRecurringExpenses(user!.uid),
      ]);
      setExpenses(expData);
      setRecurring(recData);
    } catch (err) {
      toast.error('Failed to load expenses');
    } finally {
      setLoading(false);
    }
  }

  async function handleAdd(data: Omit<Expense, 'id'>) {
    if (demoMode) {
      toast.success(data.type === 'income' ? 'Income added! (Demo mode)' : 'Expense added! (Demo mode)');
      return;
    }
    try {
      if (data.type !== 'income' && data.isRecurring) {
        await addRecurringExpense(user!.uid, { ...data, startDate: data.date } as Omit<RecurringBill, 'id'>);
        toast.success('Recurring expense added!');
      } else {
        await addExpense(user!.uid, data);
        toast.success(data.type === 'income' ? 'Income added!' : 'Expense added!');
      }
      loadAll();
    } catch {
      toast.error(data.type === 'income' ? 'Failed to add income' : 'Failed to add expense');
    }
  }

  async function handleEdit(data: Omit<Expense, 'id'>) {
    if (demoMode) { toast.success('Expense updated! (Demo mode)'); return; }
    if (!editingExpense?.id) return;
    try {
      await updateExpense(user!.uid, editingExpense.id, data);
      toast.success('Expense updated!');
      setEditingExpense(null);
      loadAll();
    } catch {
      toast.error('Failed to update expense');
    }
  }

  function handleDelete(expense: Expense) {
    if (demoMode) { toast.success('Expense deleted! (Demo mode)'); return; }
    setConfirmDelete({ type: 'expense', item: expense });
  }

  function handleDeleteRecurring(rec: RecurringBill) {
    if (demoMode) { toast.success('Recurring expense removed! (Demo mode)'); return; }
    setConfirmDelete({ type: 'recurring', item: rec });
  }

  async function executeDelete() {
    if (!confirmDelete) return;
    try {
      if (confirmDelete.type === 'expense') {
        const expense = confirmDelete.item as Expense;
        if (!expense.id) return;
        await deleteExpense(user!.uid, expense.id, expense.month ?? getCurrentMonth());
        toast.success('Expense deleted');
      } else {
        const recurringExpense = confirmDelete.item as RecurringBill;
        if (!recurringExpense.id) return;
        const { deletedFutureOccurrences, cleanupWarning } = await deleteRecurringExpense(user!.uid, recurringExpense.id);
        if (cleanupWarning) {
          toast.success('Recurring rule removed. Some linked entries may require a refresh.');
        } else if (deletedFutureOccurrences > 0) {
          toast.success(`Recurring expense removed and ${deletedFutureOccurrences} future occurrence${deletedFutureOccurrences === 1 ? '' : 's'} deleted`);
        } else {
          toast.success('Recurring expense removed');
        }
      }
      // Invalidate React Query caches for the rules list and expenses.
      queryClient.invalidateQueries({ queryKey: ['recurring'] });
      queryClient.invalidateQueries({ queryKey: ['expenses'] });
      loadAll();
    } catch {
      toast.error('Failed to delete');
    }
  }

  async function handleToggleRecurring(rec: RecurringBill) {
    if (demoMode) { toast.success('Updated! (Demo mode)'); return; }
    if (!rec.id) return;
    await toggleRecurringExpense(user!.uid, rec.id, !rec.isActive);
    toast.success(rec.isActive ? 'Paused' : 'Resumed');
    queryClient.invalidateQueries({ queryKey: ['recurring'] });
    loadAll();
  }

  function prevMonth() {
    const d = parseMonthKey(month);
    setMonth(format(subMonths(d, 1), 'yyyy-MM'));
  }

  function nextMonth() {
    const d = parseMonthKey(month);
    const next = format(addMonths(d, 1), 'yyyy-MM');
    if (next <= getCurrentMonth()) setMonth(next);
  }

  const {
    filtered,
    total,
    totalLabel,
    categoriesWithCount,
    visibleFilters,
    hasMoreFilters,
    activeFilterLabel,
    recurringCount,
    incomeCount,
    expenseCount,
  } = useMemo(() => {
    const spendingExpenses = expenses.filter((e) => e.type !== 'income');
    const incomeEntries = expenses.filter((e) => e.type === 'income');
    const recurringTotal = spendingExpenses.filter((e) => e.isRecurring).length;

    const filteredExpenses = filter === 'all'
      ? expenses
      : filter === 'expense'
        ? spendingExpenses
        : filter === 'income'
          ? incomeEntries
          : filter === 'recurring'
            ? spendingExpenses.filter((e) => e.isRecurring)
            : spendingExpenses.filter((e) => e.category === filter);

    const totalAmount = filteredExpenses.reduce((sum, expense) => sum + (expense.amount || 0), 0);
    const categoryCounts = new Map<string, number>();
    for (const expense of spendingExpenses) {
      categoryCounts.set(expense.category, (categoryCounts.get(expense.category) || 0) + 1);
    }

    const categoryList = CATEGORIES
      .map((cat) => ({ ...cat, count: categoryCounts.get(cat.id) || 0 }))
      .filter((cat) => cat.count > 0)
      .sort((a, b) => b.count - a.count);

    const activeLabel = filter === 'all'
      ? 'all categories'
      : filter === 'expense'
        ? 'expenses'
        : filter === 'income'
          ? 'income'
      : filter === 'recurring'
        ? 'recurring'
        : CATEGORIES.find((cat) => cat.id === filter)?.label || filter;

    return {
      filtered: filteredExpenses,
      total: totalAmount,
      totalLabel: filter === 'income' ? 'Received' : 'Total',
      categoriesWithCount: categoryList,
      visibleFilters: showAllFilters ? categoryList : categoryList.slice(0, 4),
      hasMoreFilters: categoryList.length > 4,
      activeFilterLabel: activeLabel,
      recurringCount: recurringTotal,
      incomeCount: incomeEntries.length,
      expenseCount: spendingExpenses.length,
    };
  }, [expenses, filter, showAllFilters]);

  return (
    <div>
      {/* Header */}
      <div className="app-page-header flex items-start sm:items-center justify-between gap-3">
        <h2 className="text-xl lg:text-2xl font-bold tracking-tight text-text-primary">Expenses</h2>
        <div className="flex gap-2">
          <Button
            variant="secondary"
            size="sm"
            onClick={() => setShowImport(true)}
            icon={<HiArrowUpTray className="w-4 h-4" />}
          >
            <span className="hidden sm:inline">Import (Beta)</span>
          </Button>
          <Button
            onClick={openAddEntrySheet}
            icon={<HiPlus className="w-4 h-4" />}
          >
            Add
          </Button>
        </div>
      </div>

      {/* Tab switcher */}
      <div className="flex items-center gap-1 rounded-xl bg-white/[0.03] border border-white/[0.07] p-1 mb-6 w-fit">
        {[
          { id: 'transactions', label: 'Transactions' },
          { id: 'recurring', label: `Recurring${recurring.length ? ` (${recurring.length})` : ''}` },
        ].map((t) => (
          <button
            key={t.id}
            onClick={() => setTab(t.id)}
            className={clsx(
              'px-4 py-1.5 text-sm rounded-lg transition-colors',
              tab === t.id
                ? 'bg-accent-primary/15 text-accent-primary font-medium'
                : 'text-text-tertiary hover:text-text-secondary'
            )}
          >
            {t.label}
          </button>
        ))}
      </div>

      <AnimatePresence mode="wait">
        {tab === 'transactions' ? (
          <motion.div key="transactions" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
            {/* Month Selector */}
            <div className="flex items-center justify-center gap-6 mb-8 md:mb-10">
              <button
                onClick={prevMonth}
                className="p-3 rounded-full text-white/30 hover:text-white/80 hover:bg-white/[0.04] transition-all"
                aria-label="Previous month"
                type="button"
              >
                <HiChevronLeft className="w-8 h-8" />
              </button>
              <span className="text-4xl lg:text-[3.5rem] font-light tracking-tight text-white min-w-[200px] text-center leading-none">
                {formatMonth(month)}
              </span>
              <button
                onClick={nextMonth}
                className={clsx(
                  'p-3 rounded-full transition-all',
                  month >= getCurrentMonth()
                    ? 'text-white/10 cursor-not-allowed'
                    : 'text-white/30 hover:text-white/80 hover:bg-white/[0.04]'
                )}
                disabled={month >= getCurrentMonth()}
                aria-label="Next month"
                type="button"
              >
                <HiChevronRight className="w-8 h-8" />
              </button>
            </div>

            <div className="mb-5 rounded-xl border border-white/[0.08] bg-white/[0.03] px-4 py-3">
              <p className="text-xs text-text-secondary">
                Showing {filtered.length} entries • {totalLabel} {formatCurrency(total, hostCurrency)} • {activeFilterLabel}
              </p>
            </div>

            {/* Category Filter */}
            <div className="flex flex-wrap gap-2 mb-6 px-1 sm:px-0">
              <button
                onClick={() => setFilter('all')}
                className={clsx(
                  'px-4 py-2 rounded-full text-[13px] font-medium whitespace-nowrap transition-all border',
                  filter === 'all'
                    ? 'bg-[#2D8CFF] text-white border-transparent shadow-[0_2px_8px_rgba(45,140,255,0.4)]'
                    : 'bg-[#18181A] border-white/[0.06] text-white/50 hover:text-white/80'
                )}
                >
                  All ({expenses.length})
                </button>
              <button
                onClick={() => setFilter('expense')}
                className={clsx(
                  'px-4 py-2 rounded-full text-[13px] font-medium whitespace-nowrap transition-all border',
                  filter === 'expense'
                    ? 'bg-[#2D8CFF] text-white border-transparent shadow-[0_2px_8px_rgba(45,140,255,0.4)]'
                    : 'bg-[#18181A] border-white/[0.06] text-white/50 hover:text-white/80'
                )}
              >
                Expenses ({expenseCount})
              </button>
              <button
                onClick={() => setFilter('income')}
                className={clsx(
                  'px-4 py-2 rounded-full text-[13px] font-medium whitespace-nowrap transition-all border',
                  filter === 'income'
                    ? 'bg-success text-white border-transparent shadow-[0_2px_8px_rgba(50,215,75,0.35)]'
                    : 'bg-[#18181A] border-white/[0.06] text-white/50 hover:text-white/80'
                )}
              >
                Income ({incomeCount})
              </button>
              {recurringCount > 0 && (
                <button
                  onClick={() => setFilter('recurring')}
                  className={clsx(
                    'px-4 py-2 rounded-full text-[13px] font-medium whitespace-nowrap transition-all border',
                    filter === 'recurring'
                      ? 'bg-[#2D8CFF] text-white border-transparent shadow-[0_2px_8px_rgba(45,140,255,0.4)]'
                      : 'bg-[#18181A] border-white/[0.06] text-white/50 hover:text-white/80'
                  )}
                >
                  🔁 Recurring ({recurringCount})
                </button>
              )}
              {visibleFilters.map((cat) => (
                <button
                  key={cat.id}
                  onClick={() => setFilter(cat.id)}
                  className={clsx(
                    'px-4 py-2 rounded-full text-[13px] font-medium whitespace-nowrap transition-all border',
                    filter === cat.id
                      ? 'text-white border-transparent shadow-[0_2px_8px_rgba(45,140,255,0.2)]'
                      : 'bg-[#18181A] border-white/[0.06] text-white/50 hover:text-white/80'
                  )}
                  style={filter === cat.id ? { backgroundColor: cat.color } : {}}
                >
                  {cat.label} ({cat.count})
                </button>
              ))}
              {hasMoreFilters && (
                <button
                  onClick={() => setShowAllFilters((prev) => !prev)}
                  className="px-4 py-2 rounded-full text-[13px] font-medium whitespace-nowrap bg-[#18181A] border border-white/[0.06] text-white/50 hover:text-white/80 transition-all"
                >
                  {showAllFilters ? 'Less' : `More (${categoriesWithCount.length - 4})`}
                </button>
              )}
            </div>

            {loading ? (
              <div className="flex justify-center py-20"><LoadingSpinner /></div>
            ) : (
              <div className="md:px-2 md:py-2">
                <ExpenseList
                  expenses={filtered}
                  onEdit={(e) => { setEditingExpense(e); setEntryType((e.type || 'expense') as 'expense' | 'income'); setShowForm(true); }}
                  onDelete={handleDelete}
                  emptyMessage={filter === 'income' ? 'No income entries in this view' : filter !== 'all' ? 'No expenses in this category' : undefined}
                />
              </div>
            )}
          </motion.div>
        ) : (
          <motion.div key="recurring" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
            {loading ? (
              <div className="flex justify-center py-20"><LoadingSpinner /></div>
            ) : recurring.length === 0 ? (
              <GlassCard className="p-8 text-center">
                <p className="text-3xl mb-3">🔁</p>
                <p className="text-sm font-medium text-text-primary mb-1">No recurring expenses yet</p>
                <p className="text-xs text-text-tertiary mb-4">Add an expense and toggle "Recurring" to get started</p>
                <Button size="sm" onClick={openAddExpenseForm} icon={<HiPlus className="w-4 h-4" />}>
                  Add Recurring
                </Button>
              </GlassCard>
            ) : (
              <div className="space-y-4">
                {recurring.map((rec) => {
                  const cat = CATEGORY_MAP[rec.category as keyof typeof CATEGORY_MAP] || CATEGORY_MAP.other;
                  return (
                    <GlassCard key={rec.id} className="p-5 md:p-6">
                      <div className="flex items-center gap-4">
                        <div
                          className="w-10 h-10 rounded-xl flex items-center justify-center text-lg shrink-0"
                          style={{ backgroundColor: `${cat.color}20` }}
                        >
                          {cat.icon}
                        </div>
                        <div className="flex-1 min-w-0">
                          <div className="flex items-center gap-2">
                            <p className="text-sm font-medium text-text-primary truncate">
                              {rec.note || cat.label}
                            </p>
                            <span className={clsx(
                              'shrink-0 text-[10px] px-1.5 py-0.5 rounded-full border capitalize',
                              rec.isActive
                                ? 'bg-accent-primary/15 text-accent-primary border-accent-primary/20'
                                : 'bg-white/[0.04] text-text-tertiary border-white/[0.08]'
                            )}>
                              🔁 {rec.frequency}
                            </span>
                            {!rec.isActive && (
                              <span className="shrink-0 text-[10px] px-1.5 py-0.5 rounded-full bg-warning/15 text-warning border border-warning/20">
                                Paused
                              </span>
                            )}
                          </div>
                          <p className="text-xs text-text-secondary mt-0.5">
                            <span style={{ color: cat.color }}>{cat.label}</span>
                            {rec.startDate && ` • Started ${format(parseLocalDate(rec.startDate), 'MMM d, yyyy')}`}
                          </p>
                        </div>
                        <div className="text-right shrink-0">
                          <p className="text-base font-semibold text-text-primary">
                            {formatCurrency(rec.amount, hostCurrency)}
                          </p>
                          <p className="text-xs text-text-tertiary capitalize">{rec.frequency}</p>
                        </div>
                        <div className="flex gap-1 shrink-0">
                          <button
                            type="button"
                            onClick={() => handleToggleRecurring(rec)}
                            className="p-1.5 rounded-lg text-text-tertiary hover:text-accent-primary hover:bg-white/[0.08] transition-colors"
                            title={rec.isActive ? 'Pause' : 'Resume'}
                            aria-label={rec.isActive ? 'Pause recurring expense' : 'Resume recurring expense'}
                          >
                            {rec.isActive ? <HiPause className="w-4 h-4" /> : <HiPlay className="w-4 h-4" />}
                          </button>
                          <button
                            type="button"
                            onClick={() => handleDeleteRecurring(rec)}
                            className="p-1.5 rounded-lg text-text-tertiary hover:text-danger hover:bg-danger/10 transition-colors"
                            aria-label="Delete recurring expense"
                          >
                            <HiTrash className="w-4 h-4" />
                          </button>
                        </div>
                      </div>
                    </GlassCard>
                  );
                })}
              </div>
            )}
          </motion.div>
        )}
      </AnimatePresence>

      {/* Forms */}
      <ExpenseForm
        isOpen={showForm}
        onClose={() => { setShowForm(false); setEditingExpense(null); setEntryType('expense'); }}
        onSubmit={editingExpense ? handleEdit : handleAdd}
        initialData={editingExpense}
        entryType={entryType}
      />

      <AddEntrySheet
        isOpen={showAddEntrySheet}
        onClose={() => setShowAddEntrySheet(false)}
        onAddExpense={openAddExpenseForm}
        onAddIncome={openAddIncomeForm}
      />

      <Suspense fallback={null}>
        <ImportModal
          isOpen={showImport}
          onClose={() => setShowImport(false)}
          onImported={loadAll}
        />
      </Suspense>

      <ConfirmSheet
        isOpen={!!confirmDelete}
        title={confirmDelete?.type === 'recurring' ? 'Remove Recurring Expense?' : 'Delete Expense?'}
        message={confirmDelete?.type === 'recurring'
          ? "This will remove this recurring rule and delete its future auto-generated expenses. Past entries stay."
          : "This can't be undone."}
        confirmLabel={confirmDelete?.type === 'recurring' ? 'Remove' : 'Delete'}
        onConfirm={executeDelete}
        onCancel={() => setConfirmDelete(null)}
        danger
      />
    </div>
  );
}
