import MicrolifeKit
import SwiftUI

enum MonitorDate {
  // The monitor records wall time without a time zone.
  static func date(_ stamp: String) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .gmt
    formatter.dateFormat = "yyMMddHHmm"
    formatter.twoDigitStartDate = Date(timeIntervalSince1970: 946_684_800)
    return formatter.date(from: stamp) ?? .distantPast
  }

  static func day(_ stamp: String) -> String { String(stamp.prefix(6)) }

  static func dayLabel(_ stamp: String) -> String {
    let formatter = DateFormatter()
    formatter.timeZone = .gmt
    formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMdyyyy")
    return formatter.string(from: date(stamp))
  }

  static func time(_ stamp: String) -> String {
    let formatter = DateFormatter()
    formatter.timeZone = .gmt
    formatter.timeStyle = .short
    return formatter.string(from: date(stamp))
  }

  static func full(_ stamp: String) -> String {
    dayLabel(stamp) + ", " + time(stamp)
  }

  static func key(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyMMdd"
    return formatter.string(from: date)
  }
}

struct MeasurementHistory: View {
  private enum Inclusion: String, CaseIterable, Identifiable {
    case all = "All readings"
    case included = "Included"
    case excluded = "Excluded"
    var id: Self { self }
  }

  private enum Rhythm: String, CaseIterable, Identifiable {
    case all = "All indicators"
    case detected = "Device alert"
    case noAlert = "No alert"
    case notScreened = "Not screened"
    case unknown = "Unknown"
    var id: Self { self }

    func matches(_ status: AFIBStatus) -> Bool {
      switch self {
      case .all: true
      case .detected: status == .detected
      case .noAlert: status == .noAlert
      case .notScreened: status == .notScreened
      case .unknown: status == .unknown
      }
    }
  }

  let rows: [ArchiveReading]
  @State private var inclusion = Inclusion.all
  @State private var rhythm = Rhythm.all
  @State private var selectedDate = Date()
  @State private var draftDate = Date()
  @State private var dateFilter = false
  @State private var showCalendar = false

  private var filtered: [ArchiveReading] {
    let dayKey = dateFilter ? MonitorDate.key(selectedDate) : nil
    return rows.filter { row in
      !row.isTrashed
        && (inclusion == .all || (inclusion == .included ? !row.isExcluded : row.isExcluded))
        && rhythm.matches(row.afibStatus)
        && (!dateFilter || MonitorDate.day(row.timestamp) == dayKey)
    }.sorted {
      $0.timestamp == $1.timestamp
        ? $0.id.uuidString < $1.id.uuidString : $0.timestamp > $1.timestamp
    }
  }

  var body: some View {
    let groups = Dictionary(grouping: filtered) { MonitorDate.day($0.timestamp) }
    List {
      if dateFilter || inclusion != .all || rhythm != .all {
        Section {
          if dateFilter {
            Button {
              draftDate = selectedDate
              showCalendar = true
            } label: {
              Label(selectedDate.formatted(date: .long, time: .omitted), systemImage: "calendar")
            }
          }
          Button("Clear filters") {
            dateFilter = false
            inclusion = .all
            rhythm = .all
          }
        }
      }
      if groups.isEmpty {
        ContentUnavailableView {
          Label(rows.isEmpty ? "No readings yet" : "No matching readings", systemImage: "clock")
        } description: {
          Text(
            rows.isEmpty ? "Your saved measurements will appear here." : "Try changing the filters."
          )
        }
      } else {
        ForEach(groups.keys.sorted(by: >), id: \.self) { day in
          Section {
            ForEach(groups[day] ?? []) { row in
              NavigationLink {
                ReadingDetail(row: row)
              } label: {
                ReadingCard(row: row, showDate: false)
              }
              .accessibilityIdentifier("historyReading")
            }
          } header: {
            // A noon timestamp is used only to format this calendar day.
            Text(MonitorDate.dayLabel(day + "1200"))
          }
        }
      }
    }
    .navigationTitle("History")
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button {
            draftDate = selectedDate
            showCalendar = true
          } label: {
            Label("Choose date", systemImage: "calendar")
          }
          if dateFilter { Button("All dates") { dateFilter = false } }
          Picker("Statistics", selection: $inclusion) {
            ForEach(Inclusion.allCases) { Text($0.rawValue).tag($0) }
          }
          Picker("AFIB indicator", selection: $rhythm) {
            ForEach(Rhythm.allCases) { Text($0.rawValue).tag($0) }
          }
        } label: {
          Label("Filter readings", systemImage: "line.3.horizontal.decrease.circle")
        }
        .accessibilityIdentifier("historyFilters")
      }
    }
    .sheet(isPresented: $showCalendar) {
      NavigationStack {
        DatePicker("Reading date", selection: $draftDate, displayedComponents: .date)
          .datePickerStyle(.graphical)
          .padding()
          .navigationTitle("Choose date")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Cancel") { showCalendar = false }
            }
            ToolbarItem(placement: .confirmationAction) {
              Button("Apply") {
                selectedDate = draftDate
                dateFilter = true
                showCalendar = false
              }
            }
          }
      }.presentationDetents([.medium, .large])
    }
  }
}

