import { AnimatePresence, motion } from 'framer-motion';
import { HiArrowDownCircle, HiArrowUpCircle } from 'react-icons/hi2';
import { hapticLight, hapticMedium } from '../../utils/haptics';

export default function AddEntrySheet({
  isOpen,
  onClose,
  onAddExpense,
  onAddIncome,
}: {
  isOpen: boolean;
  onClose: () => void;
  onAddExpense: () => void;
  onAddIncome: () => void;
}) {
  function handleAddExpense() {
    hapticMedium();
    onAddExpense();
  }

  function handleAddIncome() {
    hapticMedium();
    onAddIncome();
  }

  return (
    <AnimatePresence>
      {isOpen && (
        <motion.div
          className="fixed inset-0 z-[65]"
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
        >
          {/* Backdrop */}
          <motion.div
            className="absolute inset-0 bg-black/50 backdrop-blur-sm"
            onClick={onClose}
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
          />

          {/* Speed-dial menu anchored above the FAB */}
          <div
            className="absolute left-1/2 -translate-x-1/2 flex flex-col items-center gap-3"
            style={{
              /*
               * Position just above the FAB button.
               * FAB layout (from BottomNav):
               *   nav bottom offset = var(--app-floating-nav-offset)
               *   nav inner height  ≈ 4.5rem (minHeight)
               *   FAB marginTop     = -1.75rem (lifts above nav)
               *   FAB height        = 3.75rem
               *
               * Top of FAB from viewport bottom:
               *   nav-offset + nav-center(2.25rem) + lift(1.75rem) + fab-radius(1.875rem)
               *   ≈ nav-offset + 5.875rem
               *
               * Add 0.625rem gap → 6.5rem above the nav offset.
               */
              bottom: 'calc(var(--app-floating-nav-offset) + 6.5rem)',
            }}
          >
            {/* Add Income — top item (farthest from FAB, animates second) */}
            <motion.button
              type="button"
              onClick={handleAddIncome}
              className="flex items-center gap-2.5 px-5 py-3.5 rounded-full bg-[#1C1C1E]/90 backdrop-blur-[40px] border border-white/[0.08] text-[15px] font-semibold text-[#32D74B] shadow-[0_8px_32px_rgba(0,0,0,0.5)] active:scale-[0.97] transition-transform whitespace-nowrap"
              initial={{ opacity: 0, y: 24, scale: 0.8 }}
              animate={{
                opacity: 1,
                y: 0,
                scale: 1,
                transition: { type: 'spring', stiffness: 420, damping: 26, delay: 0.06 },
              }}
              exit={{ opacity: 0, y: 12, scale: 0.9, transition: { duration: 0.12 } }}
            >
              <HiArrowDownCircle className="w-5 h-5" />
              Add Income
            </motion.button>

            {/* Add Expense — bottom item (closest to FAB, animates first) */}
            <motion.button
              type="button"
              onClick={handleAddExpense}
              className="flex items-center gap-2.5 px-5 py-3.5 rounded-full bg-[#1C1C1E]/90 backdrop-blur-[40px] border border-white/[0.08] text-[15px] font-semibold text-[#2D8CFF] shadow-[0_8px_32px_rgba(0,0,0,0.5)] active:scale-[0.97] transition-transform whitespace-nowrap"
              initial={{ opacity: 0, y: 24, scale: 0.8 }}
              animate={{
                opacity: 1,
                y: 0,
                scale: 1,
                transition: { type: 'spring', stiffness: 420, damping: 26 },
              }}
              exit={{ opacity: 0, y: 12, scale: 0.9, transition: { duration: 0.1 } }}
            >
              <HiArrowUpCircle className="w-5 h-5" />
              Add Expense
            </motion.button>
          </div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
