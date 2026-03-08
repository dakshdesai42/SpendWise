import { Link } from 'react-router-dom';
import { HiUser } from 'react-icons/hi2';
import { useAuth } from '../../context/AuthContext';

export default function Header() {
  const { user, profile } = useAuth();

  const hour = new Date().getHours();
  const greeting = hour < 12 ? 'Good morning' : hour < 17 ? 'Good afternoon' : 'Good evening';
  const displayName =
    profile?.displayName?.trim() ||
    user?.displayName?.trim() ||
    user?.email?.split('@')[0] ||
    'there';

  return (
    <header className="app-page-header mb-2 px-4">
      <div className="flex items-center justify-between">
        <div className="min-w-0 pr-3">
          <h1 className="text-[2rem] md:text-[2.5rem] font-bold tracking-tighter text-white leading-tight truncate">
            {greeting}, {displayName}
          </h1>
        </div>

        <Link
          to="/settings"
          className="w-10 h-10 rounded-full bg-white/10 flex items-center justify-center border border-white/5 hover:bg-white/15 transition-colors"
        >
          {user?.photoURL ? (
            <img
              src={user.photoURL}
              alt="Profile"
              className="w-full h-full rounded-full object-cover"
            />
          ) : (
            <HiUser className="w-5 h-5 text-white/70" />
          )}
        </Link>
      </div>
    </header>
  );
}
