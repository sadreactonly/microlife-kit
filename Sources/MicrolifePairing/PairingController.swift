import Combine
import CryptoKit
import Foundation
import MicrolifeSync
import Network

/// Enrollment, individual phone requests and an optional app-lifetime paired Mac service.
@MainActor
public final class PairingController: ObservableObject {
  @Published public private(set) var status = "Ready to pair."
  @Published public private(set) var fingerprint: String?
  @Published public private(set) var paired = false
  @Published public private(set) var busy = false
  @Published public private(set) var qr: String?
  @Published public private(set) var pending = false

  @Published public private(set) var needsProfile = false
  @Published public private(set) var serving = false
  @Published public private(set) var lastCheck: Date?
  public var onPaired: (@MainActor () -> Void)?
  public enum SyncUnavailable: Error { case profileRequired }

  private var persistent = false
  private let store: PeerStore
  private let loopback: Bool
  private var browser: NWBrowser?
  private var listener: NWListener?
  private var connection: NWConnection?
  private var invitation: Invitation?
  private var candidate: Data?
  private var local = Data()
  private var trusted: Data?
  private var deadline: Task<Void, Never>?
  private var delivery: Delivery?
  private var exchanging = false
  private var attempts = 0
  private var generation = UUID()
  var port: NWEndpoint.Port? {
    guard let port = listener?.port, port.rawValue > 0 else { return nil }
    return port
  }

  public convenience init() {
    self.init(label: "app-v1", loopback: false)
  }
  init(label: String, loopback: Bool) {
    store = PeerStore(label: label)
    self.loopback = loopback
  }

  /// Confirm the trust record really is absent before offering a local archive reset.
  public var canResetArchive: Bool {
    guard !busy, !paired else { return false }
    do { return try store.read() == nil } catch { return false }
  }

  public func refresh() {
    guard !busy else { return }
    do {
      paired = try store.read() != nil
      status = paired ? "Paired with Mac." : "Ready to pair."
    } catch { status = "Unable to read pairing information. Unlock your device and try again." }
  }

  public func stop() {
    generation = UUID()
    persistent = false
    serving = false
    needsProfile = false
    delivery = nil
    exchanging = false
    deadline?.cancel()
    deadline = nil
    browser?.cancel()
    browser = nil
    listener?.cancel()
    listener = nil
    connection?.cancel()
    connection = nil
    qr = nil
    invitation = nil
    candidate = nil
    trusted = nil
    pending = false
    fingerprint = nil
    busy = false
    status = paired ? "Paired. Connection closed." : "Pairing stopped."
  }

  public func forget() {
    stop()
    do {
      try store.remove()
      lastCheck = nil
      paired = false
      try PairIdentity.remove(label: store.label)
      status = "Pairing removed. Forget this device on the other end as well."
    } catch { status = "Could not finish removing pairing information. Unlock and retry." }
  }

  private func endRequest() {
    guard persistent, serving else {
      stop()
      return
    }
    deadline?.cancel()
    deadline = nil
    let previous = connection
    connection = nil
    exchanging = false
    previous?.cancel()
  }

  private func fail(
    _ message: String = "Connection failed. Check network access, pairing and the other device."
  ) {
    endRequest()
    status = message
  }

  private func start() throws -> PairIdentity {
    stop()
    let pins = try store.read()
    paired = pins != nil
    let identity = try PairIdentity.load(label: store.label)
    local = identity.pin
    if let pins {
      guard pins.prefix(32) == local else { throw PairFailure.invalid }
      trusted = Data(pins.suffix(32))
    }
    busy = true
    attempts = 0
    return identity
  }

