# Reading the BP A200 AFIB over USB

Research date 2026-12-16. Platform support and compatibility with a particular monitor are separate questions.

## Initial Mac observation

With the A200 AFIB displaying three bars, macOS reported a Prolific USB-Serial Controller (067b:2330), interface class 3, usage page 0xff00, usage 1. The built-in HID driver attached. Maximum input and output reports were 64 bytes each, feature reports 9 bytes. No USB serial port appeared.

A Swift IOKit probe matched the vendor and product IDs. The execution sandbox denied access, but the same probe outside it successfully opened and closed the HID device nonexclusively. Unplugging removed the USB device and left zero matching HID devices. Reconnecting restored the same IDs and report sizes. An eight-second passive listen received zero reports. No application commands were sent.

The [Prolific PL23B3 datasheet](https://prolificusa.com/wp-content/uploads/2019/06/DS-23190301_PL23B3.pdf) lists the observed IDs as defaults. This suggests a HID-to-UART bridge but does not establish exact silicon. Input and output report IDs 1–63 each declare the corresponding payload length in bytes. This describes USB framing only. The [legacy Mac installer](https://www.microlife.ch/support/bp-a200-afib) version 3.3.5 contains an Intel executable with the Cypress ID pair. Inspection found no equivalent immediate pair for Prolific. The [related Python reader](https://github.com/joergmlpts/blood-pressure-monitor/blob/master/bpm_usb.py) targets Cypress and includes clock writes. Do not run it unchanged.

## Verified history read on the Prolific unit

[Microlife's download page](https://www.microlife.com/support/software-downloads) listed [Mac BPA+ 1.0.8](https://apps.apple.com/us/app/bp-analyzer/id6480499410) through the App Store and [Windows BPA+ 1.0.1.2](https://www.microlife.com/media/6390/download/Microlife%20BPA%2B%20v1.0.1.2%2020260817_Signed.exe?v=1) as a standalone installer. Static inspection of the Windows package confirmed that its HID library recognises 067b:2330, routes Prolific through the BPA3G history path and shifts the length into the report ID on 64-byte interfaces. No vendor application was installed or run. Mac BPA+ compatibility remains untested.

After confirming the physical device by disconnect and reconnect, a temporary Swift probe performed these steps.

1. Open the matching IOHIDDevice nonexclusively, register the input callback and schedule it on a run loop before sending anything.
2. Send one output report via IOHIDDeviceSetReport with report ID 4 and the five bytes `04 12 16 18 22` including that ID. The last byte requests history. No feature report, clock sync, ID assignment or memory clear was required on this unit.
3. For each numbered input report the first byte gives the payload length. Check it against the received buffer, strip it and concatenate the payloads in order. The tested unit delivered one payload byte per report. Reject malformed lengths and bound the total size and wait time.
4. Expect ACK `06`, a 32-byte header, N consecutive 32-byte records and two ASCII hex checksum characters. The header starts with four ASCII hex digits for N. Require exactly `35 + 32 * N` bytes including ACK and checksum. Compare the low byte of the sum of all header and record bytes with the decoded checksum. Discard incomplete or invalid frames.

Record offsets below are zero-based, relative to each record. The [related reader's decoding](https://github.com/joergmlpts/blood-pressure-monitor/blob/master/bpm_usb.py) agreed with the observed framing.

| Bytes inclusive | Interpretation |
| --- | --- |
| 0–9 | Device wall time in decimal YYMMDDhhmm. No time zone established. |
| 10 | Mode and rhythm marker. See below. |
| 11–15 | Unverified metadata |
| 16–23 | Eight ASCII hex digits forming a 32-bit word. Bits 0–9 systolic, 10–19 diastolic, 20–29 pulse. Bits 30–31 unverified. |
| 24–31 | Unverified metadata |

Three reads returned the same frame length. The final probe checked the checksum, count, exact frame size, timestamp round trips and basic field consistency for every record. This does not establish byte-for-byte identity across reads or clinical accuracy. Compare individual results against the display before HealthKit export. Display confirmation of flags, record order, stable IDs, empty memory and a full 200-record transfer remain unverified. Keep raw headers and measurements private. No vendor binaries or measurement fixtures are included here.

See [device management](../research/device-management.md) for the separate user ID and slot queries, memory limits and clear-operation risks.

## MAM and AFIB on the 3G protocol

Static inspection of Windows BPA+ 1.0.1.2 identified two separate inputs. This describes that version's import logic. The vendor’s macOS BPA+ app was not tested.

1. The read-only version report is `04 12 16 18 3E`. On the observed unit the reply was 13 bytes including ACK and checksum. Validate both before interpreting bytes 7 and 8 (zero-based, counting ACK). The observed ASCII code was `43`. In MicrolifeHid, `DeviceInfo3gParser.ParseDeviceArrVer` maps ASCII codes `41` through `44` to the AFIB capability. Other devices may use the same history format for a different type of irregularity.
2. BPA+ passes that capability to `Data3gParser.ParseData`. Byte 10 of each 32-byte record, immediately after the timestamp, is a **single byte**. Do not convert it from ASCII before checking for an alert. The parser distinguishes binary values from their printable counterparts.

| Raw byte | Mode | BPA+ rhythm result for an AFIB-capable unit |
| --- | --- | --- |
| 0x30 (ASCII 0) | Single | No alert marker. Treat as unscreened on this model. |
| 0x31 or 0x32 (ASCII 1 or 2) | MAM | No alert marker |
| 0x01 or 0x02 | MAM | AFIB indicator |
| 0x00 | Single | Parser assigns the AFIB indicator. Unexpected on this model, retain for review. |

Only 0x30 and 0x32 were observed in checksum-verified history. The other mappings come from the vendor parser. The [A200 AFIB manual](https://www.microlife.com/media/4073/download/IB%20BP%20A200%20AFIB%20UA-V3%203820.pdf?v=2) describes screening only in triple-measurement AFIB/MAM mode. A mode label alone does not indicate an alert. A device alert is not a diagnosis.

MicrolifeKit reads the version before history on the same USB connection. It preserves unknown markers and reports unknown AFIB status without verified capability. A standalone history file lacks the separate version reply. For binary 0x00 the library reports standard mode with unknown AFIB status because the vendor mapping conflicts with this model’s screening mode. Synthetic tests cover binary and ASCII pairs separately. Validate a positive alert against the matching stored entry or vendor export before relying on that mapping.

## Evidence

Microlife lists the [A200 AFIB for BPA+](https://www.microlife.com/technologies/bp-analyzer/bpa-faq) on macOS 12–14. The test Mac ran macOS 27.2.1, outside that list. The [manual](https://www.microlife.com/media/4073/download/IB%20BP%20A200%20AFIB%20UA-V3%203820.pdf?v=2) describes a Mini-B five-pin data cable and PC control. The [200-entry rolling memory](https://www.microlife.com/media/5656/download/IB%20BP%20A200%20AFIB_3G%20RU-V3%201524.pdf?v=1) limits how long import can be deferred. Confirm the exact revision against the label. The [Mac BPA+ manual](https://www.microlife.com/media/5640/download/BPA%2B%20V1.0.5%20User%20Manual_English_Official.pdf?v=1) documents CSV export, a potential comparison source and fallback if the vendor app works. Exported columns can vary by model.

[Linux bpddl](https://www.rvq.fr/linux/bpddl.php) reports a Cypress HID-to-serial bridge, USB ID 04b4:5500 and eight-byte packets on a BP A200. This is a lead for the AFIB model. A bridge ID can identify unrelated equipment. Never send commands or claim arbitrary devices based on this ID alone. The [Python HID reader](https://github.com/joergmlpts/blood-pressure-monitor) tested another USB model, BP3GX1-5X. Treat bpddl (GPL) and the Python project (MIT) as references. Check exact license terms before reusing any code.

## Platform decisions

**macOS.** The [Mac reader](../../Sources/MicrolifeUSB/MonitorReader.swift) uses IOHIDManager and the built-in HID driver. See [validation results](../development/testing.md) for the tested configuration. Sandboxed app access remains unverified.

**iPhone USB-C.** [Apple DTS](https://developer.apple.com/forums/thread/749896) describes the lack of generic USB access for third-party iOS apps. The installed Xcode 27.3 SDK contains CoreHID on macOS only among the two SDKs checked (Mac and iPhone). [USBDriverKit](https://developer.apple.com/documentation/usbdriverkit) excludes iPhone. [External Accessory](https://developer.apple.com/documentation/externalaccessory/) requires manufacturer participation through MFi, for which we found no evidence on this model. [Accessory Transport Extension](https://developer.apple.com/documentation/accessorytransportextension/accessorytransportsession/transport) offers Bluetooth, network and internet transports for accessory notifications. Changing cables or adding a passive hub does not expose custom USB reports. Revisit if the device exposes a standard iOS-accessible interface such as a mounted volume with readable files, or Microlife provides an iOS protocol. A separate powered USB host forwarding data over Wi-Fi could remove the Mac dependency at the cost of new hardware and firmware.

**M-series iPad.** [DriverKit for iPadOS](https://developer.apple.com/documentation/driverkit/creating-drivers-for-ipados) starts at iPadOS 16. Target 17+ for HealthKit. Embed a USBDriverKit extension in the app, enable it under Settings → General → Drivers and use a same-team user client with the communicates-with-drivers entitlement. [Apple DTS on custom HID](https://developer.apple.com/forums/thread/789712) recommends prototyping on Mac, matching at device level when competing with the HID driver, handling raw USB transactions and testing replug. Check that the match can be restricted safely before shipping. Check that unrelated devices sharing the bridge remain unaffected.

The [entitlement request](https://developer.apple.com/documentation/driverkit/requesting-entitlements-for-driverkit-development) asks for hardware vendor information. Ask Apple whether this team can obtain DriverKit and USB transport privileges for this third-party bridge once IDs are confirmed. Approval is unresolved. Open source does not transfer signing privileges to forks. Keep driver builds optional. If approved, expose a narrow read-only interface to the app and keep decoding outside the extension.

## Checklist for validating another unit

1. Close BPA+, record the model suffix without the serial number, and capture a disconnected baseline. Repeat after plugging in the powered-off monitor with a data cable. Inspect locally with `ioreg -p IOUSB -w0`, `hidutil list` and `ls /dev/cu.*`. Keep any detailed registry dumps private.
2. Compare vendor, product, revision, interface class, report descriptors, endpoints and serial availability. Check whether any volume mounts. Verify that unplugging removes the same device. Stop if identification is ambiguous.
3. Establish the documented or independently verified history request before sending bytes. Avoid clock writes, reset, clear and measurement commands. If necessary compare with a vendor session on a supported computer after checking automatic clock or erase options.
4. Validate framing, lengths, record counts, status fields and any checksums. Reject truncated transfers. Compare dates, order, systolic, diastolic, pulse and any flags against the display and vendor export. Determine whether MAM contains an aggregate or individual samples. Record unknown fields without inferring meaning.
5. Read twice. After the next measurement, reconnect and expect one additional record if the monitor was below capacity. Verify previous records remain on the monitor. Simulate rollover, clearing and corrupt packets with fixtures only.

See [the developer guide](../development/swift.md) for the implemented package structure and adapter contract.

[Documentation index](../README.md)
