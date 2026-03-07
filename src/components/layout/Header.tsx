import { Link } from 'react-router-dom';
import { HiUser } from 'react-icons/hi2';
import { useAuth } from '../../context/AuthContext';

export default function Header() {
  const { user } = useAuth();

  return (
    <header className="app-page-header mb-2 px-4">
      <div className="flex items-center justify-between">
        <div className="w-10 h-10"></div> {/* Spacer for symmetry if needed, or scan icon */}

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
