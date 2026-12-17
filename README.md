# MicrolifeKit

Read the stored history of a Microlife BP A200 AFIB from Swift or a terminal. The CLI checks the complete response before printing any measurements. It sends read-only version and history requests, leaves the monitor's memory and clock alone, and writes no files.

Independent project, unaffiliated with Microlife. The working hardware target is **one BP A200 AFIB revision with a Prolific 067b:2330 USB HID bridge**. Individual values still need comparison with the monitor display. This is an experimental reader for inspecting data, without clinical interpretation.

- [Tested hardware and verification results](docs/validation.md)
- [Swift integration and testing](docs/development.md)
- [Contributing and reporting device compatibility](CONTRIBUTING.md)

## Native macOS app

The app is distributed as source code. On macOS 15 or later with Xcode installed, clone the repository and open the included project.

```sh
git clone https://github.com/sadreactonly/microlife-kit.git
cd microlife-kit
open Apps/macOS/Microlife.xcodeproj
```

Select **Microlife** and **My Mac**, then press **Command-R**. No Apple developer account, signing certificate or XcodeGen installation is required. For updates, run `git pull --ff-only` from the repository and build again. See [Build and run](docs/macos.md#build-and-run) for the command-line workflow.

The app supports local profiles and includes a [snapshot import engine](docs/imports.md). Connect the monitor and press Command-I to [review USB readings](docs/macos.md#phase-3--usb-detection-and-import-review), assign profiles and import only new entries. Use the [measurement archive](docs/macos.md#phase-4--measurement-management) to move readings between profiles, exclude them from statistics, undo edits or restore entries from Trash. The USB sheet also offers [manual clock sync](docs/clock.md) with readback verification. The CLI below remains available without the app.

Browse [Overview, History, Trends and Rhythm](docs/macos.md#phase-5--overview-history-trends-and-rhythm) by profile and date. The app charts daily pressure and pulse and reports the monitor’s mode and AFIB indicators.

Use **Shift-Command-E** to [export CSV](docs/macos.md#export-measurements) for explicitly selected profiles and dates. Settings (Command-comma) controls the initial view and date range. Exported files contain unencrypted health data.

## Read your monitor

Use macOS 13 or later and Swift 5.9 or later. The project has no third-party dependencies. From the repository root, run these commands.

```sh
swift test
swift build -c release
.build/release/microlife --help
```

1. Close BPA+ and other readers. Connect the switched-off monitor with a Mini-B data cable. Look for three bars on the display.
2. Confirm the USB interface belongs to your monitor. Disconnecting it should remove the Prolific USB-Serial Controller from System Information → USB. Reconnect it. The bridge ID is shared hardware and cannot prove the model. Disconnect unrelated matching adapters.
3. Run the command below. The terminal will display personal health information. Avoid screen sharing, public logs and shell redirection to shared folders.

```sh
.build/release/microlife read
```

For development, `swift run microlife read` builds and runs the debug version. No admin privileges or serial-port driver should be necessary.

### Reading the output

This synthetic example shows the column order.

```text
1 reading | checksum verified | monitor clock
  #  Date        Time   SYS   DIA  Pulse  Mode      AFIB
                        mmHg  mmHg bpm
  1  2024-02-29  09:30   120    80    72  Standard  Not screened
```

Row numbers indicate transfer order. They are temporary and must not be used as persistent IDs. SYS and DIA are systolic and diastolic pressure in mmHg. Pulse is in beats per minute. Dates assume 2000–2099 and use the monitor's clock with no time-zone conversion. A wrong device clock will produce wrong dates. The reader preserves every record, including identical observations. Each run prints the full snapshot without maintaining a database.

### Mode and AFIB columns

Mode identifies a standard reading or a MAM triple measurement. The AFIB column reports the stored device indicator for this model.

| AFIB | Meaning |
| --- | --- |
| Not screened | Standard reading. This model screens in MAM mode only. |
| No alert | MAM with no alert marker. |
| Device alert | MAM with a stored AFIB indicator. This is not a diagnosis. |
| Unknown | Missing or unsupported capability, unfamiliar marker or inconsistent mode and indicator. |

The live command validates the device version before reading history. An offline history file lacks that version, so `microlife decode FILE.bpframe` still shows mode but reports AFIB as Unknown. Only standard and MAM records without alerts have been observed on hardware. Alert cases use synthetic tests based on the Windows BPA+ parser.

### Verify against the display

Run the command twice before taking another measurement. Compare counts and rows. Unplug USB and browse stored measurements with the monitor's M button. Compare date, time, both pressure values and pulse for each entry. The monitor may present newest first. Skip summary averages and match by date and time. Do not hold the memory button down. A valid checksum confirms a consistent transfer but cannot establish the meaning of every field. The CLI preserves the raw record in memory. [MAM and AFIB research](docs/usb.md#mam-and-afib-on-the-3g-protocol) documents the vendor mapping and remaining validation.

### Troubleshooting

| Symptom | Action |
| --- | --- |
| No supported device | Check the cable, three bars and USB identity. Cypress 04b4:5500 is a different transport. |
| Multiple matches | Leave only the intended monitor attached. |
| Cannot open | Close other readers and try a local Terminal outside a restricted execution sandbox. |
| Timeout, invalid report or checksum | Reconnect and retry. The CLI rejects incomplete frames. Report only the model suffix, OS version and error message. |
| Invalid timestamp | Check the monitor's date and time. The decoder rejects invalid calendar dates and does not repair old records. |

Errors go to standard error with a nonzero exit code. A verified empty history is a successful result.

## Use the libraries

Add this directory as a local Swift package in Xcode, or use `.package(path: "../microlife")` in a sibling package. Link the desired products to your target. See [the developer guide](docs/development.md) for examples, input contracts and platform adapter requirements.

| Component | Status |
| --- | --- |
| MicrolifeKit | Swift standard library only. Decodes complete frames and assembles numbered reports. |
| MicrolifeSync | Portable snapshot comparison, duplicate prevention and review decisions. |
| MicrolifeUSB | Live macOS IOKit reader, tested on Apple silicon. |
| microlife | Live macOS reader and offline binary frame decoder. |
| Windows and Linux | Portable decoder and offline CLI designed for these targets. Builds unverified. Live USB adapters pending. |
| iPad, iPhone and HealthKit | Research only. |

- [Protocol evidence, device revisions and testing checklist](docs/usb.md)
- [Future pairing, deduplication and HealthKit design](docs/sync.md)

Keep measurements, captures, serial numbers and device logs out of commits and issues. Use synthetic fixtures.

## License

MicrolifeKit is available under the [MIT License](LICENSE).
