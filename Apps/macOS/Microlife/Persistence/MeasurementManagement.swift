import Foundation
import SwiftData

enum ProfileDisposition: Hashable {
  case move(UUID?)
  case trash
}

enum ReadingAction {
  case move(UUID?)
  case exclude(Bool)
  case trash
  case restore

  var title: String {
    switch self {
    case .move(nil): "Unassign Measurements"
    case .move: "Move Measurements"
    case .exclude(true): "Exclude from Statistics"
    case .exclude(false): "Include in Statistics"
    case .trash: "Move to Trash"
    case .restore: "Restore Measurements"
    }
  }
}

enum ManagementError: LocalizedError {
  case staleSelection

  var errorDescription: String? {
    "The selected measurements changed. Select them again before continuing."
  }
}

/// Only fields editable by the user participate in Undo. Device data is immutable.
private struct ReadingState: Equatable {
  var owner: UUID?
  var excluded: Bool
  var trashedAt: Date?

  init(_ row: StoredReading) {
    owner = row.profileID
    excluded = row.isExcluded
    trashedAt = row.trashedAt
  }
}

extension ProfileStore {
  /// Apply a selection atomically. Only Restore is available on rows in Trash.
  func apply(_ action: ReadingAction, to ids: Set<UUID>, undoManager: UndoManager?) throws {
    guard !ids.isEmpty else { return }
    let rows = try selectedRows(ids)
    let now = Date()
    var updates: [UUID: ReadingState] = [:]
    for row in rows {
      var state = ReadingState(row)
      switch (action, row.trashedAt != nil) {
      case (.move(let owner), false): state.owner = owner
      case (.exclude(let excluded), false): state.excluded = excluded
      case (.trash, false): state.trashedAt = now
      case (.restore, true): state.trashedAt = nil
      default: throw ManagementError.staleSelection
      }
      if state != ReadingState(row) { updates[row.id] = state }
    }
    try persist(updates, rows: rows, name: action.title, undoManager: undoManager)
  }

  private func selectedRows(_ ids: Set<UUID>) throws -> [StoredReading] {
    let keys = Array(ids)
    let rows = try context.fetch(
      FetchDescriptor<StoredReading>(
        predicate: #Predicate { keys.contains($0.id) }))
    guard rows.count == ids.count else { throw ManagementError.staleSelection }
    return rows
  }

  private func persist(
    _ states: [UUID: ReadingState], rows: [StoredReading], name: String, undoManager: UndoManager?
  ) throws {
    guard !states.isEmpty else { return }
    let owners = Set(profiles.map(\.id))
    guard states.values.compactMap(\.owner).allSatisfy(owners.contains) else {
      throw ProfileStoreError.missingProfile
    }
    var inverse: [UUID: ReadingState] = [:]
    for row in rows {
      guard let state = states[row.id] else { continue }
      inverse[row.id] = ReadingState(row)
      row.profileID = state.owner
      row.isExcluded = state.excluded
      row.trashedAt = state.trashedAt
    }
    do {
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
    guard let undoManager else { return }
    let previous = inverse
    undoManager.registerUndo(withTarget: self) { [weak undoManager] store in
      do {
        let affected = try store.selectedRows(Set(previous.keys))
        try store.persist(previous, rows: affected, name: name, undoManager: undoManager)
      } catch {
        store.undoFailure = error.localizedDescription
      }
    }
    undoManager.setActionName(name)
  }
}
