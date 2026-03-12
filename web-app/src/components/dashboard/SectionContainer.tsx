import { motion } from 'framer-motion';
import { itemVariants } from '../../utils/animations';

interface SectionContainerProps {
  title?: string;
  children: React.ReactNode;
  rightElement?: React.ReactNode;
}

export default function SectionContainer({ title, children, rightElement }: SectionContainerProps) {
  return (
    <motion.div variants={itemVariants} className="space-y-3">
      <div className="flex items-center justify-between px-1">
        <h2 className="text-[13px] font-semibold uppercase tracking-[0.12em] text-white/40">
          {title}
        </h2>
        {rightElement}
      </div>
      <div className="rounded-[28px] bg-[#121214] border border-white/[0.04] shadow-[0_8px_32px_rgba(0,0,0,0.5)] overflow-hidden">
        {children}
      </div>
    </motion.div>
  );
}
