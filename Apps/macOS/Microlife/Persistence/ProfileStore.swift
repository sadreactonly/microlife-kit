import Foundation
import Observation
import SwiftData

@Model
final class Profile {
  @Attribute(.unique) var id: UUID
  var name: String
  var color: String

  init(name: String, color: String) {
    self.id = UUID()
    self.name = name
    self.color = color
  }
}

@Model
final class ProfileSelection {
  @Attribute(.unique) var key: String
  var profileID: UUID?

  init(profileID: UUID? = nil) {
    self.key = "active"
    self.profileID = profileID
  }
}

enum ProfileStoreError: LocalizedError {
  case emptyName
  case nameTooLong
  case duplicateName
  case missingProfile
  case emptyColor

  var errorDescription: String? {
    switch self {
    case .emptyName: return "Enter a profile name."
    case .nameTooLong: return "Profile names can contain up to 40 characters."
    case .duplicateName: return "A profile with this name already exists."
    case .missingProfile: return "This profile is no longer available."
    case .emptyColor: return "Select a profile color."
    }
  }
}

@MainActor
@Observable
final class ProfileStore {
  var undoFailure: String?
  let context: ModelContext
  private let container: ModelContainer
  private(set) var profiles: [Profile] = []
  private(set) var selected: Profile?
  private(set) var monitors: [SavedMonitor] = []

  init(url: URL? = nil, inMemory: Bool = false) throws {
    let schema = Schema([
      Profile.self, ProfileSelection.self, StoredReading.self, ImportSession.self,
      SavedMonitor.self, PhoneDeliveryJournal.self,
    ])
    let configuration: ModelConfiguration
    if inMemory {
      configuration = ModelConfiguration(
        "Profiles", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    } else {
      let storeURL: URL
      if let url {
        storeURL = url
      } else {
        let support = try FileManager.default.url(
          for: .applicationSupportDirectory, in: .userDomainMask,
          appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("Microlife", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        storeURL = directory.appendingPathComponent("Profiles.store")
      }
      configuration = ModelConfiguration(
        "Profiles", schema: schema, url: storeURL, cloudKitDatabase: .none)
    }
    let container = try ModelContainer(for: schema, configurations: [configuration])
    self.container = container
    self.context = ModelContext(container)
    context.autosaveEnabled = false
    try reload()
  }

  func create(name: String, color: String) throws {
    let name = try validate(name: name, color: color)
    let profile = Profile(name: name, color: color)
    context.insert(profile)
    do {
      try setSelection(profile.id)
    } catch {
      context.rollback()
      throw error
    }
    try save()
  }

  func update(_ profile: Profile, name: String, color: String) throws {
    guard let existing = profiles.first(where: { $0.id == profile.id }) else {
      throw ProfileStoreError.missingProfile
    }
    let name = try validate(name: name, color: color, excluding: existing.id)
    existing.name = name
    existing.color = color
    try save()
  }

  func select(_ profile: Profile) throws {
    guard profiles.contains(where: { $0.id == profile.id }) else {
      throw ProfileStoreError.missingProfile
    }
    do {
      try setSelection(profile.id)
      try save()
    } catch {
      context.rollback()
      throw error
    }
  }

  func delete(
    _ profile: Profile, disposition: ProfileDisposition? = nil, undoManager: UndoManager? = nil
  ) throws {
    guard let existing = profiles.first(where: { $0.id == profile.id }) else {
      throw ProfileStoreError.missingProfile
    }
    let id = existing.id
    let rows = try context.fetch(
      FetchDescriptor<StoredReading>(predicate: #Predicate { $0.profileID == id }))
    if !rows.isEmpty && disposition == nil { throw ImportError.profileInUse }
    if case .move(let target?) = disposition {
      guard target != id, profiles.contains(where: { $0.id == target }) else {
        throw ProfileStoreError.missingProfile
      }
    }
    do {
      let now = Date()
      for row in rows {
        switch disposition {
        case .move(let target): row.profileID = target
        case .trash:
          row.profileID = nil
          row.trashedAt = row.trashedAt ?? now
        case nil: throw ImportError.profileInUse
        }
      }
      for monitor in monitors where monitor.defaultProfileID == existing.id {
        monitor.defaultProfileID = nil
      }
      if selected?.id == existing.id {
        try setSelection(profiles.first(where: { $0.id != existing.id })?.id)
      }
      context.delete(existing)
      try save()
      // Prior inverses may reference this permanently removed owner.
      undoManager?.removeAllActions(withTarget: self)
    } catch {
      context.rollback()
      throw error
    }
  }

  private func validate(name: String, color: String, excluding id: UUID? = nil) throws -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw ProfileStoreError.emptyName }
    guard trimmed.count <= 40 else { throw ProfileStoreError.nameTooLong }
    guard !color.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw ProfileStoreError.emptyColor
    }
    guard
      !profiles.contains(where: {
        $0.id != id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
      })
    else { throw ProfileStoreError.duplicateName }
    return trimmed
  }

  private func setSelection(_ id: UUID?) throws {
    if let selection = try context.fetch(FetchDescriptor<ProfileSelection>()).first {
      selection.profileID = id
    } else {
      context.insert(ProfileSelection(profileID: id))
    }
  }

  func save() throws {
    do {
      try context.save()
    } catch {
      context.rollback()
      throw error
    }
    try reload()
  }

  private func reload() throws {
    let fetched = try context.fetch(FetchDescriptor<Profile>())
    profiles = fetched.sorted {
      let order = $0.name.localizedCaseInsensitiveCompare($1.name)
      return order == .orderedSame
        ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
    }
    let selection = try context.fetch(FetchDescriptor<ProfileSelection>()).first
    selected = profiles.first(where: { $0.id == selection?.profileID }) ?? profiles.first
    monitors = try context.fetch(FetchDescriptor<SavedMonitor>()).sorted {
      $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
    }
  }
}
