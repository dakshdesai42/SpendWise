interface DashboardCardProps {
  label?: string;
  value?: React.ReactNode;
  secondary?: React.ReactNode;
  actions?: React.ReactNode;
  children?: React.ReactNode;
  className?: string;
}

export default function DashboardCard({
  label,
  value,
  secondary,
  actions,
  children,
  className = '',
}: DashboardCardProps) {
  return (
    <div className={`px-6 py-5 ${className}`}>
      {label && (
        <p className="text-[11px] font-semibold uppercase tracking-[0.18em] text-white/35 mb-2">
          {label}
        </p>
      )}
      {value && (
        <div className="text-[2.75rem] font-light tracking-tight text-white leading-none">
          {value}
        </div>
      )}
      {secondary && (
        <p className="text-[13px] text-white/40 mt-2 font-medium">{secondary}</p>
      )}
      {actions && <div className="mt-4">{actions}</div>}
      {children}
    </div>
  );
}
