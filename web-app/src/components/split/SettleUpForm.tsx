import { useState } from 'react';
import Modal from '../ui/Modal';
import Button from '../ui/Button';
import { useAuth } from '../../context/AuthContext';
import { useCurrency } from '../../context/CurrencyContext';
import { useAddSettlement, useFriends } from '../../hooks/useSplit';
import { FriendBalance } from '../../types/models';
import { hapticLight, hapticMedium, hapticHeavy } from '../../utils/haptics';

export default function SettleUpForm({
  isOpen,
  onClose,
  preselectedBalance,
}: {
  isOpen: boolean;
  onClose: () => void;
  preselectedBalance?: FriendBalance | null;
}) {
  const { user } = useAuth();
  const { hostCurrency } = useCurrency();
  const { data: friends = [] } = useFriends(user?.uid);
  const addSettlement = useAddSettlement();

  const currency = hostCurrency || 'USD';

  const [amount, setAmount] = useState(
    preselectedBalance ? Math.abs(preselectedBalance.netBalance).toFixed(2) : ''
  );
  const [direction, setDirection] = useState<'you_pay' | 'they_pay'>(
    preselectedBalance && preselectedBalance.netBalance < 0 ? 'you_pay' : 'they_pay'
  );
  const [selectedFriend, setSelectedFriend] = useState<string>(
    preselectedBalance?.friendUid || ''
  );
  const [note, setNote] = useState('');
  const [error, setError] = useState('');

  const parsedAmount = parseFloat(amount) || 0;

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (!user) return;

    if (parsedAmount <= 0) {
      setError('Enter an amount');
      hapticHeavy();
      return;
    }
    if (!selectedFriend) {
      setError('Select a friend');
      hapticHeavy();
      return;
    }

    setError('');

    const fromUid = direction === 'you_pay' ? user.uid : selectedFriend;
    const toUid = direction === 'you_pay' ? selectedFriend : user.uid;

    try {
      await addSettlement.mutateAsync({
        fromUid,
        toUid,
        amount: parsedAmount,
        currency,
        note: note.trim() || undefined,
        createdBy: user.uid,
      });

      hapticMedium();
      resetForm();
      onClose();
    } catch {
      setError('Failed to record settlement');
      hapticHeavy();
    }
  }

  function resetForm() {
    setAmount('');
    setDirection('you_pay');
    setSelectedFriend('');
    setNote('');
    setError('');
  }

  function handleClose() {
    resetForm();
    onClose();
  }

  const friendName = friends.find((f) => f.friendUid === selectedFriend)?.displayName || 'friend';

  return (
    <Modal isOpen={isOpen} onClose={handleClose} title="Settle Up" size="md">
      <form onSubmit={handleSubmit} className="px-5 pb-6 pt-2 space-y-5">
        {/* Friend selector */}
        {!preselectedBalance && (
          <div>
            <label className="text-[13px] font-medium text-white/50 mb-2 block">With</label>
            <div className="flex flex-wrap gap-2">
              {friends.map((f) => (
                <button
                  key={f.friendUid}
                  type="button"
                  onClick={() => { hapticLight(); setSelectedFriend(f.friendUid); }}
                  className={`px-4 py-2 rounded-full text-[13px] font-medium border transition-colors ${
                    selectedFriend === f.friendUid
                      ? 'border-[#2D8CFF] bg-[#2D8CFF]/15 text-[#2D8CFF]'
                      : 'border-white/[0.08] bg-[#18181A] text-white/60'
                  }`}
                >
                  {f.displayName}
                </button>
              ))}
            </div>
          </div>
        )}

        {/* Direction */}
        <div>
          <label className="text-[13px] font-medium text-white/50 mb-2 block">Direction</label>
          <div className="flex gap-2">
            <button
              type="button"
              onClick={() => { hapticLight(); setDirection('you_pay'); }}
              className={`flex-1 px-4 py-3 rounded-xl text-[13px] font-medium border transition-colors ${
                direction === 'you_pay'
                  ? 'border-[#FF453A]/30 bg-[#FF453A]/10 text-[#FF453A]'
                  : 'border-white/[0.08] bg-[#18181A] text-white/60'
              }`}
            >
              You paid {selectedFriend ? friendName : '...'}
            </button>
            <button
              type="button"
              onClick={() => { hapticLight(); setDirection('they_pay'); }}
              className={`flex-1 px-4 py-3 rounded-xl text-[13px] font-medium border transition-colors ${
                direction === 'they_pay'
                  ? 'border-[#32D74B]/30 bg-[#32D74B]/10 text-[#32D74B]'
                  : 'border-white/[0.08] bg-[#18181A] text-white/60'
              }`}
            >
              {selectedFriend ? friendName : '...'} paid you
            </button>
          </div>
        </div>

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
              className="w-full rounded-xl border border-white/[0.10] bg-white/[0.05] pl-14 pr-4 py-3.5 text-[15px] text-white placeholder:text-white/30 focus:border-[#2D8CFF]/55 focus:ring-2 focus:ring-[#2D8CFF]/20 focus:outline-none transition-colors"
            />
          </div>
        </div>

        {/* Note */}
        <div>
          <label className="text-[13px] font-medium text-white/50 mb-1.5 block">Note (optional)</label>
          <input
            type="text"
            value={note}
            onChange={(e) => setNote(e.target.value)}
            placeholder="Venmo, cash, etc."
            className="w-full rounded-xl border border-white/[0.10] bg-white/[0.05] px-4 py-3.5 text-[15px] text-white placeholder:text-white/30 focus:border-[#2D8CFF]/55 focus:ring-2 focus:ring-[#2D8CFF]/20 focus:outline-none transition-colors"
          />
        </div>

        {error && <p className="text-[13px] text-[#FF453A]">{error}</p>}

        <Button
          type="submit"
          size="lg"
          className="w-full"
          loading={addSettlement.isPending}
          disabled={parsedAmount <= 0 || !selectedFriend}
        >
          Record Settlement
        </Button>
      </form>
    </Modal>
  );
}
