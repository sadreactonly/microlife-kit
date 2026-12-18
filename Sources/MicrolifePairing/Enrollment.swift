import CryptoKit
import Foundation
import Security

enum PairFailure: Error { case invalid, storage, expired }

struct Invitation: Codable {
  let version: Int
  let session: UUID
  let secret: Data
  let mac: Data
  let expires: Int64

  init(mac: Data, now: Date = Date()) throws {
    guard mac.count == 32 else { throw PairFailure.invalid }
    version = 1
    session = UUID()
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw PairFailure.storage
    }
    secret = Data(bytes)
    self.mac = mac
    expires = Int64(now.timeIntervalSince1970) + 120
  }

  func valid(at now: Date) -> Bool {
    let second = Int64(now.timeIntervalSince1970)
    return version == 1 && mac.count == 32 && secret.count == 32
      && expires > second && expires <= second + 120
  }

  func code() throws -> String { String(decoding: try JSONEncoder().encode(self), as: UTF8.self) }

  static func scan(_ text: String, now: Date = Date()) throws -> Self {
    guard text.utf8.count <= 512,
      let item = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)),
      item.valid(at: now)
    else { throw PairFailure.invalid }
    return item
  }

  // Bind the proof to the actual client certificate. Never transmit the QR secret.
  private var challenge: Data { Data(("mlkit-pair-v1/" + session.uuidString).utf8) }
  func proof(phone: Data) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: challenge + phone, using: SymmetricKey(data: secret)))
  }
  func accepts(_ proof: Data, phone: Data, now: Date = Date()) -> Bool {
    valid(at: now) && phone.count == 32
      && HMAC<SHA256>.isValidAuthenticationCode(
        proof, authenticating: challenge + phone, using: SymmetricKey(data: secret))
  }
}

extension Data {
  var fingerprintText: String {
    map { String(format: "%02X", $0) }.enumerated().map {
      ($0.offset > 0 && $0.offset % 4 == 0 ? " " : "") + $0.element
    }.joined()
  }
}

/// Save only public pins. The TLS private key has its own Keychain item.
struct PeerStore {
  let label: String
  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "microlife.pair.v1", kSecAttrAccount as String: label,
      kSecAttrSynchronizable as String: false,
    ]
  }
  func read() throws -> Data? {
    var q = query
    q[kSecReturnData as String] = true
    var value: CFTypeRef?
    let result = SecItemCopyMatching(q as CFDictionary, &value)
    if result == errSecItemNotFound { return nil }
    guard result == errSecSuccess, let pins = value as? Data, pins.count == 64 else {
      throw PairFailure.storage
    }
    return pins
  }
  func save(local: Data, remote: Data) throws {
    guard local.count == 32, remote.count == 32 else { throw PairFailure.invalid }
    var q = query
    q[kSecValueData as String] = local + remote
    #if os(iOS)
      q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    #endif
    guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw PairFailure.storage }
  }
  func remove() throws {
    let result = SecItemDelete(query as CFDictionary)
    guard result == errSecSuccess || result == errSecItemNotFound else { throw PairFailure.storage }
  }
}
