# Mac Toolbox

A native SwiftUI menu bar toolbox for macOS 13 and later. The current catalog contains 66 entries, including diagnostics, utilities and explicitly named system-setting shortcuts.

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

## Local data and permissions

Preferences use UserDefaults. Opt-in inspection history, manually saved change baselines and bounded sleep/wake battery events live under `~/Library/Application Support/MacToolboxBar/Inspections`. Report history can contain paths and system details; it is plaintext with owner-only file permissions. Use each tool's Clear report history action to remove its history. Turning report persistence off removes its archive and leaves the current session's in-memory reports available.

Browser tab enumeration uses macOS Automation permission; window management and browser-displayed tab memory require Accessibility. Calendar, screenshots and other permission-dependent tools explain their own access requirements. No new permission is granted automatically by the diagnostic tools.

The Git repository is local; no GitHub remote has been configured.
