# Swift integration and development

## Package boundaries

The [SwiftPM manifest](../../Package.swift) has no external dependencies. The [Mac project](../../Apps/macOS/Microlife.xcodeproj) and [iPhone project](../../Apps/iOS/MicrolifePhone.xcodeproj) share [ArchiveReading](../../Sources/MicrolifeKit/ArchiveReading.swift). The Mac projects stored rows into this validated value without changing its database. The iPhone links MicrolifeKit, MicrolifeSync and MicrolifePairing and keeps a separate SwiftData schema. See the [iPhone guide](../guides/ios.md) for simulator tests.

| Product | Responsibility | Availability |
| --- | --- | --- |
| [MicrolifeKit](../../Sources/MicrolifeKit) | Assemble HID reports, validate frames, decode measurements and handle clock data. Clock calculations use Foundation. | USB-independent Swift package |
| [MicrolifeSync](../../Sources/MicrolifeSync) | Compare ordered snapshots, flag ambiguous matches and encode [phone changes](phone-transfer.md). | USB-independent Swift package |
| [MicrolifePairing](../../Sources/MicrolifePairing) | Local identities, QR enrollment, mutual TLS and reviewed delivery. | macOS and iOS builds on a Mac |
| [MicrolifeUSB](../../Sources/MicrolifeUSB) | Discover monitors, read history and clock, and perform explicit clock sync using IOKit. | macOS only |
| [microlife](../../Sources/microlife) | Print a live snapshot or decode an offline frame. | Live reads require macOS. Windows and Linux builds are unverified. |

## Add the package

For a checkout named `microlife-kit`, add `.package(path: "../microlife-kit")` to a sibling package. Add `.product(name: "MicrolifeKit", package: "microlife-kit")` to the consuming target. Use the same package identity for `MicrolifeSync` or, on macOS, `MicrolifeUSB`. If you rename the checkout, update the path and package identity together. Swift import names stay the same.

### Comparing snapshots

The independent MicrolifeSync product accepts arrays of raw records from the decoder. See [import reconciliation](imports.md) for the matching rules, review flow and SwiftData integration.

### Live history on macOS

```swift
import MicrolifeKit
import MicrolifeUSB

func loadHistory() throws -> [MicrolifeKit.Measurement] {
    try MonitorReader.readHistory()
}
```

Call from a dedicated background thread in GUI apps. This is a synchronous operation that drives the calling thread's run loop. Serialize access to the physical device. The reader matches the USB vendor, product and HID usage, refuses multiple matches, opens nonexclusively and waits up to 20 seconds per response, first for the version and then for history. It closes on exit. MonitorError distinguishes discovery, open, request, input and timeout failures. HistoryError identifies malformed frames. No partial array is returned.

The [clock API](../protocol/clock.md) provides separate read and write operations. Callers must obtain user confirmation before a write. Keep clock writes out of automatic imports.

### Offline decoding

```swift
import MicrolifeKit

func inspect(_ bytes: [UInt8]) throws -> [MicrolifeKit.Measurement] {
    try HistoryDecoder.decode(bytes)
}
```

The CLI equivalent is `microlife decode FILE.bpframe`. Supply one binary frame from ACK through checksum inclusive. The file is neither a vendor CSV nor an ASCII hex dump. The CLI reads at most 6,436 bytes to detect oversize input. It does not create captures. The [protocol notes](../protocol/usb.md) describe byte offsets and the additive checksum.

Measurements preserve the raw 32-byte record, two-digit year timestamp and unpacked values. Do not assume that equality means identity across syncs. The library checks encoding and calendar validity without applying clinical thresholds or time-zone conversions. A malformed record rejects the whole snapshot. Avoid logging rawRecord or dumping the array in diagnostics.

### Measurement mode and screening