  private func timeout(_ seconds: Int) {
    deadline?.cancel()
    deadline = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
      guard !Task.isCancelled else { return }
      guard let self else { return }
      if self.browser != nil {
        self.fail(
          "Mac not found. Check Local Network permission, Wi-Fi and that the Mac is listening.")
      } else {
        self.fail("Connection timed out. Start again with both devices on the same network.")
      }
    }
  }

  public func host() { listen(nil) }

  private func listen(_ mode: Delivery?, continuous: Bool = false) {
    guard !busy else { return }
    do {
      let identity = try start()
      if let mode {
        guard case .sender(let peer, _, _) = mode, trusted != nil, try peerID() == peer else {
          throw PairFailure.invalid
        }
        delivery = mode
        persistent = continuous
      }
      let parameters = try PairTLS.parameters(
        identity: identity, expected: trusted, enrollingServer: !paired)
      if loopback { parameters.requiredInterfaceType = .loopback }
      let server = try NWListener(using: parameters)
      listener = server
      if !loopback {
        server.service = NWListener.Service(name: PairTLS.name(local), type: PairTLS.service)
      }
      status = "Starting local listener…"
      timeout(15)
      server.stateUpdateHandler = { [weak self, weak server] state in
        Task { @MainActor in
          guard let self, let server, self.listener === server else { return }
          switch state {
          case .ready:
            guard self.invitation == nil && !self.pending else { return }
            if self.persistent {
              self.serving = true
              self.deadline?.cancel()
              self.deadline = nil
              self.status = "Ready for iPhone sync."
              return
            }
            if self.paired {
              self.status =
                self.delivery == nil
                ? "Listening for the paired iPhone."
                : "On the paired iPhone, open Settings → Pair with Mac and tap Sync now."
            } else {
              do {
                let invite = try Invitation(mac: self.local)
                self.invitation = invite
                self.qr = try invite.code()
                self.status = "Scan and approve within two minutes."
              } catch {
                self.fail()
                return
              }
            }
            self.timeout(120)
          case .failed:
            self.stop()
            self.status = "Local network unavailable. Check access and retry."
          default: break
          }
        }
      }
      server.newConnectionHandler = { [weak self, weak server] client in
        Task { @MainActor in
          guard let self, let server, self.listener === server, self.connection == nil,
            self.paired || self.invitation != nil
          else {
            client.cancel()
            return
          }
          self.watch(client, hosting: true)
        }
      }
      server.start(queue: .main)
    } catch {
      if let failure = error as? PairIdentityError {
        fail("Local identity unavailable (\(failure)). Check Keychain access.")
      } else if let failure = error as? NWError {
        fail("Local listener unavailable (\(failure.localizedDescription)). Check network access.")
      } else {
        fail("Pairing information unavailable. Check Keychain access.")
      }
    }
  }

  public func join(_ qr: String) { connect(code: qr, port: nil) }
  public func reconnect() { connect(code: nil, port: nil) }

  func connect(code: String?, port: NWEndpoint.Port?) {
    dial(code: code, port: port, mode: nil)
  }

  private func dial(code: String?, port: NWEndpoint.Port?, mode: Delivery?) {
    guard !busy else { return }
    do {
      let invite = try code.map { try Invitation.scan($0) }
      let identity = try start()
      guard paired == (invite == nil), let pin = invite?.mac ?? trusted else {
        throw PairFailure.invalid
      }
      invitation = invite
      delivery = mode
      let current = generation
      let parameters = try PairTLS.parameters(identity: identity, expected: pin) { [weak self] in
        Task { @MainActor in
          guard let self, self.generation == current else { return }
          self.fail("The Mac identity could not be verified. Check the pairing on both devices.")
        }
      }
      if loopback, let port {
        timeout(20)
        watch(NWConnection(host: "127.0.0.1", port: port, using: parameters), hosting: false)
      } else {
        discover(pin: pin, parameters: parameters)
      }
    } catch { fail("Cannot connect. Check the code, device clocks and saved pairing.") }
  }

  // Browse first to trigger the LAN permission prompt and use the resolved interface.
  private func discover(pin: Data, parameters: NWParameters) {
    let name = PairTLS.name(pin)
    let search = NWBrowser(for: .bonjour(type: PairTLS.service, domain: "local."), using: .tcp)
    browser = search
    status = "Looking for the Mac on your local network…"
    timeout(30)
    search.stateUpdateHandler = { [weak self, weak search] state in
      Task { @MainActor in
        guard let self, let search, self.browser === search else { return }
        switch state {
        case .failed, .waiting:
          self.status =
            "Allow Microlife in Settings → Privacy & Security → Local Network and check Wi-Fi."
        default: break
        }
      }
    }
    search.browseResultsChangedHandler = { [weak self, weak search] results, _ in
      guard
        let endpoint = results.first(where: {
          guard case .service(let instance, _, _, _) = $0.endpoint else { return false }
          return instance.caseInsensitiveCompare(name) == .orderedSame
        })?.endpoint
      else { return }
      Task { @MainActor in
        guard let self, let search, self.browser === search else { return }
        search.cancel()
        self.browser = nil
        self.status = "Verifying the Mac…"
        self.timeout(20)
        self.watch(NWConnection(to: endpoint, using: parameters), hosting: false)
      }
    }
    search.start(queue: .main)
  }

  private func watch(_ client: NWConnection, hosting: Bool) {
    connection = client
    client.stateUpdateHandler = { [weak self, weak client] state in
      Task { @MainActor in
        guard let self, let client, self.connection === client else { return }
        switch state {
        case .ready:
          guard let peer = PairTLS.peer(client), self.trusted == nil || self.trusted == peer else {
            self.fail()
            return
          }
          if hosting {
            self.receiveRequest(client, peer: peer)
          } else {
            self.request(client, peer: peer)
          }
        case .failed, .cancelled, .waiting(.tls): self.fail()
        default: break
        }
      }
    }
    client.start(queue: .main)
    if hosting {
      Task { [weak self, weak client] in
        try? await Task.sleep(for: .seconds(12))
        guard let self, let client, self.connection === client, !self.pending, !self.exchanging
        else { return }
        self.fail()
      }
    }
  }

  private func request(_ client: NWConnection, peer: Data) {
    guard (invitation?.mac ?? trusted) == peer else {
      fail()
      return
    }
    if case .receiver(let cursor, _) = delivery {
      do {
        let peerID = try verifiedPair()
        let receipt = try cursor(peerID)
        let bytes = try receipt.map { try JSONEncoder().encode($0) } ?? Data()
        exchanging = true
        status = "Checking for changes…"
        send(client, Data([3]) + local + SyncFrame.encode(bytes)) { controller, client in
          controller.receiveBatch(client, peerID: peerID)
        }
      } catch { fail("Cannot sync this archive. Check the linked Mac and profile.") }
      return
    }
    let message: Data
    if let invite = invitation {
      guard invite.valid(at: Date()) else {
        fail()
        return
      }
      fingerprint = local.fingerprintText
      status = "Compare the fingerprint and approve on the Mac."
      message = Data([1]) + invite.proof(phone: local)
      timeout(120)
    } else {
      message = Data([2]) + local
    }
    client.send(
      content: message,
      completion: .contentProcessed { [weak self, weak client] error in
        Task { @MainActor in
          guard let self, let client, self.connection === client else { return }
          guard error == nil else {
            self.fail()
            return
          }
          self.receive(client, count: 1) { controller, data in
            guard data == Data([1]) else {
              controller.fail()
              return
            }
            if !controller.paired {
              do { try controller.store.save(local: controller.local, remote: peer) } catch {
                controller.fail("Could not save pairing. Forget this iPhone on the Mac and retry.")
                return
              }
              controller.paired = true
            }
            controller.stop()
            controller.status = "Secure connection verified."
          }
        }
      })
  }

  private func receive(
    _ client: NWConnection, count: Int,
    action: @escaping @MainActor (PairingController, Data) -> Void
  ) {
    client.receive(minimumIncompleteLength: count, maximumLength: count) {
      [weak self, weak client] bytes, _, _, error in
      Task { @MainActor in
        guard let self, let client, self.connection === client else { return }
        guard error == nil, let bytes, bytes.count == count else {
          self.fail()
          return
        }
        action(self, bytes)
      }
    }
  }

  private func receiveRequest(_ client: NWConnection, peer: Data) {
    receive(client, count: 33) { [weak client] controller, bytes in
      guard let client else { return }
      if controller.paired {
        if controller.persistent, bytes == Data([2]) + peer, (try? controller.verifiedPair()) != nil
        {
          controller.confirm(client)
          return
        }
        if case .sender(let id, _, _) = controller.delivery {
          guard bytes == Data([3]) + peer, (try? controller.verifiedPair()) == id else {
            controller.fail("Use Sync now on the paired iPhone.")
            return
          }
          controller.exchanging = true
          controller.timeout(30)
          controller.receiveCursor(client)
          return
        }
        guard bytes == Data([2]) + peer && controller.trusted == peer else {
          controller.fail()
          return
        }
        controller.confirm(client)
        return
      }
      guard bytes.first == 1, let invite = controller.invitation,
        invite.accepts(Data(bytes.dropFirst()), phone: peer)
      else {
        controller.attempts += 1
        if controller.attempts >= 3 {
          controller.fail("Too many failed attempts. Generate a new code.")
        } else {
          controller.connection = nil
          client.cancel()
        }
        return
      }
      controller.qr = nil
      controller.candidate = peer
      controller.fingerprint = peer.fingerprintText
      controller.pending = true
      controller.status = "Verify this iPhone before approving."
      // No further bytes are allowed while the confirmation sheet is open.
      client.receive(minimumIncompleteLength: 1, maximumLength: 1) {
        [weak controller, weak client] _, _, _, _ in
        Task { @MainActor in
          guard let controller, let client, controller.connection === client, controller.pending
          else { return }
          controller.fail("The iPhone disconnected. Start a new pairing.")
        }
      }
    }
  }

  public func approve() {
    guard pending, let client = connection, let peer = candidate,
      let invite = invitation, invite.valid(at: Date()), PairTLS.peer(client) == peer
    else {
      fail("Pairing expired. Start again.")
      return
    }
    pending = false
    invitation = nil
    do { try store.save(local: local, remote: peer) } catch {
      fail("Could not save the iPhone identity.")
      return
    }
    paired = true
    confirm(client)
  }

  private func confirm(_ client: NWConnection) {
    if !persistent {
      listener?.cancel()
      listener = nil
    }
    client.send(
      content: Data([1]), contentContext: .finalMessage, isComplete: true,
      completion: .contentProcessed { [weak self, weak client] error in
        Task { @MainActor in
          guard let self, let client, self.connection === client else { return }
          let enrolled = !self.persistent && self.candidate != nil
          self.endRequest()
          self.status =
            error == nil
            ? "Secure connection verified."
            : "Connection interrupted. Check pairing on both devices."
          if enrolled { self.onPaired?() }
        }
      })
  }
}

