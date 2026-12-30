<p align="center">
  <img src="logo.png" width="128" alt="AppLocker logo">
</p>

<h1 align="center">AppLocker</h1>

<p align="center">
  Lock individual macOS apps behind Touch ID or a password.<br>
  Locked apps are hidden the moment they launch or come to the front — until you unlock them.
</p>

<p align="center">
  macOS 13+ · Apple Silicon · Menu-bar app (no Dock icon, no Cmd+Tab entry)
</p>

> **Compatibility:** Apple Silicon Macs only (M1 or newer, `arm64` binary — Intel Macs are not supported) running **macOS 13 (Ventura) or later** (the minimum supported version).

---

## Features

- 🔒 **Per-app locking**
  - Add/remove locked apps with the built-in picker (multi-select). Each entry shows its icon, name, bundle ID, and current Locked/Unlocked state.
  - Opening, launching, or switching to a locked app hides its windows instantly and covers **every display and every Space** — including fullscreen apps — with the unlock overlay.
  - Locked apps keep running in the background; their state is preserved and nothing is force-quit.
  - Finder and AppLocker itself can't be locked, and adding the same app twice is rejected automatically.
- 👆 **Touch ID first, password fallback**
  - The overlay asks for Touch ID automatically; you can also tap **Use Touch ID** yourself.
  - Cancel the prompt (or tap **Use Password…** in it) and type your AppLocker password — `Enter` or **Unlock** submits.
  - Wrong passwords get an error and the field clears. If a locked app quit while locked, unlocking relaunches it for you.
- 🕶️ **Fully opaque lock screen**
  - Nothing of the locked app is visible behind the overlay.
  - **Close** (or `Esc`) re-hides the app and dismisses the overlay; the app stays locked until you authenticate.
- ⏱️ **Auto-lock rules**
  - Re-lock an app after you switch away from it (immediately, or after 1–120 minutes).
  - Lock everything after the whole system sits idle (1–120 minutes).
  - Lock everything when the screen locks or the Mac sleeps.
- ⌨️ **Global shortcut** — `⌘⇧L` locks all apps from anywhere; if you're inside a locked app at the time, its unlock overlay appears.
- 🍎 **Menu-bar only, optionally invisible**
  - No Dock icon and no Cmd+Tab entry. The shield menu offers Open AppLocker and Lock All Now.
  - An optional setting hides the menu-bar icon completely — reopen AppLocker from Finder whenever you need it (a **Quit** button also lives in the main window).
- 🔐 **Password management built in** — set your password on first run and change it anytime (current password required, with confirmation). Only a salted SHA-256 hash is stored, on your Mac.
- 🚫 **No special permissions** — locking, the overlay, and the global shortcut work without Accessibility or Screen Recording grants.
- 💾 **Persistent settings** — your lock list and all options survive relaunch.
- 💻 **Local only** — no network, no telemetry, no accounts. Settings and your password hash never leave your Mac.

## Screenshots

<p align="center">
  <img src="docs/main-window.png" alt="AppLocker main settings window" width="720">
</p>
<p align="center"><em>Main window: locked apps list, auto-lock settings, and security</em></p>

<p align="center">
  <img src="docs/lock-screen.png" alt="AppLocker unlock overlay with Touch ID and password options" width="720">
</p>
<p align="center"><em>Unlock overlay: Touch ID is asked automatically, with password fallback</em></p>

## Requirements

- macOS 13 (Ventura) or later — minimum supported version
- Apple Silicon Mac (M1 or newer) — Intel-based Macs are not supported (the binary is `arm64` only)
- Touch ID is optional — password unlock works on any Mac

---

## Install (download)

1. Download **`AppLocker.zip`** from the [Releases](../../releases) page.
2. Unzip it and move **`AppLocker.app`** to your `/Applications` folder.
3. First launch only: AppLocker is ad-hoc signed (not notarized by Apple), so Gatekeeper will warn that it can't verify the app. **Right-click `AppLocker.app` → Open → Open** to confirm once. (Alternatively, after a blocked launch, use **Open Anyway** in System Settings → Privacy & Security.) Only do this with a copy downloaded from this project's releases.
4. Launch AppLocker. A shield icon appears in the menu bar — AppLocker intentionally has no Dock icon and doesn't appear in Cmd+Tab.

## First-time setup

