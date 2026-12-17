import MicrolifeKit
import SwiftUI

struct ReadingTable: View {
  let review: ImportReview
  let profiles: [Profile]

  private struct Row: Identifiable {
    let id: Int
    let measurement: MicrolifeKit.Measurement

    var time: String { monitorTime(measurement.timestamp) }
    var mode: String { modeLabel(measurement.mode.rawValue) }
    var indicator: String { indicatorLabel(measurement.afibStatus.rawValue) }
  }

  var body: some View {
    let rows = review.preview.readings.enumerated().map {
      Row(id: $0.offset, measurement: $0.element)
    }
    Table(rows) {
      TableColumn("Monitor time") { Text($0.time).monospacedDigit() }.width(ideal: 146)
      TableColumn("mmHg") { row in
        Text("\(row.measurement.systolic)/\(row.measurement.diastolic)").monospacedDigit()
          .accessibilityLabel(
            "Systolic \(row.measurement.systolic), diastolic \(row.measurement.diastolic) millimeters of mercury"
          )
      }.width(64)
      TableColumn("BPM") { row in
        Text(String(row.measurement.pulse))
          .accessibilityLabel("\(row.measurement.pulse) beats per minute")
      }.width(44)
      TableColumn("Mode", value: \.mode).width(74)
      TableColumn("AFIB", value: \.indicator).width(96)
      TableColumn("Status") { row in
        if let overlap = review.overlap {
          Text(row.id < overlap ? review.savedStatus[row.id] : "New")
            .foregroundStyle(row.id < overlap ? Color.secondary : Color.accentColor)
        } else {
          Text("Review")
        }
      }.width(72)
      TableColumn("Profile") { row in owner(row.id) }.width(min: 120, ideal: 155)
    }
    .tableStyle(.inset)
  }

  @ViewBuilder private func owner(_ index: Int) -> some View {
    if let overlap = review.overlap, review.owners.indices.contains(index) {
      if index < overlap {
        Text(profiles.first { $0.id == review.owners[index] }?.name ?? "Unassigned")
          .foregroundStyle(.secondary)
      } else {
        Picker(
          "Profile for reading \(index + 1)",
          selection: Binding(
            get: { review.owners.indices.contains(index) ? review.owners[index] : nil },
            set: { review.assign($0, at: index) })
        ) {
          Text("Unassigned").tag(nil as UUID?)
          ForEach(profiles, id: \.id) { Text($0.name).tag(Optional($0.id)) }
        }
        .labelsHidden().controlSize(.small)
        .accessibilityLabel("Profile for reading \(index + 1)")
      }
    } else {
      Text("—")
    }
  }
}

func monitorTime(_ stamp: String) -> String {
  let parts = stride(from: 0, to: 10, by: 2).map { String(stamp.dropFirst($0).prefix(2)) }
  return "20" + parts.prefix(3).joined(separator: "-") + "  "
    + parts.suffix(2).joined(separator: ":")
}

func modeLabel(_ raw: String) -> String {
  switch MeasurementMode(rawValue: raw) {
  case .standard: "Standard"
  case .mam: "MAM"
  default: "Unknown"
  }
}

func indicatorLabel(_ raw: String) -> String {
  switch AFIBStatus(rawValue: raw) {
  case .notScreened: "Not screened"
  case .noAlert: "No alert"
  case .detected: "Device alert"
  default: "Unknown"
  }
}
