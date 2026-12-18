import Charts
import SwiftUI

struct MetricChart: View {
  let series: OverviewSeries
  let pulse: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Binding var selection: Int?
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .title) private var chartHeight = 165

  private var selected: OverviewSeries.Average? {
    series.points.first { $0.index == selection }
  }

  private var summary: OverviewSeries.Average? { selected ?? series.average }
  private var title: String { pulse ? "Heart Rate" : "Blood Pressure" }

  private var scale: (domain: ClosedRange<Double>, ticks: [Double]) {
    let values = series.points.flatMap { pulse ? [$0.pulse] : [$0.systolic, $0.diastolic] }
    let minimum = values.min() ?? 0
    let maximum = values.max() ?? 0
    let span = max(pulse ? 20.0 : 40.0, maximum - minimum + 8)
    let step = max(5, ceil(span / 4 / 5) * 5)
    let lower = max(0, floor(((minimum + maximum) / 2 - span / 2) / step) * step)
    let upper = max(
      lower + step, ceil((maximum + 4) / step) * step,
      ceil(((minimum + maximum) / 2 + span / 2) / step) * step)
    let ticks = Array(stride(from: lower, through: upper, by: step))
    return (lower...upper, ticks)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(title, systemImage: pulse ? "heart.fill" : "waveform.path.ecg")
        .font(.headline)
        .foregroundStyle(pulse ? Color.pink : Color.indigo)
        .accessibilityAddTraits(.isHeader)

      if let summary {
        VStack(alignment: .leading, spacing: 3) {
          Text(selected.map { series.fullLabels[$0.index] } ?? "Period average")
            .font(.subheadline).foregroundStyle(.secondary)
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
              valueText(summary)
              unitText
            }.fixedSize()
            VStack(alignment: .leading, spacing: 2) {
              valueText(summary)
              unitText
            }
          }
        }.accessibilityElement(children: .combine)
      }

      let domain = scale
      Chart {
        ForEach(series.points, id: \.index) { point in
          if pulse {
            line(point, point.pulse, "Heart rate", .pink, domain.domain.lowerBound)
          } else {
            line(point, point.systolic, "Systolic", .indigo, domain.domain.lowerBound)
            line(point, point.diastolic, "Diastolic", .teal, domain.domain.lowerBound)
          }
        }
        if let selected {
          RuleMark(x: .value("Selected time", selected.minute))
            .foregroundStyle(.secondary.opacity(0.65))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .accessibilityHidden(true)
        }
      }
      .chartForegroundStyleScale([
        "Systolic": Color.indigo, "Diastolic": Color.teal, "Heart rate": Color.pink,
      ])
      .chartLegend(.hidden)
      .chartXScale(domain: 0...series.duration, range: .plotDimension(padding: 5))
      .chartYScale(domain: domain.domain)
      .chartYAxis {
        AxisMarks(position: .leading, values: domain.ticks) { value in
          AxisGridLine().foregroundStyle(Color.secondary.opacity(0.18))
          AxisValueLabel {
            if let number = value.as(Double.self) {
              Text(number.formatted(.number.precision(.fractionLength(0))))
                .font(.caption2)
            }
          }
        }
      }
      .chartXAxis {
        AxisMarks(values: tickIndices.map { series.ticks[$0] }) { value in
          AxisGridLine(stroke: StrokeStyle(dash: [2, 4])).foregroundStyle(
            Color.secondary.opacity(0.13))
          AxisValueLabel {
            if let number = value.as(Double.self), let index = series.ticks.firstIndex(of: number) {
              Text(series.labels[index]).font(.caption2)
            }
          }
        }
      }
      .chartOverlay { proxy in
        GeometryReader { geometry in
          if let anchor = proxy.plotFrame {
            let frame = geometry[anchor]
            Rectangle().fill(.clear).contentShape(Rectangle())
              .simultaneousGesture(
                SpatialTapGesture().onEnded { value in
                  select(at: value.location, in: frame, proxy: proxy)
                }
              )
              .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                  .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else {
                      return
                    }
                    select(at: value.location, in: frame, proxy: proxy)
                  }
              )
          }
        }
      }
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: series.resolution)
      .accessibilityIdentifier(pulse ? "pulsePlot" : "pressurePlot")
      .frame(height: chartHeight * (pulse ? 0.85 : 1))

      if !pulse {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 16) { legend }
          VStack(alignment: .leading, spacing: 5) { legend }
        }.font(.caption.weight(.medium))
      }

      if !series.points.isEmpty {
        if selection != nil {
          Button("Clear selection") { selection = nil }.font(.subheadline)
        } else if !pulse {
          Text("\(series.resolution) · Tap or drag to inspect")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var tickIndices: [Int] {
    guard series.labels.count > 1 else { return [0] }
    if series.labels.count == 24 {
      return typeSize.isAccessibilitySize ? [0, 8, 16] : [0, 4, 8, 12, 16, 20]
    }
    let count = typeSize.isAccessibilitySize ? 3 : 7
    let last = series.labels.count - 1
    return Array(
      Set(
        (0..<min(count, last + 1)).map {
          Int((Double($0) * Double(last) / Double(min(count, last + 1) - 1)).rounded())
        })
    ).sorted()
  }

  private func select(at location: CGPoint, in frame: CGRect, proxy: ChartProxy) {
    guard frame.contains(location),
      let x: Double = proxy.value(atX: location.x - frame.minX)
    else { return }
    selection = series.nearest(to: x)
  }

  @ViewBuilder private var legend: some View {
    Label("Systolic", systemImage: "circle.fill").foregroundStyle(.indigo)
    Label("Diastolic", systemImage: "square.fill").foregroundStyle(.teal)
  }

  private func valueText(_ value: OverviewSeries.Average) -> some View {
    Text(pulse ? number(value.pulse) : number(value.systolic) + "/" + number(value.diastolic))
      .font(.largeTitle.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
  }

  private var unitText: some View {
    Text(pulse ? "BPM" : "mmHg").font(.headline).foregroundStyle(.secondary)
      .fixedSize(horizontal: true, vertical: false)
  }

  private func number(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0)))
  }

  @ChartContentBuilder
  private func line(
    _ point: OverviewSeries.Average, _ value: Double, _ metric: String,
    _ color: Color, _ baseline: Double
  ) -> some ChartContent {
    AreaMark(
      x: .value("Time", point.minute), yStart: .value("Base", baseline),
      yEnd: .value(metric, value), series: .value("Metric", metric)
    )
    .foregroundStyle(
      LinearGradient(
        colors: [color.opacity(0.09), color.opacity(0)], startPoint: .top, endPoint: .bottom)
    )
    .accessibilityHidden(true)
    LineMark(
      x: .value("Time", point.minute), y: .value(metric, value), series: .value("Metric", metric)
    )
    .foregroundStyle(by: .value("Metric", metric))
    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    .accessibilityLabel("\(series.fullLabels[point.index]), \(metric)")
    .accessibilityValue("\(number(value)) \(pulse ? "beats per minute" : "millimeters of mercury")")
    if selection == point.index || series.points.count == 1 {
      PointMark(x: .value("Time", point.minute), y: .value(metric, value))
        .foregroundStyle(color)
        .symbol(metric == "Diastolic" ? BasicChartSymbolShape.square : .circle)
        .symbolSize(40)
        .accessibilityHidden(true)
    }
  }
}
