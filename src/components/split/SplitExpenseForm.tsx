import { useState } from 'react';
import Modal from '../ui/Modal';
import Button from '../ui/Button';
import { useAuth } from '../../context/AuthContext';
import { useCurrency } from '../../context/CurrencyContext';
import { useFriends, useAddSplitExpense } from '../../hooks/useSplit';
import { Friend } from '../../types/models';
import { hapticLight, hapticMedium, hapticHeavy } from '../../utils/haptics';

export default function SplitExpenseForm({
  isOpen,
  onClose,
}: {
  isOpen: boolean;
  onClose: () => void;
}) {
  const { user } = useAuth();
  const { hostCurrency } = useCurrency();
  const { data: friends = [] } = useFriends(user?.uid);
  const addSplit = useAddSplitExpense();

  const [amount, setAmount] = useState('');
  const [description, setDescription] = useState('');
  const [paidBy, setPaidBy] = useState<string>('self');
  const [selectedFriends, setSelectedFriends] = useState<Set<string>>(new Set());
  const [error, setError] = useState('');

  const currency = hostCurrency || 'USD';
  const parsedAmount = parseFloat(amount) || 0;
  const participantCount = selectedFriends.size + 1; // +1 for the payer (or self)
  const splitAmount = participantCount > 0 ? parsedAmount / participantCount : 0;

  function toggleFriend(uid: string) {
    hapticLight();
    setSelectedFriends((prev) => {
      const next = new Set(prev);
      if (next.has(uid)) next.delete(uid);
      else next.add(uid);
      return next;
    });
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (!user) return;

    if (parsedAmount <= 0) {
      setError('Enter an amount');
      hapticHeavy();
      return;
    }
    if (selectedFriends.size === 0) {
      setError('Select at least one friend to split with');
      hapticHeavy();
      return;
    }

    setError('');

    const paidByUid = paidBy === 'self' ? user.uid : paidBy;
    const participants = [user.uid, ...selectedFriends];
    const perPerson = parsedAmount / participants.length;
    const splitAmounts: Record<string, number> = {};
    for (const uid of participants) {
      splitAmounts[uid] = Math.round(perPerson * 100) / 100;
    }

    try {
      await addSplit.mutateAsync({
        description: description.trim() || 'Shared expense',
        amount: parsedAmount,
        currency,
        paidBy: paidByUid,
        participants,
        splitAmounts,
        createdBy: user.uid,
      });

      hapticMedium();
      resetForm();
      onClose();
    } catch {
      setError('Failed to add split expense');
      hapticHeavy();
    }
  }

  function resetForm() {
    setAmount('');
    setDescription('');
    setPaidBy('self');
    setSelectedFriends(new Set());
    setError('');
  }

  function handleClose() {
    resetForm();
    onClose();
  }

  return (
    <Modal isOpen={isOpen} onClose={handleClose} title="Split Expense" size="md">
      <form onSubmit={handleSubmit} className="px-5 pb-6 pt-2 space-y-5">
        {/* Amount */}
        <div>
          <label className="text-[13px] font-medium text-white/50 mb-1.5 block">Amount</label>
          <div className="relative">
            <span className="absolute left-4 top-1/2 -translate-y-1/2 text-white/40 text-[15px] font-medium">
              {currency}
            </span>
            <input
              type="number"
              inputMode="decimal"
              step="0.01"
              value={amount}
              onChange={(e) => setAmount(e.target.value)}
              placeholder="0.00"
              autoFocus
              className="w-full rounded-xl border border-white/[0.10] bg-white/[0.05] pl-14 pr-4 py-3.5 text-[15px] text-white placeholder:text-white/30 focus:border-[#2D8CFF]/55 focus:ring-2 focus:ring-[#2D8CFF]/20 focus:outline-none transition-colors"
            />
          </div>
        </div>

        {/* Description */}
        <div>
          <label className="text-[13px] font-medium text-white/50 mb-1.5 block">Description</label>
          <input
            type="text"
            value={description}
            onChange={(e) => setDescription(e.target.value)}
            placeholder="Dinner, groceries, etc."
            className="w-full rounded-xl border border-white/[0.10] bg-white/[0.05] px-4 py-3.5 text-[15px] text-white placeholder:text-white/30 focus:border-[#2D8CFF]/55 focus:ring-2 focus:ring-[#2D8CFF]/20 focus:outline-none transition-colors"
          />
        </div>

        {/* Paid by */}
        <div>
          <label className="text-[13px] font-medium text-white/50 mb-2 block">Paid by</label>
          <div className="flex flex-wrap gap-2">
            <PillButton
              label="You"
              active={paidBy === 'self'}
              onClick={() => { hapticLight(); setPaidBy('self'); }}
            />
            {friends.map((f) => (
              <PillButton
                key={f.friendUid}
                label={f.displayName}
                active={paidBy === f.friendUid}
                onClick={() => { hapticLight(); setPaidBy(f.friendUid); }}
              />
            ))}
          </div>
        </div>

        {/* Split with */}
        <div>
          <label className="text-[13px] font-medium text-white/50 mb-2 block">Split with</label>
          {friends.length === 0 ? (
            <p className="text-[13px] text-white/30 py-3">No friends added yet</p>
          ) : (
            <div className="space-y-2">
              {friends.map((f) => (
                <FriendCheckbox
                  key={f.friendUid}
                  friend={f}
                  checked={selectedFriends.has(f.friendUid)}
                  onToggle={() => toggleFriend(f.friendUid)}
                />
              ))}
            </div>
          )}
        </div>

        {/* Split preview */}
        {parsedAmount > 0 && selectedFriends.size > 0 && (
          <div className="rounded-xl bg-white/[0.03] border border-white/[0.06] px-4 py-3">
            <p className="text-[13px] text-white/50">
              {currency} {splitAmount.toFixed(2)} per person &middot; {participantCount} people
            </p>
          </div>
        )}

        {error && <p className="text-[13px] text-[#FF453A]">{error}</p>}

        <Button
          type="submit"
          size="lg"
          className="w-full"
          loading={addSplit.isPending}
          disabled={parsedAmount <= 0 || selectedFriends.size === 0}
        >
          Add Split
        </Button>
      </form>
    </Modal>
  );
}

