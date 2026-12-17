# Import reconciliation and duplicate prevention

MicrolifeSync compares snapshots. The macOS app stores readings and import sessions in SwiftData. This design handles successive downloads from a single physical monitor at a time. The engine accepts snapshots from the [macOS USB review](../guides/macos.md#usb-detection-and-import-review). It does not synchronize across computers. The CLI continues to display a snapshot without persisting it.

## Inputs and identity

Pass a complete, checksum-validated history in oldest-first monitor order. Never sort the records by time or remove identical values. Reject partial transfers at the transport layer. A successful empty response is different from a failed transfer.

The app must supply a stable, locally assigned UUID for each physical monitor. Use that UUID for everyone sharing the device. Never derive it from the selected profile, USB port or shared Prolific vendor/product pair. The app uses the selected SavedMonitor UUID before previewing imports. Giving the same device a new UUID starts a separate archive and can duplicate readings.

There is no verified permanent record ID in the current protocol. MicrolifeSync compares the following fields in each 32-byte record.

- Original device timestamp at bytes 0–9, with minute precision
- Raw mode and rhythm marker at byte 10, including the distinction between printable and binary values
- Systolic, diastolic and pulse in the low 30 bits of the hexadecimal word at bytes 16–23

Reserved bits, unknown metadata, interpreted AFIB capability and profile ownership do not participate in matching. The original bytes of each imported occurrence stay in the archive. The matching key is not a unique database key.

## Algorithm

[HistoryReconciler](../../Sources/MicrolifeSync/HistoryReconciler.swift) returns a plan without writing anything. The input contract assumes the validated records supplied by MicrolifeKit. The reconciler independently bounds snapshot counts to 200 and checks record width and key encoding.

| Incoming history | Decision |
| --- | --- |
| First complete snapshot | Import every occurrence, subject to the clock check. |
| Same sequence below capacity | Reuse every identity. Add zero readings. |
| A, B becomes A, B, B | Reuse the first two IDs. Give the second B a new ID. |
| Fewer than 200 entries | Require the entire old sequence as a prefix. Otherwise request review. |
| Full buffer | Compare every nonempty suffix of the previous snapshot to the corresponding incoming prefix. Accept exactly one matching length. |
| 1–200 becomes 4–203 | Reuse 197 IDs and add three. Keep the three older readings in the archive. |
| Multiple possible overlaps, including a full uniform buffer | Require review even if the two buffers look identical. |
| Shrink, clear or no reliable overlap | Require review. Keep the prior baseline until confirmed. |
| Time moves backward at the join or within new readings | Require review. Equal timestamps are allowed. Previously reviewed sections are not rechecked. |

The full-buffer search uses at most 200 candidate lengths. A unique overlap is evidence of continuity, not proof. A cleared monitor can recreate an earlier sequence, and overwritten readings that were never downloaded cannot be recovered.

## App integration

[HistoryImport.swift](../../Apps/macOS/Microlife/Persistence/HistoryImport.swift) extends the app's main-actor ProfileStore. Use one store as the writer. This is a single-process design. The following is the normal automatic path inside a throwing main-actor function.

```swift
let preview = try store.preview(measurements, deviceID: deviceID)
switch preview.plan {
case .merge:
    _ = try store.commit(preview, profileID: selectedProfileID)
case .review:
    // Keep the preview for explicit review. The database is unchanged.
    return
}
```

The profile argument applies only to new occurrences. The optional `assignments` dictionary overrides it per absolute, zero-based incoming position. An explicit nil value means Unassigned. Use `updateValue(nil, forKey: index)` to store that override. Out-of-range or already saved indices and unknown profiles are rejected. Pass nil for Unassigned. Existing rows keep their owner and UUID, even if the active profile has changed. See [measurement management](../guides/macos.md#measurement-management) for later changes.

`ProfileStore.apply` validates the selection and destination before saving a batch. Undo records only owner, exclusion and Trash date for changed UUIDs. Existing rows default to included with no Trash date. Keep all occurrences in snapshot matching, including trashed ones. Filter by `includedInStatistics` only when calculating statistics. A fresh baseline or different saved monitor can still produce separate occurrences.

A review can be cancelled without writing anything. For an explicit decision call `store.commit(preview, profileID: selectedProfileID, reviewedOverlap: count)`. The count is how many incoming entries to reuse from the end of the last snapshot. The store checks the whole proposed match. Zero explicitly treats the entire buffer as fresh and can duplicate previously imported entries. Never default to zero. After a confirmed empty snapshot the old archive is retained and the next nonempty snapshot starts fresh. Do not offer an overlap override on an automatic plan.

A commit verifies the previous session UUID and profile selection before staging changes. A stale preview must be recreated. Closing a repeat preview with **Done** does not call commit. Each successful explicit commit, including a zero-new-reading replay, appends one session with a per-device sequence, import date, review flag, number imported and ordered snapshot of reading UUIDs. Stored readings retain their first session, position, device, optional profile, local wall time, decoded values, mode, rhythm status and original bytes. Use the session's ordered IDs to reconstruct a snapshot. Fetch order is unspecified.

Session and rows share one SwiftData save. Cancellation before that save or a thrown save error rolls back staged changes. If a caller loses the result after a successful save, preview the complete history again. A failed preview or unconfirmed review creates no session. An unavailable archived row fails the next preview instead of silently resetting the baseline.

## Validation

Run the [Swift package tests](swift.md#validation) and [Xcode tests](swift.md#run-the-macos-tests). The default suites use synthetic data. Hardware tests are skipped unless explicitly enabled.

- [Reconciler tests](../../Tests/MicrolifeSyncTests/HistoryReconcilerTests.swift) cover order, repeated occurrences, rollover, ambiguity, clocks, malformed input and proposed overlaps.
- [Archive tests](../../Apps/macOS/Tests/ImportTests.swift) exercise the on-disk schema upgrade, cancellation, stale decisions, separate monitors, profile ownership, repeated imports, empty history confirmation and rollover across store reopen.
- The 21-entry simulation imports 21 readings, replays under a second profile with zero additions, then appends one identical occurrence. Only the new occurrence belongs to the second profile.

No actual monitor records belong in fixtures or issue reports. See [live app validation](testing.md#macos-usb-import) for the hardware procedure. Physical rollover remains unverified.

[Documentation index](../README.md)
