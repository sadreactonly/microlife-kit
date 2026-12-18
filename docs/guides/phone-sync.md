# Sync a profile to an iPhone

The Mac owns the readings. The iPhone keeps an offline copy of one reviewed profile. After one-time approval, opening the iPhone app checks for changes while the paired Mac app is running. You can close the Mac sync panel. The monitor can be disconnected after [USB import](macos.md#usb-detection-and-import-review). No cloud service or Apple Health permission is involved.

Use the current Mac build. Opening an older build against the same archive can remove the sync journal even when the readings remain intact.

## First sync

1. [Pair the devices](pairing.md). Exit sample mode on the phone. Keep both apps open on the same trusted network.
2. Check the Mac profile assignments. Unassigned measurements are omitted. A shared monitor can contain readings from more than one person.
3. In the Mac toolbar, choose **iPhone Sync** and select the profile to share. Review the counts. The first delivery includes the entire profile across all monitors and dates, including excluded and trashed readings. Trash remains hidden on the phone. The current chart filter has no effect.
4. Choose **Enable Sync** once. This authorizes future changes to that profile for this paired iPhone. Close the panel with **Done**. The Mac app must stay running. **Pause Sharing** suspends delivery without forgetting the phone.
5. Open Microlife on your iPhone or tap **Settings → Mac connection → Sync now**. Allow Local Network access if prompted. **Paired** means the two devices remember each other. **Sync complete** confirms saved changes. **Already up to date** confirms the Mac had nothing new. Check the stored count in Connections or open History.

## Subsequent changes

After a Mac import or edit, reopen the phone app or tap **Settings → Mac connection → Sync now**. The profile is fixed for this pairing. New readings are added once. Exclusions change statistics. Moving a reading out of the profile removes the phone copy without disclosing the new owner. Moving it back restores the original occurrence. Trash and restoration also propagate. A phone that is offline keeps its last copy until the next sync.

The Mac displays the time of the last confirmed batch and the latest successful check in this session. The iPhone shows the last saved change. A check with no changes does not create a new revision. Counts compare against the last confirmed Mac state. An interrupted acknowledgment can temporarily make them too high.

## Recovery

- **Mac not found.** Check that the Mac app is running, then check Wi-Fi and Local Network permission on both devices. Use **Retry connection** on the Mac if shown. **Test connection** verifies identity without requesting measurements.
- **Interrupted.** Check the selected profile and tap **Settings → Mac connection → Sync now** again. A saved phone receipt can recover a lost acknowledgment. A recovered acknowledgment may require a second check before sending subsequent changes. Do not reimport the monitor to resolve a network error.
- **Changed profile or conflicting history.** Review the latest counts. A missing or inconsistent receipt stops delivery. Verify the intended device and retained Mac archive before resetting anything.
- **Change the profile or replace a pairing.** First verify the Mac still has the readings. Forget the pairing on both devices. On the unpaired iPhone choose **Remove local synced copy** and confirm. This removes the bound phone archive and receipt only. Pair again and select a profile. Forgetting alone keeps existing measurements. Unbound legacy archives cannot be cleared by this action.

## Limits

One active pairing and one Mac profile are supported. The complete profile snapshot and each change batch must fit 10,000 operations and 4 MiB. Larger transfers fail without truncation. The Mac stores a private delivery journal in its database. Treat the database and backups as sensitive, even after forgetting a device. The iPhone archive is excluded from backup. Keep the Mac archive safe.

[Protocol and tests](../development/phone-transfer.md) · [Documentation index](../README.md)
