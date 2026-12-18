import MicrolifeKit
import SwiftUI

/// Device screening indicators for the selected period.
struct RhythmSummary: View {
  let rows: [ArchiveReading]

  private var alerts: Int { rows.filter { $0.afibStatus == .detected }.count }

  var body: some View {
    NavigationLink {
      RhythmBreakdown(rows: rows)
    } label: {
      HStack(alignment: .center, spacing: 12) {
        Image(systemName: "waveform.path.ecg")
          .font(.title2)
          .foregroundStyle(.purple)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text("AFIB indicators").font(.headline).foregroundStyle(.primary)
          Text(
            "\(alerts) \(alerts == 1 ? "device alert" : "device alerts") · \(rows.count) \(rows.count == 1 ? "reading" : "readings")"
          )
          .font(.subheadline).foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
      .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
      .contentShape(RoundedRectangle(cornerRadius: 20))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("rhythmSummary")
    .accessibilityHint("Shows screening results and their readings")
  }
}

private struct RhythmBreakdown: View {
  let rows: [ArchiveReading]
  private let statuses: [AFIBStatus] = [.detected, .noAlert, .notScreened, .unknown]

  var body: some View {
    List {
      Section {
        ForEach(statuses, id: \.rawValue) { status in
          let matching = rows.filter { $0.afibStatus == status }
          if matching.isEmpty {
            LabeledContent(status.label, value: "0")
              .foregroundStyle(.secondary)
          } else {
            NavigationLink {
              RhythmReadings(status: status, rows: matching)
            } label: {
              LabeledContent(status.label, value: "\(matching.count)")
            }
          }
        }
      } header: {
        Text("Screening results")
      } footer: {
        Text(
          "These are indicators reported by the monitor. A device alert alone does not establish a diagnosis. Not screened means no screening result was recorded."
        )
      }
    }
    .navigationTitle("AFIB indicators")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct RhythmReadings: View {
  let status: AFIBStatus
  let rows: [ArchiveReading]

  var body: some View {
    List(rows.sorted { $0.timestamp > $1.timestamp }) { row in
      NavigationLink {
        ReadingDetail(row: row)
      } label: {
        ReadingCard(row: row)
      }
      .accessibilityIdentifier("rhythmReading")
    }
    .navigationTitle(status.label)
    .navigationBarTitleDisplayMode(.inline)
  }
}
