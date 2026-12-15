# Settings (`/settings`) — spec

> **What:** platform-neutral web behavior of Settings: persisted preferences, sections, propagation and test matrix. **Read when:** adding or changing any setting on any platform. Platform notes: [ios.md](ios.md).

Source: `FortniteFestivalWeb/src/contexts/SettingsContext.tsx:18-75,280-305`, `src/pages/settings/SettingsPage.tsx:398-906`, `src/pages/settings/SettingsServiceProgress.tsx:115-407`. Audit ref: `SettingsPage.tsx:513-895`.

## Persistent app settings

- Instrument icons; visual row/column order; Paths default image/text; invalid-score filter + leeway (`-5%…+5%`, step `0.1%`, default `+1%`); experimental ranks; mobile-header actions; mouse-only light trails.
- **Sync Settings** topic (`fst.settings.topic.syncSettings`, `"Change how and when Festival Score Tracker syncs its data."`) has three titled cards:
  - **Sync** (`fst.settings.sync.section.sync`) owns **Album Art Sync** (`fst.settings.syncEnabled`, ON; `fst.settings.sync`), with `"Keep album art on this device so any card or background that uses art loads faster."` Turning it OFF presents a centred confirmation alert (`"Disable Album Art Sync?"` / leading `"Cancel"` / trailing destructive `"Turn Off"`) noting that local album art already saved on the device stays until cleared manually; confirming is non-destructive (existing disk/state reads and mounted/visible art remain, while future writes and bulk work stop). Progress (`fst.settings.sync.progress`) appears directly beneath the toggle for Syncing/Paused and announces `"Sync complete."` once.
  - **Network Settings** (`fst.settings.sync.section.network`) contains **Sync on Cellular** (`fst.settings.syncOnCellular`, OFF; `fst.settings.sync-on-cellular`) and **Album Art on Cellular** (`fst.settings.imageArtOnCellular`, ON; `fst.settings.image-art-on-cellular`) with the shipped subtitles.
  - **Manage Storage** (`fst.settings.sync.section.storage`) contains **Album Art Storage** (`fst.settings.sync-storage`), always visible as a canonical value row, plus a sibling trash action (`fst.settings.sync-storage.clear`, label `"Clear Album Art"`). A centred alert titled `"Clear Album Art?"` uses leading Cancel and trailing Clear; it returns focus to the value row after a confirmed trash clear.
- The bottom **Clear Synced Data** block explains `"Remove everything Festival Score Tracker has synced to this device."` and exposes **Clear All Synced Data** (`fst.settings.sync.clear-all`). Its button is enabled whenever no clear is running, even at zero bytes or with Sync OFF. The centered confirmation uses `"Clear All Synced Data?"` with Cancel (`fst.settings.sync.clear-all.cancel`) and destructive Clear (`fst.settings.sync.clear-all.confirm`). The Sync-ON message says `"This will clear your song list and album art from your local device and trigger a re-sync. Are you sure you want to continue?"`; OFF says `"This will clear your song list and album art from your local device and re-sync your song list. Are you sure you want to continue?"`. A confirmed clear synchronously reports `"0 KB"`, keeps the committed Songs rows visible, renames only `Sync/Artwork` and `Sync/Songs`, immediately re-syncs Songs on any network and refreshes artwork only while Album Art Sync is ON. VoiceOver says `"Synced data cleared. Re-syncing song list and album art."` or `"Synced data cleared. Re-syncing song list."`.
- HIG `alerts.md`: use an alert for an uncommon irreversible destructive action, include Cancel, and place the specific destructive result trailing. HIG `focus-and-selection.md`: return focus to the surviving opener/value without moving it for unrelated automatic work.
- Shop: hide Shop, Shop highlighting (separate).
- Nine chart visibility switches (the **last visible instrument cannot be disabled**) and eight metadata switches (all may be off).
- Hiding Shop disables effective highlighting, controls and Shop navigation while retaining the saved preference.
- Settings update Songs filters, Detail cards, Sort choices and leaderboard `leeway` queries.
- Reset restores **app settings only** — never the profile, song settings or tab-route history.

## Sections and actions

App · debug-only Diagnostics (web only; native apps omit it, owner #374) · Shop · Instruments · Metadata · Version · live Service Progress · first-run replays · Licenses · Privacy Policy · selected-profile name refresh (a POST: fixtures only) · ZIP export with a visible failure state · confirmed Reset. Service Progress polls faster while visible; do not keep background polling beside a game without measurement. Wide web layouts have a section rail; narrow uses modal/quick links.

**Privacy Policy** (issue #98): a navigation row after Licenses (quick link `privacy-policy`) that opens the policy as a titled modal with the platform's standard dismiss; the web modal also has a direct URL. Every client renders the same text from [contracts/privacy-policy.json](../../../contracts/privacy-policy.json) (schema 1: `title`, `effectiveDateText`, `sections[{id,title,blocks}]`, blocks `paragraph{text}` or `bullets{items}`; HTTPS addresses are links) with native text views, never a WebView or a network read. Change the wording only in that file and bump `effectiveDate`/`effectiveDateText`. Control spec: [privacy-policy](../../controls/privacy-policy/spec.md).

## Native accessibility section (all platforms)

Per-app **additive** preferences — reduce motion, less transparency, more contrast, disable artwork animation — default to system behavior when off and can only make the app more accessible. Never promise to switch VoiceOver/TalkBack/Narrator. Every toggle announces name, on/off and any disabled reason, with keyboard focus and explicit grouping; reading order follows visible section order. Switch rows follow [settings-toggle-row](../../patterns/settings-toggle-row.md): the whole row is one switch element and its touch target.

## Test matrix

Persistence/relaunch; one instrument left; all metadata off; show/hide Shop with retained highlight value; Sync OFF preserves bytes while Clear purges and reports zero; independent bulk/image cellular settings (including cache-as-you-go with zero `/api/sync` reads); alert Cancel/Confirm with Sync ON versus OFF and focus return; leeway limits/step/query effects; Paths default and columns; debug-only vs release controls; Sync paused/busy/timeout/captive/incomplete states; first-run replay; export error; cancelled vs confirmed app-only Reset; system × in-app accessibility interactions.
