import { Capacitor } from '@capacitor/core';
import { Keyboard, KeyboardResize } from '@capacitor/keyboard';
import { StatusBar, Style } from '@capacitor/status-bar';

export async function initializeIOSNativeChrome(): Promise<void> {
  if (!Capacitor.isNativePlatform() || Capacitor.getPlatform() !== 'ios') return;

  document.documentElement.classList.add('ios-native');

  await Promise.allSettled([
    StatusBar.setOverlaysWebView({ overlay: true }),
    StatusBar.setStyle({ style: Style.Light }),
    Keyboard.setResizeMode({ mode: KeyboardResize.Body }),
  ]);

  // Fallback: probe env(safe-area-inset-*) values and write them to
  // --native-safe-area-* CSS variables. The native Swift bridge also
  // injects these, but this covers the gap between page load and the
  // first native layout pass.
  requestAnimationFrame(() => {
    probeSafeAreaInsets();
  });
}

function probeSafeAreaInsets() {
  const sides = ['top', 'bottom', 'left', 'right'] as const;
  const el = document.createElement('div');
  el.style.position = 'fixed';
  el.style.visibility = 'hidden';
  el.style.pointerEvents = 'none';
  document.body.appendChild(el);

  for (const side of sides) {
    el.style.padding = '0';
    el.style[side === 'top' || side === 'bottom' ? 'paddingTop' : 'paddingLeft'] =
      `env(safe-area-inset-${side})`;

    const value = parseFloat(
      window.getComputedStyle(el)[side === 'top' || side === 'bottom' ? 'paddingTop' : 'paddingLeft']
    );

    if (value > 0) {
      document.documentElement.style.setProperty(
        `--native-safe-area-${side}`,
        `${value}px`
      );
    }
  }

  el.remove();
}
