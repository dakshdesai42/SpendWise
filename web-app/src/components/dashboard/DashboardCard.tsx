interface DashboardCardProps {
  label?: string;
  value?: React.ReactNode;
  secondary?: React.ReactNode;
  actions?: React.ReactNode;
  inlineButtons?: React.ReactNode; // New prop for the "Add Expense / Income" row
  children?: React.ReactNode;
  className?: string;
}

export default function DashboardCard({
  label,
  value,
  secondary,
  actions,
  inlineButtons,
  children,
  className = '',
}: DashboardCardProps) {
  return (
    <div className={`px-6 py-6 flex flex-col items-center text-center ${className}`}>
      {label && (
        <p className="text-[13px] font-medium tracking-wide text-white/50 mb-2">
          {label}
        </p>
      )}

      {value && (
        <div className="text-[4.5rem] md:text-[5.5rem] font-semibold tracking-tighter text-white leading-none mb-3">
          {value}
        </div>
      )}

      {secondary && (
        <p className="text-[14px] text-white/50 mb-6 font-medium">{secondary}</p>
      )}

      {inlineButtons && (
        <div className="w-full mb-6">
          {inlineButtons}
        </div>
      )}

      {actions && <div className="w-full">{actions}</div>}

      {children}
    </div>
  );
}
