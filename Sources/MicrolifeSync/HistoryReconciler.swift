/// A decision about a complete, oldest-first snapshot from one monitor.
public enum ImportPlan: Equatable, Sendable {
  /// Reuse the last `overlap` saved IDs for the incoming prefix. Append the rest.
  case merge(overlap: Int)
  /// Do not advance the saved snapshot without explicit review.
  case review(ReviewReason)
}

public enum ReviewReason: Equatable, Sendable {
  case historyShrank
  case noReliableOverlap
  case ambiguousRollover
  case clockMovedBackward
}

public enum SnapshotError: Error, Equatable {
  case tooManyRecords
  case invalidRecord
}

/// Sequence matching for the BP A200 AFIB's 200-entry rolling memory.
/// Pass only raw records from checksum-validated, decoded histories.
public enum HistoryReconciler {
  private static let capacity = 200

  private struct Key: Equatable {
    let time: ArraySlice<UInt8>
    let marker: UInt8
    let values: UInt32

    init(_ bytes: [UInt8]) throws {
      guard bytes.count == 32,
        bytes.prefix(10).allSatisfy({ (48...57).contains($0) }),
        let word = UInt32(String(decoding: bytes[16..<24], as: UTF8.self), radix: 16)
      else { throw SnapshotError.invalidRecord }
      time = bytes.prefix(10)
      marker = bytes[10]
      // Only the low 30 bits have verified meanings. Ignore reserved fields.
      values = word & 0x3fff_ffff
    }
  }

  /// Validate a user-confirmed suffix/prefix match before reusing stored identities.
  /// Zero declares a fresh history after a confirmed reset.
  public static func matches(previous: [[UInt8]], incoming: [[UInt8]], overlap: Int) throws -> Bool
  {
    guard overlap >= 0, overlap <= min(previous.count, incoming.count) else { return false }
    return try previous.suffix(overlap).map(Key.init) == incoming.prefix(overlap).map(Key.init)
  }

  /// Compare occurrence by occurrence. A repeated value never identifies a reading by itself.
  public static func plan(previous: [[UInt8]], incoming: [[UInt8]]) throws -> ImportPlan {
    guard previous.count <= capacity, incoming.count <= capacity else {
      throw SnapshotError.tooManyRecords
    }
    let old = try previous.map(Key.init)
    let new = try incoming.map(Key.init)
    guard new.count >= old.count else { return .review(.historyShrank) }

    let overlap: Int
    if old.isEmpty {
      overlap = 0
    } else if new.count < capacity {
      // Until the buffer fills, the entire previous snapshot must still be present.
      guard new.starts(with: old) else { return .review(.noReliableOverlap) }
      overlap = old.count
    } else {
      // At capacity even a full match can hide a shift through repeated entries.
      let matches = (1...old.count).filter { old.suffix($0).elementsEqual(new.prefix($0)) }
      guard let match = matches.first else { return .review(.noReliableOverlap) }
      guard matches.count == 1 else { return .review(.ambiguousRollover) }
      overlap = match
    }

    // Previously reviewed clock changes should not block subsequent imports.
    for index in new.indices.dropFirst(max(1, overlap)) {
      if new[index].time.lexicographicallyPrecedes(new[index - 1].time) {
        return .review(.clockMovedBackward)
      }
    }
    return .merge(overlap: overlap)
  }
}