struct ReadingCard: View {
  let row: ArchiveReading
  var showDate = true

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(showDate ? MonitorDate.full(row.timestamp) : MonitorDate.time(row.timestamp))
        .font(.subheadline).foregroundStyle(.secondary)
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          pressure
          Text("mmHg").font(.subheadline).foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 2) {
          pressure
          Text("mmHg").font(.subheadline).foregroundStyle(.secondary)
        }
      }
      Label("\(row.pulse) BPM", systemImage: "heart")
        .font(.subheadline).foregroundStyle(.secondary)
      if row.isExcluded {
        Label("Excluded from statistics", systemImage: "minus.circle")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 5)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      Text(
        "\(MonitorDate.full(row.timestamp)), systolic \(row.systolic), diastolic \(row.diastolic) millimeters of mercury, heart rate \(row.pulse) beats per minute\(row.isExcluded ? ", excluded from statistics" : "")"
      ))
  }

  private var pressure: some View {
    Text("\(row.systolic)/\(row.diastolic)")
      .font(.title2.bold()).monospacedDigit()
      .lineLimit(1).minimumScaleFactor(0.5)
  }
}

struct ReadingDetail: View {
  let row: ArchiveReading
  var body: some View {
    List {
      Section {
        VStack(alignment: .leading, spacing: 8) {
          Text(MonitorDate.full(row.timestamp))
            .font(.subheadline).foregroundStyle(.secondary)
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
              Text("\(row.systolic)/\(row.diastolic)").font(.largeTitle.bold()).monospacedDigit()
              Text("mmHg").font(.headline).foregroundStyle(.secondary)
            }.fixedSize()
            VStack(alignment: .leading) {
              Text("Systolic \(row.systolic) mmHg")
              Text("Diastolic \(row.diastolic) mmHg")
            }.font(.title2.bold())
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(
            "Systolic \(row.systolic), diastolic \(row.diastolic) millimeters of mercury")
          Label("\(row.pulse) BPM", systemImage: "heart.fill")
            .font(.title3).foregroundStyle(.pink)
        }.padding(.vertical, 8)
      }
      Section("Measurement") {
        LabeledContent("Systolic", value: "\(row.systolic) mmHg")
        LabeledContent("Diastolic", value: "\(row.diastolic) mmHg")
        LabeledContent("Heart rate", value: "\(row.pulse) BPM")
        LabeledContent("Mode", value: row.mode.label)
      }
      Section {
        LabeledContent("AFIB indicator", value: row.afibStatus.label)
        LabeledContent("Statistics", value: row.isExcluded ? "Excluded" : "Included")
      } footer: {
        Text("The AFIB indicator is reported by the monitor.")
      }
    }
    .navigationTitle("Reading")
    .navigationBarTitleDisplayMode(.inline)
  }
}
