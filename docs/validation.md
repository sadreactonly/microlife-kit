# Compatibility and validation

## Tested configuration

On 16 December 2026 the release CLI was tested on an Apple silicon Mac running macOS 27.2.1 with Swift 6.4.4 and Xcode 27.3. The device was a BP A200 AFIB with a Prolific USB HID bridge, VID/PID `067b:2330`, usage page `0xff00`, usage `1` and version code `43`. Disconnect and reconnect identified the interface. The built-in macOS HID driver handled access.

| Check | Evidence | Remaining limits |
| --- | --- | --- |
| Live communication | Version and history requests completed on the same connection. Both checksums passed. | One revision tested. USB IDs may be shared. |
| Repeatability | Two release CLI reads produced identical tables. All dates, times, pressure values and pulses matched the earlier decoder output. | A repeated result cannot independently verify the physical display. |
| Mode and rhythm | Standard and MAM markers matched the Windows BPA+ 3G parser. | Positive alerts and conflicting markers have synthetic coverage only. |
| Capacity and errors | Synthetic tests cover zero and 200 entries, invalid framing, invalid calendar fields, duplicate records and fragmented input. | Physical empty, full, rollover and interrupted transfers remain unverified. |
| Portability | Protocol code uses the Swift standard library. | Windows and Linux builds and native USB access remain untested. |

No personal readings or device captures are included. The [protocol notes](usb.md) document the byte-level evidence.

## Reproduce the checks

1. Run the [hardware-free checks](development.md#validation). The CLI smoke test constructs its own file in a temporary directory.
2. Identify the [connected hardware](usb.md#checklist-for-validating-another-unit) before sending requests.
3. Follow the [display comparison steps](../README.md#verify-against-the-display). Compare two consecutive reads without intervening measurements, then independently check stored entries on the monitor. Verify standard and MAM mode separately where the display allows it.
4. After the next ordinary measurement, repeat the read. Below capacity, expect one extra entry. At capacity, check whether the oldest entry was replaced. Keep any comparison data local.
5. Report the platform, hardware revision and checks that passed or failed using the [contribution guide](../CONTRIBUTING.md#report-a-device-or-a-problem).

## Before building a macOS app

The CLI returns a complete snapshot on each invocation. The app will need to manage monitor and profile selection, local storage, repeated imports, ambiguous overlaps and clock corrections. Validate USB access in the intended app sandbox separately. The [sync design](sync.md) records proposals for pairing and HealthKit. These features are outside the current package.
