# Mac Toolbox

A native SwiftUI menu bar toolbox for macOS 13 and later. The current catalog contains 61 entries, including diagnostics, utilities and explicitly named system-setting shortcuts.

## Run and verify

```sh
swift build
swift test
MACTOOLBOX_NATIVE_SMOKE=1 MACTOOLBOX_LAYOUT_SMOKE=1 swift test
MACTOOLBOX_CLOCK_SMOKE=1 swift test --filter wallClockTicksNearSystemSecondBoundaries
```

The native checks inspect the current Mac without invoking cleanup actions. The layout check instantiates every tool at three widths without starting modules. Tests of clipboard capture use a separate named pasteboard. Native sleep inspection records a local battery sample, just as the tool does.

The checked-in `.app` supplies packaging resources; its executable and local ad-hoc signature are ignored by Git. To update that development bundle after quitting it:

```sh
cp .build/debug/MacToolboxBar MacToolboxBar.app/Contents/MacOS/MacToolboxBar
codesign --force --deep --sign - MacToolboxBar.app
codesign --verify --deep --strict MacToolboxBar.app
open MacToolboxBar.app
```

Ad-hoc builds can require refreshing macOS privacy grants after their executable changes. Distribution with a stable signing identity is separate work.

## Current improvements

- The menu bar clock schedules against whole system seconds, uses the current wall-clock time, continues in common run-loop modes, and resynchronizes after wake, clock, time-zone and locale changes.
- System Stats uses native process counters for interval CPU, a bounded 15-minute in-memory chart, configurable polling and the toolbox's own footprint, RSS and interrupt-wakeup readings.
- Clipboard history remains in memory. Confidential and temporary copy markers are excluded; capture can be paused, the next change skipped and frontmost apps excluded by bundle ID. Generated passwords carry a confidential pasteboard marker. App-source exclusions are best effort for background copies.
- Inspection tools remember paths and options. Each keeps up to 10 recent structured reports, bounded to 2 MB; persistence is opt-in per tool. Reports can be compared for matching inputs or exported as text.
- Uninstall Review shows exact app/bundle-ID candidates and allocated sizes before any action. Related data starts unselected. The last operation can be restored while its items remain unchanged in Trash and original paths remain free. This restore record lasts for the current app session.
- Startup Inspector inventories user and local launch agents/daemons, job-file hashes, executable paths and signing metadata. Presence does not prove a job is loaded or trustworthy; this is not a complete persistence or malware scanner.
- Displays & Dimming shows modes, scaling, refresh rate, rotation, mirroring and HDR headroom. Software dimming uses captured gamma tables and restores them on normal quit or disable. It does not control the hardware backlight, contrast or monitor volume; external hardware controls remain future work.

## Browser memory: three different measurements

1. **Process RSS:** native process-level resident memory. Shared pages can be counted twice; it is not an exact per-tab total.
2. **Browser-displayed tab memory:** opt-in Accessibility reading of English Chrome/Brave tab labels. Only unique title matches are assigned. Values are rounded, may be cached, and are absent for many tabs. This needs an enabled Accessibility grant and is collected only on Refresh. The reader skips webpage accessibility subtrees and does not activate tabs.
3. **JavaScript heap:** optional connection to an already configured loopback debugging session. Heap excludes other native/GPU/browser allocations and may be shared within an isolate. The app does not restart or reconfigure the browser.

Safari has no supported equivalent for the browser-displayed tab reading in this implementation. Missing measurements stay unavailable; browser totals are never divided by tab count.

## Local data and permissions

Preferences use UserDefaults. Opt-in inspection history, manually saved change baselines and bounded sleep/wake battery events live under `~/Library/Application Support/MacToolboxBar/Inspections`. Report history can contain paths and system details; it is plaintext with owner-only file permissions. Use each tool's Clear report history action to remove its history. Turning report persistence off removes its archive and leaves the current session's in-memory reports available.

Browser tab enumeration uses macOS Automation permission; window management and browser-displayed tab memory require Accessibility. Calendar, screenshots and other permission-dependent tools explain their own access requirements. No new permission is granted automatically by the diagnostic tools.

The Git repository is local; no GitHub remote has been configured.
