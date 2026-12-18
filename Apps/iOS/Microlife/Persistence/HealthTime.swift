import Foundation

/// Resolves a monitor's zone-free wall time only when it maps to one instant.
enum HealthTime {
  static func resolve(_ timestamp: String, zone: TimeZone) -> Date? {
    let bytes = Array(timestamp.utf8)
    guard bytes.count == 10, bytes.allSatisfy({ (48...57).contains($0) }) else { return nil }

    func pair(_ index: Int) -> Int {
      Int(bytes[index] - 48) * 10 + Int(bytes[index + 1] - 48)
    }

    let fields = DateComponents(
      year: 2000 + pair(0), month: pair(2), day: pair(4),
      hour: pair(6), minute: pair(8), second: 0)
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = .gmt
    guard let wall = utc.date(from: fields), matches(fields, date: wall, calendar: utc) else {
      return nil
    }

    var local = utc
    local.timeZone = zone
    // Gather offsets on both sides of a transition. Comparing candidates against the
    // original components rejects both nonexistent and repeated local times.
    var offsets = Set<Int>()
    for hours in stride(from: -48, through: 48, by: 6) {
      offsets.insert(zone.secondsFromGMT(for: wall.addingTimeInterval(Double(hours) * 3600)))
    }
    let candidates = offsets.compactMap { offset -> Date? in
      let candidate = wall.addingTimeInterval(-Double(offset))
      return matches(fields, date: candidate, calendar: local) ? candidate : nil
    }
    return candidates.count == 1 ? candidates[0] : nil
  }

  private static func matches(_ fields: DateComponents, date: Date, calendar: Calendar) -> Bool {
    let actual = calendar.dateComponents(
      [.year, .month, .day, .hour, .minute, .second], from: date)
    return actual.year == fields.year && actual.month == fields.month && actual.day == fields.day
      && actual.hour == fields.hour && actual.minute == fields.minute
      && actual.second == fields.second
  }
}