1. In the **Security** section, choose an AppLocker password (at least 4 characters). If your Mac has Touch ID, you'll also be able to unlock with your finger.
2. In the **Locked Apps** section, click **Add App…** and select one or more apps from `/Applications`.
3. Optional: adjust the **Auto-Lock** settings and turn off **Show AppLocker icon in the menu bar** if you want AppLocker completely out of sight (reopen it from Finder/Applications to reach settings; there's also a **Quit** button in its main window).

## Everyday use

- **Opening a locked app** (from Dock, Launchpad, Finder, Spotlight, or Cmd+Tab) hides it immediately and shows the unlock overlay.
- **Opening AppLocker itself** also asks for Touch ID or your password once you've set one up — the settings window stays behind the lock screen until you verify.
- **Touch ID** is requested automatically. Authenticate with your finger, or cancel and type your password, then press `Enter` or click **Unlock**.
- **Close** / `Esc` dismisses the overlay and keeps the app hidden and locked.
- **`⌘⇧L`** locks all apps instantly, from any app.
- The **menu-bar shield menu** can reopen the main window or lock everything now.

### Good to know

- Locked apps **keep running** in the background (their state is preserved); only their windows are hidden. Because of that, macOS still lists them by name/icon in the Dock and Cmd+Tab — their *contents* are never visible while locked.
- A locked app may flash on screen for a split second when launching. macOS doesn't let ordinary apps intercept a launch earlier than this; the app is hidden immediately after.
- Finder and AppLocker itself can't be added to the lock list (protecting them keeps your Mac usable).
- Your password is stored as a salted SHA-256 hash in your user defaults — fine for personal use against casual access, but AppLocker is not a substitute for your Mac login password, FileVault, or screen-lock settings.

---

## Build from source

Prefer to build it yourself? You only need the Swift toolchain — full Xcode is **not** required.

### Prerequisites

- macOS 13+ on an Apple Silicon Mac
- Swift toolchain: install Xcode from the App Store, or the Command Line Tools:

  ```bash
  xcode-select --install
  ```

### Build & install

```bash
git clone <this-repository-url>
cd AppLocker
./build.sh
```

`build.sh` compiles the app in release mode, assembles `AppLocker.app` (bundle, `Info.plist`, icon), applies an ad-hoc code signature, and creates `AppLocker.zip` alongside it. Then:

```bash
cp -R AppLocker.app /Applications/
open /Applications/AppLocker.app
```

Because you built it locally, it normally opens without Gatekeeper warnings. Re-run `./build.sh` after any code change to rebuild.

### Project layout

```
Package.swift                  SwiftPM package (macOS 13+)
Sources/AppLocker/
  AppDelegate.swift            App entry point, main window, menu-bar item
  LockManager.swift            Lock list, monitoring, timers, auth, hotkey
  Overlay.swift                Full-screen unlock overlay + password field
  ContentView.swift            Main settings window
Info.plist                     Bundle metadata (accessory/menu-bar-only app)
Resources/AppLocker.icns       App icon
logo.png                       README logo
docs/                          README screenshots
LICENSE                        Apache-2.0 license
build.sh                       Build, bundle, sign, and zip in one step
```

### Customizing the bundle ID

If you fork or rebrand AppLocker, change `CFBundleIdentifier` in `Info.plist` before running `./build.sh`. Settings (including the password hash) are stored under that bundle ID.

---

## Troubleshooting

**macOS says the app is damaged or can't be verified.**
That's the not-notarized warning above: right-click the app → **Open** once, or System Settings → Privacy & Security → **Open Anyway**. Make sure you downloaded it from this project's releases.

**Touch ID isn't offered.**
Your Mac either has no Touch ID sensor (password entry always works) or Touch ID isn't enrolled for your user. Check System Settings → Touch ID & Password.

**I forgot my AppLocker password.**
There is no recovery by design. Quit AppLocker, delete its defaults, and set a new password on next launch (your lock list and settings reset too):

```bash
pkill -x AppLocker
defaults delete com.personal.applocker
```

**I hid the menu-bar icon and want settings back.**
Open `AppLocker.app` from Finder or `/Applications` — the main window appears. Re-enable **Show AppLocker icon in the menu bar** there.

**The shortcut doesn't work.**
Another app may already own `⌘⇧L` (the first app to register a system hotkey keeps it). Check shortcuts in the conflicting app, or quit it and relaunch AppLocker.

## Privacy

AppLocker makes no network connections and collects nothing. Everything — lock list, settings, and the salted password hash — is stored locally in `~/Library/Preferences/com.personal.applocker.plist`.

## License

Licensed under the Apache License 2.0 — see [LICENSE](LICENSE).
