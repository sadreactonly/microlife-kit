import CryptoKit
import Foundation
import Network
import Security

enum PairTLS {
  static let service = "_mlkit-pair._tcp"
  static func name(_ pin: Data) -> String {
    "ml-" + pin.prefix(16).map { String(format: "%02x", $0) }.joined()
  }

  static func parameters(
    identity: PairIdentity, expected: Data?, enrollingServer: Bool = false,
    onRejection: @escaping @Sendable () -> Void = {}
  )
    throws -> NWParameters
  {
    guard expected?.count == 32 || enrollingServer,
      let local = sec_identity_create(identity.identity)
    else {
      throw PairFailure.invalid
    }
    let tls = NWProtocolTLS.Options()
    let options = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
    sec_protocol_options_set_tls_resumption_enabled(options, false)
    sec_protocol_options_set_local_identity(options, local)
    sec_protocol_options_set_peer_authentication_required(options, true)
    sec_protocol_options_set_verify_block(
      options,
      { _, trust, complete in
        let ref = sec_trust_copy_ref(trust).takeRetainedValue()
        guard let certificates = SecTrustCopyCertificateChain(ref) as? [SecCertificate],
          let leaf = certificates.first, PairIdentity.isCurrent(leaf)
        else {
          onRejection()
          complete(false)
          return
        }
        let pin = Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data))
        // Only an unpaired listener can receive a candidate. It requires QR proof and explicit approval.
        let accepted = expected.map { $0 == pin } ?? enrollingServer
        if !accepted { onRejection() }
        complete(accepted)
      }, DispatchQueue.global(qos: .userInitiated))
    let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    parameters.prohibitedInterfaceTypes = [.cellular]
    return parameters
  }

  /// Read the certificate on this exact TLS session, never from a shared listener callback.
  static func peer(_ connection: NWConnection) -> Data? {
    guard
      let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata
    else { return nil }
    var pin: Data?
    _ = sec_protocol_metadata_access_peer_certificate_chain(tls.securityProtocolMetadata) {
      certificate in
      if pin == nil {
        let leaf = sec_certificate_copy_ref(certificate).takeRetainedValue()
        pin = Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data))
      }
    }
    return pin
  }
}
