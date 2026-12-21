# Pages router

> **What:** one row per web route with its platform-neutral spec and per-platform notes. **Read when:** working on any screen. Open the `spec` first, then only your platform's file.

Status of record: [contracts/parity-backlog.json](../../contracts/parity-backlog.json) (`python3 tools/parity_backlog.py --list` prints every gap, epic and dependency). No route is certified on any platform. "(stub)" = not yet investigated; follow [port-page](../skills/port-page/SKILL.md).

<!-- BEGIN GENERATED: check_docs.py --fix -->
| Page | Route | Guard | Apple (backlog) | Spec | Platform files |
|---|---|---|---|---|---|
| home-redirect | `/` | none | partial | [spec](home-redirect/spec.md) | [macos](home-redirect/macos.md) |
| songs | `/songs` | none | partial | [spec](songs/spec.md) | [ios](songs/ios.md) · [ipados](songs/ipados.md) · [macos](songs/macos.md) · [android](songs/android.md) · [windows](songs/windows.md) |
| song-detail | `/songs/:songId` | none | partial | [spec](song-detail/spec.md) | [ios](song-detail/ios.md) · [ipados](song-detail/ipados.md) · [macos](song-detail/macos.md) · [android](song-detail/android.md) · [windows](song-detail/windows.md) |
| song-band-leaderboard | `/songs/:songId/bands/:bandType` | none | partial | [spec](song-band-leaderboard/spec.md) | [ios](song-band-leaderboard/ios.md) · [macos](song-band-leaderboard/macos.md) · [android](song-band-leaderboard/android.md) · [windows](song-band-leaderboard/windows.md) |
| song-leaderboard | `/songs/:songId/:instrument` | none | partial | [spec](song-leaderboard/spec.md) | [ios](song-leaderboard/ios.md) · [ipados](song-leaderboard/ipados.md) · [macos](song-leaderboard/macos.md) · [android](song-leaderboard/android.md) · [windows](song-leaderboard/windows.md) |
| player-history | `/songs/:songId/:instrument/history` | none | partial | [spec](player-history/spec.md) | [ios](player-history/ios.md) · [macos](player-history/macos.md) · [android](player-history/android.md) · [windows](player-history/windows.md) |
| player-profile | `/player/:accountId` | none | partial | [spec](player-profile/spec.md) | [ios](player-profile/ios.md) · [macos](player-profile/macos.md) · [android](player-profile/android.md) · [windows](player-profile/windows.md) |
| rivals | `/rivals` | player | partial | [spec](rivals/spec.md) | [ios](rivals/ios.md) · [macos](rivals/macos.md) · [android](rivals/android.md) · [windows](rivals/windows.md) |
| all-rivals | `/rivals/all` | player | partial | [spec](all-rivals/spec.md) | [ios](all-rivals/ios.md) · [macos](all-rivals/macos.md) · [android](all-rivals/android.md) · [windows](all-rivals/windows.md) |
| rival-detail | `/rivals/:rivalId` | player | partial | [spec](rival-detail/spec.md) | [ios](rival-detail/ios.md) · [macos](rival-detail/macos.md) · [android](rival-detail/android.md) · [windows](rival-detail/windows.md) |
| rivalry | `/rivals/:rivalId/rivalry` | player | partial | [spec](rivalry/spec.md) | [ios](rivalry/ios.md) · [macos](rivalry/macos.md) · [android](rivalry/android.md) · [windows](rivalry/windows.md) |
| statistics | `/statistics` | selection | partial | [spec](statistics/spec.md) | [ios](statistics/ios.md) · [macos](statistics/macos.md) · [android](statistics/android.md) · [windows](statistics/windows.md) |
| suggestions | `/suggestions` | selection | partial | [spec](suggestions/spec.md) | [ios](suggestions/ios.md) · [ipados](suggestions/ipados.md) · [macos](suggestions/macos.md) · [android](suggestions/android.md) · [windows](suggestions/windows.md) |
| shop | `/shop` | none | partial | [spec](shop/spec.md) | [ios](shop/ios.md) · [ipados](shop/ipados.md) · [macos](shop/macos.md) · [android](shop/android.md) · [windows](shop/windows.md) |
| leaderboards | `/leaderboards` | none | partial | [spec](leaderboards/spec.md) | [ios](leaderboards/ios.md) · [macos](leaderboards/macos.md) · [android](leaderboards/android.md) · [windows](leaderboards/windows.md) |
| full-rankings | `/leaderboards/all` | none | partial | [spec](full-rankings/spec.md) | [ios](full-rankings/ios.md) · [macos](full-rankings/macos.md) · [android](full-rankings/android.md) · [windows](full-rankings/windows.md) |
| band-rankings | `/leaderboards/bands/:bandType` | none | partial | [spec](band-rankings/spec.md) | [ios](band-rankings/ios.md) · [macos](band-rankings/macos.md) · [android](band-rankings/android.md) · [windows](band-rankings/windows.md) |
| player-bands | `/bands/player/:accountId` | none | partial | [spec](player-bands/spec.md) | [ios](player-bands/ios.md) · [macos](player-bands/macos.md) · [android](player-bands/android.md) · [windows](player-bands/windows.md) |
| bands | `/bands` | none | partial | [spec](bands/spec.md) | [ios](bands/ios.md) · [macos](bands/macos.md) · [android](bands/android.md) · [windows](bands/windows.md) |
| band-detail | `/bands/:bandId` | none | partial | [spec](band-detail/spec.md) | [ios](band-detail/ios.md) · [ipados](band-detail/ipados.md) · [macos](band-detail/macos.md) · [android](band-detail/android.md) · [windows](band-detail/windows.md) |
| compete | `/compete` | player | partial | [spec](compete/spec.md) | [ios](compete/ios.md) · [macos](compete/macos.md) · [android](compete/android.md) · [windows](compete/windows.md) |
| settings | `/settings` | none | partial | [spec](settings/spec.md) | [ios](settings/ios.md) · [ipados](settings/ipados.md) · [macos](settings/macos.md) · [android](settings/android.md) · [windows](settings/windows.md) |
| licenses | `/settings/licenses` | none | partial | [spec](licenses/spec.md) | [ios](licenses/ios.md) · [macos](licenses/macos.md) · [android](licenses/android.md) · [windows](licenses/windows.md) |
<!-- END GENERATED -->

Cross-cutting web shell pieces without their own route (global search, notices, FAB actions, quick-link rail, first-run carousels, modals) are tracked under [app-navigation](../controls/app-navigation/spec.md).
