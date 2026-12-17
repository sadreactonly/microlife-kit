import SwiftUI

struct MeasurementArchive: View {
  let store: ProfileStore
  let rows: [StoredReading]
  let scope: ArchiveScope
  let startImport: () -> Void
  @Environment(\.undoManager) private var undoManager
  @State private var selection: Set<UUID> = []
  @State private var failure: String?
  @State private var sort = [KeyPathComparator(\StoredReading.timestamp, order: .reverse)]

  private var trash: Bool { scope == .trash }
  private var visibleIDs: Set<UUID> { Set(rows.map(\.id)) }
  private var selected: Set<UUID> { selection.intersection(visibleIDs) }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(selected.isEmpty ? "\(rows.count) total" : "\(selected.count) selected")
          .foregroundStyle(.secondary).monospacedDigit()
          .accessibilityLabel(
            selected.isEmpty
              ? "\(rows.count) measurements" : "\(selected.count) measurements selected"
          )
        Spacer()
        if trash {
          Button {
            perform(.restore, selected)
          } label: {
            Label("Restore", systemImage: "arrow.uturn.backward")
          }.disabled(selected.isEmpty)
        } else {
          Menu {
            destinations(selected)
          } label: {
            Label("Move to", systemImage: "person.crop.circle.badge.plus")
          }.fixedSize().disabled(selected.isEmpty)
          Menu {
            statistics(selected)
          } label: {
            Label("Statistics", systemImage: "chart.bar")
          }.fixedSize().disabled(selected.isEmpty)
          Button {
            perform(.trash, selected)
          } label: {
            Label("Move to Trash", systemImage: "trash")
          }.labelStyle(.iconOnly).help("Move to Trash (⌘⌫)")
            .accessibilityLabel("Move to Trash")
            .keyboardShortcut(.delete, modifiers: .command).disabled(selected.isEmpty)
        }
      }.padding(.horizontal, 16).padding(.vertical, 10)
      Divider()
      if rows.isEmpty {
        empty
      } else {
        table
      }
    }
    .onChange(of: visibleIDs) { selection.formIntersection(visibleIDs) }
    .alert(
      "Couldn’t change measurements",
      isPresented: Binding(
        get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }

  private var table: some View {
    Table(rows.sorted(using: sort), selection: $selection, sortOrder: $sort) {
      TableColumn("Monitor time", value: \.timestamp) { reading in
        Text(monitorTime(reading.timestamp)).monospacedDigit()
      }.width(min: 140, ideal: 150)
      TableColumn("SYS", value: \.systolic) {
        Text(String($0.systolic)).accessibilityLabel(
          "\($0.systolic) millimeters of mercury systolic")
      }.width(48)
      TableColumn("DIA", value: \.diastolic) {
        Text(String($0.diastolic)).accessibilityLabel(
          "\($0.diastolic) millimeters of mercury diastolic")
      }.width(48)
      TableColumn("BPM", value: \.pulse) {
        Text(String($0.pulse)).accessibilityLabel("\($0.pulse) beats per minute")
      }.width(52)
      TableColumn("Profile") { row in
        Text(store.profiles.first { $0.id == row.profileID }?.name ?? "Unassigned")
          .lineLimit(1)
      }.width(min: 88, ideal: 122)
      TableColumn("Mode") { Text(modeLabel($0.mode)) }.width(72)
      TableColumn("AFIB") { Text(indicatorLabel($0.afibStatus)) }.width(96)
      TableColumn("Statistics") { row in
        Text(row.includedInStatistics ? "Included" : "Excluded").foregroundStyle(.secondary)
      }.width(80)
    }
    .contextMenu(forSelectionType: UUID.self) { ids in
      if !ids.isEmpty {
        if trash {
          Button("Restore") { perform(.restore, ids) }
        } else {
          Menu("Move to") { destinations(ids) }
          statistics(ids)
          Divider()
          Button("Move to Trash") { perform(.trash, ids) }
        }
      }
    }
    .onDeleteCommand { if !trash { perform(.trash, selected) } }
  }

  private var empty: some View {
    ContentUnavailableView {
      if trash {
        Label("Trash is empty", systemImage: "trash")
      } else if scope == .unassigned {
        Label("No unassigned readings", systemImage: "tray")
      } else {
        Label("No measurements yet", systemImage: "waveform.path.ecg")
      }
    } description: {
      if trash {
        Text("Measurements stay here until you restore them.")
      } else if scope == .unassigned {
        Text("Readings without a profile appear here.")
      } else {
        Text("Import from a monitor or move readings here from another profile.")
      }
    } actions: {
      if !trash { Button("Import from USB…", action: startImport) }
    }
  }

  @ViewBuilder private func destinations(_ ids: Set<UUID>) -> some View {
    ForEach(store.profiles, id: \.id) { profile in
      Button(profile.name) { perform(.move(profile.id), ids) }
    }
    Divider()
    Button("Unassigned") { perform(.move(nil), ids) }
  }

  @ViewBuilder private func statistics(_ ids: Set<UUID>) -> some View {
    if rows.contains(where: { ids.contains($0.id) && !$0.isExcluded }) {
      Button("Exclude from Statistics") { perform(.exclude(true), ids) }
    }
    if rows.contains(where: { ids.contains($0.id) && $0.isExcluded }) {
      Button("Include in Statistics") { perform(.exclude(false), ids) }
    }
  }

  private func perform(_ action: ReadingAction, _ ids: Set<UUID>) {
    do { try store.apply(action, to: ids, undoManager: undoManager) } catch {
      failure = error.localizedDescription
    }
  }
}
