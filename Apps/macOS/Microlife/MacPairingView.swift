import AppKit
import MicrolifePairing
import SwiftUI

struct MacPairingView: View {
  @Environment(\.dismiss) private var dismiss
  let store: ProfileStore
  @EnvironmentObject private var controller: PairingController
  @State private var confirmingForget = false
  @State private var verified = false

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label(
        controller.paired ? "Paired iPhone" : "iPhone pairing",
        systemImage: "iphone.radiowaves.left.and.right"
      )
      .font(.title2.bold())
      Text(controller.status)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      if controller.paired { PhoneSyncView(store: store) }

      if let code = controller.qr, let image = PairingQR.image(for: code) {
        HStack(alignment: .center, spacing: 18) {
          Image(nsImage: image)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .frame(width: 220, height: 220)
            .padding(12)
            .background(.white)
            .accessibilityLabel("Pairing QR code")
          Text(
            "Scan this code in the iPhone app. Keep it private and compare the fingerprint before approving."
          )
          .font(.callout)
          .foregroundStyle(.secondary)
        }
      }

      if let fingerprint = controller.fingerprint {
        VStack(alignment: .leading, spacing: 4) {
          Text(controller.pending ? "Compare with the iPhone" : "Paired device fingerprint")
            .font(.headline)
          Text(fingerprint)
            .font(.system(.body, design: .monospaced))
            .textSelection(.enabled)
        }
      }

      if controller.pending {
        Text("Approve only if the fingerprint matches the one shown on your iPhone.")
          .font(.callout)
        Toggle("The fingerprints match", isOn: $verified)
        Button("Approve iPhone") { controller.approve() }
          .buttonStyle(.borderedProminent)
          .disabled(!verified)
      }

      HStack {
        if !controller.paired && !controller.busy && !controller.pending {
          Button("Show Pairing QR") {
            controller.host()
          }
          .buttonStyle(.borderedProminent)
        }
        if !controller.paired && controller.busy {
          Button("Cancel Pairing") { controller.stop() }
        }
        if controller.paired {
          Button("Forget iPhone", role: .destructive) { confirmingForget = true }
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(24)
    .frame(width: 460)
    .onChange(of: controller.pending) { _, _ in verified = false }
    .onChange(of: controller.fingerprint) { _, _ in verified = false }
    .onAppear {
      controller.refresh()
      controller.startSharing(store: store)
    }
    .onDisappear { if !controller.paired { controller.stop() } }
    .confirmationDialog("Forget this iPhone?", isPresented: $confirmingForget) {
      Button("Forget iPhone", role: .destructive) { controller.forget() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The iPhone will need to pair again. Existing copies of readings remain on the iPhone.")
    }
  }
}