enum SyncFrame {
  static let maximum = 4 * 1024 * 1024

  static func encode(_ data: Data) -> Data {
    var length = UInt32(data.count).bigEndian
    return withUnsafeBytes(of: &length) { Data($0) } + data
  }

  static func length(_ bytes: Data, limit: Int) throws -> Int {
    guard bytes.count == 4 else { throw PairFailure.invalid }
    let size = bytes.reduce(0) { $0 * 256 + Int($1) }
    guard size <= limit else { throw PairFailure.invalid }
    return size
  }

  static func receipt(_ data: Data) throws -> SyncReceipt {
    let value = try JSONDecoder().decode(SyncReceipt.self, from: data)
    guard value.digest.count == 32, value.revision > 0 else { throw PairFailure.invalid }
    return value
  }
}

extension PairingController {
  private enum Delivery {
    case sender(
      Data, @MainActor (SyncReceipt?) throws -> Data?, @MainActor (SyncReceipt) throws -> Void)
    case receiver(
      @MainActor (Data) throws -> SyncReceipt?, @MainActor (Data, Data) throws -> SyncReceipt)
  }

  /// Scope the local journal to both certificates, independently of names and IP addresses.
  public func peerID() throws -> Data {
    guard let pins = try store.read() else { throw PairFailure.invalid }
    return Data(SHA256.hash(data: pins))
  }