function PillButton({ label, active, onClick }: { label: string; active: boolean; onClick: () => void }) {
  return (
    <button
      type="button"
      onClick={onClick}
      className={`px-4 py-2 rounded-full text-[13px] font-medium border transition-colors ${
        active
          ? 'border-[#2D8CFF] bg-[#2D8CFF]/15 text-[#2D8CFF]'
          : 'border-white/[0.08] bg-[#18181A] text-white/60'
      }`}
    >
      {label}
    </button>
  );
}

function FriendCheckbox({ friend, checked, onToggle }: { friend: Friend; checked: boolean; onToggle: () => void }) {
  const initial = (friend.displayName || '?')[0].toUpperCase();

  return (
    <button
      type="button"
      onClick={onToggle}
      className={`w-full flex items-center gap-3 px-3 py-2.5 rounded-xl border transition-colors ${
        checked
          ? 'border-[#2D8CFF]/30 bg-[#2D8CFF]/10'
          : 'border-white/[0.04] bg-[#121214]'
      }`}
    >
      <div className="w-8 h-8 rounded-full bg-white/[0.08] flex items-center justify-center text-[13px] font-bold text-white/60 shrink-0">
        {initial}
      </div>
      <span className="flex-1 text-left text-[14px] font-medium text-white truncate">
        {friend.displayName}
      </span>
      <div
        className={`w-5 h-5 rounded-md border-2 flex items-center justify-center transition-colors ${
          checked ? 'border-[#2D8CFF] bg-[#2D8CFF]' : 'border-white/20 bg-transparent'
        }`}
      >
        {checked && (
          <svg className="w-3 h-3 text-white" viewBox="0 0 12 12" fill="none">
            <path d="M2.5 6L5 8.5L9.5 3.5" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
          </svg>
        )}
      </div>
    </button>
  );
}
