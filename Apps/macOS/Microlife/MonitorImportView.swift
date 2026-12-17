import MicrolifeKit
import MicrolifeSync
import MicrolifeUSB
import SwiftUI

struct MonitorImportView: View {
  let store: ProfileStore
  let connection: MonitorConnection
  @Environment(\.dismiss) private var dismiss
  @State private var selectedID: UUID?
  @State private var name = "BP A200 AFIB"
  @State private var review: ImportReview?
  @State private var result: ImportSession?
  @State private var task: Task<Void, Never>?
  @State private var failure: String?
  @State private var confirmReview = false
  @State private var confirmClock = false
  @State private var measuredLead = 0
  @State private var writingClock = false
  @State private var clockStatus: String?

  private var monitor: SavedMonitor? { store.monitors.first { $0.id == selectedID } }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if let result {
        ContentUnavailableView {
          Label("Import Complete", systemImage: "checkmark.circle.fill")
        } description: {
          Text(
            "\(result.importedCount) new · \(result.snapshotIDs.count - result.importedCount) previously saved"
          )
        } actions: {
          Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .frame(height: 220)
      } else if let review {
        reviewPanel(review)
      } else {
        setup
      }
    }
    .padding(24)
    .frame(width: review == nil || result != nil ? 460 : 790)
    .onAppear { if store.monitors.count == 1 { selectedID = store.monitors.first?.id } }
    .onDisappear { if !writingClock { task?.cancel() } }
    .onChange(of: connection) {
      if connection != .connected {
        clockStatus = nil
        measuredLead = 0
        confirmClock = false
        if !writingClock { task?.cancel() }
      }
    }
    .onChange(of: selectedID) {
      clockStatus = nil
      measuredLead = 0
    }
    .interactiveDismissDisabled(writingClock)
    .alert(
      "Monitor operation failed",
      isPresented: Binding(
        get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
    .confirmationDialog(
      "Sync the BP A200 AFIB clock?", isPresented: $confirmClock, titleVisibility: .visible
    ) {
      if measuredLead > 0 {
        Button("Confirm A200 AFIB and Correct by \(measuredLead) Seconds") { syncClock() }
      } else {
        Button("Confirm A200 AFIB and Sync Clock") { syncClock() }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "Confirm the connected device is your BP A200 AFIB. Set its clock to the Mac’s current local time (\(TimeZone.current.identifier)). Stored measurements will keep their original timestamps."
      )
    }
    .confirmationDialog(
      "Confirm the selected history match", isPresented: $confirmReview, titleVisibility: .visible
    ) {
      Button("Confirm Import") { save() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "Existing readings will stay in the archive. An incorrect match can duplicate or skip readings."
      )
    }
  }

  @ViewBuilder private var setup: some View {
    Label("Import from USB", systemImage: "cable.connector").font(.title2.bold())
    switch connection {
    case .disconnected:
      Text(
        "Connect a switched-off BP A200 AFIB using a USB data cable. Look for three bars on the display."
      )
    case .multiple:
      Text(
        "More than one matching USB device is connected. Leave only the intended monitor attached.")
    case .connected:
      Text(
        "Confirm the connected device is your BP A200 AFIB. The USB adapter cannot identify individual monitors."
      )
      .fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Check Clock") { checkClock() }
        Button(measuredLead > 0 ? "Correct Clock…" : "Sync Clock…") { confirmClock = true }
      }
      .disabled(task != nil)
      if let clockStatus {
        Text(clockStatus).font(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      TimelineView(.periodic(from: .now, by: 1)) { context in
        Text(
          "Mac local time · \(clockLabel(Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: context.date))) · \(TimeZone.current.identifier)"
        )
      }
      .font(.caption).foregroundStyle(.secondary)
      if !store.monitors.isEmpty {
        Picker("Monitor", selection: $selectedID) {
          ForEach(store.monitors, id: \.id) { Text($0.name).tag(Optional($0.id)) }
          Divider()
          Text("New monitor…").tag(nil as UUID?)
        }
        .disabled(task != nil)
      }
      if let monitor {
        ownerPicker(
          "Default for new readings",
          selection: Binding(
            get: { monitor.defaultProfileID },
            set: { id in
              do { try store.setDefault(id, for: monitor) } catch {
                failure = error.localizedDescription
              }
            })
        )
        .disabled(task != nil)
        Text(
          "This default is saved immediately. You can change individual assignments during review."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        TextField("Monitor name", text: $name).textFieldStyle(.roundedBorder).disabled(task != nil)
          .accessibilityLabel("Monitor name")
        Text("Use a different name for each physical monitor. New readings start unassigned.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
    Divider()
    HStack {
      Button("Cancel") {
        task?.cancel()
        dismiss()
      }.keyboardShortcut(.cancelAction).disabled(writingClock)
      Spacer()
      if task != nil {
        ProgressView().controlSize(.small)
        Text(writingClock ? "Syncing clock…" : "Reading monitor…")
      } else if connection == .connected {
        Button(monitor == nil ? "Save Monitor & Read" : "Read Monitor", action: read)
          .disabled(monitor == nil && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .buttonStyle(.borderedProminent)
      }
    }
  }

  @ViewBuilder private func reviewPanel(_ review: ImportReview) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 4) {
        Text("Review Import").font(.title2.bold())
        Text(review.monitor.name).foregroundStyle(.secondary)
      }
      Spacer()
      if let count = review.newCount {
        Text("\(count) new · \(review.preview.readings.count - count) saved")
          .monospacedDigit()
      }
    }
    if case .review(let reason) = review.preview.plan {
      Label(reason.message, systemImage: "exclamationmark.triangle")
        .fixedSize(horizontal: false, vertical: true)
      Picker(
        "History match",
        selection: Binding(
          get: { review.overlap },
          set: { count in
            guard let count else { return }
            do { try review.resolve(count) } catch { failure = error.localizedDescription }
          })
      ) {
        Text("Choose a match…").tag(nil as Int?).disabled(true)
        ForEach(review.choices, id: \.self) { count in
          Text(
            count == 0 ? "Start fresh (may duplicate readings)" : "Reuse first \(count) readings"
          )
          .tag(Optional(count))
        }
      }
    }
    if let count = review.newCount, count > 0 {
      HStack {
        Text("Assign all new readings to")
        Menu {
          Button("Unassigned") { review.assignAll(nil) }
          ForEach(store.profiles, id: \.id) { profile in
            Button(profile.name) { review.assignAll(profile.id) }
          }
        } label: {
          let owners = Set(review.owners.suffix(count))
          let owner = store.profiles.first { $0.id == (owners.first ?? nil) }
          Text(owners.count > 1 ? "Mixed" : owner?.name ?? "Unassigned")
        }
        .frame(width: 180)
      }
    }
    if review.preview.readings.isEmpty {
      ContentUnavailableView("No stored readings", systemImage: "tray")
        .frame(height: 120)
    } else {
      ReadingTable(review: review, profiles: store.profiles)
        .frame(height: min(390, CGFloat(review.preview.readings.count * 32 + 50)))
    }
    HStack {
      Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
      Spacer()
      if review.newCount == 0 && review.choices.isEmpty {
        Text("Nothing new to import.").foregroundStyle(.secondary)
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      } else {
        Button(
          review.newCount == 0
            ? "Confirm History" : "Import \(review.newCount.map(String.init) ?? "")"
        ) {
          if case .review = review.preview.plan { confirmReview = true } else { save() }
        }
        .disabled(review.overlap == nil)
        .buttonStyle(.borderedProminent)
      }
    }
  }

  private func ownerPicker(_ title: String, selection: Binding<UUID?>) -> some View {
    Picker(title, selection: selection) {
      Text("Unassigned").tag(nil as UUID?)
      ForEach(store.profiles, id: \.id) { Text($0.name).tag(Optional($0.id)) }
    }
  }

  private func read() {
    guard task == nil, connection == .connected else { return }
    do {
      let device = try monitor ?? store.addMonitor(name: name)
      selectedID = device.id
      task = Task {
        defer { task = nil }
        do {
          review = try await ImportReview.download(store: store, monitor: device)
        } catch {
          if !Task.isCancelled { failure = String(describing: error) }
        }
      }
    } catch { failure = error.localizedDescription }
  }

  private func checkClock() {
    guard task == nil, connection == .connected else { return }
    clockStatus = nil
    task = Task {
      defer { task = nil }
      do {
        let time = try await Task.detached { try MonitorReader.readClock() }.value
        if !Task.isCancelled { clockStatus = "Monitor clock · \(clockLabel(time))" }
      } catch {
        if !Task.isCancelled { failure = String(describing: error) }
      }
    }
  }

  private func syncClock() {
    guard task == nil, connection == .connected else { return }
    clockStatus = nil
    let lead = measuredLead
    measuredLead = 0
    writingClock = true
    task = Task {
      defer {
        writingClock = false
        task = nil
      }
      do {
        let time = try await Task.detached { try MonitorReader.syncClock(compensatingLead: lead) }
          .value
        clockStatus = "Clock synchronized and verified · \(clockLabel(time))"
      } catch MonitorClockError.ahead(let seconds) {
        guard connection == .connected else { return }
        measuredLead = seconds
        clockStatus =
          "The monitor read back \(seconds) seconds ahead. Correct Clock applies this offset once and checks again."
      } catch MonitorClockError.unsupportedVersion {
        failure = "This monitor version does not support verified clock sync."
      } catch {
        failure =
          "Clock sync could not be verified. The clock may have changed. Check the clock before retrying. \(String(describing: error))"
      }
    }
  }

  private func clockLabel(_ time: DateComponents) -> String {
    guard let year = time.year, let month = time.month, let day = time.day,
      let hour = time.hour, let minute = time.minute, let second = time.second
    else { return "Unknown time" }
    return String(format: "%04d-%02d-%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
  }

  private func save() {
    do { result = try review?.save() } catch { failure = error.localizedDescription }
  }
}

extension ReviewReason {
  fileprivate var message: String {
    switch self {
    case .historyShrank:
      "The monitor holds fewer readings than before. Check whether its memory was cleared."
    case .noReliableOverlap: "History doesn’t match. Check that you chose the correct monitor."
    case .ambiguousRollover: "Repeated readings make more than one history match possible."
    case .clockMovedBackward: "The monitor clock moved backward. Check the dates before importing."
    }
  }
}
