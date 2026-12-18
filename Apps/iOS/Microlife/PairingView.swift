import AVFoundation
import MicrolifePairing
import SwiftUI
import UIKit

/// Pairing is initiated explicitly from Settings. Sample sessions never expose this screen.
struct PairingView: View {
  let store: PhoneStore
  @ObservedObject var pairing: PairingController
  let sync: () -> Void
  let refresh: () -> Void
  @State private var lastSync: Date?
  @State private var storedCount: Int?
  @State private var hasSyncedCopy = false
  @State private var confirmReset = false
  @State private var resetFailed = false
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL
  @State private var scanning = false
  @State private var cameraAlert: CameraAlert?
  @State private var confirmForget = false

  private var content: some View {
    List {
      if !pairing.paired {
        Section {
          VStack(alignment: .leading, spacing: 12) {
            Label("Connect your Mac", systemImage: "desktopcomputer")
              .font(.headline)
            Text("Open iPhone Sync in Microlife on your Mac and show the pairing code.")
            Text("Keep both devices on the same local network.")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
          .padding(.vertical, 4)
          Button {
            requestCamera()
          } label: {
            Label("Scan Mac QR code", systemImage: "qrcode.viewfinder")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .disabled(pairing.busy)
          if pairing.busy {
            ProgressView()
              .accessibilityLabel("Pairing in progress")
            Text(pairing.status).font(.footnote).foregroundStyle(.secondary)
          } else if pairing.status != "Ready to pair." {
            Text(pairing.status).font(.footnote).foregroundStyle(.secondary)
          }
        } header: {
          Text("Pairing")
        } footer: {
          Text(
            "After scanning, compare the fingerprints on both devices before approving on the Mac.")
        }
      } else {
        Section {
          Label("Paired with Mac", systemImage: "checkmark.shield.fill")
            .foregroundStyle(.green)
          if let storedCount {
            LabeledContent("Stored readings", value: "\(storedCount)")
          }
          if let checked = pairing.lastCheck {
            LabeledContent("Last checked") {
              Text(checked, format: .dateTime.year().month().day().hour().minute())
            }
          }
          if let lastSync {
            LabeledContent("Last saved change") {
              Text(lastSync, format: .dateTime.year().month().day().hour().minute())
            }
          }
          Button(action: sync) {
            Label("Sync now", systemImage: "arrow.down.circle")
          }
          .disabled(pairing.busy)
          if pairing.busy {
            ProgressView()
              .accessibilityLabel("Sync in progress")
          }
          if pairing.needsProfile {
            Text("On your Mac, open iPhone Sync and enable sharing for a profile.")
              .font(.footnote).foregroundStyle(.secondary)
          } else if pairing.busy || pairing.status != "Paired with Mac." {
            Text(pairing.status).font(.footnote).foregroundStyle(.secondary)
          }
        } header: {
          Text("Measurement sync")
        } footer: {
          Text(
            "Readings sync when you open the app while your Mac is available on the same network.")
        }
        Section {
          Button("Test connection") { pairing.reconnect() }
            .disabled(pairing.busy)
          Button("Forget Mac", role: .destructive) {
            confirmForget = true
          }
          .disabled(pairing.busy)
        } footer: {
          Text("Forgetting the Mac keeps readings already saved on this iPhone.")
        }
      }
      if let fingerprint = pairing.fingerprint {
        Section("Verify pairing") {
          VStack(alignment: .leading, spacing: 6) {
            Text("This iPhone’s fingerprint").font(.headline)
            Text(fingerprint)
              .font(.system(.footnote, design: .monospaced))
              .textSelection(.enabled)
          }
          Text("Compare this fingerprint with the one shown on the Mac before approving.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      if pairing.busy {
        Section {
          Button("Cancel", role: .cancel) { pairing.stop() }
        }
      }
      if hasSyncedCopy && !pairing.paired {
        Section {
          Button("Remove local synced copy", role: .destructive) { confirmReset = true }
            .disabled(!pairing.canResetArchive)
        } footer: {
          Text(
            "First forget this iPhone on your Mac. Removing the copy deletes readings and sync history on this iPhone only. Your Mac archive stays unchanged."
          )
        }
      }
    }
  }

  var body: some View {
    content.navigationTitle(pairing.paired ? "Mac connection" : "Pair with Mac")
      .onAppear {
        if !pairing.paired { pairing.refresh() }
        lastSync = try? store.lastSync()
        storedCount = try? store.load().count
        hasSyncedCopy = (try? store.hasSyncedCopy()) == true
      }
      .onChange(of: pairing.busy) { _, busy in
        if !busy {
          lastSync = try? store.lastSync()
          storedCount = try? store.load().count
          hasSyncedCopy = (try? store.hasSyncedCopy()) == true
        }
      }
      .onDisappear {
        scanning = false
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == ScenePhase.background {
          scanning = false
          pairing.stop()
        }
      }
      .sheet(isPresented: $scanning) {
        NavigationStack {
          QRScanner { result in
            scanning = false
            switch result {
            case .success(let code): pairing.join(code)
            case .failure: cameraAlert = .unavailable
            }
          }
          .ignoresSafeArea(edges: .bottom)
          .navigationTitle("Scan Mac QR code")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Cancel") { scanning = false }
            }
          }
        }
      }
      .alert(item: $cameraAlert) { alert in
        switch alert {
        case .denied:
          Alert(
            title: Text("Camera access required"),
            message: Text("Allow camera access in Settings to scan the Mac’s pairing code."),
            primaryButton: .default(Text("Open Settings")) {
              if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            },
            secondaryButton: .cancel())
        case .unavailable:
          Alert(
            title: Text("Camera unavailable"),
            message: Text("A camera capable of scanning QR codes is required."),
            dismissButton: .default(Text("OK")))
        }
      }
      .confirmationDialog(
        "Remove local synced copy?", isPresented: $confirmReset, titleVisibility: .visible
      ) {
        Button("Remove local copy", role: .destructive) {
          guard pairing.canResetArchive else { return }
          do {
            try store.resetSyncedCopy()
            hasSyncedCopy = false
            lastSync = nil
            storedCount = 0
            refresh()
          } catch { resetFailed = true }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "Forget this iPhone on the Mac too. This deletes only the local synced copy and its sync history. The Mac archive stays unchanged."
        )
      }
      .alert("Couldn’t remove the local copy", isPresented: $resetFailed) {
        Button("OK", role: .cancel) {}
      } message: {
        Text("Check available storage and try again.")
      }
      .confirmationDialog(
        "Forget this Mac?", isPresented: $confirmForget, titleVisibility: .visible
      ) {
        Button("Forget Mac", role: .destructive) {
          pairing.forget()
          if !pairing.paired { pairing.refresh() }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("You will need to pair again to reconnect. Your local readings are kept.")
      }
  }

  private func requestCamera() {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      scanning = true
    case .notDetermined:
      Task { @MainActor in
        if await AVCaptureDevice.requestAccess(for: .video) {
          scanning = true
        } else {
          cameraAlert = .denied
        }
      }
    case .denied, .restricted:
      cameraAlert = .denied
    @unknown default:
      cameraAlert = .unavailable
    }
  }

  private enum CameraAlert: String, Identifiable {
    case denied, unavailable
    var id: String { rawValue }
  }
}

private struct QRScanner: UIViewControllerRepresentable {
  let completion: (Result<String, Error>) -> Void

  func makeUIViewController(context: Context) -> ScannerViewController {
    ScannerViewController(completion: completion)
  }

  func updateUIViewController(_ controller: ScannerViewController, context: Context) {}

  static func dismantleUIViewController(_ controller: ScannerViewController, coordinator: ()) {
    controller.stop()
  }
}

private final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate
{
  private let session = AVCaptureSession()
  private let sessionQueue = DispatchQueue(label: "MicrolifePhone.QRScanner")
  private let completion: (Result<String, Error>) -> Void
  private var preview: AVCaptureVideoPreviewLayer?
  private var completed = false

  init(completion: @escaping (Result<String, Error>) -> Void) {
    self.completion = completion
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    view.accessibilityLabel = "Camera preview. Position the Mac’s QR code in view."
    do {
      guard let device = AVCaptureDevice.default(for: .video) else {
        throw ScannerError.unavailable
      }
      let input = try AVCaptureDeviceInput(device: device)
      let output = AVCaptureMetadataOutput()
      session.beginConfiguration()
      guard session.canAddInput(input), session.canAddOutput(output) else {
        session.commitConfiguration()
        throw ScannerError.unavailable
      }
      session.addInput(input)
      session.addOutput(output)
      guard output.availableMetadataObjectTypes.contains(.qr) else {
        session.commitConfiguration()
        throw ScannerError.unavailable
      }
      output.setMetadataObjectsDelegate(self, queue: .main)
      output.metadataObjectTypes = [.qr]
      session.commitConfiguration()
      let layer = AVCaptureVideoPreviewLayer(session: session)
      layer.videoGravity = .resizeAspectFill
      view.layer.addSublayer(layer)
      preview = layer
      let session = session
      sessionQueue.async { session.startRunning() }
    } catch {
      DispatchQueue.main.async { [weak self] in self?.finish(.failure(error)) }
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    preview?.frame = view.bounds
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,
      code.utf8.count <= 4096
    else { return }
    finish(.success(code))
  }

  private func finish(_ result: Result<String, Error>) {
    guard !completed else { return }
    completed = true
    stop()
    completion(result)
  }

  func stop() {
    let session = session
    sessionQueue.async {
      if session.isRunning { session.stopRunning() }
    }
  }

  private enum ScannerError: Error {
    case unavailable
  }
}
