# Pair a Mac and iPhone

Pairing verifies one Mac and one iPhone on a local network. It sends no measurements, profiles or monitor identifiers. It does not require a connected monitor. Use the separate [measurement sync](phone-sync.md) action after pairing. Optional [Apple Health export](ios.md#apple-health) runs on iPhone.

## First connection

1. Run the [Mac app](macos.md) and the [iPhone app](ios.md) from the same checkout. Use a physical iPhone with a camera. Exit sample mode and put both devices on the same trusted local network.
2. On the Mac, open **iPhone Sync** in the toolbar and select **Show Pairing QR**. Allow local network access if prompted. Keep the sheet open. The code expires in two minutes. Treat it as a temporary password and avoid screenshots.
3. On the iPhone, open **Settings → Pair with Mac → Scan Mac QR code**. Allow camera and local network access. Scan only the code on your own Mac. The camera reads the QR locally. After scanning, the app searches for the Mac. [iOS prompts on first local network access](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) and remembers the choice. If no prompt appears after a previous denial, enable Microlife under Settings → Privacy & Security → Local Network.
4. Check every group of the iPhone fingerprint on both screens. If different or unexpected, select **Cancel Pairing** on the Mac and **Cancel** on the phone. Start again with a fresh code.
5. When the fingerprints match, check **The fingerprints match** and choose **Approve iPhone**. When the Mac shows **Paired iPhone**, select the intended profile and choose **Enable Sync** to share it. Pairing by itself authorizes connection checks only.

## Test or remove a pairing

Leave the Mac app running. You can close the sheet. Choose **Settings → Mac connection → Test connection** on the phone. Each check opens a new authenticated session. The Mac remains available between requests until you forget the device or quit the app.

Choose **Forget iPhone** or **Forget Mac** to cancel local activity and remove local trust. Do this on both devices before switching peers. Forgetting cannot erase data on a remote device. Your local archive is kept.

## Troubleshooting

- **No code or phone cannot connect.** Unlock both devices. Check Local Network access in Privacy & Security, the Mac firewall and whether the network isolates wireless clients. Use the same Wi-Fi network and avoid guest isolation. The Mac starts listening automatically after pairing and on subsequent launches.
- **Camera unavailable.** Check Camera access for Microlife in iOS Settings. A simulator cannot verify a physical camera scan.
- **Expired code or interrupted approval.** Check automatic date and time on both devices. Stop and request a fresh code. If only one device shows a pairing after an interruption, forget that pairing before retrying.
- **Identity changed.** Verify which device changed. Never approve an unexpected fingerprint. A rebuild, Keychain access change, expired identity or device replacement may require forgetting on both devices and starting again.
- **Keychain access.** Only grant access to your own trusted build. The source-built Mac app uses the local login Keychain. It does not require a developer team. If cleanup reports an error, unlock the Keychain before retrying. Never clear your Keychain to fix pairing.

See the [protocol and verification notes](../protocol/pairing.md) for what has been tested.

[Documentation index](../README.md)
