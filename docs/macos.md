# macOS app guide

The macOS app imports monitor history into a local archive with multiple profiles. The CLI and libraries remain independently usable.

## Phase 1 — Application foundation

- Build a native SwiftUI app targeting macOS 15 or later.
- Store profiles locally with SwiftData. Persist a stable UUID, display name and color for each profile. Show initials using the display name.
- Support creating, selecting, renaming and deleting profiles. Remember the selected profile across launches. Validate names and handle storage failures visibly.
- Provide a sidebar and profile management screen.
- Test profile operations and persistence with isolated stores. Verify launch and selection in the app.

## Build and run

The app is source-only. Follow the [clone instructions](../README.md#native-macos-app) and keep the project inside the repository so Xcode can resolve the local Swift packages. Use macOS 15 or later and Xcode with the macOS 15 SDK or newer.

Open [Microlife.xcodeproj](../Apps/macOS/Microlife.xcodeproj), select **Microlife** and **My Mac**, then press **Command-R**. Leave the development team unset. Xcode handles local ad hoc signing automatically. You need no Apple developer account, certificate, notarization credentials or connected monitor to build the app.

Alternatively, run these commands from the repository root with Xcode selected.

```sh
xcodebuild -project Apps/macOS/Microlife.xcodeproj -scheme Microlife \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath .build/macOS build
open .build/macOS/Build/Products/Debug/Microlife.app
```

To update, quit the app, run `git pull --ff-only` and repeat the build. The local archive lives outside the checkout. Back it up before testing a database upgrade.

### Run the app tests

```sh
xcodebuild -project Apps/macOS/Microlife.xcodeproj -scheme Microlife \
  -destination 'platform=macOS' -derivedDataPath .build/macOS test
```

The shared scheme runs ProfileTests without hosting the app. Each test creates its own temporary database. Run `swift test` separately for the library. The project was generated with XcodeGen 2.45.3. When changing targets or adding source files, update [project.yml](../Apps/macOS/project.yml) as needed, run `xcodegen generate` from `Apps/macOS` and include the regenerated project. XcodeGen is optional for normal builds.

## Using profiles

Choose New Profile (Command-N), enter a unique name and choose a color. Names use 1–40 characters after trimming whitespace and ignore case when checking duplicates. A new profile becomes active immediately. Select a sidebar entry to switch or use Edit Profile (Command-E) to change the name and color without changing the UUID. The last selection is remembered. Confirming deletion permanently removes the profile. Deleting the active profile selects the first remaining name alphabetically. Unassigned readings and Trash remain accessible even without profiles.

SwiftData stores profiles and the active UUID in `~/Library/Application Support/Microlife/Profiles.store` and related files. CloudKit is disabled. The app creates no default profiles.

## Phase 2 — Local synchronization engine

The [import engine](imports.md) previews complete snapshots, reconciles occurrences per monitor and persists new readings and sessions together in the local store. Existing profile ownership survives replays. Ambiguous histories require an explicit decision. USB review uses this same engine.

## Phase 3 — USB detection and import review

1. Create any desired profiles first. Close other readers and attach the switched-off BP A200 AFIB with a Mini-B data cable. Check for three bars. The toolbar shows **Import from USB** when exactly one matching bridge is present. Press Command-I to open the import sheet, including connection instructions if disconnected.
2. Check that the connected hardware is the [supported monitor](usb.md#initial-mac-observation). The USB identifier cannot distinguish two physical monitors. Disconnect other matching devices. Select the saved name for this unit or give a new unit a unique local name. A single saved monitor is preselected. Use the same monitor entry for all people sharing that unit.
3. Choose **Save Monitor & Read** for a new monitor or **Read Monitor** for an existing one. Registration is saved before reading. The monitor name remains available if a download fails or you cancel review. Detection alone does not issue commands.
4. Inspect the date, time, blood pressure in mmHg, pulse in BPM, measurement mode and device indicator. Entries marked Saved retain their owners. New entries start Unassigned unless an optional default profile was explicitly selected for this monitor. Changing the default on the setup screen saves it immediately. A default only preselects ownership and never bypasses review.
5. Use **Assign all new readings to** for the batch, then change individual rows if needed. The bulk control shows Mixed for differing assignments. Choosing Unassigned preserves the reading without an owner. Changing the history match resets row choices. Recheck them before saving.
6. Choose **Import** to save the new entries together. Cancel discards unsaved readings and row choices. A complete repeat shows zero new readings. **Done** closes that preview without writing a session.

### When review needs a history match

A shorter history, ambiguous rollover, missing overlap or a backward clock blocks automatic matching. Check the selected monitor and dates first. Each nonzero choice reuses that many readings from the previous snapshot’s end for the start of the new one. Start fresh treats every incoming row as new and can duplicate prior entries. Confirming an empty history after a clear preserves the archive and resets the baseline. Cancel if uncertain. See [matching rules](imports.md).

### Handling errors

The monitor must be the only matching interface during the download. Disconnecting during a read cancels the transfer. A finished, validated preview remains available after unplugging. If the transfer times out, close other readers, reconnect and retry. A stale preview or invalid assignment must be reviewed again. Import leaves the clock, ID and monitor memory unchanged.

## Phase 4 — Measurement management

Select **All Measurements**, **Unassigned** or a profile, then open **History** to browse active readings. Click a time, SYS, DIA or BPM heading to sort. Select a row, Command-click several rows, Shift-click a range or press Command-A with the table focused. Use the controls above the table or right-click the selection.

- **Move to** assigns the selection to an existing profile or Unassigned. Rows leave a filtered view when they no longer match. Monitor values, original time, mode and AFIB status stay unchanged.
- **Statistics** lets you exclude or include readings. Excluded entries remain visible. Excluded readings stay out of Overview, Trends and Rhythm.
- **Move to Trash** (Command-Delete) hides entries from active views and statistics. Select **Trash** and **Restore** to recover them with their owner and previous statistics setting. Trash persists indefinitely. There is no permanent erase action.
- **Undo** (Command-Z) and **Redo** (Shift-Command-Z) apply to a whole measurement action, including mixed selections. Undo history ends when the session closes. Restore also works after relaunch.

### Deleting a profile

Use the profile menu and choose **Delete Profile**. If the profile owns readings, choose another profile, Unassigned or Trash before confirming. The first two choices change ownership even for entries already in Trash, which stay there. Choosing Trash removes ownership, so restored entries appear in Unassigned. Monitor defaults pointing to the deleted profile are cleared. Deletion permanently removes the profile and clears measurement Undo history.

None of these actions changes the monitor. Repeating a matched import shows **Saved**, **Excluded** or **In Trash** and preserves your changes. Always reuse the same saved monitor. See [import identity and matching limits](imports.md).

## Phase 4.5 — Manual clock sync

Open **Import from USB** (Command-I) with only your identified A200 AFIB attached. **Check Clock** takes a snapshot without saving a monitor or starting an import. Compare it immediately with the live Mac date, time and time zone. Verify the Mac settings first.

Choose **Sync Clock…**, verify the model and confirm. Keep the cable connected until verification finishes. If sync is unverified, use **Check Clock** before considering another attempt. The monitor may already have changed. [Protocol and limitations](clock.md) explain the checks. Sync is manual and never edits archived readings.

## Phase 5 — Overview, History, Trends and Rhythm

Select a profile in the sidebar. The four views share the date filter. Switching sidebar entries applies your Settings defaults, initially Overview and All dates. Empty archives offer USB import. Trash has its own restore table. Sidebar counts cover all dates.

| View | What it shows |
| --- | --- |
| Overview | Latest included result by monitor time, mode, device indicator, mean systolic and diastolic pressure, mean pulse and daily pressure chart. |
| History | Each active occurrence, including excluded rows. Sort the columns or use the [measurement controls](#phase-4--measurement-management). |
| Trends | Daily pressure in mmHg and pulse in BPM on separate scales. Select a chart position or choose a day in the table to inspect the nearest measured day across both plots. |
| Rhythm | Counts by mode (Standard, MAM, Unknown) and by AFIB status (Device alert, No alert, Not screened, Unknown). Each denominator is the number of included readings. |

### How the numbers are calculated

**All Measurements** keeps the full history available. If included readings belong to multiple owners, including a mix of assigned and unassigned entries, select a single profile to view statistics. Check ownership before interpreting **Unassigned** since that group can contain readings from different people.

**All dates** includes the complete scope. Last 7, 30 and 90 days include today on the Mac and the preceding 6, 29 and 89 calendar days respectively. **Custom dates** includes both endpoints. Filtering uses the date displayed by the monitor at measurement time. The app uses a Gregorian calendar with a fixed zero offset to keep wall dates stable across time zones and daylight-saving changes. This convention does not establish a device time zone.

Each included occurrence contributes once, even when two readings share a timestamp. One MAM record counts as one result. Overview divides each sum by the number of included readings. Each chart point uses only that day's readings. For example, two readings of 110 and 130 on Monday and one of 150 on Tuesday give daily means of 120 and 150 and an overall mean of 130. Values round to one decimal for display. No zero values are inserted for missing days. Measured days have equal horizontal spacing. Lines connect only consecutive calendar days and break wherever a day is missing. Vertical scales adjust to the data.

Exclusions and Trash apply before calculating the latest result, means, counts and chart points. Restoring a reading preserves its exclusion flag. A range with no included data shows an empty state. The [statistics implementation](../Apps/macOS/Microlife/Persistence/ReadingStatistics.swift) uses stored device flags and makes no clinical classification. See [device indicator decoding](usb.md) and [verification](validation.md#dashboard-verification).

## Phase 6 — CSV export, settings and accessibility

### Export measurements

1. Choose **File → Export CSV…** (Shift-Command-E) or the export toolbar button. This opens an archive-wide selection regardless of the current sidebar entry, highlighted rows or dashboard range.
2. Check one or more profiles. **Unassigned** is a separate selection. Choose **All dates**, a recent period or **Custom dates**. Both dates are inclusive and use the [dashboard calendar rules](#how-the-numbers-are-calculated).
3. Review the count. Profile names and excluded readings are off by default for each export. Trash is never included. Saving is unavailable until at least one reading matches.
4. Choose **Save CSV…**, select a private folder and confirm the filename. Cancel to leave the archive untouched. If writing fails, check folder permissions and free space before trying again.

**CSV files are unencrypted.** A synced folder may upload them. Even without names, timestamps and measurements can identify people. Exports are for analysis and sharing, not a complete backup. They omit raw records, device and profile IDs, import history and Trash.

### CSV format

The [exporter](../Apps/macOS/Microlife/Persistence/CSVExport.swift) writes UTF-8, comma-separated fields, a header and CRLF line endings. Each occurrence has one row, oldest first. It quotes fields containing commas, quotes or line breaks and doubles embedded quotes. Spreadsheet formula prefixes in names receive a leading apostrophe. Import the Profile column as text to preserve formatting.

| Column | Meaning |
| --- | --- |
| Monitor time | Original wall time as YYYY-MM-DD HH:mm without a zone |
| Profile | Numbered label based on the current sorted profile list, or the chosen name if enabled. Unassigned has its own label. Numbers can change when profiles change. |
| Systolic (mmHg), Diastolic (mmHg), Pulse (BPM) | Stored integer values |
| Mode | standard, mam or unknown |
| AFIB status | notScreened, noAlert, detected or unknown |
| Excluded | true or false for exclusion from statistics |

### Settings and keyboard access

Open **Microlife → Settings…** (Command-comma) to choose a default view and date range. These local preferences apply immediately and on later launches. **Restore Defaults** returns to Overview and All dates. The export sheet always starts with fresh selections. In a Debug temporary session only the archive is transient. Settings and explicitly saved files persist.

Use Tab and Shift-Tab to move between controls with macOS Keyboard Navigation enabled, Space to toggle a checkbox, Return for the enabled default action and Escape to cancel. Profile colors expose selection state. Measurement and import tables include units for assistive technology. Trend values also appear in the keyboard-accessible daily table. See [verification steps](validation.md#csv-and-settings-verification).

## Privacy and future phone sync

Keep data on the Mac by default. Avoid analytics, health data in logs and automatic uploads. Profiles separate views within the same macOS account and do not provide access control. Design local storage and backups with this limitation in mind.

The future phone companion can pair with a selected profile over an authenticated encrypted local connection. Use stable reading IDs for retry-safe transfer and HealthKit export. The [sync design](sync.md) records the proposed protocol and privacy considerations. Phone sync remains a future project.

## Verification

Run the synthetic tests above and follow the [live and manual checks](validation.md#macos-usb-import). Check persistence, upgrades and USB access with a local build. Keep personal readings and device captures out of the repository.
