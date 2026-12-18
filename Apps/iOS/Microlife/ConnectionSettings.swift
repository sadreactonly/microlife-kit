import MicrolifeKit
import MicrolifePairing
import SwiftUI

/// Connection controls live in Settings so the health overview stays focused on readings.
struct ConnectionSettings<Destination: View>: View {
  @AppStorage("showActivity") private var showActivity = true
  let demo: Bool
  let rows: [ArchiveReading]
  let store: PhoneStore
  @ObservedObject var health: HealthExport
  private var count: Int { rows.count }
  @ObservedObject var connection: PairingController
  let toggleDemo: () -> Void
  @ViewBuilder let pairingScreen: () -> Destination

  var body: some View {
    List {
      if !demo {
        Section {
          NavigationLink {
            HealthSettings(store: store, rows: rows, export: health)
          } label: {
            Label("Apple Health", systemImage: "heart.fill").foregroundStyle(.pink)
          }
          Toggle("Show activity", isOn: $showActivity)
          if health.state?.automaticSince != nil {
            Text("Automatic export on").font(.subheadline).foregroundStyle(.secondary)
          }
          if let message = health.message {
            Text(message).font(.footnote).foregroundStyle(.secondary)
          }
        }
        Section {
          NavigationLink {
            pairingScreen()
          } label: {
            Label {
              VStack(alignment: .leading, spacing: 4) {
                Text(connection.paired ? "Mac connection" : "Pair with Mac")
                Text(
                  connection.paired
                    ? "Paired · \(count) readings on iPhone" : "Sync your reviewed readings"
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
              }
            } icon: {
              Image(systemName: connection.paired ? "desktopcomputer" : "link")
                .foregroundStyle(.tint)
            }
            .padding(.vertical, 4)
          }
          .accessibilityIdentifier("connectionDetails")
          if let checked = connection.lastCheck {
            LabeledContent("Last checked") {
              Text(checked, format: .dateTime.month().day().hour().minute())
            }
          }
        } header: {
          Text("Connections")
        } footer: {
          Text(
            connection.paired
              ? "Readings sync when you open the app while your Mac is available."
              : "Pair with the Mac that holds your reviewed measurements.")
        }
      }
      Section("Sample data") {
        Button(demo ? "Exit sample mode" : "Explore sample readings", action: toggleDemo)
        if demo {
          Text("Sample readings stay in memory and never sync with your Mac.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
    }
    .navigationTitle("Settings")
  }
}
