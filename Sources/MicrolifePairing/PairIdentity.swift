import CryptoKit
import Foundation
import Security

public enum PairIdentityError: Error, Equatable {
  case keychain(OSStatus)
  case invalidIdentity
  case expired
  case cryptography
}

/// A device-local signing identity. Removing it invalidates existing peer pins.
public struct PairIdentity {
  public let identity: SecIdentity
  public let pin: Data

  private static let lock = NSLock()

  public static func load(label: String) throws -> PairIdentity {
    lock.lock()
    defer { lock.unlock() }
    let name = "com.microlife.pairing." + label
    let certificate: SecCertificate
    if let key = try matchingKey(name) {
      guard let found = try matchingCertificate(key) else {
        throw PairIdentityError.invalidIdentity
      }
      certificate = found
    } else {
      certificate = try create(name: name)
    }
    let identity: SecIdentity
    #if os(macOS)
      var found: SecIdentity?
      let identityStatus = SecIdentityCreateWithCertificate(nil, certificate, &found)
      guard identityStatus == errSecSuccess, let found else {
        throw PairIdentityError.keychain(identityStatus)
      }
      identity = found
    #else
      let identitiesQuery: [String: Any] = [
        kSecClass as String: kSecClassIdentity,
        kSecReturnRef as String: true,
        kSecMatchLimit as String: kSecMatchLimitAll,
      ]
      var identities: CFTypeRef?
      let identityStatus = SecItemCopyMatching(identitiesQuery as CFDictionary, &identities)
      guard identityStatus == errSecSuccess, let list = identities as? [SecIdentity] else {
        throw PairIdentityError.keychain(identityStatus)
      }
      let matching = list.first { item in
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(item, &cert) == errSecSuccess, let cert else {
          return false
        }
        return (SecCertificateCopyData(cert) as Data)
          == (SecCertificateCopyData(certificate) as Data)
      }
      guard let matching else { throw PairIdentityError.invalidIdentity }
      identity = matching
    #endif
    guard isCurrent(certificate) else { throw PairIdentityError.expired }
    let pin = Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data))
    return PairIdentity(identity: identity, pin: pin)
  }

  /// Check the X.509 validity interval even when the certificate is used as a pin.
  public static func isCurrent(_ certificate: SecCertificate) -> Bool {
    if #available(macOS 15, iOS 18, *) {
      guard let start = SecCertificateCopyNotValidBeforeDate(certificate),
        let end = SecCertificateCopyNotValidAfterDate(certificate)
      else { return false }
      let now = Date()
      return (start as Date) <= now && now <= (end as Date)
    }
    return validityIsCurrent(in: Array(SecCertificateCopyData(certificate) as Data))
  }

  private static func validityIsCurrent(in data: [UInt8]) -> Bool {
    struct Reader {
      let bytes: [UInt8]
      var offset = 0
      mutating func read() -> (UInt8, [UInt8])? {
        guard offset + 2 <= bytes.count else { return nil }
        let tag = bytes[offset]
        let first = Int(bytes[offset + 1])
        offset += 2
        var length = first
        if first >= 128 {
          let count = first & 127
          guard (1...4).contains(count), offset + count <= bytes.count else { return nil }
          length = 0
          for _ in 0..<count {
            length = length * 256 + Int(bytes[offset])
            offset += 1
          }
        }
        guard length <= bytes.count - offset else { return nil }
        let value = Array(bytes[offset..<(offset + length)])
        offset += length
        return (tag, value)
      }
    }
    var root = Reader(bytes: data)
    guard let outer = root.read(), outer.0 == 0x30 else { return false }
    var cert = Reader(bytes: outer.1)
    guard let tbs = cert.read(), tbs.0 == 0x30 else { return false }
    var fields = Reader(bytes: tbs.1)
    guard var serial = fields.read() else { return false }
    if serial.0 == 0xa0 {
      guard let next = fields.read() else { return false }
      serial = next
    }
    guard serial.0 == 0x02, fields.read()?.0 == 0x30,
      fields.read()?.0 == 0x30, let validity = fields.read(), validity.0 == 0x30
    else { return false }
    var times = Reader(bytes: validity.1)
    func date(_ item: (UInt8, [UInt8])) -> Date? {
      let raw = String(decoding: item.1, as: UTF8.self)
      let full: String
      if item.0 == 0x17, raw.count == 13, let year = Int(raw.prefix(2)) {
        full = (year >= 50 ? "19" : "20") + raw
      } else if item.0 == 0x18, raw.count == 15 {
        full = raw
      } else {
        return nil
      }
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      formatter.dateFormat = "yyyyMMddHHmmss'Z'"
      formatter.isLenient = false
      guard let result = formatter.date(from: full), formatter.string(from: result) == full else {
        return nil
      }
      return result
    }
    guard let start = times.read(), let end = times.read(),
      let from = date(start), let until = date(end)
    else { return false }
    let now = Date()
    return from <= now && now <= until
  }

  public static func remove(label: String) throws {
    lock.lock()
    defer { lock.unlock() }
    let name = "com.microlife.pairing." + label
    guard let key = try matchingKey(name) else { return }
    if let cert = try matchingCertificate(key) {
      #if os(macOS)
        let query: [String: Any] = [
          kSecClass as String: kSecClassCertificate, kSecMatchItemList as String: [cert],
        ]
      #else
        let query: [String: Any] = [
          kSecClass as String: kSecClassCertificate, kSecValueRef as String: cert,
        ]
      #endif
      let status = SecItemDelete(query as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else {
        throw PairIdentityError.keychain(status)
      }
    }
    try deleteKey(key, name: name)
    guard try matchingKey(name) == nil else { throw PairIdentityError.invalidIdentity }
  }

  private static func matchingCertificate(_ key: SecKey) throws -> SecCertificate? {
    var error: Unmanaged<CFError>?
    guard let pub = SecKeyCopyPublicKey(key),
      let bytes = SecKeyCopyExternalRepresentation(pub, &error) as Data?
    else { throw PairIdentityError.cryptography }
    let query: [String: Any] = [
      kSecClass as String: kSecClassCertificate,
      kSecMatchSubjectContains as String: "Microlife local",
      kSecReturnRef as String: true, kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let certs = result as? [SecCertificate] else {
      throw PairIdentityError.keychain(status)
    }
    return certs.first { cert in
      guard let pub = SecCertificateCopyKey(cert),
        let candidate = SecKeyCopyExternalRepresentation(pub, &error) as Data?
      else { return false }
      return candidate == bytes
    }
  }

  private static func matchingKey(_ name: String) throws -> SecKey? {
    // The legacy macOS Keychain may ignore key search attributes. Match returned
    // attributes ourselves before deleting any key.
    var query: [String: Any] = [
      kSecClass as String: kSecClassKey,
      kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
      kSecReturnAttributes as String: true, kSecReturnRef as String: true,
      kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    #if os(macOS)
      query[kSecAttrLabel as String] = name
    #else
      query[kSecAttrApplicationTag as String] = Data(name.utf8)
    #endif
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let rows = result as? [[String: Any]] else {
      throw PairIdentityError.keychain(status)
    }
    let matching = rows.filter { row in
      #if os(macOS)
        return row[kSecAttrLabel as String] as? String == name
      #else
        return row[kSecAttrApplicationTag as String] as? Data == Data(name.utf8)
      #endif
    }
    guard matching.count <= 1 else { throw PairIdentityError.invalidIdentity }
    guard let result = matching.first?[kSecValueRef as String] else { return nil }
    guard CFGetTypeID(result as CFTypeRef) == SecKeyGetTypeID() else {
      throw PairIdentityError.invalidIdentity
    }
    return (result as! SecKey)
  }

  private static func deleteKey(_ key: SecKey, name: String) throws {
    #if os(macOS)
      let query: [String: Any] = [
        kSecClass as String: kSecClassKey, kSecMatchItemList as String: [key],
        kSecAttrLabel as String: name,
      ]
    #else
      let query: [String: Any] = [
        kSecClass as String: kSecClassKey,
        kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
        kSecAttrApplicationTag as String: Data(name.utf8),
      ]
    #endif
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw PairIdentityError.keychain(status)
    }
  }

  private static func create(name: String) throws -> SecCertificate {
    var privateAttributes: [String: Any] = [
      kSecAttrIsPermanent as String: true,
      kSecAttrIsExtractable as String: false,
      kSecAttrApplicationTag as String: Data(name.utf8),
      kSecAttrLabel as String: name,
    ]
    #if os(iOS)
      privateAttributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    #endif
    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecPrivateKeyAttrs as String: privateAttributes,
    ]
    var error: Unmanaged<CFError>?
    guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
      throw PairIdentityError.cryptography
    }
    do {
      guard let publicKey = SecKeyCopyPublicKey(key),
        let publicBytes = SecKeyCopyExternalRepresentation(publicKey, &error) as Data?
      else { throw PairIdentityError.cryptography }
      let bytes = try certificate(publicBytes: publicBytes, key: key)
      guard let cert = SecCertificateCreateWithData(nil, bytes as CFData) else {
        throw PairIdentityError.invalidIdentity
      }
      let add: [String: Any] = [
        kSecClass as String: kSecClassCertificate, kSecValueRef as String: cert,
        kSecAttrLabel as String: name,
      ]
      let status = SecItemAdd(add as CFDictionary, nil)
      guard status == errSecSuccess else { throw PairIdentityError.keychain(status) }
      return cert
    } catch {
      try? deleteKey(key, name: name)
      throw error
    }
  }

  // Minimal DER encoding for a self-signed P-256 X.509 certificate.
  private static func certificate(publicBytes: Data, key: SecKey) throws -> Data {
    func der(_ tag: UInt8, _ bytes: [UInt8]) -> [UInt8] {
      let n = bytes.count
      let length: [UInt8]
      if n < 128 {
        length = [UInt8(n)]
      } else if n < 256 {
        length = [0x81, UInt8(n)]
      } else {
        length = [0x82, UInt8(n >> 8), UInt8(n & 255)]
      }
      return [tag] + length + bytes
    }
    func seq(_ bytes: [UInt8]) -> [UInt8] { der(0x30, bytes) }
    let signatureAlgorithm: [UInt8] = [
      0x30, 0x0a, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02,
    ]
    let ecAlgorithm: [UInt8] = [
      0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
      0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07,
    ]
    guard publicBytes.count == 65, publicBytes.first == 4 else {
      throw PairIdentityError.cryptography
    }
    let commonName = der(
      0x31, seq([0x06, 0x03, 0x55, 0x04, 0x03] + der(0x0c, Array("Microlife local".utf8))))
    let name = seq(commonName)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyMMddHHmmss'Z'"
    let now = Date()
    let validFrom = formatter.string(from: now.addingTimeInterval(-300))
    let validTo = formatter.string(from: now.addingTimeInterval(10 * 365 * 86400))
    let validity = seq(der(0x17, Array(validFrom.utf8)) + der(0x17, Array(validTo.utf8)))
    var serial = UUID().uuid
    var serialBytes = withUnsafeBytes(of: &serial) { Array($0) }
    while serialBytes.count > 1 && serialBytes.first == 0 { serialBytes.removeFirst() }
    if let first = serialBytes.first, first & 0x80 != 0 { serialBytes.insert(0, at: 0) }
    let spki = seq(ecAlgorithm + der(0x03, [0] + Array(publicBytes)))
    let tbs = seq(
      der(0xa0, der(0x02, [2])) + der(0x02, serialBytes)
        + signatureAlgorithm + name + validity + name + spki)
    var error: Unmanaged<CFError>?
    guard
      let signature = SecKeyCreateSignature(
        key, .ecdsaSignatureMessageX962SHA256,
        Data(tbs) as CFData, &error) as Data?
    else { throw PairIdentityError.cryptography }
    return Data(seq(tbs + signatureAlgorithm + der(0x03, [0] + Array(signature))))
  }
}
