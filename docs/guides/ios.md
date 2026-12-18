# iPhone companion

The companion lets you explore three tabs with synthetic readings. The app starts with an empty archive. It can receive a reviewed Mac profile. Apple Health export is optional. Direct monitor access and manual entry are unavailable. See the [roadmap](../development/ios-plan.md).

## Build and run

From the repository root, open the checked-in project.

```sh
open Apps/iOS/MicrolifePhone.xcodeproj
```

Select **MicrolifePhone** and an installed iPhone simulator running iOS 17 or later. Press **Command-R**. The project resolves MicrolifeKit from this checkout. No signing team or project generator is needed for the simulator.

For your own iPhone, select the app target under **Signing & Capabilities**, choose your local development team, and use a unique bundle identifier if needed. Select the connected iPhone and run from Xcode. Keep personal signing changes out of contributions. Changing the identifier creates a separate app container.

## Connect to a Mac

Use [Pair a Mac and iPhone](pairing.md) to enroll a device and verify the connection from Settings. Then [sync your measurements](phone-sync.md). Pairing and transfer are unavailable in sample mode.

## Explore sample readings

Tap **Explore sample readings**. Use **Exit sample mode** in the toolbar or Settings to discard the session. Relaunching also returns to the local archive. Sample charts end on February 29, 2024. Five samples are stored in memory and four count toward summaries.

- **Overview** starts with the latest included measurement, independent of the selected period. W covers the last seven days through today. D covers one day, M covers 30 days, and 6M and Y cover the last six or twelve calendar months. Swipe the date header or use the arrows to change periods. Tap **Today** to return. Long periods include the current partial month.
- Both charts connect points across gaps. D shows individual measurements at their recorded times. W and M show daily averages, 6M shows averages for weeks starting Monday, and Y shows monthly averages. Turn on **Show individual readings** to display each measurement at its recorded minute in any period. A chart with one point shows a marker.
- Tap or drag across either chart to select the nearest point in both charts. The link below the charts opens the readings contributing to that point. Clear the selection to see the full period again. Each reading counts equally toward the period average, regardless of the chart setting. Highlights compare the preceding period and link to **AFIB indicators** for the selected range. Not screened and Unknown remain separate from No alert.
- **History** groups measurements by monitor day, newest first. Use the filter menu to choose a calendar date, statistics inclusion or an AFIB indicator. Tap a row for the recorded values, measurement mode and indicators. Monitor times are displayed without time zone conversion.
- **Settings** lets you enter or leave sample mode. Outside sample mode choose **Pair with Mac**, or **Mac connection** for sync status, stored count, testing and **Sync now**.

## Apple Watch & Activity

The separate **Apple Watch & Activity** card appears below the blood pressure and heart rate charts on Overview. Tap **Connect Apple Health** and grant read access to the metrics you want to display. Use the date arrows to move back from Today.

The heart rate chart shows Apple Watch readings, including readings recorded during walking workouts. Steps, walking and running distance, and workouts come from Apple Health across all available sources. The 45-minute daily walking goal counts recorded walking workouts, excluding pauses and overlapping workout time. General step counts alone do not establish walking minutes.

Record an **Outdoor Walk** or **Indoor Walk** on your Watch to review your walking heart rate and count the workout toward the goal. Open Microlife on your iPhone to refresh after Health has received the workout. The card shows saved Health data and does not stream live heart rate. Turn off **Show activity** in Settings to hide the card.

## Apple Health

Use a physical iPhone and a development profile with HealthKit enabled. Keep the same bundle identifier when updating your installation. Connect the Mac and [sync your own profile](phone-sync.md) first.

1. Open **Settings → Apple Health**. Check the synced measurements in History and confirm **This synced profile is mine**. Never use a shared profile containing other people's measurements.
2. Verify the monitor time zone. Choose **Include heart rate** if wanted. The blood pressure pair is always requested. AFIB and MAM stay local.
3. Turn on **Automatically save new readings** for future measurements. To start fresh, leave all historical rows unselected and tap **Apply settings**. To import history, select the desired rows and tap the save button. For the first check, select a single reading that is missing from Health.
4. Confirm and allow read and write access for the chosen metrics, including full history. Check the timestamp and values in Health before selecting additional history. If permission was previously refused, check Microlife's access in Health.
5. Continue importing on the Mac. Open Microlife on the iPhone to receive changes. Check the last save and any skipped entries in Settings. Turning off automatic export leaves Health data intact.

### Duplicate protection

Each measurement has a stable identity. Pressure and pulse have separate progress records, so a pulse failure does not repeat a pressure write. Microlife checks Health for the sample identifier and for existing samples starting in the same monitor minute. Either pressure component blocks the entire pressure pair. A heart rate from a watch can block pulse without blocking pressure. Two genuine measurements during the same minute may therefore result in only one export per metric. The original archive is unchanged.

A failed lookup leaves that entry pending. On iOS 27 and later, known limits on readable history also hold older entries. [Apple’s permission model](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data) hides read denial. With incomplete access, Microlife may miss entries from other sources. Clock differences, concurrent imports or manual entries at a different time can also bypass the check. Avoid running another importer for the same measurements.

The protected sync record tracks successful writes and overlaps. Removing the local copy or reinstalling can remove this record. Recheck Health before exporting history again. Microlife never deletes Health entries or propagates corrections automatically. Review changes and removals in Health. Automatic export excludes readings present at activation, measurements at or before activation, excluded records, future times and ambiguous or nonexistent local times. Changing the monitor zone while automatic export is enabled starts a new cutoff. Export is one-way and runs in the app, without a background service.

## Local storage

[PhoneStore](../../Apps/iOS/Microlife/Persistence/PhoneStore.swift) opens a SwiftData store under Application Support at `Microlife/Phone.store`. The directory requests complete file protection and is excluded from backup. CloudKit is disabled. Removing the app or losing the device can lose the local archive. If opening fails, unlock the phone, check free space and tap **Try Again**. The app never silently resets the archive.

An empty store is unbound. The first saved batch establishes one profile through its rows, including trashed rows. The store rejects missing or mixed owners, a different profile and conflicting copies of one UUID within a batch. Replaying a UUID updates that occurrence. Different UUIDs survive even with identical values and times. Trash is hidden and excluded readings stay in History. These rules cover local saves. The [Phase 2 receiver](../development/phone-transfer.md) also checks source identity and revision order. The authenticated receiver binds the copy to the paired identities, including when the profile is empty.

## Verification

Press **Command-U** or substitute an available simulator UUID below.

```sh
xcrun simctl list devices available
xcodebuild -project Apps/iOS/MicrolifePhone.xcodeproj -scheme MicrolifePhone \
  -destination 'platform=iOS Simulator,id=YOUR-SIMULATOR-UUID' \
  -derivedDataPath .build/iOS -parallel-testing-enabled NO test
swift test
```

[Store tests](../../Apps/iOS/Tests/PhoneStoreTests.swift) use isolated memory stores and a temporary disk directory. [Navigation tests](../../Apps/iOS/UITests/NavigationTests.swift) launch with the Debug-only `--temporary-store` argument, open a sample detail, visit every tab and exit to an empty archive. Package tests cover shared validation. For a manual check, run normally, enter sample mode and terminate the app. Reopen it and verify the empty archive returns.

After changing [project.yml](../../Apps/iOS/project.yml) or adding source files, regenerate with `(cd Apps/iOS && xcodegen generate)` and review the shared project and scheme. The initial project used XcodeGen 2.45.3.

[Documentation index](../README.md)
