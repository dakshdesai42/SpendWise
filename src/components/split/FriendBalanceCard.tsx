import { motion } from 'framer-motion';
import { HiArrowRight } from 'react-icons/hi2';
import { FriendBalance } from '../../types/models';

const AVATAR_COLORS = [
  '#8b5cf6', '#06b6d4', '#f59e0b', '#ec4899', '#10b981', '#3b82f6', '#ef4444', '#14b8a6',
];

function getAvatarColor(uid: string) {
  let hash = 0;
  for (let i = 0; i < uid.length; i++) hash = uid.charCodeAt(i) + ((hash << 5) - hash);
  return AVATAR_COLORS[Math.abs(hash) % AVATAR_COLORS.length];
}

export default function FriendBalanceCard({
  balance,
  onSettleUp,
}: {
  balance: FriendBalance;
  onSettleUp: (balance: FriendBalance) => void;
}) {
  const isOwedToYou = balance.netBalance > 0;
  const absAmount = Math.abs(balance.netBalance);
  const initial = (balance.displayName || '?')[0].toUpperCase();
  const avatarColor = getAvatarColor(balance.friendUid);

  return (
    <motion.div
      initial={{ opacity: 0, y: 8 }}
      animate={{ opacity: 1, y: 0 }}
      className="flex items-center gap-3 px-4 py-3.5 rounded-2xl bg-[#121214] border border-white/[0.04] active:bg-[#18181A] transition-colors"
      onClick={() => onSettleUp(balance)}
    >
      {/* Avatar */}
      <div
        className="w-10 h-10 rounded-full flex items-center justify-center text-sm font-bold text-white shrink-0"
        style={{ backgroundColor: `${avatarColor}30`, color: avatarColor }}
      >
        {initial}
      </div>

      {/* Name + status */}
      <div className="flex-1 min-w-0">
        <p className="text-[15px] font-semibold text-white truncate">{balance.displayName}</p>
        <p className="text-[12px] text-white/40 mt-0.5">
          {isOwedToYou ? 'owes you' : 'you owe'}
        </p>
      </div>

      {/* Amount */}
      <div className="flex items-center gap-2">
        <span
          className={`text-[16px] font-bold tabular-nums ${
            isOwedToYou ? 'text-[#32D74B]' : 'text-[#FF453A]'
          }`}
        >
          {isOwedToYou ? '+' : '-'}{balance.currency} {absAmount.toFixed(2)}
        </span>
        <HiArrowRight className="w-4 h-4 text-white/20" />
      </div>
    </motion.div>
  );
}
