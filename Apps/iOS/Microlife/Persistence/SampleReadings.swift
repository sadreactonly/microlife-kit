import Foundation
import MicrolifeKit

/// Synthetic values for a separate, transient preview. Never merge with the local archive.
enum SampleReadings {
  static func make() throws -> [ArchiveReading] {
    let profile = UUID()
    let values: [(String, Int, Int, Int, MeasurementMode, AFIBStatus, Bool)] = [
      ("2402270810", 122, 80, 70, .standard, .notScreened, false),
      ("2402280805", 119, 78, 72, .mam, .noAlert, false),
      ("2402281430", 126, 84, 81, .unknown, .unknown, true),
      ("2402290730", 118, 76, 68, .standard, .notScreened, false),
      ("2402291815", 120, 78, 72, .mam, .noAlert, false),
    ]
    return try values.map { stamp, sys, dia, pulse, mode, status, excluded in
      try ArchiveReading(
        id: UUID(), profileID: profile, timestamp: stamp, systolic: sys,
        diastolic: dia, pulse: pulse, mode: mode, afibStatus: status, isExcluded: excluded,
        isTrashed: false)
    }
  }
}
