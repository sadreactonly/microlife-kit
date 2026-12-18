import MicrolifeKit
import SwiftUI

struct HealthOverview: View {
  let rows: [ArchiveReading]
  let demo: Bool
  let now: Date
  @State private var range = OverviewRange.week
  @State private var offset = 0
  @State private var individual = false
  @State private var selection: Int?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize

  private var today: Date {
    demo
      ? Calendar(identifier: .gregorian).date(from: DateComponents(year: 2024, month: 2, day: 29))!
      : now
  }

  var body: some View {
    let series = OverviewSeries(
      rows, range: range, today: today, offset: offset, individual: individual)
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if let latest = rows.first { latestCard(latest) }
        VStack(alignment: .leading, spacing: 14) {
          Picker(
            "Time range",
            selection: Binding(
              get: { range },
              set: {
                range = $0
                offset = 0
                selection = nil
              })
          ) {
            ForEach(OverviewRange.allCases, id: \.self) { item in
              Text(item.rawValue).tag(item).accessibilityLabel(item.title)
            }
          }.pickerStyle(.segmented)
          periodControls(series)
          Divider()
          if series.average != nil {
            MetricChart(series: series, pulse: false, selection: $selection)
            Divider()
            MetricChart(series: series, pulse: true, selection: $selection)
            Divider()
            if range != .day {
              Toggle("Show individual readings", isOn: $individual)
                .font(.subheadline)
                .onChange(of: individual) { _, _ in selection = nil }
            }
            readingLinks(series)
          } else {
            ContentUnavailableView {
              Label("No readings in this period", systemImage: "chart.xyaxis.line")
            } description: {
              Text("Try another period or browse History.")
            } actions: {
              if let latest = rows.first,
                latest.timestamp.prefix(6) <= MonitorDate.key(today).prefix(6)
              {
                Button("Show last measured week") {
                  var calendar = Calendar(identifier: .gregorian)
                  let local = calendar.dateComponents([.year, .month, .day], from: today)
                  calendar.timeZone = .gmt
                  let days =
                    calendar.dateComponents(
                      [.day], from: calendar.startOfDay(for: MonitorDate.date(latest.timestamp)),
                      to: calendar.date(from: local)!
                    ).day ?? 0
                  range = .week
                  offset = max(0, days / 7)
                  selection = nil
                }
              }
            }
          }
        }
        .padding(16)
        .background(
          Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        ActivityCard(now: now, demo: demo)
        if let mean = series.average {
          Text("Highlights").font(.title2.bold()).accessibilityAddTraits(.isHeader)
          highlights(series, mean)
          RhythmSummary(rows: series.rows)
        }
      }.padding(.horizontal).padding(.vertical, 8)
    }
    .background(Color(.systemGroupedBackground))
    .onChange(of: rows) { _, _ in selection = nil }
    .sensoryFeedback(.selection, trigger: selection)
    .sensoryFeedback(.selection, trigger: offset)
  }

  private func latestCard(_ row: ArchiveReading) -> some View {
    NavigationLink {
      ReadingDetail(row: row)
    } label: {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Label("Latest reading", systemImage: "heart.text.square.fill").foregroundStyle(.pink)
          Spacer()
          Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }.font(.headline)
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .firstTextBaseline, spacing: 18) {
            pressure(row)
            pulse(row)
          }.fixedSize()
          VStack(alignment: .leading, spacing: 6) {
            pressure(row)
            pulse(row)
          }
        }
        Text(MonitorDate.full(row.timestamp)).font(.subheadline).foregroundStyle(.secondary)
      }.padding().background(
        Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }.buttonStyle(.plain)
  }

  private func pressure(_ row: ArchiveReading) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        pressureNumber(row)
        Text("mmHg").font(.subheadline).foregroundStyle(.secondary)
      }.fixedSize()
      VStack(alignment: .leading) {
        pressureNumber(row)
        Text("mmHg").font(.subheadline).foregroundStyle(.secondary)
      }
    }
  }

  private func pressureNumber(_ row: ArchiveReading) -> some View {
    Text("\(row.systolic)/\(row.diastolic)").font(.largeTitle.bold()).monospacedDigit()
      .lineLimit(1).minimumScaleFactor(0.5)
      .accessibilityLabel("Systolic \(row.systolic), diastolic \(row.diastolic)")
  }

  private func pulse(_ row: ArchiveReading) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      Image(systemName: "heart.fill").foregroundStyle(.pink).font(.subheadline)
      Text("\(row.pulse)").font(.title2.bold()).monospacedDigit()
      Text("BPM").font(.subheadline).foregroundStyle(.secondary)
    }
  }

  private func periodControls(_ series: OverviewSeries) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      if typeSize.isAccessibilitySize {
        periodTitle(series)
        periodNavigation(series)
      } else {
        HStack(spacing: 8) {
          periodTitle(series)
          periodNavigation(series)
        }
      }
      if offset > 0 {
        Button(demo ? "Current period" : "Today") { move(-offset) }
          .font(.subheadline.weight(.medium))
          .frame(minHeight: 44)
      }
    }
    .contentShape(Rectangle())
    .simultaneousGesture(
      DragGesture(minimumDistance: 30).onEnded { gesture in
        let width = gesture.translation.width
        guard abs(width) > abs(gesture.translation.height) else { return }
        if width > 0 && series.hasEarlier { move(1) }
        if width < 0 && offset > 0 { move(-1) }
      })
  }

  private func periodNavigation(_ series: OverviewSeries) -> some View {
    HStack(spacing: 0) {
      periodButton(previous: true, enabled: series.hasEarlier)
      periodButton(previous: false, enabled: offset > 0)
    }
    .background(Color(.tertiarySystemFill), in: Capsule())
  }

  private func periodTitle(_ series: OverviewSeries) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(series.period)
        .font(.headline)

        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      if !series.rows.isEmpty {
        let days = Set(series.rows.map { $0.timestamp.prefix(6) }).count
        Text(
          "\(series.rows.count) \(series.rows.count == 1 ? "reading" : "readings") across \(days) \(days == 1 ? "day" : "days")"
        )
        .font(.footnote)
        .foregroundStyle(.secondary)

      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func periodButton(previous: Bool, enabled: Bool) -> some View {
    Button {
      move(previous ? 1 : -1)
    } label: {
      Image(systemName: previous ? "chevron.left" : "chevron.right")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.45))
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(previous ? "Previous period" : "Next period")
    .disabled(!enabled)
  }

  private func move(_ delta: Int) {
    withAnimation(reduceMotion ? nil : .snappy) {
      selection = nil
      offset = max(0, offset + delta)
    }
  }

  private func readingLinks(_ series: OverviewSeries) -> some View {
    let active = selection.flatMap { series.groups.indices.contains($0) ? $0 : nil }
    let matching = active.map { series.groups[$0] } ?? series.rows
    return VStack(alignment: .leading) {
      NavigationLink {
        List(matching.sorted { $0.timestamp > $1.timestamp }) { row in
          NavigationLink {
            ReadingDetail(row: row)
          } label: {
            ReadingCard(row: row)
          }
        }.navigationTitle("Readings").navigationBarTitleDisplayMode(.inline)
      } label: {
        Label(
          active.map { series.fullLabels[$0] } ?? "View period readings", systemImage: "list.bullet"
        )
        Spacer()
        if active == nil { Text("\(matching.count)") }
        Image(systemName: "chevron.right").font(.caption)
      }

    }.frame(minHeight: 44)
  }

  private func highlights(_ series: OverviewSeries, _ mean: OverviewSeries.Average) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("Period comparison", systemImage: "chart.bar.fill").font(.headline).foregroundStyle(
        .indigo)
      if let prior = series.previous {
        comparison("Selected", mean)
        Divider()
        comparison("Previous", prior)
        Text("Averages include each measurement equally. The current period may be incomplete.")
          .font(.footnote).foregroundStyle(.secondary)
      } else {
        Text("No readings in the previous period to compare.").foregroundStyle(.secondary)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding()
      .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
  }

  private func comparison(_ title: String, _ value: OverviewSeries.Average) -> some View {
    LabeledContent(
      title,
      value:
        "\(Int(value.systolic.rounded()))/\(Int(value.diastolic.rounded())) mmHg · \(Int(value.pulse.rounded())) BPM"
    )
    .font(.subheadline).monospacedDigit()
  }
}
