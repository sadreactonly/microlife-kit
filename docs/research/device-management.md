# A200 AFIB device management investigation

**Research complete. Implementation deferred.** The macOS app and CLI leave monitor memory intact. Moving a reading to Trash affects only the Mac archive. The existing [manual clock sync](../protocol/clock.md) is independent of this work.

The investigation on 2026-12-17 covered one [Prolific 067b:2330 unit](../protocol/usb.md) with arrhythmia code 43. We inspected the Windows vendor software without running it against the monitor.

## Capability summary

| Capability | Evidence | Status in MicrolifeKit and the Mac app |
| --- | --- | --- |
| Read history and check or sync the clock | Verified on this unit in earlier phases | Available |
| Show memory usage | Derivable from the history count and the model's documented capacity | Dashboard display deferred |
| Read user ID and slot information | Verified with a temporary read-only probe | No public API or device panel yet |
| Change ID or active slot | Found `BPA3G.WriteId` and `BPA3G.WriteUserNumber` in the vendor library | Untested and deferred. This unit reported only one slot. |
| Clear all monitor readings | Found the vendor app's call to `BPA3G.ClearData` | Untested and deferred. No automatic or manual erase action. |
| Delete one stored record, factory reset, query battery or start a measurement | No corresponding operation found in the inspected 3G interface | Support unknown |
| Read a hardware serial number | Found only in the inspected 4G interface | Unverified on this model |

## How BPA+ handles memory

[Microlife's BPA+ instructions](https://www.microlife.com/technologies/connect/bpaplus) describe optional automatic clearing after transfer, disabled by default. The [A200 AFIB manual, section 7](https://www.microlife.com/media/4073/download/IB%20BP%20A200%20AFIB%20UA-V3%203820.pdf?v=2#page=8) specifies 200 stored results and automatic replacement of the oldest result once full. A clear is unnecessary for routine imports.

Static inspection of [Windows BPA+ 1.0.1.2](https://www.microlife.com/media/6390/download/Microlife%20BPA%2B%20v1.0.1.2%2020260817_Signed.exe?v=1) and its embedded MicrolifeHid library found the following.

1. The profile constructor initializes auto_clear to zero. The UI exposes the setting in the Others region. The transfer callback checks both the selected profile's flag and that region. A profile setting does not establish ownership of the readings on a shared device.
2. In Window1.BpaHid_AllDataReceived, a parse failure or empty download bypasses clearing. After the successful download message, the app can dispatch ClearData **before** the later BPMList SQLite insert and commit. This is call order. It does not establish when hardware actually completes an erase.
3. BPA3G.ClearData takes a string. The app supplies a fixed ID argument. BPA3G.WriteId uses the same initiating command and Command.SetClearDataAndSetID with a different flag. ReceiveData sends an ID-bearing payload after acknowledgement. Treat both operations as potentially changing device metadata. The effect on the current ID, clock and settings after a real clear remains unverified. Never probe this path just to check support.
4. BPA4G.ClearData takes a selected user index. The 4G interface also has serial-number and device-info functions. These do not demonstrate those features on this 3G monitor.
5. Delete_Single_Data_Click removes a local SQLite entry. No per-record USB erase, factory reset, battery-level query or remote measurement trigger was identified in the inspected 3G interface. This does not rule out undocumented firmware features.

These findings do not establish identical behavior for other BPA+ versions or the macOS vendor app.

## Read-only hardware checks

An isolated local probe used the existing HID framing with a fixed allowlist. No vendor app, clock sync, ID write, user change, erase request or speculative command was used. Validate report lengths, ACK and checksum before interpreting a reply. Frame lengths below include the ACK and checksum, with HID report IDs removed. Offsets are zero-based.

| Request | Observed response | Interpretation |
| --- | --- | --- |
| Version (0x3E) | 13 bytes | Code 43 identifies an AFIB-capable variant. This is not a firmware version or serial number. |
| History (0x22) | 707 bytes | 21 of 200 stored results. 179 additional results fit before the next overwrite. Capacity comes from the model manual. |
| User ID (0x24) | 33 bytes | DeviceInfo3gParser.ParseUserID reads 22 ASCII hex characters starting at frame offset 1, encoding up to 11 bytes. BPA3G.ReadIdAndVer follows the ID response with a separate version query. |
| User number (0x28) | 9 bytes | ParseDeviceUserNumber interprets frame offsets 5 and 6 as hexadecimal total and current slots. Both returned 1. This is separate from the Mac's local profiles. |

All 21 ordered, 32-byte measurement records matched before and after the probes. The first run's complete history frames differed and its ID field did not match the candidate history location. In a repeat run, four history headers matched, two ID reads agreed and the ID field matched history header offsets 8–29. The initial discrepancy remains unexplained. Do not treat the user ID or complete history frame as stable device identity. No ID value or personal reading is included here.

## Proposed work if resumed

### Read-only device panel

- Show memory usage from the last validated snapshot, with its read time. Distinguish monitor count from archived rows, especially after rollover. Show the current slot, known capability and [clock](../protocol/clock.md) separately. Keep IDs private and continue using the saved local monitor UUID.
- Keep routine imports read-only. On this single-slot device a clear must be treated as affecting everyone sharing it. Local Trash, exclusion and profile changes do not modify monitor memory.

### Separate safeguards for a future manual clear

- Before considering a manual clear, validate on a spare device with disposable records and explicit authorization. Check metadata and clock before and after, including after reconnect. Do not enable automatic clearing.
- A future clear should require a fresh snapshot, unambiguous matching, durable storage and ordered byte-for-byte coverage of every occurrence, including identical readings. Block on unreviewed matches, save failures, device changes or new records. Require explicit confirmation naming the monitor and total affected count.
- Verify an empty checksummed history before recording a new [import baseline](../development/imports.md). Preserve all local history and Trash. Treat disconnects or timeouts as unknown outcomes. Re-read before any further action and never retry an erase automatically.

[Documentation index](../README.md)
