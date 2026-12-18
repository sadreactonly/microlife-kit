import MicrolifePairing
import SwiftData
import SwiftUI

@main
struct MicrolifeApp: App {
  @StateObject private var connection = PairingController()
  @State private var store: ProfileStore?

  var body: some Scene {
    Window("Microlife", id: "main") {
      StoreView(store: $store).environmentObject(connection)
        .frame(minWidth: 680, minHeight: 460)
    }
    .defaultSize(width: 1050, height: 640)
    .commands {
      CommandGroup(replacing: .newItem) {
        NewProfileCommand()
      }
      CommandGroup(after: .importExport) {
        ExportCommand()
      }
      SidebarCommands()
    }
    Settings { ArchiveSettings(store: store).environmentObject(connection) }
  }
}

private struct ExportKey: FocusedValueKey {
  typealias Value = () -> Void
}

private struct ExportCommand: View {
  @FocusedValue(\.exportCSV) private var export
  var body: some View {
    Button("Export CSV…") { export?() }
      .keyboardShortcut("e", modifiers: [.command, .shift])
      .disabled(export == nil)
  }
}

private struct NewProfileKey: FocusedValueKey {
  typealias Value = () -> Void
}

extension FocusedValues {
  var exportCSV: (() -> Void)? {
    get { self[ExportKey.self] }
    set { self[ExportKey.self] = newValue }
  }

  var newProfile: (() -> Void)? {
    get { self[NewProfileKey.self] }
    set { self[NewProfileKey.self] = newValue }
  }
}

private struct NewProfileCommand: View {
  @FocusedValue(\.newProfile) private var newProfile

  var body: some View {
    Button("New Profile…") { newProfile?() }
      .keyboardShortcut("n")
      .disabled(newProfile == nil)
  }
}

private struct StoreView: View {
  @Binding var store: ProfileStore?
  @EnvironmentObject private var connection: PairingController
  @State private var failed = false

  var body: some View {
    Group {
      if let store {
        ProfilesView(store: store)
          .modelContext(store.context)
          #if DEBUG
            .safeAreaInset(edge: .bottom) {
              if CommandLine.arguments.contains("--temporary-store") {
                Text("Temporary archive · Settings and exported files persist")
                .font(.caption).padding(6).frame(maxWidth: .infinity).background(
                  .yellow.opacity(0.18))
              }
            }
          #endif
      } else if failed {
        ContentUnavailableView {
          Label("Couldn’t open profiles", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
          Text("Check available disk space and access to Application Support, then try again.")
        } actions: {
          Button("Try Again", action: load)
        }
      } else {
        ProgressView("Opening profiles…")
      }
    }
    .onAppear { if store == nil { load() } }
  }

  private func load() {
    do {
      #if DEBUG
        let temporary = CommandLine.arguments.contains("--temporary-store")
        store = try ProfileStore(inMemory: temporary)
      #else
        store = try ProfileStore()
      #endif
      if let store {
        connection.onPaired = { [weak connection] in connection?.startSharing(store: store) }
        connection.refresh()
        connection.startSharing(store: store)
      }
    } catch {
      failed = true
    }
  }
}
