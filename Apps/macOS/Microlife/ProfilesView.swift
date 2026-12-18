import MicrolifePairing
import MicrolifeUSB
import SwiftData
import SwiftUI

struct ProfilesView: View {
  @EnvironmentObject private var phoneService: PairingController
  let store: ProfileStore
  @Query(sort: [
    SortDescriptor(\StoredReading.timestamp, order: .reverse),
    SortDescriptor(\StoredReading.position, order: .reverse),
  ]) private var readings: [StoredReading]
  @Environment(\.undoManager) private var undoManager
  @State private var discovery = MonitorDiscovery()
  @State private var connection = MonitorConnection.disconnected
  @State private var exporting = false
  @State private var syncing = false
  @State private var importing = false
  @State private var editing: Profile?
  @State private var showingEditor = false
  @State private var deleting: Profile?
  @State private var failure: String?
  @State private var scope: ArchiveScope = .all

  private var selection: Binding<ArchiveScope?> {
    Binding(
      get: { scope },
      set: { choice in
        guard let choice else { return }
        if case .profile(let id) = choice,
          let profile = store.profiles.first(where: { $0.id == id })
        {
          do { try store.select(profile) } catch {
            failure = error.localizedDescription
            return
          }
        }
        scope = choice
      })
  }

  private var title: String {
    switch scope {
    case .all: "All Measurements"
    case .unassigned: "Unassigned"
    case .trash: "Trash"
    case .profile(let id): store.profiles.first { $0.id == id }?.name ?? "Measurements"
    }
  }

  var body: some View {
    NavigationSplitView {
      List(selection: selection) {
        Section("Library") {
          libraryItem("All Measurements", "list.bullet.rectangle", .all)
          libraryItem("Unassigned", "tray", .unassigned)
          libraryItem("Trash", "trash", .trash)
        }
        Section("Profiles") {
          ForEach(store.profiles, id: \.id) { profile in
            let filter = ArchiveScope.profile(profile.id)
            HStack(spacing: 10) {
              ProfileAvatar(name: profile.name, color: profile.color, size: 30)
              Text(profile.name).lineLimit(1)
            }
            .padding(.vertical, 4)
            .badge(readings.count(where: filter.contains))
            .tag(filter)
            .contextMenu { profileMenu(profile) }
          }
        }
      }
      .navigationSplitViewColumnWidth(min: 195, ideal: 232, max: 320)
      .safeAreaInset(edge: .bottom) {
        Button {
          edit(nil)
        } label: {
          Label("New Profile", systemImage: "plus.circle")
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).padding()
      }
    } detail: {
      ArchiveDashboard(store: store, rows: readings.filter(scope.contains), scope: scope) {
        importing = true
      }
      .id(scope)
      .navigationTitle(title)
    }
    .onAppear {
      discovery.start { connection = $0 }
      if let id = store.selected?.id { scope = .profile(id) }
    }
    .onDisappear { discovery.stop() }
    .toolbar {
      if case .profile(let id) = scope, let profile = store.profiles.first(where: { $0.id == id }) {
        ToolbarItem {
          Menu {
            profileMenu(profile)
          } label: {
            Label("Manage Profile", systemImage: "person.crop.circle")
          }
        }
      }
      ToolbarItem {
        Button {
          syncing = true
        } label: {
          Label(
            "iPhone Sync",
            systemImage: phoneService.serving ? "iphone.radiowaves.left.and.right" : "iphone")
        }.labelStyle(.titleAndIcon).help(phoneService.status)
      }
      ToolbarItem {
        Button {
          exporting = true
        } label: {
          Label("Export CSV…", systemImage: "square.and.arrow.up")
        }.help("Export CSV (⇧⌘E)")
      }
      ToolbarItem(placement: .primaryAction) {
        Button {
          importing = true
        } label: {
          Label(connection.title, systemImage: "cable.connector")
        }
        .labelStyle(.titleAndIcon)
        .help("Import from a BP A200 AFIB")
        .keyboardShortcut("i")
      }
    }
    .sheet(isPresented: $exporting) {
      CSVExportView(rows: readings, profiles: store.profiles)
    }
    .sheet(isPresented: $syncing) {
      MacPairingView(store: store)
    }
    .focusedSceneValue(
      \.exportCSV,
      showingEditor || deleting != nil || importing || exporting || syncing
        ? nil : { exporting = true }
    )
    .sheet(isPresented: $importing) {
      MonitorImportView(store: store, connection: connection)
    }
    .focusedSceneValue(
      \.newProfile,
      showingEditor || deleting != nil || importing || exporting || syncing ? nil : { edit(nil) }
    )
    .sheet(
      isPresented: $showingEditor,
      onDismiss: {
        if editing == nil, let id = store.selected?.id, id != selectedBeforeEditing {
          scope = .profile(id)
        }
      }
    ) {
      ProfileEditor(store: store, profile: editing)
    }
    .sheet(item: $deleting) { profile in
      DeleteProfileView(
        store: store, profile: profile, count: readings.count { $0.profileID == profile.id }
      ) { disposition in
        let removed = profile.id
        try store.delete(profile, disposition: disposition, undoManager: undoManager)
        if scope == .profile(removed) { scope = .all }
      }
    }
    .alert(
      "Couldn’t update the archive",
      isPresented: Binding(
        get: { failure != nil || store.undoFailure != nil },
        set: {
          if !$0 {
            failure = nil
            store.undoFailure = nil
          }
        })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? store.undoFailure ?? "")
    }
  }

  private func libraryItem(_ title: String, _ symbol: String, _ filter: ArchiveScope) -> some View {
    Label(title, systemImage: symbol).badge(readings.count(where: filter.contains)).tag(filter)
  }

  @ViewBuilder private func profileMenu(_ profile: Profile) -> some View {
    Button("Edit Profile…") { edit(profile) }.keyboardShortcut("e")
    Button("Delete Profile…", role: .destructive) { deleting = profile }
  }

  @State private var selectedBeforeEditing: UUID?

  private func edit(_ profile: Profile?) {
    selectedBeforeEditing = store.selected?.id
    editing = profile
    showingEditor = true
  }
}

private struct DeleteProfileView: View {
  let store: ProfileStore
  let profile: Profile
  let count: Int
  let confirm: (ProfileDisposition?) throws -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var disposition: ProfileDisposition?
  @State private var errorMessage: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Delete “\(profile.name)”?").font(.title2.bold())
      if count > 0 {
        Text("\(count) measurements belong to this profile, including any in Trash.")
        Picker("Destination", selection: $disposition) {
          Text("Choose a destination…").tag(nil as ProfileDisposition?).disabled(true)
          ForEach(store.profiles.filter { $0.id != profile.id }, id: \.id) { other in
            Text("Move to \(other.name)").tag(Optional(ProfileDisposition.move(other.id)))
          }
          Text("Unassigned").tag(Optional(ProfileDisposition.move(nil)))
          Text("Move to Trash").tag(Optional(ProfileDisposition.trash))
        }
        Text(
          disposition == .trash
            ? "All readings will be unassigned in Trash. You can restore them later."
            : "Readings already in Trash will stay there.")
      }
      Text(
        "Deleting the profile is permanent and clears measurement Undo history. Saved monitor defaults for this profile will be removed."
      )
      .foregroundStyle(.secondary)
      if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Delete Profile", role: .destructive) {
          do {
            try confirm(disposition)
            dismiss()
          } catch { errorMessage = error.localizedDescription }
        }.disabled(count > 0 && disposition == nil)
      }
    }.fixedSize(horizontal: false, vertical: true).padding(24).frame(width: 440)
  }
}