Read `Measurement.mode` (.standard, .mam, .unknown) and `Measurement.afibStatus` (.notScreened, .noAlert, .detected, .unknown) independently. Keep the original record for unsupported markers. A status of .detected represents a device alert only. Do not infer a clinical result from a missing indicator.

The default capability is .unknown. When replaying data with a separately verified version from the same unit, pass the result via `HistoryDecoder.decode(bytes, capability: capability)` or `HistoryReceiver(capability: capability)`. Do not infer capability from USB IDs. A malformed version response fails the live transfer. A structurally valid but unsupported version allows history to load with unknown AFIB status.

## Adding Windows or Linux USB support

Implement a separate adapter target for each operating system. Keep OS handles, permissions, deadlines and I/O errors in that target. Reuse the same receiver and portable tests.

1. Verify the attached hardware and report descriptor against the [observed unit](../protocol/usb.md). Require an unambiguous user-selected monitor. Do not send this request to a different product based solely on a shared bridge ID.
2. Register input before writing `VersionReceiver.request`. Feed reports to a fresh `VersionReceiver` using `try version.append(report: report)` until it returns a capability. Initialize the history receiver with that capability, then write `HistoryReceiver.request` once. Both requests contain the report ID. Adapt to APIs that pass the ID separately or require zero padding.
3. Feed ordered reports into one receiver. For a fixed-size padded API, validate the declared length against the actual buffer before removing padding. Restore the ID if the API returns it separately.
4. Stop on the first complete result, failure, disconnect or timeout. Discard receiver state before reconnecting. Never publish partial input.

```swift
import MicrolifeKit

func replay(_ reports: [[UInt8]], capability: RhythmCapability = .unknown) throws -> [MicrolifeKit.Measurement]? {
    var receiver = HistoryReceiver(capability: capability)
    for report in reports {
        if let history = try receiver.append(report: report) {
            return history
        }
    }
    return nil
}
```

A nil result means more input is needed. An empty array represents a complete, validated zero-record frame. See the synthetic fragmentation tests for examples. Windows and Linux live reads need actual hardware testing on those systems before being advertised as supported.

## Validation

Run from the repository root. Hardware is unnecessary for these checks. On macOS the [pairing tests](../protocol/pairing.md#verification) create temporary Keychain identities and use loopback sockets. Python 3 is only needed for the optional CLI smoke test. Use the Swift formatter bundled with recent toolchains.

```sh
swift test
swift build -c release
python3 Scripts/check-cli.py .build/release/microlife
swift format lint --strict -r Sources Tests Apps/macOS/Microlife Apps/macOS/Tests Apps/iOS/Microlife Apps/iOS/Tests Apps/iOS/UITests Package.swift
```

On Windows, use the executable path reported by SwiftPM and include the .exe suffix. Unit tests cover version checksums, capability propagation, binary and printable screening markers, record decoding, reserved bits, duplicate preservation, malformed inputs, fragmentation, date boundaries and the 200-record capacity. The offline smoke test uses an independent literal record and asserts that failed requests produce no partial table.

## Run the macOS tests

```sh
xcodebuild -project Apps/macOS/Microlife.xcodeproj -scheme Microlife \
  -destination 'platform=macOS' -derivedDataPath .build/macOS test
```

The shared scheme runs ProfileTests without hosting the app. Persistence tests use isolated stores. The normal suite skips the two hardware tests. Run `swift test` separately for the library. The project was generated with XcodeGen 2.45.3. When changing targets or adding source files, update [project.yml](../../Apps/macOS/project.yml) as needed, run `xcodegen generate` from `Apps/macOS` and include the regenerated project. XcodeGen is optional for normal builds.

## Hardware checks

See the [testing guide](testing.md) for the separate hardware procedures. For live validation follow [the display comparison procedure](../guides/cli.md#verify-against-the-display). Compare repeated snapshots with no intervening measurements. Test one additional observation on the next normal use. Record only sanitized results and hardware revisions in the repository.

[Documentation index](../README.md)
