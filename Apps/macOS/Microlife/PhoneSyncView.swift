import MicrolifePairing
import SwiftUI

extension PairingController {
  /// The application owns this service. An individual sheet only manages consent.
  func startSharing(store: ProfileStore) {
    guard paired, !busy, let peer = try? peerID() else { return }
    serve(peer: peer) { cursor in
      guard let profile = try store.sharedProfile(peer: peer) else {
        throw SyncUnavailable.profileRequired
      }
      let preview = try store.deliveryPreview(peer: peer, profileID: profile)
      return try store.prepareDelivery(preview, peer: peer, cursor: cursor)
    } acknowledge: { receipt in
      try store.acknowledgeDelivery(peer: peer, receipt: receipt)
    }
  }
}

struct PhoneSyncView: View {
  let store: ProfileStore
  @EnvironmentObject private var connection: PairingController
  @State private var profileID: UUID?
  @State private var bound = false
  @State private var sharing = false
  @State private var preview: DeliveryPreview?
  @State private var failure: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if !connection.serving && !connection.busy {
        Button("Retry connection") { connection.startSharing(store: store) }
      }
      Picker("Profile", selection: $profileID) {
        Text("Choose a profile…").tag(nil as UUID?)
        ForEach(store.profiles, id: \.id) { profile in
          Text(profile.name).tag(Optional(profile.id))
        }
      }.disabled(bound)
      if let preview {
        GroupBox {
          VStack(spacing: 6) {
            LabeledContent("New readings", value: "\(preview.inserts)")
            LabeledContent("Updated readings", value: "\(preview.updates)")
            LabeledContent("Removals", value: "\(preview.removals)")
            LabeledContent("Last confirmed change", value: preview.lastSync?.formatted() ?? "Never")
            if let check = connection.lastCheck {
              LabeledContent("Last successful check", value: check.formatted())
            }
          }.padding(6)
        }
        if preview.retry {
          Text("Confirmation pending. Sync again to reconcile the saved readings.")
        }
        Text(
          sharing
            ? "You can close this window. Open Microlife on your iPhone to sync while the Mac app is running."
            : "Share this profile and future changes with the paired iPhone, including excluded and trashed readings."
        )
        .fixedSize(horizontal: false, vertical: true)
        Button(sharing ? "Pause Sharing" : "Enable Sync") { toggle() }
          .buttonStyle(.borderedProminent)
      }
      if let failure { Text(failure).foregroundStyle(.red) }
    }
    .onAppear { reload() }
    .onChange(of: profileID) { _, _ in reload() }
    .onChange(of: connection.status) { _, _ in reload() }
    .onChange(of: connection.lastCheck) { _, _ in reload() }
  }

  private func reload() {
    guard connection.paired else { return }
    do {
      let peer = try connection.peerID()
      let linked = try store.deliveryProfile(peer: peer)
      bound = linked != nil
      sharing = try store.sharedProfile(peer: peer) != nil
      if let linked {
        profileID = linked
      } else if profileID == nil, store.profiles.count == 1 {
        profileID = store.profiles.first?.id
      }
      preview = try profileID.map { try store.deliveryPreview(peer: peer, profileID: $0) }
      failure = nil
    } catch {
      preview = nil
      failure = "Cannot load the profile. Check your archive and pairing."
    }
  }

  private func toggle() {
    guard let profileID else { return }
    do {
      let peer = try connection.peerID()
      try store.setSharing(!sharing, peer: peer, profileID: profileID)
      if sharing || connection.serving {
        connection.stop()
      }
      connection.startSharing(store: store)
      reload()
    } catch { failure = "Could not save sharing preferences. Try again." }
  }
}
