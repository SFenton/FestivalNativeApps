# Settings — macOS notes

> **What:** native macOS Settings behavior for Sync, storage and accessibility. **Read when:** changing the Sync Settings pane on macOS. Shared behavior: [spec.md](spec.md).

## Rules

1. Use the native macOS form and system switch style. The dedicated **Sync** pane (`arrow.triangle.2.circlepath`, `fst.settings.pane.sync`) follows General and renders one column.
2. **Album Art Sync** (`fst.settings.sync`) defaults ON; `ConfirmableSettingsToggle` keeps one native switch and current ON value while pointer, accessibility activation or Space requests the centred confirmation alert (`DisableAlbumArtSyncConfirmation`, leading Cancel / trailing destructive Turn Off). Confirm stops future writes without deleting existing art. The Space-key path is verified in `MacSettingsPanesTests` so the knob cannot flip before confirmation. The progress accordion (`fst.settings.sync.progress`) uses the same title/count/pause copy as iOS, appears only for confirmed work and announces `"Sync complete."` once only if that run revealed progress. HIG `toggles.md` owns the native control; `alerts.md` owns explicit consequences.
3. **Sync on Cellular** (`fst.settings.sync-on-cellular`) is always visible, independent of Sync and defaults OFF. It controls the full library download and names Personal Hotspots.
4. **Album Art on Cellular** (`fst.settings.image-art-on-cellular`) is independently interactive, defaults ON and names both cellular networks and Personal Hotspots; OFF permits only already-saved visible art.
5. **Album Art Storage** (`fst.settings.sync-storage`) is always visible inside `SettingsStorageRow`; a sibling trash button (`fst.settings.sync-storage.clear`) uses `"Clear Album Art?"`, clears only artwork and has a 28×28 pt minimum target. The block's **Clear All Synced Data** action is independent, always enabled while idle and confirms `"Clear All Synced Data?"`; it clears both domain roots, keeps committed rows visible, immediately re-syncs Songs and returns `"0 KB"`.
6. HIG `toggles.md` prefers native on/off controls; `alerts.md` supports destructive consequences; `progress-indicators.md` requires visible determinate status during work; `voiceover.md` requires combined progress and focus return. Local disk art remains available with zero network bytes while Sync is OFF.
