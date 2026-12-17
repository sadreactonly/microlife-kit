import Foundation
import MicrolifeKit
import MicrolifeSync
import MicrolifeUSB
import Observation

extension MonitorConnection {
  var title: String {
    switch self {
    case .disconnected: "Connect Monitor"
    case .connected: "Import from USB"
    case .multiple: "Multiple USB Devices"
    }
  }
}

/// A verified download stays in memory until the user approves a single transaction.
@MainActor
@Observable
final class ImportReview {
  let monitor: SavedMonitor
  let preview: ImportPreview
  let choices: [Int]
  private(set) var overlap: Int?
  private(set) var owners: [UUID?] = []
  private(set) var savedStatus: [String] = []
  private(set) var destination: UUID?
  private let store: ProfileStore

  var newCount: Int? { overlap.map { preview.readings.count - $0 } }

  init(store: ProfileStore, monitor: SavedMonitor, readings: [MicrolifeKit.Measurement]) throws {
    self.store = store
    self.monitor = monitor
    destination = monitor.defaultProfileID
    let preview = try store.preview(readings, deviceID: monitor.id)
    self.preview = preview
    switch preview.plan {
    case .merge(let count):
      choices = []
      try resolve(count)
    case .review:
      choices = try store.validOverlaps(for: preview)
    }
  }

  /// Keep the synchronous HID run loop off the UI thread, including on cancellation.
  static func download(store: ProfileStore, monitor: SavedMonitor) async throws -> ImportReview {
    let worker = Task.detached(priority: .userInitiated) {
      try MonitorReader.readHistory()
    }
    let readings = try await withTaskCancellationHandler {
      try await worker.value
    } onCancel: {
      worker.cancel()
    }
    try Task.checkCancellation()
    return try ImportReview(store: store, monitor: monitor, readings: readings)
  }

  func resolve(_ count: Int) throws {
    if case .review = preview.plan, !choices.contains(count) { throw ImportError.invalidOverlap }
    let existing = try store.existingReadings(for: preview, overlap: count)
    savedStatus = existing.map {
      $0.trashedAt != nil ? "In Trash" : $0.isExcluded ? "Excluded" : "Saved"
    }
    owners =
      existing.map(\.profileID)
      + Array(repeating: destination, count: preview.readings.count - count)
    overlap = count
  }

  func assignAll(_ id: UUID?) {
    guard let overlap else { return }
    destination = id
    for index in owners.indices.dropFirst(overlap) { owners[index] = id }
  }

  func assign(_ id: UUID?, at index: Int) {
    guard let overlap, owners.indices.contains(index), index >= overlap else { return }
    owners[index] = id
  }

  func save() throws -> ImportSession {
    guard let overlap else { throw ImportError.reviewRequired }
    var assignments: [Int: UUID?] = [:]
    for index in owners.indices.dropFirst(overlap) {
      assignments.updateValue(owners[index], forKey: index)
    }
    let reviewed: Int?
    if case .review = preview.plan { reviewed = overlap } else { reviewed = nil }
    return try store.commit(
      preview, profileID: nil, reviewedOverlap: reviewed, assignments: assignments)
  }
}
