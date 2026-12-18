import Charts
import SwiftUI

struct ActivityCard: View {
  let now: Date
  let demo: Bool
  @AppStorage("activityConnected") private var connected = false
  @AppStorage("showActivity") private var show = true
  @Environment(\.scenePhase) private var phase
  @State private var offset = 0
  @State private var walking = false
  @State private var activity: WatchActivity?
  @State private var error: String?
  @State private var requesting = false
  @State private var refresh = 0

  private var day: Date {
    let base =
      demo ? Calendar.current.date(from: DateComponents(year: 2024, month: 2, day: 29))! : now
    return Calendar.current.date(
      byAdding: .day, value: -offset, to: Calendar.current.startOfDay(for: base))!
  }

  var body: some View {
    if demo || show {
      VStack(alignment: .leading, spacing: 14) {
        Label("Apple Watch & Activity", systemImage: "applewatch")
          .font(.headline).accessibilityAddTraits(.isHeader)
        if demo || connected {
          HStack {
            Text(offset == 0 && !demo ? "Today" : day.formatted(date: .abbreviated, time: .omitted))
              .font(.headline)
            Spacer()
            Button {
              offset += 1
            } label: {
              Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.accessibilityLabel("Previous activity day")
            Button {
              offset -= 1
            } label: {
              Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.accessibilityLabel("Next activity day").disabled(offset == 0)
          }
          if offset > 0 { Button("Return to latest day") { offset = 0 } }
          if let error {
            Text(error)
            Button("Try again") { refresh += 1 }
          } else if let activity {
            summary(activity)
          } else {
            ProgressView("Loading activity…")
          }
        } else {
          Text(
            "See your Watch heart rate, steps, workouts and progress toward 45 minutes of walking each day."
          )
          .foregroundStyle(.secondary)
          Button("Connect Apple Health") {
            requesting = true
            Task {
              defer { requesting = false }
              do {
                try await ActivityReader.authorize()
                connected = true
              } catch { self.error = "Couldn’t request access. Check Apple Health on this iPhone." }
            }
          }.buttonStyle(.borderedProminent).disabled(requesting)
          if let error { Text(error).font(.footnote) }
          Text("Read access only. This won’t export monitor readings.")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
      .padding().frame(maxWidth: .infinity, alignment: .leading)
      .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
      .task(id: "\(connected)-\(day.timeIntervalSince1970)-\(refresh)") {
        guard demo || connected else { return }
        error = nil
        activity = nil
        do {
          let result = demo ? sample(day) : try await ActivityReader.load(day: day)
          guard !Task.isCancelled else { return }
          activity = result
        } catch {
          if !Task.isCancelled {
            self.error = "Couldn’t load activity. Unlock your iPhone and check Health access."
          }
        }
      }
      .onChange(of: phase) { _, newPhase in
        if newPhase == .active && connected && !demo { refresh += 1 }
      }
    }
  }

  @ViewBuilder private func summary(_ data: WatchActivity) -> some View {
    let seconds = data.walkingSeconds
    let minutes = Int(seconds / 60)
    VStack(alignment: .leading, spacing: 8) {
      Label("Walking workouts", systemImage: "figure.walk").foregroundStyle(.green).font(.headline)
      Text("\(minutes) / 45 min").font(.title.bold()).monospacedDigit()
      ProgressView(value: min(1, seconds / 2700)).tint(.green)
      Text(
        seconds >= 2700
          ? "Daily goal reached"
          : seconds == 0 ? "No walking workouts available" : "\(45 - minutes) min to go"
      )
      .font(.subheadline).foregroundStyle(.secondary)
    }
    LabeledContent("Steps", value: data.steps?.formatted() ?? "—")
    LabeledContent(
      "Walking + running",
      value: data.meters.map {
        Measurement(value: $0, unit: UnitLength.meters).formatted(
          .measurement(width: .abbreviated, usage: .road))
      } ?? "—")
    Divider()
    Label("Watch heart rate", systemImage: "heart.fill").foregroundStyle(.pink).font(.headline)
    Picker("Watch heart rate", selection: $walking) {
      Text("All day").tag(false)
      Text("Walking").tag(true)
    }.pickerStyle(.segmented)
    let samples = walking ? data.samples(during: data.walks) : data.beats
    WatchPlot(beats: samples)
    if !data.workouts.isEmpty {
      Divider()
      Text("Workouts").font(.headline)
      ForEach(data.workouts) { workout in
        let readings = data.samples(during: workout.active)
        NavigationLink {
          ScrollView {
            VStack(alignment: .leading, spacing: 16) {
              Text(workout.start.formatted(date: .abbreviated, time: .shortened))
              Text("\(Int(workout.seconds / 60)) active min").font(.title2.bold())
              Label("Watch heart rate", systemImage: "heart.fill").foregroundStyle(.pink)
              WatchPlot(beats: readings)
            }.padding()
          }.navigationTitle(workout.name)
        } label: {
          HStack {
            VStack(alignment: .leading) {
              Text(workout.name).font(.headline)
              Text(workout.start, style: .time).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(Int(workout.seconds / 60)) min")
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
          }.frame(minHeight: 44)
        }.buttonStyle(.plain)
      }
    }
    Text(
      "Record an Indoor or Outdoor Walk on your Watch. Only active walking workout minutes count. Health data can arrive later."
    )
    .font(.footnote).foregroundStyle(.secondary)
    if !demo {
      Button("Refresh activity") { refresh += 1 }
      Text(
        "Missing data? Check read access in Health. Steps, distance and workouts include all sources."
      )
      .font(.footnote).foregroundStyle(.secondary)
    }
  }

  private func sample(_ day: Date) -> WatchActivity {
    guard offset == 0 else {
      return WatchActivity(steps: nil, meters: nil, beats: [], workouts: [])
    }
    let start = day.addingTimeInterval(9 * 3600)
    let beats = [72, 75, 84, 94, 99, 103, 101, 97, 95, 80, 76].enumerated().map {
      WatchBeat(
        id: UUID(), time: start.addingTimeInterval(Double($0.offset) * 300), bpm: Double($0.element)
      )
    }
    let walk = DateInterval(start: beats[2].time, duration: 2100)
    return WatchActivity(
      steps: 5230, meters: 3900, beats: beats,
      workouts: [
        Training(id: UUID(), name: "Walking", start: walk.start, walking: true, active: [walk])
      ])
  }
}

private struct WatchPlot: View {
  let beats: [WatchBeat]
  @State private var selected: Date?

  // Leave breaks between workouts and long gaps in Watch sampling.
  private var runs: [[WatchBeat]] {
    var groups: [[WatchBeat]] = []
    for beat in beats {
      if let previous = groups.last?.last, beat.time.timeIntervalSince(previous.time) <= 300 {
        groups[groups.count - 1].append(beat)
      } else {
        groups.append([beat])
      }
    }
    return groups
  }

  var body: some View {
    if let first = beats.first {
      let segments = runs
      let values = beats.map(\.bpm)
      let mean = values.reduce(0, +) / Double(values.count)
      let point = selected.flatMap { date in
        beats.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
      }
      VStack(alignment: .leading, spacing: 8) {
        Text(point?.time.formatted(date: .omitted, time: .standard) ?? "Average heart rate").font(
          .subheadline
        ).foregroundStyle(.secondary)
        Text("\(Int((point?.bpm ?? mean).rounded())) BPM").font(.title.bold()).monospacedDigit()
        Text(
          "Range \(Int((values.min() ?? first.bpm).rounded()))–\(Int((values.max() ?? first.bpm).rounded())) BPM"
        )
        .font(.subheadline).foregroundStyle(.secondary)
        Chart {
          ForEach(segments.indices, id: \.self) { index in
            ForEach(segments[index]) { beat in
              if segments[index].count > 1 {
                LineMark(
                  x: .value("Time", beat.time), y: .value("BPM", beat.bpm),
                  series: .value("Session", index)
                )
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round)).foregroundStyle(.pink)
              }
              if segments[index].count == 1 || beat.id == point?.id {
                PointMark(x: .value("Time", beat.time), y: .value("BPM", beat.bpm))
                  .symbolSize(24).foregroundStyle(.pink)
              }
            }
          }
          if let point {
            RuleMark(x: .value("Selected time", point.time)).foregroundStyle(.secondary)
          }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXSelection(value: $selected)
        .frame(height: 155)
        .onChange(of: first.id) { _, _ in selected = nil }
      }
    } else {
      Text("No Watch samples available for this period.").foregroundStyle(.secondary)
    }
  }
}
