# Compatibility and validation

## Tested configuration

On 16 December 2026 the release CLI was tested on an Apple silicon Mac running macOS 27.2.1 with Swift 6.4.4 and Xcode 27.3. The device was a BP A200 AFIB with a Prolific USB HID bridge, VID/PID `067b:2330`, usage page `0xff00`, usage `1` and version code `43`. Disconnect and reconnect identified the interface. The built-in macOS HID driver handled access.

| Check | Evidence | Remaining limits |
| --- | --- | --- |
| Live communication | Version and history requests completed on the same connection. Both checksums passed. | One revision tested. USB IDs may be shared. |
| Repeatability | Two release CLI reads produced identical tables. All dates, times, pressure values and pulses matched the earlier decoder output. | A repeated result cannot independently verify the physical display. |
| Mode and rhythm | Standard and MAM markers matched the Windows BPA+ 3G parser. | Positive alerts and conflicting markers have synthetic coverage only. |
| Capacity and errors | Synthetic tests cover zero and 200 entries, invalid framing, invalid calendar fields, duplicate records and fragmented input. | Physical empty, full, rollover and interrupted transfers remain unverified. |
| Portability | The decoder and snapshot comparison are independent of IOKit. Clock handling uses Foundation. | Windows and Linux builds and native USB access remain untested. |

No personal readings or device captures are included. The [protocol notes](../protocol/usb.md) document the byte-level evidence.

## Reproduce the checks

