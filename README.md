# SpendWise (Native-First Layout)

This repo is now split so native iOS work is isolated from the web shell.

## Native iOS workspace (primary)

- Xcode project: `/Users/dakshdesai/Documents/New project/SpendWise/ios/App/App.xcodeproj`
- Native Swift core: `/Users/dakshdesai/Documents/New project/SpendWise/native/SpendWiseNativeCore`

Open native app:

```bash
open "/Users/dakshdesai/Documents/New project/SpendWise/ios/App/App.xcodeproj"
```

The shared `App` scheme is configured for native prototype launch on Run.

## Web/Capacitor workspace (separate)

- Web app moved to: `/Users/dakshdesai/Documents/New project/SpendWise/web-app`
- All web source, Firebase functions, and Android project live there.

Run web app:

```bash
cd "/Users/dakshdesai/Documents/New project/SpendWise/web-app"
npm install
npm run dev
```

Capacitor iOS path in `web-app/capacitor.config.json` points to `../ios`.
