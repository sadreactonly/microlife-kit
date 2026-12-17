import Foundation

enum ArchiveScope: Hashable {
  case all, unassigned, trash
  case profile(UUID)

  func contains(_ row: StoredReading) -> Bool {
    if row.trashedAt != nil { return self == .trash }
    switch self {
    case .all: return true
    case .unassigned: return row.profileID == nil
    case .profile(let id): return row.profileID == id
    case .trash: return false
    }
  }
}

enum ArchivePeriod: String, CaseIterable {
  case all = "All dates"
  case week = "Last 7 days"
  case month = "Last 30 days"
  case quarter = "Last 90 days"
  case custom = "Custom dates"

  // Map the Mac's local calendar day to the same neutral axis as monitor wall dates.
  static func today(now: Date = Date(), zone: TimeZone = .current) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.year, .month, .day], from: now)
    calendar.timeZone = .gmt
    return calendar.date(from: parts)!
  }

  func range(today: Date, custom: ClosedRange<Date>) -> ClosedRange<Date>? {
    let days: Int
    switch self {
    case .all: return nil
    case .custom: return custom
    case .week: days = 7
    case .month: days = 30
    case .quarter: days = 90
    }
    return today.addingTimeInterval(-86400 * Double(days - 1))...today
  }
}
