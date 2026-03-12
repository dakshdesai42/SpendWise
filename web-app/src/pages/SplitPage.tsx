import { useState, useMemo } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { HiPlus, HiUserPlus, HiBanknotes } from 'react-icons/hi2';
import { useAuth } from '../context/AuthContext';
import { useCurrency } from '../context/CurrencyContext';
import {
  useFriends,
  useFriendBalances,
  useSplitExpenses,
  useSettlements,
} from '../hooks/useSplit';
import { Friend, FriendBalance } from '../types/models';
import FriendBalanceCard from '../components/split/FriendBalanceCard';
import { SplitExpenseCard, SettlementCard } from '../components/split/SplitActivityCard';
import SplitExpenseForm from '../components/split/SplitExpenseForm';
import SettleUpForm from '../components/split/SettleUpForm';
import AddFriendSheet from '../components/split/AddFriendSheet';
import EmptyState from '../components/ui/EmptyState';
import LoadingSpinner from '../components/ui/LoadingSpinner';
import { containerVariants, itemVariants } from '../utils/animations';
import { hapticLight } from '../utils/haptics';

type Tab = 'balances' | 'activity';

export default function SplitPage() {
  const { user, demoMode } = useAuth();
  const { hostCurrency } = useCurrency();
  const currency = hostCurrency || 'USD';

  const { data: friends = [], isLoading: friendsLoading } = useFriends(user?.uid);
  const balances = useFriendBalances(user?.uid, currency);
  const { data: splitExpenses = [], isLoading: splitsLoading } = useSplitExpenses(user?.uid);
  const { data: settlements = [], isLoading: settlementsLoading } = useSettlements(user?.uid);

  const [tab, setTab] = useState<Tab>('balances');
  const [showSplitForm, setShowSplitForm] = useState(false);
  const [showSettleForm, setShowSettleForm] = useState(false);
  const [showAddFriend, setShowAddFriend] = useState(false);
  const [settleBalance, setSettleBalance] = useState<FriendBalance | null>(null);

  const friendsMap = useMemo(
    () => new Map<string, Friend>(friends.map((f) => [f.friendUid, f])),
    [friends]
  );

  const isLoading = friendsLoading || splitsLoading || settlementsLoading;

  // Merge activity feed (split expenses + settlements), sorted by date desc
  const activityFeed = useMemo(() => {
    const items: Array<{ type: 'split'; data: typeof splitExpenses[0]; time: number } | { type: 'settlement'; data: typeof settlements[0]; time: number }> = [];
    for (const s of splitExpenses) {
      const t = s.createdAt instanceof Date ? s.createdAt.getTime() : new Date(s.createdAt || 0).getTime();
      items.push({ type: 'split', data: s, time: t });
    }
    for (const s of settlements) {
      const t = s.createdAt instanceof Date ? s.createdAt.getTime() : new Date(s.createdAt || 0).getTime();
      items.push({ type: 'settlement', data: s, time: t });
    }
    items.sort((a, b) => b.time - a.time);
    return items;
  }, [splitExpenses, settlements]);

  function handleSettleUp(balance: FriendBalance) {
    setSettleBalance(balance);
    setShowSettleForm(true);
  }

  function handleCloseSettle() {
    setShowSettleForm(false);
    setSettleBalance(null);
  }

  // Total balance summary
  const totalOwed = balances.reduce((sum, b) => sum + (b.netBalance > 0 ? b.netBalance : 0), 0);
  const totalOwe = balances.reduce((sum, b) => sum + (b.netBalance < 0 ? Math.abs(b.netBalance) : 0), 0);

  return (
    <>
      {/* Header */}
      <div className="app-page-header flex items-center justify-between mb-6">
        <div>
          <h1 className="text-[2rem] md:text-[2.5rem] font-bold tracking-tighter text-white leading-tight">Split</h1>
          <p className="text-[14px] text-white/50 mt-1 font-medium">Split expenses with friends</p>
        </div>
        <div className="flex items-center gap-2">
          <button
            onClick={() => { hapticLight(); setShowAddFriend(true); }}
            className="w-9 h-9 rounded-full bg-[#18181A] border border-white/[0.06] flex items-center justify-center"
            aria-label="Add friend"
          >
            <HiUserPlus className="w-4 h-4 text-white/60" />
          </button>
          <button
            onClick={() => { hapticLight(); setShowSplitForm(true); }}
            className="w-9 h-9 rounded-full bg-[#2D8CFF] flex items-center justify-center shadow-[0_4px_16px_rgba(45,140,255,0.4)]"
            aria-label="Add split expense"
          >
            <HiPlus className="w-4.5 h-4.5 text-white" strokeWidth={2.5} />
          </button>
        </div>
      </div>

      {isLoading && !demoMode ? (
        <LoadingSpinner />
      ) : friends.length === 0 ? (
        <EmptyState
          icon="👥"
          title="No friends yet"
          description="Add friends to start splitting expenses together"
          actionLabel="Add Friend"
          onAction={() => setShowAddFriend(true)}
        />
      ) : (
        <motion.div variants={containerVariants} initial="hidden" animate="visible" className="space-y-5">
          {/* Balance summary */}
          {(totalOwed > 0 || totalOwe > 0) && (
            <motion.div variants={itemVariants} className="flex gap-3">
              {totalOwed > 0 && (
                <div className="flex-1 rounded-2xl bg-[#32D74B]/10 border border-[#32D74B]/15 px-4 py-3">
                  <p className="text-[11px] font-medium text-[#32D74B]/70 uppercase tracking-wider">You're owed</p>
                  <p className="text-[20px] font-bold text-[#32D74B] mt-0.5 tabular-nums">
                    {currency} {totalOwed.toFixed(2)}
                  </p>
                </div>
              )}
              {totalOwe > 0 && (
                <div className="flex-1 rounded-2xl bg-[#FF453A]/10 border border-[#FF453A]/15 px-4 py-3">
                  <p className="text-[11px] font-medium text-[#FF453A]/70 uppercase tracking-wider">You owe</p>
                  <p className="text-[20px] font-bold text-[#FF453A] mt-0.5 tabular-nums">
                    {currency} {totalOwe.toFixed(2)}
                  </p>
                </div>
              )}
            </motion.div>
          )}

          {/* Tab switcher */}
          <motion.div variants={itemVariants} className="flex gap-1 p-1 rounded-2xl bg-[#18181A] border border-white/[0.04]">
            {(['balances', 'activity'] as Tab[]).map((t) => (
              <button
                key={t}
                onClick={() => { hapticLight(); setTab(t); }}
                className={`flex-1 py-2.5 rounded-xl text-[13px] font-semibold transition-colors ${tab === t
                  ? 'bg-white/[0.08] text-white'
                  : 'text-white/40'
                  }`}
              >
                {t === 'balances' ? 'Balances' : 'Activity'}
              </button>
            ))}
          </motion.div>

          {/* Tab content */}
          <AnimatePresence mode="wait">
            {tab === 'balances' ? (
              <motion.div
                key="balances"
                initial={{ opacity: 0, x: -16 }}
                animate={{ opacity: 1, x: 0 }}
                exit={{ opacity: 0, x: 16 }}
                transition={{ duration: 0.15 }}
                className="space-y-2"
              >
                {balances.length === 0 ? (
                  <div className="py-12 text-center">
                    <HiBanknotes className="w-10 h-10 text-white/10 mx-auto mb-3" />
                    <p className="text-[14px] text-white/30">All settled up!</p>
                    <p className="text-[12px] text-white/20 mt-1">Add a split expense to get started</p>
                  </div>
                ) : (
                  balances.map((b) => (
                    <FriendBalanceCard
                      key={b.friendUid}
                      balance={b}
                      onSettleUp={handleSettleUp}
                    />
                  ))
                )}
              </motion.div>
            ) : (
              <motion.div
                key="activity"
                initial={{ opacity: 0, x: 16 }}
                animate={{ opacity: 1, x: 0 }}
                exit={{ opacity: 0, x: -16 }}
                transition={{ duration: 0.15 }}
                className="rounded-2xl bg-[#121214] border border-white/[0.04] divide-y divide-white/[0.04] overflow-hidden"
              >
                {activityFeed.length === 0 ? (
                  <div className="py-12 text-center">
                    <p className="text-[14px] text-white/30">No activity yet</p>
                  </div>
                ) : (
                  activityFeed.map((item) =>
                    item.type === 'split' ? (
                      <SplitExpenseCard
                        key={`split-${item.data.id}`}
                        expense={item.data}
                        currentUid={user?.uid || ''}
                        friendsMap={friendsMap}
                      />
                    ) : (
                      <SettlementCard
                        key={`settle-${item.data.id}`}
                        settlement={item.data}
                        currentUid={user?.uid || ''}
                        friendsMap={friendsMap}
                      />
                    )
                  )
                )}
              </motion.div>
            )}
          </AnimatePresence>
        </motion.div>
      )}

      {/* Modals */}
      <SplitExpenseForm isOpen={showSplitForm} onClose={() => setShowSplitForm(false)} />
      <SettleUpForm isOpen={showSettleForm} onClose={handleCloseSettle} preselectedBalance={settleBalance} />
      <AddFriendSheet isOpen={showAddFriend} onClose={() => setShowAddFriend(false)} />
    </>
  );
}
