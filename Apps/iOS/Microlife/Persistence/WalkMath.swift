import Foundation

enum WalkMath {
  /// Combines overlapping intervals so simultaneous workouts do not double-count time.
  static func merged(_ intervals: [DateInterval]) -> [DateInterval] {
    let sorted = intervals.filter { $0.duration > 0 }.sorted {
      $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start
    }
    var result = [DateInterval]()
    for interval in sorted {
      if let last = result.last, interval.start <= last.end {
        result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
      } else {
        result.append(interval)
      }
    }
    return result
  }

  /// Remove known pauses and cap active time before clipping to the requested day.
  /// If pauses were not recorded, the duration cap limits the estimate.
  static func active(
    start: Date, end: Date, pauses: [DateInterval], duration: TimeInterval, window: DateInterval
  ) -> [DateInterval] {
    guard start < end, duration.isFinite, duration > 0 else { return [] }
    let boundedPauses = merged(pauses).compactMap { pause -> DateInterval? in
      let lower = max(start, pause.start)
      let upper = min(end, pause.end)
      return lower < upper ? DateInterval(start: lower, end: upper) : nil
    }
    var cursor = start
    var remaining = duration
    var result = [DateInterval]()
    func appendActive(until limit: Date) {
      guard cursor < limit, remaining > 0 else { return }
      let finish = min(limit, cursor.addingTimeInterval(remaining))
      remaining -= finish.timeIntervalSince(cursor)
      let lower = max(cursor, window.start)
      let upper = min(finish, window.end)
      if lower < upper { result.append(DateInterval(start: lower, end: upper)) }
    }
    for pause in boundedPauses {
      appendActive(until: pause.start)
      cursor = pause.end
    }
    appendActive(until: end)
    return result
  }

  /// HealthKit can identify the device by product type or by its model.
  static func isWatch(product: String?, model: String?, manufacturer: String?) -> Bool {
    func normalized(_ value: String?) -> String {
      (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    let maker = normalized(manufacturer)
    guard maker.isEmpty || maker == "apple" || maker == "apple inc." || maker == "apple inc" else {
      return false
    }
    let product = normalized(product)
    let model = normalized(model)
    let pattern = #"^watch[0-9]+,[0-9]+$"#
    if product.range(of: pattern, options: .regularExpression) != nil { return true }
    return model == "apple watch" || model.hasPrefix("apple watch ")
  }
}
