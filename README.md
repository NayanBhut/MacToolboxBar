# Mac Toolbox

A native SwiftUI menu bar toolbox for macOS 13 and later. The current catalog contains 67 entries, including diagnostics, utilities and explicitly named system-setting shortcuts.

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

Before re-signing a development bundle, use **Restore Original Icon** in Settings if a custom Finder icon is applied. Finder custom icons add FinderInfo/resource-fork metadata: standard `codesign --verify --deep` still checks the sealed code and resources successfully, while `--strict` rejects that metadata. Restore removes the custom icon before strict verification and signing.

## Current improvements

- Category segments filter tools into Overview, System, Network, Cleanup, Tools and Dev. Selecting a different category clears global search and scrolls the tool list to the top. Favorites pin to Overview and remain visible in their home category.
- The menu bar clock schedules against whole system seconds, uses the current wall-clock time, continues in common run-loop modes, and resynchronizes after wake, clock, time-zone and locale changes.
- System Stats uses native process counters for interval CPU, a bounded 15-minute in-memory chart, configurable polling and the toolbox's own footprint, RSS and interrupt-wakeup readings.
- System Stats ranks process memory by physical footprint (`proc_pid_rusage`), matching Activity Monitor's Memory metric; RSS stays separate in Details and rows include PIDs. System RAM used is physical RAM minus free and cached pages, with speculative pages counted once. App, wired, compressed and other/unclassified usage are shown separately. Public VM counters and external apps sample independently, so small differences remain possible. See [Apple's memory-footprint explanation](https://developer.apple.com/videos/play/wwdc2022/10106/) and [Activity Monitor's memory categories](https://support.apple.com/guide/activity-monitor/view-memory-usage-actmntr1004/mac).
- Pomodoro accepts minutes and seconds from 1 second to 24 hours, remembers the configured duration and resets to it. Set Duration resets the session; +5 min extends the current timer (up to 24 hours). A ContinuousClock deadline includes sleep and catches up after delayed callbacks, preserving fractional remaining time across pause/resume. Active sessions stay in memory; disabling the module pauses them. The chosen duration is included in Settings Backup.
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

## Windows and Linux inspirations

These are native implementations of selected ideas, not ports or bundled copies of the original projects. They run only when invoked; no additional background service or third-party utility is installed.

| Mac Toolbox tool | Inspiration | Current scope |
| --- | --- | --- |
| File Use Inspector (Dev) | [PowerToys File Locksmith](https://learn.microsoft.com/en-us/windows/powertoys/file-locksmith) | Accessible open-file handles for a file or folder, using bounded lsof scans. Open handles do not prove an exclusive lock. No process termination. |
| Bulk Rename (Tools) | [PowerRename](https://learn.microsoft.com/en-us/windows/powertoys/powerrename) | Up to 100 regular files: literal replacement, prefix, suffix, numbering and final-extension preservation. Preview, collision checks, exclusive rename and session undo. No case-only or recursive folder renaming. |
| File Checksum Verifier (Tools) | [GtkHash](https://github.com/gtkhash/gtkhash) | Stream SHA-256, SHA-512 and legacy MD5; verify an expected bare hexadecimal digest. Cancels and rejects files that change during hashing. Two-minute limit. |
| File Compare (Dev) | [Meld](https://meldmerge.org/) | Read-only unified diff with optional whitespace ignoring and binary-difference notices. Up to 8 MiB per file, 8 seconds and 256 KiB output. No editing or merging. |
| Storage Explorer (System) | [ncdu](https://dev.yorhel.nl/ncdu) | Cached, navigable size-sorted folder tree. Allocated / logical bytes, hard-link deduplication, hidden files, explicit partial results. One volume, up to 50,000 entries / 20 seconds. Does not follow symlinks or delete data. |
| Text Workbench (Tools) | [PowerToys Advanced Paste](https://learn.microsoft.com/en-us/windows/powertoys/advanced-paste) | Replaces Clipboard Handoff. Trim, sort and deduplicate lines, format JSON, lines to JSON, CSV to JSON and JSON to CSV. Offline, explicit input/output previews, confidential copy marker on by default. No AI or automatic paste. |

Bulk rename never falls back to an overwriting rename. If a batch fails after some names changed, it attempts to roll those names back and retains undo records for any remaining changes. Undo refuses changed sources and occupied original paths. Review all filenames before applying a preview.

CSV imports need unique nonempty headers and consistent column counts. Values import as strings. CSV export quotes cells and prefixes formula-like content with an apostrophe for spreadsheet safety; that prefix changes the exported text deliberately. Text input is limited to 1 MiB and output to 4 MiB. Text contents are excluded from the Details diagnostic report.

## Binary Clock

The desktop clock is a compact 200 × 184 point window (plus its title bar), with a small grid and short stopwatch controls. The in-app preview uses the same compact grid.

Binary Clock (Tools) is a clean native implementation inspired by the local Desktop Binary Clock project by Kai Azim and Nayan Bhut. The original app's entry points, views, timers and private window APIs are not imported. It provides a six-column binary-coded decimal display and all 15 original light/dark palette colors, with 12/24-hour selection, a reading guide, optional template-image menu bar display and a movable desktop window that can join all Spaces. The desktop window opens only on request; it can optionally stay above other windows. Its position, color and display options are remembered. It uses public AppKit window APIs and the toolbox's whole-second scheduler, resynchronizing after system clock, time-zone and wake events.

The integrated stopwatch uses ContinuousClock elapsed time rather than counting timer callbacks. It includes sleep, supports start/pause/reset and survives switching views. It is session-only and pauses when the module is disabled. A hidden clock does not maintain its own timer unless the desktop window is open or the stopwatch is running; the menu bar uses the app's existing clock ticker. Original MIT attribution is preserved in [ThirdPartyNotices/Desktop-Binary-Clock-LICENSE.txt](ThirdPartyNotices/Desktop-Binary-Clock-LICENSE.txt) and in the app bundle's Resources/ThirdPartyNotices folder.

Settings and the Binary Clock card offer **Original**, **Clock** and **Binary Clock** app-icon previews with explicit Apply and Restore actions. These use newly drawn artwork. The app's existing menu bar display is configured separately. Finder uses a fixed icon (10:24:36 for Binary Clock); the Dock's binary icon shows live local 24-hour time when **Show app in Dock** is enabled. Dock visibility defaults off, matching the menu bar app's existing behavior. Finder custom icons are written only when Apply is clicked, through NSWorkspace; the app's bundled original icon remains intact. Failures leave the previous selection intact. App-icon and Dock preferences are included in Settings Backup.

## Icon artwork

The main icon uses a silver toolbox with a cyan latch on a navy tile. Clock and Binary Clock share the same materials and palette; their artwork omits tiny labels. Resolution-independent AppKit paths are the source for both the runtime variants and packaged main icon. The `.icns` includes all ten standard 16–1024 pixel representations. Size and background previews are in `Design/AppIcon-Preview.png`.

Regenerate assets from the repository root:

```sh
swiftc Sources/MacToolboxBar/BinaryClockReading.swift Sources/MacToolboxBar/ToolboxIconArtwork.swift Scripts/GenerateAppIcons.swift -o .build/generate-app-icons
.build/generate-app-icons
```

## Local data and permissions

Preferences use UserDefaults. Opt-in inspection history, manually saved change baselines and bounded sleep/wake battery events live under `~/Library/Application Support/MacToolboxBar/Inspections`. Report history can contain paths and system details; it is plaintext with owner-only file permissions. Use each tool's Clear report history action to remove its history. Turning report persistence off removes its archive and leaves the current session's in-memory reports available.

Browser tab enumeration uses macOS Automation permission; window management and browser-displayed tab memory require Accessibility. Calendar, screenshots and other permission-dependent tools explain their own access requirements. No new permission is granted automatically by the diagnostic tools.

The Git repository is local; no GitHub remote has been configured.
