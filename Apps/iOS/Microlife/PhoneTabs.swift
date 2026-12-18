import MicrolifeKit
import MicrolifePairing
import SwiftUI

struct PhoneTabs: View {
  let readings: [ArchiveReading]
  let demo: Bool
  let store: PhoneStore
  let toggleDemo: () -> Void
  let refresh: () -> Void
  @StateObject private var health = HealthExport()
  @StateObject private var connection = PairingController()
  @Environment(\.scenePhase) private var scenePhase
  @State private var pairingVisible = false
  @State private var tab = 0
  private var included: [ArchiveReading] { readings.filter(\.includedInStatistics) }

  var body: some View {
    TabView(selection: $tab) {
      NavigationStack {
        Group {
          if !included.isEmpty {
            TimelineView(.everyMinute) { context in
              HealthOverview(rows: included, demo: demo, now: context.date)
            }
          } else {
            ScrollView {
              ContentUnavailableView {
                Label(
                  readings.isEmpty ? "Your measurements" : "No included readings",
                  systemImage: "heart.text.square")
              } description: {
                Text(
                  readings.isEmpty
                    ? "Set up your measurements to see blood pressure and heart rate over time."
                    : "Excluded readings remain available in History.")
              } actions: {
                if readings.isEmpty {
                  Button("Set up measurements") { tab = 2 }.buttonStyle(.borderedProminent)
                  Button("Explore sample readings", action: toggleDemo)
                } else {
                  Button("View History") { tab = 1 }
                }
              }
              ActivityCard(now: Date(), demo: demo).padding()
            }
          }
        }.navigationTitle("Overview").toolbar { sampleToolbar }
      }.tabItem { Label("Overview", systemImage: "heart.fill") }.tag(0)
      NavigationStack {
        MeasurementHistory(rows: readings).toolbar { sampleToolbar }
      }.tabItem { Label("History", systemImage: "clock") }.tag(1)
      NavigationStack {
        ConnectionSettings(
          demo: demo, rows: readings, store: store, health: health, connection: connection,
          toggleDemo: toggleDemo
        ) {
          pairingScreen
        }
      }.tabItem { Label("Settings", systemImage: "gearshape") }.tag(2)
    }
    .onAppear {
      guard !demo else { return }
      connection.refresh()
      if scenePhase == .active { sync() }
    }
    .onChange(of: scenePhase) { _, phase in
      guard !demo else { return }
      if phase == .active && (!pairingVisible || connection.paired) {
        connection.refresh()
        sync()
        if !health.busy { Task { await health.automatic(store) } }
      } else if phase == .background {
        connection.stop()
      }
    }
    .onChange(of: connection.paired) { _, paired in
      if paired && scenePhase == .active {
        Task { @MainActor in
          await Task.yield()
          sync()
        }
      }
    }
    .task(id: readings) {
      if !demo { await health.automatic(store) }
    }
    .onDisappear { connection.stop() }
  }

  @ToolbarContentBuilder private var sampleToolbar: some ToolbarContent {
    if demo {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Exit sample mode", action: toggleDemo)
      }
    }
  }

  private var pairingScreen: some View {
    PairingView(store: store, pairing: connection, sync: sync, refresh: refresh)
      .onAppear {
        pairingVisible = true
      }
      .onDisappear {
        pairingVisible = false
        if !connection.paired { connection.stop() }
      }
  }

  private func sync() {
    guard !demo, connection.paired, !connection.busy else { return }
    connection.syncPhone(
      cursor: { peer in try store.syncReceipt(peer: peer) },
      apply: { data, peer in
        let receipt = try store.acceptDelivery(data, peer: peer)
        refresh()
        return receipt
      })
  }

}

extension AFIBStatus {
  var label: String {
    switch self {
    case .detected: "Device alert"
    case .noAlert: "No alert"
    case .notScreened: "Not screened"
    case .unknown: "Unknown"
    }
  }
}

extension MeasurementMode {
  var label: String {
    switch self {
    case .mam: "MAM"
    case .standard: "Standard"
    case .unknown: "Unknown"
    }
  }
}
