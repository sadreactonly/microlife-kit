# Mac to iPhone transfer v1

The [foreground sync workflow](../guides/phone-sync.md) sends a reviewed profile over [mutually authenticated TLS](../protocol/pairing.md). **The JSON contains private measurements in plaintext.** Never log it, attach it to issues or transmit it outside an authenticated encrypted connection. A SHA-256 digest detects retries and provides no peer authentication.

## Producer

[ProfileStore.transferSnapshot](../../Apps/macOS/Microlife/Persistence/HistoryImport.swift) fetches every saved occurrence for one existing profile, across all monitors and dates, including excluded and trashed rows. An unknown profile fails. Never use a filtered UI list as a snapshot. Missing rows in a complete snapshot imply removal.

[TransferSnapshot](../../Sources/MicrolifeSync/TransferBatch.swift) compares that view against the last acknowledged view of the same Mac archive and profile. The Mac is authoritative. USB snapshot matching happens [before transfer](imports.md). Once assigned, the occurrence UUID survives edits, moves and clock corrections. Matching on pressure and time would collapse distinct readings.

| Change | Result |
| --- | --- |
| Initial snapshot | Revision 1 includes all rows, even if the list is empty |
| No difference since acknowledgment | No batch or revision increment |
| New, changed, excluded, trashed or restored | Send the complete current row |
| Moved out, unassigned or permanently removed | Send only its occurrence UUID in removals |
| Returned to the profile | Upsert the same UUID again |

## Encrypted session

[PairingController](../../Sources/MicrolifePairing/PairingController.swift) accepts requests on the application-owned listener. The Mac requires a persisted profile grant for the current pair before preparing a batch. A missing or paused grant returns a one-byte zero payload in a length-prefixed frame. This is distinct from an empty no-change response. The sender recomputes the current snapshot for every authorized request. The phone explicitly requests sync with byte 0x03 and its 32-byte certificate pin. Enrollment and connection-test requests use different opcodes. Both ends recheck the stored certificate binding before handling sensitive messages. The local journal key is SHA-256 of the local and remote certificate digests in that order. The two devices use their own local key independently.

Each variable-length frame starts with a four-byte unsigned big-endian length. Check limits before receiving the body. No bytes in these messages are sent outside TLS.

1. The iPhone sends its last durable [receipt](../../Sources/MicrolifeSync/SyncReceipt.swift) as JSON, or a zero-length frame for an empty unbound store. A receipt contains sourceID, profileID, a positive revision and a base64 SHA-256 digest of the exact saved batch. Maximum receipt length is 512 bytes.
2. The [Mac journal](../../Apps/macOS/Microlife/Persistence/PhoneDelivery.swift) compares the cursor and the current full-profile fingerprint with the review. It saves the pending bytes, digest and resulting snapshot before sending. A zero-length response means no changes. Otherwise the response contains a v1 batch.
3. The iPhone commits the rows, peer binding, receipt and time together, refreshes the displayed readings and returns the receipt. The Mac matches its digest to the bytes sent and verifies source, profile and revision against the pending journal. It saves the confirmed snapshot and clears pending state before returning success byte 0x01.
4. A disconnect before the phone saves leaves its previous cursor intact. After a fresh review the sender can safely replace an uncommitted attempt, avoiding stale disclosure after reassignment. A matching pending receipt recovers a lost acknowledgment and requires a fresh review before any further changes. Gaps and conflicting cursors stop sync.

The Mac journal is stored in Profiles.store per local pairing, with a stable source UUID for that stream. It retains confirmed and potentially pending full snapshots, including trashed rows. Forgetting trust does not purge those journals or remote archives. Both complete snapshots and deltas are subject to the same limits.

## Wire contract

The encoder produces UTF-8 JSON with sorted keys and arrays ordered by occurrence UUID. Maximum encoded size is 4 MiB and the two arrays together allow at most 10,000 operations. Oversized changes fail without truncation. Chunking and recovery for larger archives remain future work.

| Required key | Meaning |
| --- | --- |
| `version` | Integer 1 |
| `sourceID`, `profileID` | Stable Mac delivery stream and selected profile UUIDs pinned on first authenticated delivery |
| `revision` | Positive integer scoped to this source and profile |
| `upserts` | Complete rows with implicit ownership from the envelope |
| `removals` | Array of occurrence UUIDs, with no destination profile or reason |

Each row requires `id` and `monitorID` UUIDs, a validated `timestamp` in YYMMDDhhmm monitor time (2000–2099), and `timeZone` equal to `unknown`. The monitor supplies no UTC offset. Do not substitute the receiver's time zone. The three integer fields `systolic`, `diastolic` and `pulse` use the ten-bit device range 0–1023. The allowed `mode` strings are `standard`, `mam`, `unknown`. The allowed `afibStatus` strings are `detected`, `noAlert`, `notScreened`, `unknown`. Both `isExcluded` and `isTrashed` are booleans. The producer omits names, serials, USB bytes and other profiles.

The decoder rejects unsupported versions, missing required fields, malformed values and repeated IDs anywhere in a batch. Codable ignores additional keys. Changes that affect meaning require a new schema version.

## Receiver and recovery

[PhoneStore.apply](../../Apps/iOS/Microlife/Persistence/PhoneStore.swift) checks the envelope against the saved cursor after first delivery. The first authenticated batch establishes source and profile. The TLS pairing is checked independently. Use one serialized store writer. First delivery requires revision 1 and an empty unbound archive. A cursor survives removal of the last reading. A bound archive refuses unversioned writes.

- The next consecutive revision commits row edits, removals, ownership, revision and a digest of the original bytes in one SwiftData save. Save errors roll back. Success returns true.
- An exact retry of the current revision returns false without writing. The same revision with different bytes, including whitespace changes, fails.
- Older revisions, gaps, wrong identities and incomplete or malformed data fail. Keep the last acknowledgment and retry the missing valid batch. No stale replay can resurrect a removed row.
- Phase 1 stores migrate by adding an optional monitor UUID and a cursor entity. Existing local rows remain readable. A nonempty unbound archive requires a future explicit reconciliation decision before binding. Sample sessions remain separate.

## Verification

Run [Swift and Mac tests](swift.md#validation) and [iPhone tests](../guides/ios.md#verification). [Codec tests](../../Tests/MicrolifeSyncTests/TransferBatchTests.swift) exercise bounds, deterministic encoding and 21 identical occurrences. [Mac tests](../../Apps/macOS/Tests/ManagementTests.swift) check profile changes and flags through the receiver. [Phone tests](../../Apps/iOS/Tests/PhoneStoreTests.swift) cover disk migration, interrupted input, retries after reopening, conflicts, identity and stale revisions. The [encrypted integration test](../../Apps/macOS/Tests/EncryptedDeliveryTests.swift) exercises the production sender and receiver on separate loopback TLS endpoints. The [optional hardware test](testing.md#automated-tests) runs the same receiver in memory on the Mac.

[Documentation index](../README.md)
