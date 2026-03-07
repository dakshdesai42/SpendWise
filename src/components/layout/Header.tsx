import { HiPlus } from 'react-icons/hi2';
import Button from '../ui/Button';

export default function Header({ onAddExpense }: { onAddExpense?: () => void }) {

  return (
    <header
      className="app-page-header mb-4"
    >
      <div className="flex items-start sm:items-center justify-between gap-4">
        {/* Greeting text was moved out of standard header to DashboardPage */}
        <div className="h-6 w-1 lg:hidden"></div>

        {/* Only show the Add button on desktop — mobile uses the FAB */}
        {onAddExpense && (
          <Button
            onClick={onAddExpense}
            size="sm"
            icon={<HiPlus className="w-4 h-4" />}
            className="hidden lg:flex"
          >
            Add
          </Button>
        )}
      </div>
    </header>
  );
}
