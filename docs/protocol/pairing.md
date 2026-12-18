# Local pairing protocol v1

[PairingController](../../Sources/MicrolifePairing/PairingController.swift) handles a single foreground enrollment, connection check or [reviewed measurement session](../development/phone-transfer.md#encrypted-session). Enrollment and connection checks cannot trigger delivery. No server, analytics or cloud account is involved.

## Discovery and identities

The Mac creates a Network.framework TCP listener on a system-assigned port. Bonjour advertises `_mlkit-pair._tcp` with a service instance name derived from the first 16 bytes of the Mac certificate SHA-256 digest in lowercase hex, prefixed with `ml-`. The iPhone browses for the matching instance, then connects through the discovered interface in `local.`. The service name is stable and linkable while the identity remains unchanged. Bonjour can also expose system host information. Neither discovery nor knowledge of the service name grants trust.

[PairIdentity](../../Sources/MicrolifePairing/PairIdentity.swift) generates a P-256 signing key and a self-signed X.509 certificate with a random serial, a generic subject and approximately ten years of validity. The pin covers the entire DER certificate. Current systems use Security's date accessors. An older OS fallback reads the validity interval from the DER fields. No system trust root is installed.

The iPhone key and saved pins use device-only Keychain accessibility while unlocked. The ad hoc Mac build uses the local login Keychain. It requests a nonextractable key, but the legacy Mac backend allowed export in a synthetic test. Do not assume hardware isolation or resistance to a compromised local account. Public pins are stored together with the local identity pin as a non-synchronizing Keychain item. The QR secret stays in memory. Key and certificate removal checks ownership and targets individual items. On macOS the deletion query uses an explicit item list.

## Enrollment

1. [Invitation](../../Sources/MicrolifePairing/Enrollment.swift) encodes UTF-8 JSON with integer `version` 1, UUID `session`, base64 `secret` (32 random bytes), base64 `mac` (32-byte pin) and integer `expires` (Unix seconds). Scan input is limited to 512 bytes. Both devices check a positive remaining lifetime of at most 120 seconds. The listener also runs a monotonic timeout.
2. [PairTLS](../../Sources/MicrolifePairing/PairTLS.swift) requires TLS 1.3 or later, both certificates and a full handshake with session resumption disabled. The client verifies the Mac pin from the QR before sending a proof. During enrollment only, the listener allows a time-valid candidate certificate into a restricted handshake. The application reads the client leaf from that specific TLS session. It is still untrusted.
3. The phone sends one byte `0x01` followed by a 32-byte HMAC-SHA256 keyed by the QR secret. The message is UTF-8 `mlkit-pair-v1/` plus the session UUID in Foundation UUID string form followed by the raw phone pin. The secret itself never travels over the connection. The Mac verifies with CryptoKit, allows one active connection and invalidates the code after three failed proofs. A stalled initial request times out. Malformed requests and handshake failures can end the session early.
4. A valid proof hides the code and locks the pending request to this connection and fingerprint. The user compares all 32 bytes of the phone certificate digest and confirms on the Mac. Approval checks expiry and the peer pin again, consumes the invitation, stores the binding and sends a single encrypted `0x01` acknowledgment. The phone saves only after receiving it. A dropped acknowledgment can leave one side paired. Use [recovery instructions](../guides/pairing.md#troubleshooting).
5. Reconnect pins both certificates during TLS verification and checks the local identity against saved trust. The phone sends `0x02` and its raw 32-byte pin. The Mac compares it with the authenticated TLS peer and returns the same one-byte success acknowledgment. The application owns a persistent listener after pairing. Each check ends its own TLS session. The two-minute enrollment deadline does not apply to idle paired service time. The same listener accepts checks and transfer requests until unpairing or app exit. Neither message type accepts readings. Cancel, timeout and forget invalidate pending work. A different key requires fresh enrollment.

The threat model includes discovery spoofing, a copied QR after use, changes of peer identity and interrupted connections. Someone who sees a live QR can attempt enrollment. The fingerprint comparison is essential. A local attacker can disrupt discovery or exhaust attempts. No protection is claimed against a compromised endpoint. See Apple's [local TLS identity guidance](https://developer.apple.com/documentation/network/creating-an-identity-for-local-network-tls) and [local network privacy guidance](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy).

## Verification

Run `swift test --filter MicrolifePairingTests` on macOS. The [iPhone scheme](../guides/ios.md#verification) runs the same [pairing tests](../../Tests/MicrolifePairingTests) in the app host for Keychain access. Tests use temporary randomized labels in the local Keychain, two real TLS endpoints restricted to loopback and synthetic invitations. The standard loopback tests bypass Bonjour and camera access. An [opt-in discovery test](../development/testing.md#encrypted-connections) uses Bonjour on the local network. The [Mac suite](../development/swift.md#run-the-macos-tests) renders and decodes a synthetic QR. No test requires a monitor.

Verify separately on physical devices before relying on the connection.

- Deny camera and network access separately, verify recovery, then scan on the same LAN.
- Check expiration, stop mid-approval, retry with a fresh QR, compare fingerprints and approve. Confirm neither archive changes.
- Quit both apps, reopen and verify reconnect. Repeat with Wi-Fi disabled, a changed identity and a forgotten peer. A mismatch must never produce a successful check.
- Record OS versions and outcomes only. Keep invitations, pins, Keychain items and device identifiers out of reports.

[Documentation index](../README.md)
