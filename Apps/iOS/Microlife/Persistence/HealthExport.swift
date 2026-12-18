import Foundation
import MicrolifeKit
import SwiftUI

enum HealthAccessError: Error { case limitedHistory }

struct HealthPlan {
  struct Entry: Identifiable {
    let row: ArchiveReading
    let date: Date
    let roles: [HealthRole]
    var id: UUID { row.id }
  }
  var entries: [Entry] = []
  var invalid = 0

  init(rows: [ArchiveReading], state: HealthJournal, automatic: Bool, now: Date = Date()) {
    guard let zone = TimeZone(identifier: state.zone) else { return }
    for row in rows where row.profileID == state.profile && row.includedInStatistics {
      guard let date = HealthTime.resolve(row.timestamp, zone: zone), date <= now else {
        invalid += 1
        continue
      }
      if automatic
        && (date <= (state.automaticSince ?? .distantFuture)
          || state.existingAtActivation.contains(row.id))
      {
        continue
      }
      var roles: [HealthRole] = []
      if row.systolic > 0 && row.diastolic > 0 { roles.append(.pressure) }
      if state.pulse && row.pulse > 0 { roles.append(.pulse) }
      roles.removeAll { state.recorded(row, $0) }
      if !roles.isEmpty { entries.append(Entry(row: row, date: date, roles: roles)) }
    }
  }
}

@MainActor protocol HealthWriting {
  var available: Bool { get }
  func authorize(pulse: Bool) async throws
  func allowed(_ role: HealthRole) -> Bool
  func overlaps(_ row: ArchiveReading, date: Date, role: HealthRole) async throws -> Bool
  func save(_ row: ArchiveReading, date: Date, role: HealthRole) async throws
}

extension HealthWriter: HealthWriting {}

@MainActor
final class HealthExport: ObservableObject {
  @Published private(set) var state: HealthJournal?
  @Published private(set) var busy = false
  @Published private(set) var message: String?
  private let writer: any HealthWriting
  private var queued = false

  init(writer: (any HealthWriting)? = nil) { self.writer = writer ?? HealthWriter() }

  func reload(_ store: PhoneStore) {
    do { state = try store.healthState() } catch PhoneStoreError.noSyncedCopy { state = nil } catch
    {
      state = nil
      message = "Couldn’t load Apple Health export history. No readings were sent."
    }
  }

  func disable(_ store: PhoneStore) {
    do {
      var current = try store.healthState()
      current.automaticSince = nil
      try store.saveHealth(current)
      state = current
      message = "Automatic export is off. Existing Apple Health entries are unchanged."
    } catch { message = "Couldn’t turn off automatic export. Check Health permissions." }
  }

  func automatic(_ store: PhoneStore) async {
    guard !busy else {
      queued = true
      return
    }
    reload(store)
    guard let state, state.automaticSince != nil else { return }
    await run(store, settings: state, reviewed: nil)
  }

  // Manual requests are limited to the exact rows the user reviewed before the permission sheet.
  func run(_ store: PhoneStore, settings: HealthJournal, reviewed: [ArchiveReading]?) async {
    guard !busy else { return }
    guard writer.available else {
      message = "Apple Health is unavailable on this device."
      return
    }
    busy = true
    defer {
      busy = false
      reload(store)
      if queued {
        queued = false
        Task { await self.automatic(store) }
      }
    }
    do {
      let original = try store.healthState()
      guard original.profile == settings.profile else { throw PhoneStoreError.differentProfile }
      if reviewed != nil { try await writer.authorize(pulse: settings.pulse) }
      var current = try store.healthState()
      let snapshot = try store.load()
      guard current == original, reviewed?.allSatisfy({ snapshot.contains($0) }) ?? true else {
        message = "Your archive changed. Review the readings again."
        return
      }
      if reviewed != nil {
        current.zone = settings.zone
        current.pulse = settings.pulse
        if settings.automaticSince != nil
          && (current.automaticSince == nil || original.zone != settings.zone)
        {
          current.existingAtActivation = Set(snapshot.map(\.id))
          current.automaticSince = Date()
        } else {
          current.automaticSince = settings.automaticSince
        }
        if !writer.allowed(.pressure) { current.automaticSince = nil }
        try store.saveHealth(current)
      }
      let plan = HealthPlan(rows: reviewed ?? snapshot, state: current, automatic: reviewed == nil)
      var saved = 0
      var failed = 0
      var skipped = 0
      var limited = 0
      var denied = !writer.allowed(.pressure) || (current.pulse && !writer.allowed(.pulse))
      for entry in plan.entries {
        for role in entry.roles {
          guard writer.allowed(role) else {
            denied = true
            continue
          }
          let overlap: Bool
          do {
            if current.recorded(entry.row, role) || current.occupiesMinute(entry.row, role) {
              overlap = true
            } else {
              overlap = try await writer.overlaps(entry.row, date: entry.date, role: role)
            }
          } catch HealthAccessError.limitedHistory {
            limited += 1
            continue
          } catch {
            failed += 1
            continue
          }
          guard try store.healthState() == current, try store.load().contains(entry.row) else {
            message = "Sync changed this archive. Review remaining readings."
            return
          }
          if overlap {
            current.skipped.insert(HealthJournal.key(entry.row, role))
            try store.saveHealth(current)
            skipped += 1
            continue
          }
          do { try await writer.save(entry.row, date: entry.date, role: role) } catch {
            failed += 1
            continue
          }
          current.saved[HealthJournal.key(entry.row, role)] = HealthJournal.signature(
            entry.row, role)
          current.lastWrite = Date()
          try store.saveHealth(current)
          saved += 1
        }
      }
      var result =
        saved > 0
        ? "Saved \(saved) \(saved == 1 ? "entry" : "entries") to Apple Health."
        : "No new entries saved."
      if saved == 0 && reviewed?.isEmpty == true && current.automaticSince != nil {
        result = "Automatic export is on for new readings."
      }
      if skipped > 0 { result += " Skipped \(skipped) possible duplicates." }
      if denied { result += " Check Microlife’s write permissions in Health." }
      if limited > 0 {
        result +=
          " Held \(limited) entries outside your Health read window. Allow full history to check for duplicates."
      }
      if failed > 0 { result += " \(failed) could not be saved. Review and retry." }
      if reviewed != nil || denied || failed > 0 || saved > 0 || skipped > 0 || limited > 0 {
        message = result
      }
    } catch {
      message =
        "Export stopped. Check Health access and review the remaining readings before retrying."
    }
  }
}
