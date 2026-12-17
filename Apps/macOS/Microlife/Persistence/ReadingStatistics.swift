import Foundation
import MicrolifeKit

/// Arithmetic means of the original measurements, in mmHg and beats per minute.
struct ReadingAverage: Equatable {
  let systolic: Double
  let diastolic: Double
  let pulse: Double
}

struct ReadingDay: Equatable, Identifiable {
  let date: Date
  let average: ReadingAverage
  let count: Int
  var id: Date { date }

  /// Separate line series at every missing calendar day on the neutral wall-time axis.
  static func segments(_ days: [ReadingDay]) -> [Int] {
    var segment = 0
    return days.indices.map { index in
      if index > 0 && days[index].date.timeIntervalSince(days[index - 1].date) != 86400 {
        segment += 1
      }
      return segment
    }
  }
}

/// Statistics for a caller-selected profile or archive. Dates represent monitor wall time
/// on a Gregorian UTC calendar solely for grouping and filtering, without a time-zone conversion.
struct ReadingStatistics {
  let history: [StoredReading]
  let included: [StoredReading]

  private static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }

  /// Both endpoints include the full calendar day. Trash never appears in history.
  init(rows: [StoredReading], range: ClosedRange<Date>? = nil) {
    let calendar = Self.calendar
    history = rows.filter { row in
      guard row.trashedAt == nil else { return false }
      guard let range else { return true }
      guard let date = Self.wallTime(row.timestamp) else { return false }
      let day = calendar.startOfDay(for: date)
      return day >= calendar.startOfDay(for: range.lowerBound)
        && day <= calendar.startOfDay(for: range.upperBound)
    }.sorted {
      if $0.timestamp != $1.timestamp { return $0.timestamp > $1.timestamp }
      if $0.position != $1.position { return $0.position > $1.position }
      return $0.id.uuidString < $1.id.uuidString
    }
    included = history.filter(\.includedInStatistics)
  }

  var hasMultipleOwners: Bool { Set(included.map(\.profileID)).count > 1 }

  var average: ReadingAverage? { Self.average(included) }

  var days: [ReadingDay] {
    let grouped = Dictionary(
      grouping: included.compactMap { row -> (Date, StoredReading)? in
        guard let date = Self.wallTime(row.timestamp) else { return nil }
        return (Self.calendar.startOfDay(for: date), row)
      }, by: { $0.0 })
    return grouped.compactMap { date, entries in
      guard let average = Self.average(entries.map { $0.1 }) else { return nil }
      return ReadingDay(date: date, average: average, count: entries.count)
    }.sorted { $0.date < $1.date }
  }

  func count(mode: MeasurementMode) -> Int {
    included.count { (MeasurementMode(rawValue: $0.mode) ?? .unknown) == mode }
  }

  func count(status: AFIBStatus) -> Int {
    included.count { (AFIBStatus(rawValue: $0.afibStatus) ?? .unknown) == status }
  }

  /// Decode the monitor's YYMMDDhhmm wall time. Reject normalized invalid dates.
  static func wallTime(_ stamp: String) -> Date? {
    let bytes = Array(stamp.utf8)
    guard bytes.count == 10, bytes.allSatisfy({ (48...57).contains($0) }) else { return nil }
    func pair(_ index: Int) -> Int {
      Int(bytes[index] - 48) * 10 + Int(bytes[index + 1] - 48)
    }
    let components = DateComponents(
      year: 2000 + pair(0), month: pair(2), day: pair(4), hour: pair(6), minute: pair(8))
    let calendar = Self.calendar
    guard components.isValidDate(in: calendar) else { return nil }
    return calendar.date(from: components)
  }

  private static func average(_ rows: [StoredReading]) -> ReadingAverage? {
    guard !rows.isEmpty else { return nil }
    let count = Double(rows.count)
    return ReadingAverage(
      systolic: rows.reduce(0.0) { $0 + Double($1.systolic) } / count,
      diastolic: rows.reduce(0.0) { $0 + Double($1.diastolic) } / count,
      pulse: rows.reduce(0.0) { $0 + Double($1.pulse) } / count)
  }
}
