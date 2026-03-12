import { useState } from 'react';
import Modal from '../ui/Modal';
import Button from '../ui/Button';
import { lookupUserByEmail } from '../../services/friends';
import { useAddFriend } from '../../hooks/useSplit';
import { useAuth } from '../../context/AuthContext';
import { hapticMedium, hapticHeavy } from '../../utils/haptics';

export default function AddFriendSheet({
  isOpen,
  onClose,
}: {
  isOpen: boolean;
  onClose: () => void;
}) {
  const { user, profile } = useAuth();
  const addFriendMutation = useAddFriend();
  const [email, setEmail] = useState('');
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(false);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (!user || !profile || !email.trim()) return;

    const trimmed = email.trim().toLowerCase();

    if (trimmed === user.email?.toLowerCase()) {
      setError("You can't add yourself as a friend");
      hapticHeavy();
      return;
    }

    setError('');
    setLoading(true);

    try {
      const friendProfile = await lookupUserByEmail(trimmed);
      if (!friendProfile) {
        setError('No SpendWise user found with that email');
        hapticHeavy();
        setLoading(false);
        return;
      }

      await addFriendMutation.mutateAsync({
        currentUid: user.uid,
        currentProfile: {
          displayName: profile.displayName || user.email || '',
          email: user.email || '',
        },
        friendProfile,
      });

      hapticMedium();
      setEmail('');
      onClose();
    } catch {
      setError('Failed to add friend. They may already be in your list.');
      hapticHeavy();
    } finally {
      setLoading(false);
    }
  }

  function handleClose() {
    setEmail('');
    setError('');
    onClose();
  }

  return (
    <Modal isOpen={isOpen} onClose={handleClose} title="Add Friend" size="sm">
      <form onSubmit={handleSubmit} className="px-5 pb-6 pt-2 space-y-5">
        <p className="text-[14px] text-white/50">
          Enter the email of a SpendWise user to add them as a friend.
        </p>

        <div>
          <input
            type="email"
            value={email}
            onChange={(e) => { setEmail(e.target.value); setError(''); }}
            placeholder="friend@email.com"
            autoFocus
            className="w-full rounded-xl border border-white/[0.10] bg-white/[0.05] px-4 py-3.5 text-[15px] text-white placeholder:text-white/30 focus:border-[#2D8CFF]/55 focus:ring-2 focus:ring-[#2D8CFF]/20 focus:outline-none transition-colors"
          />
          {error && (
            <p className="text-[13px] text-[#FF453A] mt-2">{error}</p>
          )}
        </div>

        <Button
          type="submit"
          size="lg"
          className="w-full"
          loading={loading}
          disabled={!email.trim()}
        >
          Add Friend
        </Button>
      </form>
    </Modal>
  );
}
