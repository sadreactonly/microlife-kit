# Private transfer and Apple Health

**Proposal only, 2026-12-16.** Phone pairing and HealthKit export are unimplemented. The [local CSV exporter](../guides/macos.md#export-measurements) is available now.

## Choose one importer per monitor

An M-series iPad with a working USB driver and iPadOS 17+ could import directly to HealthKit. With Health sync enabled on the same Apple Account, Apple handles transfer to iPhone. This covers supported Health data only. Device-specific flags and the app's full history need separate transfer if they must appear in the phone app.

On this Mac, a Swift probe of `HKHealthStore.isHealthDataAvailable()` returned false, consistent with [Apple's platform notes](https://developer.apple.com/documentation/healthkit/about-the-healthkit-framework). Use the Mac as the local archive and a paired iPhone or iPad as the sole Health writer. Avoid independent exports of the same history from two importers.

[App Review Guideline 5.1.3(ii)](https://developer.apple.com/app-store/review/guidelines/#health-and-health-research) prohibits app storage of personal health information in iCloud. Keep app databases, payloads and logs out of CloudKit, iCloud Drive and cloud backups. [Apple Health's own sync](https://support.apple.com/en-gb/108779) is user-controlled. Explain the risk of losing unbacked-up local history.

## Mac to phone without a server

One possible manual workflow would use AirDrop to send a selected export to the receiving app. Confirm recipient and profile, preview counts and remove temporary files. An ordinary CSV remains readable wherever saved. Prefer direct in-app transfer for repeated sync.

For recurring sync, use Network.framework over a shared local network. The Mac listens while sync is enabled. The phone initiates when opened. Both devices must be reachable at the same time. No promise of continuous iOS background execution. Queue locally when offline. Follow [local network privacy requirements](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) for usage descriptions and Bonjour service declarations. Advertise an opaque service ID without names, readings or monitor serials. Discovery provides no authentication.

1. **Identity.** Generate a distinct local TLS identity per installation. Store private keys in the non-synchronizing Keychain with device-only protection. Use [Apple's local TLS guidance](https://developer.apple.com/documentation/network/creating-an-identity-for-local-network-tls) and standard TLS 1.3. Never accept arbitrary self-signed peers.
2. **Pair.** On explicit request the Mac displays a QR code containing its certificate fingerprint, a random session ID and a single-use 256-bit secret expiring in two minutes. The phone scans it, connects and verifies the exact SHA-256 certificate pin before sending the secret and phone identity inside TLS. Bind the pending request to that identity. Show the phone key fingerprint on both devices for comparison and require Mac approval. Atomically consume the secret, rate-limit failures and never log pairing material. Exchange no readings during enrollment.
3. **Reconnect.** Require mutual TLS with both enrolled certificate pins and proof of private key ownership before any record exchange. Reject unknown, changed, revoked or expired identities. Require fresh pairing after key loss. Allow either side to forget a peer and terminate active sessions. Revocation cannot erase already delivered copies.
4. **Deliver.** Authorize one profile per pairing for the first version. Default to explicit selection if the monitor is shared. Send bounded, versioned batches with stable record IDs. Validate the schema and write transactionally before acknowledging. Retry lost acknowledgments with identical IDs. Track Health export separately so a denied permission never loses the imported reading.

Before release, test rogue Bonjour peers, wrong pins, QR replay, expired enrollment, swapped phone keys, revocation during transfer, malformed data and interrupted commits. TLS protects data in transit. Protect local files separately and avoid health data in diagnostics.

## Preserving repeated readings

The [implemented local import algorithm](../development/imports.md) handles monitor snapshots. Exclusion and Trash are stored locally. Phone transport and HealthKit behavior remain proposals.

Prefer a verified stable device record ID scoped to a monitor and reset epoch. If absent, retain ordered snapshots and compare the previous suffix to the next prefix after normalizing order. Use original device time, values and stable flags as comparison fields. Preserve repeated occurrences. Assign persistent local IDs once, independent of memory slot and subsequent time-zone corrections. Preserve raw wall time and ask about incorrect clocks or ambiguous time zones before export.

| Synthetic scenario | Expected behavior |
|---|---|
| Same snapshot or lost acknowledgment | No additional rows on retry |
| A, B becomes A, B, B | Keep both B occurrences when append is established |
| Records 1–200 become 4–203 | Add three if overlap is unambiguous |
| Full window of identical values and times | A replay and full replacement can look identical. Surface uncertainty |
| Clock reset, cleared memory or no reliable overlap | Review before merging or exporting |
| User excludes a reading | Keep the occurrence and omit it from statistics |
| Crash after Health save | Retry with the original Health identifiers |

No algorithm can recover overwritten measurements or always distinguish identical snapshots without additional device information.

## HealthKit mapping

Request only necessary permissions. Write a [blood pressure correlation](https://developer.apple.com/documentation/healthkit/hkcorrelation) containing systolic and diastolic quantities in mmHg at the measurement time. Offer pulse separately as heart rate in beats per minute. Preserve verified AFIB and MAM flags locally. Never infer AF burden or diagnosis from an indicator.

Use [HealthKit sync identifiers and versions](https://developer.apple.com/documentation/healthkit/hkmetadatakeysyncidentifier) with distinct stable identifiers per record and sample role. Verify correlation and child behavior on device, including partial permissions and retries. Do not routinely rewrite historical exports after deletion. These identifiers cannot guarantee deduplication against manual entries or another app. Preview the historical range before first export.

[Documentation index](../README.md)
