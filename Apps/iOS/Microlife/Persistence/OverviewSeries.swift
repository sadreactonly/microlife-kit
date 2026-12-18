import Foundation
import MicrolifeKit

enum OverviewRange: String, CaseIterable {
  case day = "D"
  case week = "W"
  case month = "M"
  case halfYear = "6M"
  case year = "Y"

  var title: String {
    switch self {
    case .day: "Day"
    case .week: "Week"
    case .month: "30 days"
    case .halfYear: "Six months"
    case .year: "Year"
    }
  }

  var count: Int {
    switch self {
    case .day: 24
    case .week: 7
    case .month: 30
    case .halfYear: 6
    case .year: 12
    }
  }

  var unit: Calendar.Component {
    switch self {
    case .day: .hour
    case .week, .month: .day
    case .halfYear, .year: .month
    }
  }
}

struct OverviewSeries {
  struct Average {
    let index: Int
    let minute: Double
    let systolic, diastolic, pulse: Double

    init(_ rows: [ArchiveReading], index: Int, minute: Double) {
      self.index = index
      self.minute = minute
      func mean(_ key: KeyPath<ArchiveReading, Int>) -> Double {
        Double(rows.reduce(0) { $0 + $1[keyPath: key] }) / Double(rows.count)
      }
      systolic = mean(\.systolic)
      diastolic = mean(\.diastolic)
      pulse = mean(\.pulse)
    }
  }

  let ticks: [Double]
  let duration: Double

  func nearest(to minute: Double) -> Int? {
    points.min { abs($0.minute - minute) < abs($1.minute - minute) }?.index
  }
  let groups: [[ArchiveReading]]
  let resolution: String
  let fullLabels: [String]
  let rows: [ArchiveReading]
  let previous: Average?
  let hasEarlier: Bool
  let labels: [String]
  let period: String
  let points: [Average]
  let average: Average?

  init(
    _ readings: [ArchiveReading], range: OverviewRange, today: Date, offset: Int = 0,
    individual: Bool = false
  ) {
    // Use a fixed calendar for monitor wall times, including skipped and repeated DST hours.
    var calendar = Calendar(identifier: .gregorian)
    let local = calendar.dateComponents([.year, .month, .day], from: today)
    calendar.timeZone = .gmt
    let current = calendar.date(from: local)!
    let step: Calendar.Component = range.unit == .month ? .month : .day
    let distance = max(0, offset) * (range == .day ? 1 : range.count)
    let shifted = calendar.date(byAdding: step, value: -distance, to: current)!
    let end =
      distance > 0 && step == .month
      ? calendar.date(
        byAdding: .day, value: -1, to: calendar.dateInterval(of: .month, for: shifted)!.end)!
      : shifted
    let anchor = range.unit == .month ? calendar.dateInterval(of: .month, for: end)!.start : end
    let start =
      range == .day ? end : calendar.date(byAdding: range.unit, value: 1 - range.count, to: anchor)!
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = .gmt
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyMMdd"
    let last = formatter.string(from: end)
    let first =
      calendar.component(.year, from: start) < 2000 ? "000000" : formatter.string(from: start)
    let prior = calendar.date(byAdding: range.unit, value: -range.count, to: start)!
    let priorStart =
      calendar.component(.year, from: prior) < 2000 ? "000000" : formatter.string(from: prior)
    let eligible = readings.filter(\.includedInStatistics)
    hasEarlier = eligible.contains { String($0.timestamp.prefix(6)) < first }
    let before = eligible.filter {
      let day = String($0.timestamp.prefix(6))
      return day >= priorStart && day < first
    }
    previous = before.isEmpty ? nil : Average(before, index: 0, minute: 0)
    let dates = (0..<range.count).map { calendar.date(byAdding: range.unit, value: $0, to: start)! }
    ticks = dates.map { $0.timeIntervalSince(start) / 60 + (range.unit == .day ? 720 : 0) }
    duration = calendar.date(byAdding: .day, value: 1, to: end)!.timeIntervalSince(start) / 60

    // Keep the monitor's wall clock intact. Axis labels describe intervals only.
    formatter.dateFormat = "yyyyMMddHHmm"
    let all = eligible.filter {
      let day = String($0.timestamp.prefix(6))
      return day >= first && day <= last
    }.sorted { $0.timestamp < $1.timestamp }
    rows = all
    let times = all.map { formatter.date(from: "20" + $0.timestamp)! }
    average = all.isEmpty ? nil : Average(all, index: 0, minute: 0)
    // The interval formatter shares repeated fields in the user's locale.
    let interval = DateIntervalFormatter()
    interval.locale = .current
    interval.calendar = calendar
    interval.timeZone = .gmt
    interval.dateTemplate = range.unit == .month ? "yMMM" : "yMMMd"
    period = interval.string(from: start, to: end)
    formatter.locale = .current
    formatter.calendar = calendar
    formatter.setLocalizedDateFormatFromTemplate("dMMMyjm")
    if individual || range == .day {
      resolution = "Individual readings"
      groups = all.map { [$0] }
      points = all.enumerated().map { index, row in
        Average([row], index: index, minute: times[index].timeIntervalSince(start) / 60)
      }
      fullLabels = times.map(formatter.string(from:))
    } else {
      let unit: Calendar.Component =
        range == .year ? .month : range == .halfYear ? .weekOfYear : .day
      resolution =
        unit == .month
        ? "Monthly averages" : unit == .weekOfYear ? "Weekly averages" : "Daily averages"
      calendar.firstWeekday = 2
      let byStart = Dictionary(grouping: all.indices) {
        calendar.dateInterval(of: unit, for: times[$0])!.start
      }
      let limit = calendar.date(byAdding: .day, value: 1, to: end)!
      interval.dateTemplate = "yMMMd"
      var samples = [[ArchiveReading]]()
      var captions = [String]()
      var values = [Average]()
      for key in byStart.keys.sorted() {
        let group = byStart[key]!.map { all[$0] }
        let lower = max(start, key)
        let upper = min(limit, calendar.dateInterval(of: unit, for: key)!.end)
        let midpoint = lower.addingTimeInterval(upper.timeIntervalSince(lower) / 2)
        values.append(
          Average(group, index: samples.count, minute: midpoint.timeIntervalSince(start) / 60))
        samples.append(group)
        let label = interval.string(
          from: lower, to: calendar.date(byAdding: .day, value: -1, to: upper)!)
        captions.append(
          label + " · " + (group.count == 1 ? "1 reading" : "\(group.count) readings"))
      }
      points = values
      groups = samples
      fullLabels = captions
    }
    formatter.dateFormat =
      range == .day ? "HH" : range == .week ? "EEE" : range == .month ? "d" : "MMM"
    labels = dates.map(formatter.string(from:))
  }
}
