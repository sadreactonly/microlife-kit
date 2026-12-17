# A200 AFIB clock protocol

[Microlife describes automatic PC clock synchronization during transfer](https://www.microlife.com/technologies/connect/bpaplus). We inspected the [Windows BPA+ 1.0.1.2 package](usb.md) statically. We tested reads and writes on one Prolific A200 AFIB using our Swift implementation. We did not run the vendor application, capture its traffic or verify Mac BPA+ behavior.

## Read the current clock

On macOS, call `try MonitorReader.readClock()` from MicrolifeUSB on a background thread. Use one USB operation at a time. The result is Foundation DateComponents with Gregorian year, month, day, hour, minute and second. The monitor supplies no time zone. An unset or malformed clock can fail separately from history import.

After the existing version check, send `04 12 16 18 26` including the Prolific report ID. Feed numbered reports to a fresh MicrolifeKit ClockReceiver. The observed reply contains ACK 06, 84 body bytes and two ASCII hex digits for the low byte of the body sum. The first 14 body bytes are decimal month, day, two-digit year, century, hour, minute and second. Example `02292420040506` means 29 February 2024 at 04:05:06. Only century 20 is supported. Other body fields are opaque. Never replay the reply as a write request.

Two direct reads returned valid 87-byte responses. Both clocks advanced 24 seconds between samples. This establishes the read format on the tested unit. The [opt-in integration test](../development/testing.md#macos-usb-import) also exercises the library reader before downloading history. It deliberately allows the monitor to disagree with the Mac.

## What Windows BPA+ does

In the inspected transfer callback, ReadUserIdAndArrVer leads to SyncTime. The SyncTime event leads to ReadData. The separate BPA3G.ReadDeviceDatetime method uses command 26 hex. The write path does not require that read first.

1. BPA3G.SyncTime calls SendPCDateTime, initiating command 27 hex with the same command prefix. ReceiveData checks ACK 06 on the Prolific path and waits 150 ms.
2. SendSetTimeCommand samples the PC's local time via ConvertDatetimeToByteAry. It builds an 82-byte buffer. The first 14 bytes use the same field order as the read response. Bytes 14–79 are fixed and sum to 3360.
3. For the full integer sum S of bytes 0–79, byte 80 is 48 + floor((S mod 256) / 10). Byte 81 is 48 + (S mod 10). The first can be a letter. This differs from the read checksum.
4. The vendor sends only ranges 0–6, 7–13 and 77–81. The final group starts with three ASCII zeros. The inferred Prolific report IDs are 7, 7 and 5. For the example above S is 4068 and the last group is `000F8`. The vendor reuses a buffer, so trailing padding beyond the declared length should be checked in a capture.

## Implemented write and verification

Use the [macOS USB sheet](../guides/macos.md#manual-clock-sync) or call `try MonitorReader.syncClock()` on a background thread after confirming the physical device and local time zone. Import and the CLI remain read-only. No automatic sync runs on attachment or import.

- MicrolifeUSB serializes operations within the process. Close other readers. Sync requires one matching interface, a valid version response with code 43 and a valid clock preflight on the same open device. The bridge and version alone cannot identify the owner or model. An unset clock may require initial setup using the monitor buttons.
- [ClockSync](../../Sources/MicrolifeKit/MonitorClock.swift) builds the reports above for local Gregorian years 2000–2099. The Mac adapter checks the initial ACK, waits 150 ms, samples time and sends the three reports. Once transmission begins it completes the data phase even if cancellation is requested. The tested unit returns **another ACK** after the final report. Consume it separately before querying time again.
- Verification compares the returned year through second with the Mac's unadjusted local time within ±3 seconds. Matching nearby instants covers midnight and daylight-saving transitions. The monitor stores no time zone. An ACK alone never counts as success.
- A verified response 4–15 seconds ahead on the initial attempt raises `MonitorClockError.ahead(seconds:)`. The app offers **Correct Clock…** with a separate confirmation. This subtracts the observed lead once from the transmitted time via `syncClock(compensatingLead:)`. It still verifies against actual Mac time. This experimental correction is never saved as a device setting. Other mismatches, interrupted transfers and missing acknowledgements require a fresh clock check. Never assume that an error means no change.
- Sync does not change archived timestamps, ownership or identifiers. A subsequent import may trigger [backward-clock review](../development/imports.md).

## Hardware results and limits

On the tested unit, initial writes corrected the date and minute but the clock read 6–11 seconds ahead. An early attempt also encountered a missing acknowledgement on a subsequent read. Separating the final ACK from the clock response resolved this framing issue in the tested runs. The cause of the lead is unknown. A nine-second correction based on the preceding readback passed verification, including a separate connection that read two seconds behind the Mac. All 21 ordered raw records and decoded readings matched before and after that correction.

Do not hard-code this offset for another monitor. Physical display agreement and persistence after unplugging or removing batteries have not been checked. See [hardware test instructions](../development/testing.md#manual-clock-write-test) and [synthetic cases](../../Tests/MicrolifeKitTests/ClockTests.swift).

[Documentation index](../README.md)
