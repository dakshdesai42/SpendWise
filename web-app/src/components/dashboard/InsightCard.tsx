import { Suspense, lazy, useMemo, useState } from 'react';
import LoadingSpinner from '../ui/LoadingSpinner';

const SpendingDonut = lazy(() => import('../charts/SpendingDonut'));
const MonthlyTrend = lazy(() => import('../charts/MonthlyTrend'));
const BudgetOverview = lazy(() => import('../budget/BudgetOverview'));

function InsightLoadingState() {
  return (
    <div className="h-64 flex items-center justify-center">
      <LoadingSpinner size="md" />
    </div>
  );
}

interface InsightCardProps {
  trendData: any[];
  categoryTotals: Record<string, number>;
  totalSpent: number;
  budget: any;
  currentMonth: string;
}

const tabs = [
  { id: 'trend', label: 'Trend' },
  { id: 'category', label: 'Category' },
  { id: 'budget', label: 'Budget' },
];

export default function InsightCard({
  trendData,
  categoryTotals,
  totalSpent,
  budget,
  currentMonth,
}: InsightCardProps) {
  const [activeTab, setActiveTab] = useState('trend');

  const trendChartKey = useMemo(
    () => `trend-${currentMonth}-${trendData.length}-${trendData.map((d) => d.total).join(',')}`,
    [currentMonth, trendData]
  );
  const categoryChartKey = useMemo(
    () => `category-${currentMonth}-${Object.values(categoryTotals).join(',')}`,
    [currentMonth, categoryTotals]
  );

  return (
    <div className="px-6 py-5">
      {/* Tab bar */}
      <div className="flex bg-white/[0.04] rounded-full p-1 mb-6">
        {tabs.map((tab) => (
          <button
            key={tab.id}
            onClick={() => setActiveTab(tab.id)}
            className={`flex-1 px-4 py-2 text-[13px] font-medium rounded-full transition-all ${
              activeTab === tab.id
                ? 'bg-white text-black shadow-[0_2px_8px_rgba(255,255,255,0.15)]'
                : 'text-white/40 hover:text-white/60'
            }`}
          >
            {tab.label}
          </button>
        ))}
      </div>

      {/* Chart content */}
      {activeTab === 'trend' && (
        <Suspense fallback={<InsightLoadingState />}>
          <MonthlyTrend key={trendChartKey} data={trendData} />
        </Suspense>
      )}
      {activeTab === 'category' && (
        <Suspense fallback={<InsightLoadingState />}>
          <SpendingDonut
            key={categoryChartKey}
            categoryTotals={categoryTotals}
            total={totalSpent}
          />
        </Suspense>
      )}
      {activeTab === 'budget' && (
        <Suspense fallback={<InsightLoadingState />}>
          <BudgetOverview budget={budget} categoryTotals={categoryTotals} />
        </Suspense>
      )}
    </div>
  );
}
