interface MetricRowProps {
  icon?: React.ReactNode;
  label: string;
  value: React.ReactNode;
  sublabel?: string;
  valueColor?: string;
  onClick?: () => void;
}

export default function MetricRow({
  icon,
  label,
  value,
  sublabel,
  valueColor,
  onClick,
}: MetricRowProps) {
  const Wrapper = onClick ? 'button' : 'div';
  return (
    <Wrapper
      onClick={onClick}
      className={`flex items-center justify-between px-6 py-4 ${onClick ? 'active:bg-white/[0.03] transition-colors w-full text-left' : ''}`}
    >
      <div className="flex items-center gap-3 min-w-0">
        {icon && (
          <div className="shrink-0 w-8 h-8 rounded-full bg-white/[0.06] flex items-center justify-center">
            {icon}
          </div>
        )}
        <div className="min-w-0">
          <p className="text-[15px] text-white/90 truncate">{label}</p>
          {sublabel && (
            <p className="text-[11px] text-white/30 mt-0.5">{sublabel}</p>
          )}
        </div>
      </div>
      <span className={`text-[15px] font-semibold shrink-0 ml-3 ${valueColor || 'text-white'}`}>
        {value}
      </span>
    </Wrapper>
  );
}
