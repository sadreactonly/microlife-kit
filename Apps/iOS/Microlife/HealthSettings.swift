import MicrolifeKit
import SwiftUI

struct HealthSettings: View {
  let store: PhoneStore
  let rows: [ArchiveReading]
  @ObservedObject var export: HealthExport
  @State private var owner = false
  @State private var pulse = false
  @State private var automatic = false
  @State private var zone = TimeZone.current.identifier
  @State private var selected = Set<UUID>()
  @State private var confirming = false

  var body: some View {
    Group {
      if let state = export.state {
        form(state)
      } else {
        ContentUnavailableView(
          "No synced profile", systemImage: "heart.text.square",
          description: Text(
            export.message ?? "Sync your own profile from the Mac before setting up Apple Health."))
      }
    }
    .navigationTitle("Apple Health")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      export.reload(store)
      if let state = export.state {
        pulse = state.pulse
        automatic = state.automaticSince != nil
        zone = state.zone
      }
    }
    .onChange(of: rows) { _, _ in
      export.reload(store)
      selected.removeAll()
      owner = false
      confirming = false
    }
  }

  private func form(_ state: HealthJournal) -> some View {
    var settings = state
    settings.zone = zone
    settings.pulse = pulse
    settings.automaticSince = automatic ? (state.automaticSince ?? Date()) : nil
    let plan = HealthPlan(rows: rows, state: settings, automatic: false)
    let chosen = plan.entries.filter { selected.contains($0.id) }
    let pending = chosen.map(\.row)
    let changed = state.changedCount(rows)
    let request = settings
    return List {
      Section {
        Label(
          state.automaticSince == nil ? "Manual export" : "Automatic export on",
          systemImage: "heart.fill"
        )
        .foregroundStyle(.pink)
        if let date = state.lastWrite { LabeledContent("Last saved", value: date.formatted()) }
        if state.automaticSince != nil {
          Button("Turn off automatic export") {
            automatic = false
            export.disable(store)
          }
        }
        if export.busy { ProgressView("Saving to Apple Health…") }
        if let message = export.message { Text(message).font(.subheadline) }
        if !state.skipped.isEmpty {
          NavigationLink("Possible duplicates skipped (\(state.skipped.count))") {
            List {
              ForEach(rows) { row in
                let pressure = state.skipped.contains(HealthJournal.key(row, .pressure))
                let pulse = state.skipped.contains(HealthJournal.key(row, .pulse))
                if pressure || pulse {
                  VStack(alignment: .leading) {
                    Text(MonitorDate.full(row.timestamp)).font(.subheadline)
                    if pressure { Text("Blood pressure · \(row.systolic)/\(row.diastolic) mmHg") }
                    if pulse { Text("Heart rate · \(row.pulse) BPM") }
                  }
                }
              }
            }.navigationTitle("Skipped entries")
          }
        }
        if changed > 0 {
          Text(
            "\(changed) previously exported entries changed or left this profile. Check them in Apple Health. Microlife never deletes Health data."
          )
        }
      } footer: {
        Text(
          "Allow full read and write access for the selected types. Microlife skips matching IDs and readings in the same minute. Limited or denied read access can hide existing entries and cause duplicates."
        )
      }
      Section {
        Toggle("This synced profile is mine", isOn: $owner)
        Toggle("Include heart rate", isOn: $pulse)
        Picker("Monitor time zone", selection: $zone) {
          ForEach(Array(Set(TimeZone.knownTimeZoneIdentifiers + [zone])).sorted(), id: \.self) {
            name in Text(name).tag(name)
          }
        }.pickerStyle(.navigationLink)
        Toggle("Automatically save new readings", isOn: $automatic)
      } header: {
        Text("Export options")
      } footer: {
        Text(
          "Automatic export includes measurements taken after activation when this profile syncs or the app opens. Confirm the monitor clock and time zone. AFIB and MAM stay in Microlife."
        )
      }
      Section {
        Button(
          pending.isEmpty
            ? "Apply settings"
            : pending.count == 1
              ? "Save selected reading" : "Save \(pending.count) selected readings"
        ) {
          confirming = true
        }.disabled(!owner || (pending.isEmpty && !automatic && state.automaticSince == nil))
      } footer: {
        Text(
          "Your changes take effect after confirmation. Existing readings are never selected automatically."
        )
      }
      Section {
        if let first = plan.entries.last, let last = plan.entries.first {
          Text(
            MonitorDate.dayLabel(first.row.timestamp)
              + (first.row.timestamp.prefix(6) == last.row.timestamp.prefix(6)
                ? "" : " – " + MonitorDate.dayLabel(last.row.timestamp))
          )
          .font(.subheadline).foregroundStyle(.secondary)
        }
        if plan.entries.isEmpty {
          Text("No eligible readings waiting.").foregroundStyle(.secondary)
        } else {
          Button(chosen.count == plan.entries.count ? "Deselect all" : "Select all") {
            selected = chosen.count == plan.entries.count ? [] : Set(plan.entries.map(\.id))
          }
          ForEach(plan.entries) { entry in
            Button {
              if !selected.insert(entry.id).inserted { selected.remove(entry.id) }
            } label: {
              HStack {
                Image(systemName: selected.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                  .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                  Text(MonitorDate.full(entry.row.timestamp)).font(.subheadline).foregroundStyle(
                    .secondary)
                  if entry.roles.contains(.pressure) {
                    Text("\(entry.row.systolic)/\(entry.row.diastolic) mmHg").bold()
                  }
                  if entry.roles.contains(.pulse) { Text("\(entry.row.pulse) BPM") }
                }
              }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(
              selected.contains(entry.id) ? .isSelected : [])
          }
        }
      } header: {
        Text("Review existing readings · \(plan.entries.count)")
      } footer: {
        Text(
          "Excluded readings and previously saved values are skipped. \(plan.invalid) readings have future, missing or ambiguous times."
        )
      }
    }
    .disabled(export.busy)
    .confirmationDialog(
      "Save to Apple Health?", isPresented: $confirming, titleVisibility: .visible
    ) {
      Button("Confirm") {
        Task {
          await export.run(store, settings: request, reviewed: pending)
          selected.removeAll()
          owner = false
          automatic = export.state?.automaticSince != nil
        }
      }
    } message: {
      Text(
        "\(pending.count) selected readings. Automatic export will be \(automatic ? "on" : "off"). Time zone: \(zone). Only continue if these measurements belong to you."
      )
    }
  }
}
