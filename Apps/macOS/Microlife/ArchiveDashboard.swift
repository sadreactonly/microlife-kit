import MicrolifeKit
import SwiftUI

enum ArchivePage: String, CaseIterable {
  case overview = "Overview"
  case history = "History"
  case trends = "Trends"
  case rhythm = "Rhythm"
}

struct ArchiveDashboard: View {
  let store: ProfileStore
  let rows: [StoredReading]
  let scope: ArchiveScope
  let startImport: () -> Void
  @AppStorage("archivePage") private var preferredPage = ArchivePage.overview
  @AppStorage("archivePeriod") private var preferredPeriod = ArchivePeriod.all
  @State private var page = ArchivePage.overview
  @State private var period = ArchivePeriod.all
  @State private var end = ArchivePeriod.today()
  @State private var start = ArchivePeriod.today().addingTimeInterval(-29 * 86400)
  @State private var today = ArchivePeriod.today()

  var body: some View {
    content.onAppear {
      page = preferredPage
      period = preferredPeriod
      today = ArchivePeriod.today()
    }
    .onChange(of: preferredPage) { page = preferredPage }
    .onChange(of: preferredPeriod) { period = preferredPeriod }
  }

  @ViewBuilder private var content: some View {
    if scope == .trash || rows.isEmpty {
      history(rows)
    } else {
      let range = period.range(today: today, custom: start...end)
      let stats = ReadingStatistics(rows: rows, range: range)
      VStack(spacing: 0) {
        controls
        Divider()
        if stats.history.isEmpty {
          ContentUnavailableView {
            Label("No readings in this range", systemImage: "calendar")
          } actions: {
            Button("Show All Dates") { period = .all }
          }
        } else if page == .history {
          history(stats.history)
        } else if stats.included.isEmpty {
          ContentUnavailableView {
            Label("All readings excluded", systemImage: "chart.bar")
          } actions: {
            Button("Review History") { page = .history }
          }
        } else if stats.hasMultipleOwners {
          ContentUnavailableView {
            Label("Choose a profile", systemImage: "person.2")
          } description: {
            Text(
              "Choose a profile in the sidebar to see its statistics, or review all readings in History."
            )
          } actions: {
            Button("View History") { page = .history }
          }
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 16) {
              summary(stats)
              switch page {
              case .overview: overview(stats)
              case .trends: TrendCharts(days: stats.days, expanded: true)
              case .rhythm: rhythm(stats)
              case .history: EmptyView()
              }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
          }.id(page)
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
        today = ArchivePeriod.today()
      }
    }
  }

  private func history(_ readings: [StoredReading]) -> some View {
    MeasurementArchive(store: store, rows: readings, scope: scope, startImport: startImport)
  }

  private var controls: some View {
    VStack(spacing: 12) {
      ViewThatFits(in: .horizontal) {
        HStack {
          tabs
          Spacer()
          periodPicker
        }
        VStack {
          tabs
          periodPicker
        }
      }
      if period == .custom {
        HStack {
          DatePicker("From", selection: $start, in: ...end, displayedComponents: .date)
          DatePicker("Through", selection: $end, in: start..., displayedComponents: .date)
        }
        .environment(\.calendar, Calendar(identifier: .gregorian))
        .environment(\.timeZone, .gmt)
      }
    }.padding(.horizontal, 16).padding(.vertical, 12)
  }

  private var tabs: some View {
    Picker("View", selection: $page) {
      ForEach(ArchivePage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }.pickerStyle(.segmented).labelsHidden().fixedSize()
  }

  private var periodPicker: some View {
    Picker("Date range", selection: $period) {
      ForEach(ArchivePeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }.labelsHidden().fixedSize()
  }

  private func summary(_ stats: ReadingStatistics) -> some View {
    let owner = store.profiles.first { $0.id == stats.included.first?.profileID }
    let excluded = stats.history.count - stats.included.count
    return HStack {
      Label(owner?.name ?? "Unassigned", systemImage: owner == nil ? "tray" : "person")
      Spacer()
      Text("\(stats.included.count) included · \(excluded) excluded")
    }.foregroundStyle(.secondary).font(.callout)
  }

  @ViewBuilder private func overview(_ stats: ReadingStatistics) -> some View {
    if let latest = stats.included.first, let mean = stats.average {
      GroupBox {
        VStack(alignment: .leading, spacing: 8) {
          Text("Latest included · \(monitorTime(latest.timestamp))").foregroundStyle(.secondary)
          HStack(alignment: .firstTextBaseline) {
            Text("\(latest.systolic)/\(latest.diastolic)").font(
              .system(size: 32, weight: .semibold, design: .rounded))
            Text("mmHg").foregroundStyle(.secondary)
            Spacer()
            Text("\(latest.pulse) BPM").font(.title2.weight(.medium))
          }
          Text("\(modeLabel(latest.mode)) · AFIB: \(indicatorLabel(latest.afibStatus))").font(
            .callout)
        }.padding(8)
      }
      Text("Averages").font(.headline)
      HStack {
        metric("Systolic", mean.systolic, "mmHg", .pink)
        metric("Diastolic", mean.diastolic, "mmHg", .blue)
        metric("Pulse", mean.pulse, "BPM", .teal)
      }
      TrendCharts(days: stats.days, expanded: false)
      Button("View Trends") { page = .trends }
    }
  }

  private func metric(_ title: String, _ value: Double, _ unit: String, _ color: Color) -> some View
  {
    GroupBox {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Circle().fill(color).frame(width: 8, height: 8)
          Text(title)
        }
        Text(value, format: .number.precision(.fractionLength(1))).font(.title2.bold())
          .monospacedDigit()
        Text(unit).font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
    }.accessibilityElement(children: .combine)
  }

  private func rhythm(_ stats: ReadingStatistics) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Measurement mode").font(.headline)
      GroupBox {
        ForEach([MeasurementMode.standard, .mam, .unknown], id: \.rawValue) { mode in
          countRow(modeLabel(mode.rawValue), stats.count(mode: mode), stats.included.count)
        }
      }
      Text("Device-reported AFIB indicators").font(.headline)
      GroupBox {
        ForEach([AFIBStatus.detected, .noAlert, .notScreened, .unknown], id: \.rawValue) { status in
          countRow(
            indicatorLabel(status.rawValue), stats.count(status: status), stats.included.count)
        }
      }
      Text(
        "Each stored MAM result counts once. Not screened and unknown readings are counted separately from no alert. Device indicators are not diagnoses."
      ).foregroundStyle(.secondary)
      Button("View History") { page = .history }
    }
  }

  private func countRow(_ label: String, _ count: Int, _ total: Int) -> some View {
    HStack {
      Text(label).frame(width: 110, alignment: .leading)
      ProgressView(value: Double(count), total: Double(total)).progressViewStyle(.linear)
        .accessibilityHidden(true)
      Text("\(count) of \(total)").monospacedDigit()
    }.padding(6).accessibilityElement(children: .combine)
  }
}
