# Settings — iPadOS notes

> **What:** iPadOS Settings layout and Sync confirmation behavior. Shared behavior: [spec.md](spec.md).

## Rules

1. The Settings list opens the **Sync Settings** topic without changing the route order. The topic uses the same three titled sections as iPhone: Sync, Network Settings and Manage Storage, followed by the Clear Synced Data block.
2. `Album Art Sync` uses native switch behavior. Turning it OFF presents a centred `.alert` (`DisableAlbumArtSyncConfirmation`, leading Cancel / trailing destructive Turn Off) explaining that saved local art stays on the device until manually cleared; confirming does not delete bytes or disturb mounted artwork, and existing disk/state reads remain available.
3. `Album Art Storage` and its sibling Clear Album Art trash action stay separate accessibility elements in that order. The storage row keeps the measured-fit stacking rule, and the trash target is at least 44×44 pt.
4. Trash and Clear All present the same centred `ClearSyncedDataConfirmation` alert, never an anchored action sheet. Cancel returns to the opener; confirmed storage clear returns to the value row; confirmed Clear All returns to its button.
5. Explicit clear synchronously shows `0 KB`. Sync ON triggers a fresh sync without cursor/etag; Sync OFF remains clear until Sync is enabled again.