Start with [package tests](swift.md#validation) and [macOS tests](swift.md#run-the-macos-tests) without a device. The following live checks read the monitor. The [manual clock write test](#manual-clock-write-test) changes device time and is separate.

1. Close BPA+ and other readers. Use only one reader at a time, including when running integration tests.
2. Identify the [connected hardware](../protocol/usb.md#checklist-for-validating-another-unit) before sending requests.
3. Follow the [display comparison steps](../guides/cli.md#verify-against-the-display). Compare two consecutive reads without intervening measurements, then independently check stored entries on the monitor. Verify standard and MAM mode separately where the display allows it.
4. After the next ordinary measurement, repeat the read. Below capacity, expect one extra entry. At capacity, check whether the oldest entry was replaced. Keep any comparison data local.
5. Report the platform, hardware revision and checks that passed or failed using the [contribution guide](../../CONTRIBUTING.md#report-a-device-or-a-problem).

## iPhone foundation

Follow the [iPhone test instructions](../guides/ios.md#verification). The iPhone app targets iOS 17. Simulator testing on iOS 27.2 with Xcode 27.3 covers synthetic data only. The minimum OS, physical iPhone file protection while locked and HealthKit require separate checks.

## Encrypted connections

On 17 December 2026, the [pairing suite](../protocol/pairing.md#verification) passed on macOS and in an iOS 27.2 simulator. Tests used TLS loopback, including two separate identities, manual approval state, reconnect, changed pins, replay, malformed or expired invitations, cancellation and revocation. The Mac generated and decoded a synthetic QR. The simulator opened pairing from Settings and checked sample mode isolation. The Mac also passed a local Bonjour enrollment and no-change exchange. This test temporarily advertises an opaque service on your local network and uses no personal readings.

```sh
MICROLIFE_BONJOUR=1 swift test --filter PairingTests.testLocalBonjourSync
```

The persistent service tests exercise connection checks, missing profile permission, repeated sync and revocation on one listener. A disk test verifies sharing survives reopening and is scoped to the paired identities.

The [Mac delivery tests](../../Apps/macOS/Tests/PhoneDeliveryTests.swift) use the production sender, authenticated TLS connections and phone receiver. They cover failures before and after the receiving store saves, recovery after reopening, stale reviews, reassignment, replay, exclusion, Trash and restoration. The [frame tests](../../Tests/MicrolifePairingTests/SyncFrameTests.swift) check limits, truncation and invalid receipts. The iOS suite also checks isolation across peer identities and explicit removal of a synced copy.

For a [physical-device run](../guides/phone-sync.md), compare the complete reviewed profile with the phone after initial delivery and after relaunch. Repeat the check with no changes. Verify the Mac shows a confirmed timestamp and the phone count stays constant. Reassignment and destructive recovery checks should use a disposable profile and a separate test phone. Do not upload archives, screenshots or QR codes.

The first physical iPhone test timed out during discovery. A revised build uses explicit Bonjour browsing. The tester subsequently confirmed successful Mac-to-iPhone sync. This manual check did not establish record-by-record parity or exercise recovery on the phone.

## macOS USB import

The app was tested with the identified Prolific unit using an isolated SwiftData store. The live integration test detected a single candidate, checked that the preview wrote no readings, assigned every row to a test profile and compared every archived raw record, timestamp, pressure, pulse, mode, indicator and owner with the decoded input. The management check moves the full selection to another profile, unassigns it, excludes it and moves it to Trash. A second download must match every reading, show all rows in Trash and add zero. The test restores the batch, undoes and redoes all five actions and checks the original UUIDs. A separate run through the SwiftUI sheet confirmed the first import and the repeated preview with retained owners. These checks compare software outputs. Independent display verification and physical disconnect, multiple-device and rollover scenarios remain separate checks.

On 2026-12-17 the opt-in test verified 21 live readings through [transfer v1](phone-transfer.md). The Mac test target compiles the iPhone storage source and uses an in-memory receiver. It compared all decoded occurrences and monitor IDs, replayed the initial bytes, checked an unchanged snapshot, then verified 21 removals after reassignment in the temporary archive. The Phase 4 extension also sent all 21 through mutually authenticated TLS over loopback, compared every visible field and UUID, repeated with no changes and verified removal after reassignment. It did not connect to a physical iPhone or write the monitor clock. The independent simulator suite uses synthetic data.

### Automated tests

The [normal Xcode suite](swift.md#run-the-macos-tests) skips hardware access. Synthetic tests cover monitor naming, defaults, mixed owners, explicit Unassigned, retained ownership, invalid assignments, review decisions and reopening a local store. [Management tests](../../Apps/macOS/Tests/ManagementTests.swift) cover persistence across relaunch, mixed selections, Undo and Redo, invalid destinations and profile deletion. The [opt-in hardware test](../../Apps/macOS/Tests/HardwareImportTests.swift) requires exactly one identified monitor with a nonempty, unambiguous history. Close other readers and avoid taking measurements during the test.

```sh
TEST_RUNNER_MICROLIFE_LIVE=1 xcodebuild \
  -project Apps/macOS/Microlife.xcodeproj -scheme Microlife \
  -destination 'platform=macOS' -derivedDataPath .build/macOS \
  -only-testing:ProfileTests/HardwareImportTests/testConnectedMonitorRoundTrip test
```

Optionally set `TEST_RUNNER_MICROLIFE_EXPECTED_COUNT` to the expected record count in the same command. Check that the test actually ran rather than being skipped. The test stores readings in memory only. Keep test output and screenshots private.

### Manual verification

For a disposable session, build Debug and run `open -n .build/macOS/Build/Products/Debug/Microlife.app --args --temporary-store`. Verify the **Temporary archive** banner before proceeding. Settings and exported files persist after quitting. Release builds ignore the argument. Create synthetic profiles, follow the [import procedure](../guides/macos.md#usb-detection-and-import-review) and quit the temporary app afterward.

- Open the sheet without a monitor, attach one and check that the action becomes available. Multiple matching interfaces should block reading.
- Cancel a download or unplug mid-transfer. Check that no partial readings appear on retry.
- Change the batch owner, override a row and leave another unassigned. Cancel before saving, then retry and check that no readings were written.
- Save, reopen the same monitor, and verify zero new rows and the original owners. Change the default and confirm it does not move prior readings.
- Test ambiguous matches and resets with synthetic histories. Never erase a monitor just to exercise the review dialog.
- Select readings from two profiles in All Measurements. Move them together and undo once. Verify each original owner and the sidebar counts.
- Exclude a row, trash it, repeat the preview and verify In Trash. Restore and verify Excluded. Check Command-Z and Shift-Command-Z.
- With disposable profiles, cancel profile deletion first. Then choose a destination and verify that existing Trash entries stay hidden until restored.

## Dashboard verification

[Statistics tests](../../Apps/macOS/Tests/StatisticsTests.swift) cover different numbers of readings per day, leap day, whole-day boundaries, empty selections, mixed owners, device flags, exclusions and Trash. [Filter tests](../../Apps/macOS/Tests/ArchiveFilterTests.swift) exercise local dates near midnight and inclusive presets.

The [read-only hardware test](#macos-usb-import) compares Overview means, date ordering, first-day filtering, daily counts and means, and all mode and AFIB categories with calculations from the original downloaded measurements. It repeats comparisons after reassignment and checks empty statistics after exclusion and Trash. It does not enable the separate clock write test.

In a temporary session, import one monitor into a single group. Compare the Overview count with History, switch to Trends, select a measured day and compare it with the daily table. Check both Rhythm breakdowns total the included count. Try a short range, a custom single day and All dates. Exclude a row in History, verify the eligible count drops, then undo. Keep screenshots and measured values private.

## CSV and settings verification

The [CSV tests](../../Apps/macOS/Tests/CSVExportTests.swift) exercise multi-profile and Unassigned selection, stale owners, date boundaries, exclusions, Trash, CSV quoting, spreadsheet formula prefixes and a temporary synthetic UTF-8 file. The [read-only live test](#macos-usb-import) compares every exported field against the downloaded and archived values in memory. It never writes a personal CSV.

- In a temporary session with no readings, press Shift-Command-E and confirm that saving is disabled.
- Import a test history. Open export and verify all selections start empty, then select Unassigned and All dates. Compare the count with the active archive. Test a custom range, include excluded rows, and cancel the save panel. Do not save real health data for UI testing.
- Open Settings with Command-comma. Change the default view and period, switch profiles, then reopen the app to check persistence. Restore the defaults. Export choices must still start empty.
- With VoiceOver and Keyboard Navigation enabled, check profile color selection, row ownership, pressure and pulse units, day selection, export toggles and Escape cancellation. Verify error recovery with an unwritable destination using synthetic data only.

## Manual clock write test

The separate test below **sets the attached monitor’s date and time**. Normal tests and the read-only live import test skip it. First confirm the identified Prolific A200 AFIB is the only matching device, check Mac time and zone, close other USB readers and import a backup. Set the expected count to the actual nonzero number of readings. Do not run in parallel with other hardware tests.

```sh
TEST_RUNNER_MICROLIFE_CLOCK_WRITE=A200_AFIB TEST_RUNNER_MICROLIFE_EXPECTED_COUNT=21 \
  xcodebuild -project Apps/macOS/Microlife.xcodeproj -scheme Microlife \
  -destination 'platform=macOS' -derivedDataPath .build/macOS \
  -only-testing:ProfileTests/HardwareImportTests/testExplicitClockSync test
```

The test checks the baseline count before writing, verifies readback, compares every ordered raw record and decoded reading in memory, then reads the clock independently. Inspect the output for a passed test and matching record count. Keep logs private. If a prior write returned a measured small lead, a separately authorized run can supply `TEST_RUNNER_MICROLIFE_MEASURED_LEAD` in seconds (1–15). Check the [clock limitations](../protocol/clock.md) first. Do not repeat an uncertain write blindly.

For a read-only UI check, launch a temporary session, press Command-I, choose Check Clock and inspect the Mac time zone. Open Sync Clock and cancel the confirmation. For a deliberate write, verify the physical monitor first and check the display after unplugging.

[Documentation index](../README.md)
