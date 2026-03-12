import { useEffect, useState } from 'react';
import { NavLink } from 'react-router-dom';
import { motion } from 'framer-motion';
import { Capacitor } from '@capacitor/core';
import { hapticLight } from '../../utils/haptics';
import { Keyboard } from '@capacitor/keyboard';
import {
  HiHome,
  HiCreditCard,
  HiUserGroup,
  HiChartPie,
  HiCog6Tooth,
} from 'react-icons/hi2';

const navItems = [
  { to: '/dashboard', icon: HiHome, label: 'Home' },
  { to: '/expenses', icon: HiCreditCard, label: 'Expenses' },
  { to: '/split', icon: HiUserGroup, label: 'Split' },
  { to: '/budgets', icon: HiChartPie, label: 'Budgets' },
  { to: '/settings', icon: HiCog6Tooth, label: 'Settings' },
];

export default function BottomNav() {
  const [keyboardVisible, setKeyboardVisible] = useState(false);

  useEffect(() => {
    const isNative = Capacitor.isNativePlatform();

    let removeNativeListeners: (() => void) | null = null;
    if (isNative) {
      let showHandle: { remove: () => void } | null = null;
      let hideHandle: { remove: () => void } | null = null;
      let unmounted = false;

      Keyboard.addListener('keyboardWillShow', () => setKeyboardVisible(true))
        .then((h) => { if (unmounted) h.remove(); else showHandle = h; });
      Keyboard.addListener('keyboardWillHide', () => setKeyboardVisible(false))
        .then((h) => { if (unmounted) h.remove(); else hideHandle = h; });

      removeNativeListeners = () => {
        unmounted = true;
        showHandle?.remove();
        hideHandle?.remove();
      };
    }

    const viewport = window.visualViewport;
    const updateKeyboardInset = () => {
      if (!viewport) return;
      const inset = Math.max(0, window.innerHeight - viewport.height - viewport.offsetTop);
      document.documentElement.style.setProperty('--keyboard-offset', `${Math.round(inset)}px`);
      if (!isNative) {
        setKeyboardVisible(inset > 80);
      }
    };

    updateKeyboardInset();
    viewport?.addEventListener('resize', updateKeyboardInset);
    viewport?.addEventListener('scroll', updateKeyboardInset);
    window.addEventListener('orientationchange', updateKeyboardInset);

    return () => {
      removeNativeListeners?.();
      viewport?.removeEventListener('resize', updateKeyboardInset);
      viewport?.removeEventListener('scroll', updateKeyboardInset);
      window.removeEventListener('orientationchange', updateKeyboardInset);
      document.documentElement.style.setProperty('--keyboard-offset', '0px');
    };
  }, []);

  return (
    <nav
      data-ios-liquid-tabbar="true"
      className={`lg:hidden fixed bottom-6 left-4 right-4 z-40 transition-all duration-300 ${keyboardVisible ? 'translate-y-full opacity-0 pointer-events-none' : 'translate-y-0 opacity-100'
        }`}
      style={{
        paddingBottom: 'var(--safe-area-bottom)',
      }}
    >
      <div
        className="flex items-center justify-around px-2 py-1.5 mx-auto max-w-[420px] rounded-[32px] border border-white/[0.06] bg-[#18181A]/90 backdrop-blur-2xl shadow-[0_24px_48px_rgba(0,0,0,0.8)]"
        style={{ minHeight: '4rem' }}
      >
        {navItems.map((item) => (
          <NavTabItem key={item.to} item={item} />
        ))}
      </div>
    </nav>
  );
}

function NavTabItem({ item }: { item: { to: string; icon: any; label: string } }) {
  return (
    <NavLink
      to={item.to}
      onClick={() => hapticLight()}
      className="relative flex min-h-[3rem] w-[3.5rem] flex-col items-center justify-center gap-1 rounded-2xl py-1.5"
      aria-label={item.label}
    >
      {({ isActive }) => (
        <>
          <item.icon
            className={`w-[21px] h-[21px] transition-colors duration-200 relative z-10 ${isActive ? 'text-[#2D8CFF]' : 'text-white/40'
              }`}
          />
          <span
            className={`text-[10px] font-medium tracking-wide relative z-10 transition-colors duration-200 ${isActive ? 'text-[#2D8CFF]' : 'text-white/40'
              }`}
          >
            {item.label}
          </span>
          {isActive && (
            <motion.div
              layoutId="bottomnav-dot"
              className="absolute -top-0 w-1 h-1 rounded-full bg-[#2D8CFF] shadow-[0_0_8px_rgba(45,140,255,0.9)]"
              transition={{ type: 'spring', stiffness: 500, damping: 30 }}
            />
          )}
        </>
      )}
    </NavLink>
  );
}
