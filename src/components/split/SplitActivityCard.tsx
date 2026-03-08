import { motion } from 'framer-motion';
import { HiReceiptPercent, HiCheck } from 'react-icons/hi2';
import { SplitExpense, Settlement, Friend } from '../../types/models';
import { format } from 'date-fns';

function formatActivityDate(date: Date | string | undefined): string {
  if (!date) return '';
  const d = date instanceof Date ? date : new Date(date);
  return format(d, 'dd MMM yyyy');
}

export function SplitExpenseCard({
  expense,
  currentUid,
  friendsMap,
}: {
  expense: SplitExpense;
  currentUid: string;
  friendsMap: Map<string, Friend>;
}) {
  const paidByYou = expense.paidBy === currentUid;
  const paidByName = paidByYou
    ? 'You'
    : friendsMap.get(expense.paidBy)?.displayName || 'Someone';
  const yourShare = expense.splitAmounts[currentUid] || 0;

  return (
    <motion.div
      initial={{ opacity: 0, y: 8 }}
      animate={{ opacity: 1, y: 0 }}
      className="flex items-center gap-3 px-4 py-3.5"
    >
      {/* Icon */}
      <div className="w-10 h-10 rounded-full bg-[#2D8CFF]/15 flex items-center justify-center shrink-0">
        <HiReceiptPercent className="w-5 h-5 text-[#2D8CFF]" />
      </div>

      {/* Details */}
      <div className="flex-1 min-w-0">
        <p className="text-[15px] font-semibold text-white truncate">{expense.description}</p>
        <p className="text-[12px] text-white/40 mt-0.5">
          {paidByName} paid {expense.currency} {expense.amount.toFixed(2)} &middot;{' '}
          {formatActivityDate(expense.createdAt)}
        </p>
      </div>

      {/* Your share */}
      <div className="text-right shrink-0">
        <p className={`text-[14px] font-bold tabular-nums ${paidByYou ? 'text-[#32D74B]' : 'text-[#FF453A]'}`}>
          {paidByYou ? `+${(expense.amount - yourShare).toFixed(2)}` : `-${yourShare.toFixed(2)}`}
        </p>
        <p className="text-[11px] text-white/30 mt-0.5">
          {paidByYou ? 'you lent' : 'you owe'}
        </p>
      </div>
    </motion.div>
  );
}

export function SettlementCard({
  settlement,
  currentUid,
  friendsMap,
}: {
  settlement: Settlement;
  currentUid: string;
  friendsMap: Map<string, Friend>;
}) {
  const youPaid = settlement.fromUid === currentUid;
  const otherUid = youPaid ? settlement.toUid : settlement.fromUid;
  const otherName = friendsMap.get(otherUid)?.displayName || 'Someone';

  return (
    <motion.div
      initial={{ opacity: 0, y: 8 }}
      animate={{ opacity: 1, y: 0 }}
      className="flex items-center gap-3 px-4 py-3.5"
    >
      {/* Icon */}
      <div className="w-10 h-10 rounded-full bg-[#32D74B]/15 flex items-center justify-center shrink-0">
        <HiCheck className="w-5 h-5 text-[#32D74B]" />
      </div>

      {/* Details */}
      <div className="flex-1 min-w-0">
        <p className="text-[15px] font-semibold text-white truncate">
          {youPaid ? `You paid ${otherName}` : `${otherName} paid you`}
        </p>
        <p className="text-[12px] text-white/40 mt-0.5">
          Settlement{settlement.note ? ` · ${settlement.note}` : ''} &middot;{' '}
          {formatActivityDate(settlement.createdAt)}
        </p>
      </div>

      {/* Amount */}
      <span className="text-[14px] font-bold tabular-nums text-white/70 shrink-0">
        {settlement.currency} {settlement.amount.toFixed(2)}
      </span>
    </motion.div>
  );
}
