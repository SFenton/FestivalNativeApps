# Settings — iPadOS notes

> **What:** iPadOS Settings layout and Sync confirmation behavior. Shared behavior: [spec.md](spec.md).

WS-5: Sync Settings uses the general progress bar, structured domain toggles and offline guidance. HIG [Toggles](https://developer.apple.com/design/human-interface-guidelines/toggles), [Alerts](https://developer.apple.com/design/human-interface-guidelines/alerts) and [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) govern stable switches, destructive confirmation and one accessible progress value.

## Rules

1. The Settings list opens the **Sync Settings** topic without changing the route order. The topic uses the same five sections as iPhone: Sync Overview (with the general progress bar and Sync Now), Sync Areas, Network Settings, Manage Storage, and the Clear Synced Data block.
2. `Album Art Sync` uses one stable native switch. Direct switch and row/VoiceOver actions keep the value ON and present a centred `.alert` (`DisableAlbumArtSyncConfirmation`, leading Cancel / trailing destructive Turn Off) explaining that saved local art stays on the device until manually cleared; a nil or busy presenter is also a no-op. Confirm alone does not delete bytes or disturb mounted artwork, and existing disk/state reads remain available. HIG `toggles.md` supports the native switch and `alerts.md` supports the named consequence.
3. `Album Art Storage` and its sibling Clear Album Art trash action stay separate accessibility elements in that order. The storage row keeps the measured-fit stacking rule, and the trash target is at least 44×44 pt.
4. Trash keeps the centred `ClearSyncedDataConfirmation` (`"Clear Album Art?"`) and touches only `Sync/Artwork`. Clear All uses `ClearAllSyncedDataConfirmation`, never an anchored action sheet; its button remains enabled at zero bytes or while Album Art Sync is OFF. Cancel returns to the opener; confirmed storage clear returns to the value row; confirmed Clear All returns to its button.
5. Clear All synchronously shows `0 KB`, clears Songs and artwork separately, keeps the visible committed Songs rows in memory and immediately re-syncs Songs. Artwork re-syncs only while Album Art Sync is ON. HIG `alerts.md`: include a leading Cancel and a trailing, specifically named destructive action.
