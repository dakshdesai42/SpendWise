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
          className="fixed inset-0 z-[65] flex items-end justify-center px-4"
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
        >
          <motion.div
            className="absolute inset-0 bg-black/60 backdrop-blur-sm"
            onClick={onClose}
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
          />

          <motion.div
            className="relative w-full max-w-sm rounded-2xl overflow-hidden"
            style={{
              marginBottom: 'max(1rem, env(safe-area-inset-bottom))',
              paddingBottom: 'env(safe-area-inset-bottom)',
            }}
            initial={{ y: 48, opacity: 0, scale: 0.97 }}
            animate={{ y: 0, opacity: 1, scale: 1, transition: { type: 'spring', stiffness: 360, damping: 30 } }}
            exit={{ y: 36, opacity: 0, scale: 0.97, transition: { duration: 0.16 } }}
          >
            <div className="bg-[#1C1C1E]/85 backdrop-blur-[40px] border border-white/[0.04] rounded-[14px] p-4 mb-2 text-center shadow-[0_8px_32px_rgba(0,0,0,0.6)]">
              <p className="text-[13px] font-semibold text-white/70">Add Transaction</p>
              <p className="text-[12px] text-white/45 mt-1">Choose what you want to log</p>
            </div>

            <div className="flex flex-col gap-2">
              <button
                type="button"
                onClick={handleAddExpense}
                className="w-full py-4 px-5 rounded-[14px] text-[17px] font-semibold bg-[#1C1C1E]/85 backdrop-blur-[40px] border border-white/[0.04] text-[#2D8CFF] flex items-center justify-center gap-2.5 active:scale-[0.99] transition-transform"
              >
                <HiArrowUpCircle className="w-5 h-5" />
                Add Expense
              </button>

              <button
                type="button"
                onClick={handleAddIncome}
                className="w-full py-4 px-5 rounded-[14px] text-[17px] font-semibold bg-[#1C1C1E]/85 backdrop-blur-[40px] border border-white/[0.04] text-[#32D74B] flex items-center justify-center gap-2.5 active:scale-[0.99] transition-transform"
              >
                <HiArrowDownCircle className="w-5 h-5" />
                Add Income
              </button>

              <button
                type="button"
                onClick={() => {
                  hapticLight();
                  onClose();
                }}
                className="w-full py-4 rounded-[14px] text-[17px] font-semibold bg-[#1C1C1E]/85 backdrop-blur-[40px] border border-white/[0.04] text-[#2D8CFF] active:scale-[0.99] transition-transform"
              >
                Cancel
              </button>
            </div>
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
