# MicrolifeKit documentation

Start with the [source checkout and build instructions](../README.md#native-macos-app). Live USB access has been verified on one BP A200 AFIB revision with a Prolific HID bridge. Check the [tested configuration](development/testing.md#tested-configuration) before connecting a different unit.

## User guides

| Goal | Guide |
| --- | --- |
| Set up the Mac app | [Build and run](guides/macos.md#build-and-run) · [Profiles](guides/macos.md#using-profiles) |
| Try the iPhone companion | [Build, sample mode and local storage](guides/ios.md) |
| Connect a Mac and iPhone | [Pair, test and forget](guides/pairing.md) |
| Sync measurements | [Review, transfer and recover](guides/phone-sync.md) |
| Read a monitor | [USB import and review](guides/macos.md#usb-detection-and-import-review) · [Read-only CLI](guides/cli.md) |
| Organize the archive | [Reassign, exclude or restore readings](guides/macos.md#measurement-management) |
| Understand results | [Overview and trends](guides/macos.md#overview-history-trends-and-rhythm) · [MAM and AFIB labels](guides/cli.md#mode-and-afib-columns) |
| Check or set the device clock | [Manual clock sync](guides/macos.md#manual-clock-sync) |
| Export or customize | [CSV export](guides/macos.md#export-measurements) · [Settings and keyboard access](guides/macos.md#settings-and-keyboard-access) |

Imports leave the monitor unchanged. Clock sync is a separate write operation. CSV files contain unencrypted health data. Keep exports, terminal output and device captures private.

## Development

- [iOS roadmap](development/ios-plan.md) covers milestones and acceptance tests.
- [iPhone UI and UX audit](development/ios-ux-audit.md) prioritizes readability, chart interpretation and navigation.
- [Swift integration](development/swift.md) covers the packages, examples, platform adapters and hardware-free test commands.
- [Phone transfer v1](development/phone-transfer.md) documents profile changes, wire fields, retries and recovery.
- [Import reconciliation](development/imports.md) explains duplicate prevention, rollover, uncertain matches and local storage.
- [Testing and compatibility](development/testing.md) separates hardware evidence, manual checks and the opt-in clock write test.
- [Contributing](../CONTRIBUTING.md) explains how to report issues without disclosing private data.

## Protocol reference

- [Pairing protocol](protocol/pairing.md) covers certificates, QR proof, approval and reconnect.
- [USB history and screening flags](protocol/usb.md) documents report framing, checksums, record layout and platform constraints.
- [Clock protocol](protocol/clock.md) documents the read and write exchanges, verification and observed timing limits.

## Research and deferred features

- [Device management](research/device-management.md) separates read-only findings from untested memory clearing and ID changes.
- [Phone sync and Apple Health](research/phone-sync.md) records the original design discussion. For current behavior, see [phone sync](guides/phone-sync.md) and [Apple Health](guides/ios.md#apple-health).