  private func verifiedPair() throws -> Data {
    guard let trusted, try store.read() == local + trusted else { throw PairFailure.invalid }
    return Data(SHA256.hash(data: local + trusted))
  }

  /// Keep accepting fresh mutually authenticated requests until explicitly stopped.
  public func serve(
    peer: Data, prepare: @escaping @MainActor (SyncReceipt?) throws -> Data?,
    acknowledge: @escaping @MainActor (SyncReceipt) throws -> Void
  ) {
    listen(.sender(peer, prepare, acknowledge), continuous: true)
  }

  public func hostSync(
    peer: Data, prepare: @escaping @MainActor (SyncReceipt?) throws -> Data?,
    acknowledge: @escaping @MainActor (SyncReceipt) throws -> Void
  ) {
    listen(.sender(peer, prepare, acknowledge))
  }

  public func syncPhone(
    cursor: @escaping @MainActor (Data) throws -> SyncReceipt?,
    apply: @escaping @MainActor (Data, Data) throws -> SyncReceipt
  ) {
    syncPhone(port: nil, cursor: cursor, apply: apply)
  }

  func syncPhone(
    port: NWEndpoint.Port?, cursor: @escaping @MainActor (Data) throws -> SyncReceipt?,
    apply: @escaping @MainActor (Data, Data) throws -> SyncReceipt
  ) {
    dial(code: nil, port: port, mode: .receiver(cursor, apply))
  }

