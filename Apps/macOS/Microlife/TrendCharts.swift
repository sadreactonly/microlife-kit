import Charts
import SwiftUI

struct TrendCharts: View {
  let days: [ReadingDay]
  let expanded: Bool
  @State private var selection: Double?

  private var ticks: [Double] {
    guard days.count > 1 else { return [0] }
    let divisions = min(days.count - 1, 4)
    return (0...divisions).map { Double($0 * (days.count - 1) / divisions) }
  }

  private var focusedIndex: Int {
    min(max(0, Int((selection ?? Double(days.count - 1)).rounded())), days.count - 1)
  }

  private var focused: ReadingDay? {
    days.isEmpty ? nil : days[focusedIndex]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Daily averages").font(.headline)
        Spacer()
        Text("\(days.count) measured days").foregroundStyle(.secondary)
      }
      if let day = focused {
        VStack(alignment: .leading, spacing: 5) {
          Text("\(dateLabel(day.date)) · \(day.count) readings").foregroundStyle(.secondary)
          Text(
            "\(number(day.average.systolic))/\(number(day.average.diastolic)) mmHg   ·   \(number(day.average.pulse)) BPM"
          ).font(.headline).monospacedDigit()
        }.accessibilityElement(children: .combine)
      }
      Text("Measured days are equally spaced. Breaks show missing days.")
        .font(.caption).foregroundStyle(.secondary)
      plot(pulse: false)
      if expanded {
        plot(pulse: true)
        Text(
          "Select a point or choose a day below to inspect both charts."
        ).foregroundStyle(.secondary)
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 9) {
          GridRow {
            Text("Day").gridColumnAlignment(.leading)
            Text("Count")
            Text("SYS")
            Text("DIA")
            Text("BPM")
          }.font(.headline)
          Divider()
          ForEach(days.indices.reversed(), id: \.self) { index in
            let day = days[index]
            GridRow {
              Button(dateLabel(day.date)) { selection = Double(index) }.buttonStyle(.link)
                .accessibilityLabel("Select \(dateLabel(day.date))")
                .accessibilityAddTraits(focused?.date == day.date ? .isSelected : [])
              Text("\(day.count)")
                .accessibilityLabel("\(day.count) readings")
              Text(number(day.average.systolic))
                .accessibilityLabel(
                  "Systolic \(number(day.average.systolic)) millimeters of mercury")
              Text(number(day.average.diastolic))
                .accessibilityLabel(
                  "Diastolic \(number(day.average.diastolic)) millimeters of mercury")
              Text(number(day.average.pulse))
                .accessibilityLabel("Pulse \(number(day.average.pulse)) beats per minute")
            }.monospacedDigit().fontWeight(focused?.date == day.date ? .semibold : .regular)
          }
        }
      }
    }
    .environment(\.timeZone, .gmt)
    .onChange(of: days) { selection = nil }
  }

  private func number(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1)))
  }

  private func dateLabel(_ date: Date) -> String {
    date.formatted(
      Date.FormatStyle(
        date: .abbreviated, time: .omitted, calendar: Calendar(identifier: .gregorian),
        timeZone: .gmt))
  }

  private func plot(pulse: Bool) -> some View {
    let segments = ReadingDay.segments(days)
    return GroupBox {
      VStack(alignment: .leading, spacing: 12) {
        Text(pulse ? "Pulse · BPM" : "Blood pressure · mmHg").font(.headline)
        Chart {
          ForEach(days.indices, id: \.self) { index in
            let day = days[index]
            if pulse {
              line(index, segments[index], day.average.pulse, "Pulse")
            } else {
              line(index, segments[index], day.average.systolic, "Systolic")
              line(index, segments[index], day.average.diastolic, "Diastolic")
            }
          }
          if selection != nil, !days.isEmpty {
            RuleMark(x: .value("Selected day", Double(focusedIndex)))
              .foregroundStyle(Color.secondary.opacity(0.5))
              .accessibilityHidden(true)
          }
        }
        .chartForegroundStyleScale(
          domain: pulse ? ["Pulse"] : ["Systolic", "Diastolic"],
          range: pulse ? [Color.teal] : [Color.pink, Color.blue]
        )
        .chartXSelection(value: $selection)
        .chartXScale(
          domain: days.count == 1 ? -0.5...0.5 : 0...Double(max(1, days.count - 1)),
          range: .plotDimension(padding: 30)
        )
        .chartYScale(domain: .automatic(includesZero: false))
        .accessibilityLabel(
          pulse
            ? "Daily pulse averages in beats per minute"
            : "Daily blood pressure averages in millimeters of mercury"
        )
        .accessibilityHint("Use the daily table to select a measured day.")
        .chartXAxis {
          AxisMarks(values: ticks) { value in
            AxisGridLine()
            AxisValueLabel {
              if let index = value.as(Double.self), days.indices.contains(Int(index)) {
                Text(dateLabel(days[Int(index)].date)).font(.caption2)
              }
            }
          }
        }
        .frame(height: expanded ? 205 : 160)
      }.padding(8)
    }
  }

  private func line(_ index: Int, _ segment: Int, _ value: Double, _ name: String)
    -> some ChartContent
  {
    LineMark(
      x: .value("Day", Double(index)), y: .value(name, value),
      series: .value("Segment", name + String(segment))
    )
    .foregroundStyle(by: .value("Metric", name))
    .symbol(by: .value("Metric", name))
    .accessibilityLabel("\(dateLabel(days[index].date)), \(name)")
    .accessibilityValue(
      "\(number(value)) \(name == "Pulse" ? "beats per minute" : "millimeters of mercury")")
  }
}
