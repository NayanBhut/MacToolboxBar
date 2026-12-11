# 🧰 Mac Toolbox

**A menu-bar toolbox for macOS** — one small popover panel (click the 🧰 icon in your menu bar) that keeps 69 everyday Mac tools in one place: system stats, disk cleanup, network checks, window tiling, developer utilities, and a tracker for your AI coding sessions.

Everything runs locally on your Mac. No account, no server, no analytics.

![platform](https://img.shields.io/badge/macOS-13%2B-blue) ![swift](https://img.shields.io/badge/Swift-6-orange) ![license](https://img.shields.io/badge/license-not%20specified-lightgrey) [![Build and Test](https://github.com/NayanBhut/MacToolboxBar/actions/workflows/build-and-test.yml/badge.svg)](https://github.com/NayanBhut/MacToolboxBar/actions/workflows/build-and-test.yml)

## ✨ Features

The panel is organised into six sections. Cards start **collapsed** (tap the ⌄ chevron on any card to expand it), and you can rearrange them with the ↑↓ arrows or star favourites to **Overview**.

### Overview
- **System Stats** — live CPU, RAM, network speed (down to 1-second updates), top processes, and the app's own usage
- **Quick Toggles** — one-tap Dark Mode, shared Keep-Awake switch
- **Menu Bar Clock / World Clocks** — clocks in the menu bar and around the world
- **Calendar** — your next 24 hours of meetings

### System
- **Disk & Storage** — free space per volume and your biggest home folders
- **Top 10 Largest Folders** ⭐ — ranks the largest subfolders of any folder (Home by default; standard folders like Desktop/Documents are skipped). **Rescans automatically every hour** and sends a notification when each scan starts and finishes. **Reveal** opens a folder in Finder, **Move to Trash** is recoverable until you empty Trash
- **Battery & Power**, **Quick Actions** (lock, sleep display, restart, shut down)
- **Focus & Privacy** — Do Not Disturb status, camera-in-use check
- **Window Manager** — tile the front window left / right / full
- **Context Profiles** — one-tap bundles (Dark Mode + DND + keep awake…), with *Restore Normal*
- **Storage Explorer** and **Disk Space Explainer** — see what's really eating your disk, including APFS snapshots
- **Sleep & Battery Detective**, **What Changed?** (baseline diff of jobs, ports, DNS, proxy…), **Displays & Dimming**, **Software Update**, **Launch Agents**, **Startup Inspector**

### Network
- **Network Info** — Wi-Fi, local & public IP (with copy buttons)
- **Speed Test** — Apple's `networkQuality` benchmark with history
- **Ping**, **Privacy Monitor** (which apps are connected to the internet right now)
- **Ports & Processes** — who is listening on which port, how much RAM they use, Kill button
- **Browser Tabs** — tabs open in Chrome / Brave / Safari, with memory grouped per browser

### Cleanup
- **Trash** (size + empty), **App Uninstaller** (app + its data files, with undo), **Cleaner** (purge inactive RAM), **Mole Cleaner**, **Dev Cache Cleaner**, **Deep Clean** (DerivedData, simulator leftovers, backups…)

### Tools
- **AI Sessions** ⭐ — every AI coding session on this Mac in one list: **OpenCode, Codex, Claude Code, Continue**. Each row shows the project, date, size/message count and a snippet of the first prompt so you know what it was about. **Copy Resume Cmd** copies the terminal command to reopen it, **Finder** reveals its storage, **Delete** removes it (to Trash for file-based sessions; permanently via the OpenCode CLI)
- **Clipboard History** (memory-only, confidential copies filtered out), **Clipboard Contents**
- **Screenshots** and **Screenshot + OCR** (drag a region, get its text)
- **QR Code**, **Color Picker**, **Pomodoro timer**, **Scratchpad**, **Password Generator**, **Unit Converter**, **Snippets**, **Text Workbench**

### Dev
- **Developer Tools** (run shell commands in any folder), **Git Dashboard** (all your `~/Projects` repos and uncommitted changes), **Docker** (start/stop containers, prune images), **Homebrew**, **JSON Tools**, **Encoding Tools** (Base64, SHA-256, UUID, regex…), **Project Resource Map**, **Xcode Signing Doctor**, **Environment Inspector**, **File Compare**, **File Use Inspector**, **Settings Backup** (export/import your whole setup as JSON)

## 🚀 Build & run

**Requirements:** macOS 13 or later, and a Swift 6 toolchain (Xcode 16+).

```sh
# 1. Build the release binary
swift build -c release

# 2. Put it in the app bundle, clean stray Finder metadata, and sign it
xattr -cr MacToolboxBar.app
cp .build/release/MacToolboxBar MacToolboxBar.app/Contents/MacOS/MacToolboxBar
codesign --force --sign - MacToolboxBar.app

# 3. Launch it — then click the 🧰 icon in your menu bar
open MacToolboxBar.app
```

> **It has no Dock icon by default** — that's normal for a menu-bar app. The 🧰 icon (plus optional stats/clock text) in the **top-right menu bar** is the app. You can enable "Show in Dock" in Settings if you prefer.

> Re-signing resets macOS privacy grants (Automation, Screen Recording, Accessibility…), so macOS may ask again the first time you use Browser Tabs, Screenshot OCR, etc. after an update.

## 🧭 Using the panel

- **Sections** — Overview · System · Network · Cleanup · Tools · Dev tabs at the top; the **search box** jumps straight to a tool by name
- **⌄ chevron** — collapse/expand each card (all start collapsed on launch)
- **☆ star** — pin a tool to **Overview**
- **↑↓ arrows** — reorder cards (remembered between launches)
- **↻ button** (header) — manually refresh the live cards on screen. Automatic refreshing is **off by default**; turn it on in ⚙ Settings if you want Disk/Ports/Network to re-check every few seconds while the panel is open. (Top 10 Folders and System Stats have their own schedules regardless.)
- **⚙ Settings** — choose which modules are enabled, menu-bar appearance, launch at login, auto-refresh, and export/import your setup

## 🔐 Privacy & permissions

Local-first by design: tools read local state (processes, files, shell commands) and only touch the network when **you** press a button that needs it — Speed Test, public-IP lookup, Ping, and the Software Update check.

Some tools need macOS permissions, and say so on their card:

| Permission | Used by | Why |
|---|---|---|
| Accessibility | Window Manager, Browser Tabs memory | Tiling windows; reading tab labels |
| Automation | Browser Tabs | Listing/closing tabs in Chrome, Brave, Safari |
| Calendars | Calendar card | Your next meetings |
| Screen Recording | Screenshot + OCR | Reading text from a screen region |
| Notifications | Top 10 Folders | "Scan started / completed" alerts |
| Location Services | Network Info | macOS redacts the Wi-Fi name without it |

**⚠️ About deleting things:** file deletions from this app go to the **Trash** (recoverable) unless a card says otherwise. Emptying the Trash, Deep Clean, and OpenCode session deletion are **permanent**. Admin tools (Flush DNS, Purge Memory) ask for your macOS password in a system dialog.

## 🧪 Tests

```sh
swift test
# Native smoke checks (exercise the real machine, read-only):
MACTOOLBOX_NATIVE_SMOKE=1 MACTOOLBOX_LAYOUT_SMOKE=1 swift test
```

## 🗂 Project layout

```
Sources/MacToolboxBar/   All app code — mostly one file per tool/module
MacToolboxBar.app/       App bundle shell (Info.plist, icons).
                         The built executable is git-ignored; see Build above.
Package.swift            SwiftPM manifest (macOS 13+, links EventKit + Vision)
Tests/                   Swift Testing suite + fixtures
```

### Adding a tool

1. Create a `Module` (see `Module.swift`) — `id`, `title`, `symbol`, `defaultPresets`, `view`, `commands()`, `start()`/`stop()`.
2. Register it in `Modules.all()` (`OtherModules.swift`).
3. Add its one-line explanation to `moduleInfo` and its section to `moduleCategory` (`Views.swift`) — every card must explain itself.
4. Optional live data: set `autoRefreshInterval` **and implement it as a protocol requirement chain** (it already is one — overriding only in a class extension will silently never fire through `any Module`).
5. Keep `start()` free of synchronous `AppState.shared` access (it runs mid-init); defer with `DispatchQueue.main.async` if needed. Never use `LazyVGrid`/`LazyVStack` inside panel cards — they render nothing there; pair items manually like `CardRow` does.

## 🛠 Troubleshooting

- **App looks "not running"** — it's menu-bar only; check the top-right menu bar, not the Dock. If it vanished after a restart, enable *Launch at Login* in Settings.
- **`codesign` says "resource fork / detritus not allowed"** → run `xattr -cr MacToolboxBar.app` before signing (step 2 above).
- **Wi-Fi name shows "redacted"** — macOS hides network names from apps without Location Services permission; the card explains this inline.
- **Panel sections look stale** — press the header **↻** button, or enable *Auto-refresh live cards* in Settings.

## 📄 License

No license file yet — source is published for reference. Please ask before reusing code commercially.
