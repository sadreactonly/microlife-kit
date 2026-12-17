import Foundation

/// A snapshot of selected archive rows. The CSV contains no device bytes or identifiers.
@MainActor
struct CSVExport {
  let count: Int
  let data: Data

  init(
    rows: [StoredReading], profiles: [Profile], owners: Set<UUID?>, range: ClosedRange<Date>,
    includeExcluded: Bool, includeNames: Bool
  ) {
    let sortedProfiles = profiles.sorted {
      let comparison = $0.name.localizedStandardCompare($1.name)
      return comparison == .orderedSame
        ? $0.id.uuidString < $1.id.uuidString : comparison == .orderedAscending
    }
    let labels = Dictionary(
      uniqueKeysWithValues: sortedProfiles.enumerated().map { index, profile in
        (profile.id, includeNames ? Self.safeName(profile.name) : "Profile \(index + 1)")
      })
    let selected = ReadingStatistics(rows: rows, range: range).history.reversed().filter { row in
      guard owners.contains(row.profileID), includeExcluded || !row.isExcluded else { return false }
      if let owner = row.profileID { return labels[owner] != nil }
      return true
    }
    count = selected.count
    var lines = [
      "Monitor time,Profile,Systolic (mmHg),Diastolic (mmHg),Pulse (BPM),Mode,AFIB status,Excluded"
    ]
    for row in selected {
      let name = row.profileID.flatMap { labels[$0] } ?? "Unassigned"
      let fields = [
        Self.wallTime(row.timestamp), name, String(row.systolic), String(row.diastolic),
        String(row.pulse), row.mode, row.afibStatus, row.isExcluded ? "true" : "false",
      ]
      lines.append(fields.map(Self.escape).joined(separator: ","))
    }
    data = Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
  }

  private static func wallTime(_ stamp: String) -> String {
    guard stamp.count == 10 else { return stamp }
    let parts = stride(from: 0, to: 10, by: 2).map { String(stamp.dropFirst($0).prefix(2)) }
    return "20" + parts.prefix(3).joined(separator: "-") + " "
      + parts.suffix(2).joined(separator: ":")
  }

  /// Spreadsheet applications may interpret formula prefixes even in quoted cells.
  private static func safeName(_ name: String) -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    let first = trimmed.unicodeScalars.first
    if let first, "=+-@".unicodeScalars.contains(first) { return "'" + name }
    if name.unicodeScalars.first.map({ CharacterSet.controlCharacters.contains($0) }) == true {
      return "'" + name
    }
    return name
  }

  private static func escape(_ value: String) -> String {
    guard value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return value }
    return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
}
