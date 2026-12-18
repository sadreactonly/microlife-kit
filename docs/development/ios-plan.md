# iOS app roadmap

The iPhone keeps an offline copy of one reviewed Mac profile. Phases 1–4 are implemented. See [verification](testing.md#encrypted-connections) for device coverage. The remaining phases are proposals and require separate validation before they are considered complete.

See [private transfer and Apple Health](../research/phone-sync.md) for the protocol proposal and platform constraints. See the [iOS guide](../guides/ios.md) for build and usage instructions.

## Decisions

- Start with iPhone on iOS 17 or later, SwiftUI and SwiftData. iPad support can follow after evaluating layout and device access separately.
- Reuse MicrolifeKit's `ArchiveReading` representation for shared reading data. Keep platform storage and UI separate from the protocol library. Preserve raw device time, values and indicators.
- Phase 1 introduced one local profile. The [interface audit](ios-ux-audit.md) led to three tabs with trends and screening results in Overview. Synthetic demonstration data is isolated from the user's archive. There is no manual entry, live transfer, USB import or Health write in this phase.
- Keep health data on the device. Do not enable CloudKit or put archives, transfer payloads or logs in iCloud. Apple Health synchronization is controlled by the user and is separate from app storage. Exclude sensitive app storage from cloud backups and document the consequences of device loss.
- Build from source with Xcode. No signing service, distribution account, release pipeline or CI is required for the initial milestone. Installing on a physical iPhone may require selecting a personal development team in Xcode.
- Direct USB access remains an investigation. A cable alone cannot establish driver or accessory support. Evaluate iPad and iPhone separately before promising a direct importer.

## Phase 1 — Foundation

Implemented the SwiftUI app, a SwiftData archive for one profile, shared validated reading values and Overview, History, Trends, Rhythm and Settings. The archive stays unbound until its first saved batch. Sample data uses a separate in-memory store.

Verify disk reopening, backup exclusion, profile isolation, repeat saves, distinct identical readings, exclusion, Trash and restoration. Exercise empty and sample states, detail navigation and exit in the [simulator suite](../guides/ios.md#verification).

## Phase 2 — Transfer format and reconciliation

Implemented [transfer v1](phone-transfer.md) with records separate from SwiftData. Bind a single selected Mac profile to a phone. Preserve source identity, occurrence UUID, raw monitor time, time-zone provenance, values, flags, exclusion and revision. Keep Mac ownership authoritative. Represent removal from a profile explicitly without disclosing the destination profile.

Test 21 synthetic readings, identical occurrences, duplicate delivery, stale changes, unknown versions, invalid dates, interrupted batches and migration. A repeated batch must produce no extra rows.

## Phase 3 — Pairing and encrypted transport

Implemented the [pairing protocol](../protocol/pairing.md) with local discovery, an expiring single-use QR code, pinned TLS, mutual authentication, explicit Mac confirmation, device-only Keychain credentials and revocation. Request camera and local network access on demand. Keep names and measurements out of discovery and logs.

Test wrong pins, replay, expiry, revoked keys, denied permissions and offline recovery. Pairing alone must transfer no measurements.

## Phase 4 — Mac to iPhone sync

The [foreground sync workflow](../guides/phone-sync.md) shows the selected profile, proposed changes, last successful sync and errors. Start with foreground sync. Apply reviewed changes atomically, acknowledge only durable commits and resume from the last confirmed revision. Propagate exclusions, reassignments, Trash, restoration and permanent removals. Keep profile changes and unpairing explicit.

Compare all 21 readings privately on both devices. Repeat with no changes, interrupt before and after saving, reconnect and confirm counts and flags. Test reassignment in both directions without exposing another person's history.

## Phase 5 — Apple Health export

Implemented [opt-in export](../guides/ios.md#apple-health) with profile confirmation, a historical preview and per-metric duplicate checks. Resolve ambiguous wall times before export. Follow the [HealthKit mapping](../research/phone-sync.md#healthkit-mapping) for paired pressure quantities and optional pulse. Keep MAM and AFIB indicators local. Record per-sample export progress and surface corrections or removals for review.

Test partial authorization, retries after interruption, repeated export, user deletions and profile changes on a physical phone. Never silently export another person's data or delete unrelated Health samples.

## Phase 6 — History and charts

The [iPhone redesign](../guides/ios.md#explore-sample-readings) brought calendar filters, measurement details, selectable pressure and pulse charts, period averages and indicator breakdowns forward. History keeps excluded readings visible. The three tabs replace the initial five-tab layout.

Compare both apps on identical fixtures, including empty ranges, midnight boundaries, repeated timestamps and unknown flags. Provide accessible text equivalents for charts.

## Phase 7 — Settings and accessibility

Expose pairing status, revocation, sync and export preferences, local cleanup and privacy explanations. Distinguish deleting local data from changes on the Mac or in Health. Require confirmation for destructive actions.

Verify VoiceOver, Dynamic Type, contrast, reduced motion, permission recovery and clear offline and error states.

## Phase 8 — Device verification and documentation

Run clean source builds and upgrade tests on the minimum supported and current OS where available. Verify physical device locking, backup exclusion, interrupted local transfers and Health results. Document personal signing, recovery and compatibility limits. Keep direct iPad USB research separate from this delivery path.

Use synthetic fixtures in Git. Record private device checks as counts and outcomes only. Never commit measurements, identifiers, secrets or archives. Each phase needs its own tests and documentation.

[Documentation index](../README.md)
