import MicrolifeKit
import SwiftUI

@main
struct MicrolifePhoneApp: App {
  var body: some Scene {
    WindowGroup { PhoneRoot() }
  }
}

private struct PhoneRoot: View {
  @State private var store: PhoneStore?
  @State private var readings: [ArchiveReading]?
  @State private var failed = false
  @State private var samples: [ArchiveReading]?
  @State private var sampleFailure = false
  @State private var refreshFailure = false

  var body: some View {
    Group {
      if let readings, let store {
        PhoneTabs(
          readings: samples ?? readings, demo: samples != nil, store: store,
          toggleDemo: toggleDemo, refresh: refresh
        )
        .id(samples != nil)
      } else if failed {
        ContentUnavailableView {
          Label("Archive unavailable", systemImage: "lock.iphone")
        } description: {
          Text("Unlock your iPhone and check available storage, then try again.")
        } actions: {
          Button("Try Again", action: load)
        }
      } else {
        ProgressView("Opening archive…")
      }
    }
    .task { load() }
    .alert("Couldn’t refresh the archive", isPresented: $refreshFailure) {
      Button("Try Again", action: refresh)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The transfer may have been saved. Reopen the app to reload your archive.")
    }
    .alert("Couldn’t open sample readings", isPresented: $sampleFailure) {
      Button("OK", role: .cancel) {}
    }
  }

  private func load() {
    do {
      #if DEBUG
        let temporary = CommandLine.arguments.contains("--temporary-store")
      #else
        let temporary = false
      #endif
      let opened = try PhoneStore(inMemory: temporary)
      readings = try opened.load()
      store = opened
      failed = false
    } catch {
      failed = true
    }
  }

  private func refresh() {
    guard let store else { return }
    do { readings = try store.load() } catch { refreshFailure = true }
  }

  private func toggleDemo() {
    if samples != nil {
      samples = nil
      return
    }
    do {
      let demo = try PhoneStore(inMemory: true)
      try demo.save(SampleReadings.make())
      samples = try demo.load()
    } catch {
      sampleFailure = true
    }
  }
}