  private func send(
    _ client: NWConnection, _ data: Data,
    then action: @escaping @MainActor (PairingController, NWConnection) -> Void
  ) {
    client.send(
      content: data,
      completion: .contentProcessed { [weak self, weak client] error in
        Task { @MainActor in
          guard let self, let client, self.connection === client else { return }
          guard error == nil else {
            self.fail()
            return
          }
          action(self, client)
        }
      })
  }

  private func frame(
    _ client: NWConnection, limit: Int,
    action: @escaping @MainActor (PairingController, NWConnection, Data) -> Void
  ) {
    receive(client, count: 4) { controller, header in
      guard let connection = controller.connection,
        let length = try? SyncFrame.length(header, limit: limit)
      else {
        controller.fail()
        return
      }
      if length == 0 {
        action(controller, connection, Data())
        return
      }
      controller.receive(connection, count: length) { controller, bytes in
        guard let connection = controller.connection else { return }
        action(controller, connection, bytes)
      }
    }
  }

  private func receiveCursor(_ client: NWConnection) {
    frame(client, limit: 512) { controller, client, bytes in
      do {
        guard case .sender(let id, let prepare, _) = controller.delivery,
          try controller.verifiedPair() == id
        else { throw PairFailure.invalid }
        let cursor = bytes.isEmpty ? nil : try SyncFrame.receipt(bytes)
        let payload = try prepare(cursor) ?? Data()
        guard payload.count <= SyncFrame.maximum else { throw PairFailure.invalid }
        controller.status = "Waiting for iPhone confirmation…"
        controller.send(client, SyncFrame.encode(payload)) { controller, client in
          if payload.isEmpty {
            controller.finishSync(changed: false)
            return
          }
          controller.frame(client, limit: 512) { controller, client, bytes in
            do {
              guard case .sender(let id, _, let acknowledge) = controller.delivery,
                try controller.verifiedPair() == id
              else { throw PairFailure.invalid }
              let receipt = try SyncFrame.receipt(bytes)
              guard receipt.digest == Data(SHA256.hash(data: payload)) else {
                throw PairFailure.invalid
              }
              try acknowledge(receipt)
              controller.send(client, Data([1])) { controller, _ in
                controller.finishSync(changed: true)
              }
            } catch { controller.fail("Save confirmation failed. Review and retry sync.") }
          }
        }
      } catch SyncUnavailable.profileRequired {
        // A single zero byte cannot be a transfer JSON document.
        controller.send(client, SyncFrame.encode(Data([0]))) { controller, _ in
          controller.endRequest()
          controller.status = "Choose a profile on this Mac to enable sync."
        }
      } catch {
        controller.fail("The archive or sync history changed. Review the profile and try again.")
      }
    }
  }

  private func receiveBatch(_ client: NWConnection, peerID: Data) {
    frame(client, limit: SyncFrame.maximum) { controller, client, payload in
      do {
        guard case .receiver(_, let apply) = controller.delivery,
          try controller.verifiedPair() == peerID
        else { throw PairFailure.invalid }
        if payload.isEmpty {
          controller.finishSync(changed: false)
          return
        }
        if payload == Data([0]) {
          controller.stop()
          controller.needsProfile = true
          controller.status = "On your Mac, open iPhone Sync and enable sharing for one profile."
          return
        }
        let receipt = try apply(payload, peerID)
        let encoded = try JSONEncoder().encode(receipt)
        controller.send(client, SyncFrame.encode(encoded)) { controller, client in
          controller.receive(client, count: 1) { controller, bytes in
            guard bytes == Data([1]) else {
              controller.fail()
              return
            }
            controller.finishSync(changed: true)
          }
        }
      } catch {
        controller.fail("Could not save changes. Check storage and the linked profile, then retry.")
      }
    }
  }

  private func finishSync(changed: Bool) {
    endRequest()
    lastCheck = Date()
    status = changed ? "Sync complete." : "Already up to date."
  }
}
