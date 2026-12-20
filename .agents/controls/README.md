# Controls router

> **What:** one row per contract control with its platform-neutral spec and per-platform notes. **Read when:** working on a control. Open the `spec` first, then only your platform's file.

All controls are `pending` until every platform has state/visual/accessibility evidence ([strategy](../testing/strategy.md)). Test IDs and states come from [contracts/product.json](../../contracts/product.json).

<!-- BEGIN GENERATED: check_docs.py --fix -->
| Control | Test ID | States | Status | Spec | Platform files |
|---|---|---|---|---|---|
| difficulty-meter | `fst.songs.difficulty-meter` | 8 | pending | [spec](difficulty-meter/spec.md) | [ios](difficulty-meter/ios.md) · [android](difficulty-meter/android.md) · [windows](difficulty-meter/windows.md) |
| artwork-background | `fst.shell.artwork-background` | 13 | pending | [spec](artwork-background/spec.md) | [ios](artwork-background/ios.md) · [android](artwork-background/android.md) · [windows](artwork-background/windows.md) |
| songs-sort | `fst.songs.sort` | 17 | pending | [spec](songs-sort/spec.md) | [ios](songs-sort/ios.md) · [ipados](songs-sort/ipados.md) · [android](songs-sort/android.md) · [windows](songs-sort/windows.md) |
| songs-filter | `fst.songs.filter` | 29 | pending | [spec](songs-filter/spec.md) | [ios](songs-filter/ios.md) · [macos](songs-filter/macos.md) · [android](songs-filter/android.md) · [windows](songs-filter/windows.md) |
| score-accuracy | `fst.score.accuracy.*` | 16 | pending | [spec](score-accuracy/spec.md) | [ios](score-accuracy/ios.md) · [ipados](score-accuracy/ipados.md) · [android](score-accuracy/android.md) · [windows](score-accuracy/windows.md) |
| star-rating | `fst.star-rating.*` | 5 | pending | [spec](star-rating/spec.md) | [android](star-rating/android.md) · [windows](star-rating/windows.md) |
| instrument-selector | `fst.instrument-selector.*` | 10 | pending | [spec](instrument-selector/spec.md) | [ios](instrument-selector/ios.md) · [android](instrument-selector/android.md) · [windows](instrument-selector/windows.md) |
| chopt-paths | `fst.song-detail.paths` | 13 | pending | [spec](chopt-paths/spec.md) | [ios](chopt-paths/ios.md) · [ipados](chopt-paths/ipados.md) · [macos](chopt-paths/macos.md) · [android](chopt-paths/android.md) · [windows](chopt-paths/windows.md) |
| shop-offers | `fst.songs.shop` | 16 | pending | [spec](shop-offers/spec.md) | [ios](shop-offers/ios.md) · [android](shop-offers/android.md) · [windows](shop-offers/windows.md) |
| app-navigation | `fst.nav.*` | 6 | pending | [spec](app-navigation/spec.md) | [ios](app-navigation/ios.md) · [ipados](app-navigation/ipados.md) · [android](app-navigation/android.md) · [windows](app-navigation/windows.md) |
| profile-selection | `fst.profile.*` | 17 | pending | [spec](profile-selection/spec.md) | [ios](profile-selection/ios.md) · [ipados](profile-selection/ipados.md) · [android](profile-selection/android.md) · [windows](profile-selection/windows.md) |
| songs-instrument-status-chips | `fst.songs.instrument-status.*` | 21 | pending | [spec](songs-instrument-status-chips/spec.md) | [ios](songs-instrument-status-chips/ios.md) · [ipados](songs-instrument-status-chips/ipados.md) · [android](songs-instrument-status-chips/android.md) · [windows](songs-instrument-status-chips/windows.md) |
| song-score-metadata | `fst.songs.metadata.*` | 32 | pending | [spec](song-score-metadata/spec.md) | [ios](song-score-metadata/ios.md) · [ipados](song-score-metadata/ipados.md) · [android](song-score-metadata/android.md) · [windows](song-score-metadata/windows.md) |
| notifications | `fst.notifications.*` | 8 | pending | [spec](notifications/spec.md) | [ios](notifications/ios.md) · [android](notifications/android.md) · [windows](notifications/windows.md) |
| quick-links | `fst.quick-links.*` | 5 | pending | [spec](quick-links/spec.md) | [ios](quick-links/ios.md) · [android](quick-links/android.md) · [windows](quick-links/windows.md) |
| songs-section-index | `fst.songs.section-index.*` | 5 | pending | [spec](songs-section-index/spec.md) | [ios](songs-section-index/ios.md) · [android](songs-section-index/android.md) · [windows](songs-section-index/windows.md) |
| first-run | `fst.first-run.*` | 6 | pending | [spec](first-run/spec.md) | [ios](first-run/ios.md) · [ipados](first-run/ipados.md) · [duo](first-run/duo.md) · [android](first-run/android.md) · [windows](first-run/windows.md) |
| service-status | `fst.service-status.*` | 8 | pending | [spec](service-status/spec.md) | [ios](service-status/ios.md) · [android](service-status/android.md) · [windows](service-status/windows.md) |
| global-search | `fst.global-search.*` | 8 | pending | [spec](global-search/spec.md) | [ios](global-search/ios.md) · [ipados](global-search/ipados.md) · [macos](global-search/macos.md) · [android](global-search/android.md) · [windows](global-search/windows.md) |
| whats-new | `fst.whats-new.*` | 5 | pending | [spec](whats-new/spec.md) | [ios](whats-new/ios.md) · [android](whats-new/android.md) · [windows](whats-new/windows.md) |
| feedback-form | `fst.settings.feedback.*` | 10 | pending | [spec](feedback-form/spec.md) | [ios](feedback-form/ios.md) · [ipados](feedback-form/ipados.md) · [duo](feedback-form/duo.md) · [macos](feedback-form/macos.md) · [android](feedback-form/android.md) · [windows](feedback-form/windows.md) |
| privacy-policy | `fst.privacy-policy.*` | 5 | pending | [spec](privacy-policy/spec.md) | [ios](privacy-policy/ios.md) · [ipados](privacy-policy/ipados.md) · [duo](privacy-policy/duo.md) · [macos](privacy-policy/macos.md) · [android](privacy-policy/android.md) · [windows](privacy-policy/windows.md) |
| card-background-opacity | `fst.settings.card-background-opacity` | 11 | pending | [spec](card-background-opacity/spec.md) | [ios](card-background-opacity/ios.md) |
| leaderboard-row-columns | ? | ? | not in contract | [spec](leaderboard-row-columns/spec.md) | [ios](leaderboard-row-columns/ios.md) · [ipados](leaderboard-row-columns/ipados.md) · [macos](leaderboard-row-columns/macos.md) · [android](leaderboard-row-columns/android.md) · [windows](leaderboard-row-columns/windows.md) |
<!-- END GENERATED -->
# Controls router

> **What:** one row per contract control with its platform-neutral spec and per-platform notes. **Read when:** working on a control. Open the `spec` first, then only your platform's file.

All controls are `pending` until every platform has state/visual/accessibility evidence ([strategy](../testing/strategy.md)). Test IDs and states come from [contracts/product.json](../../contracts/product.json).

<!-- BEGIN GENERATED: check_docs.py --fix -->
| Control | Test ID | States | Status | Spec | Platform files |
|---|---|---|---|---|---|
| difficulty-meter | `fst.songs.difficulty-meter` | 8 | pending | [spec](difficulty-meter/spec.md) | [ios](difficulty-meter/ios.md) · [android](difficulty-meter/android.md) · [windows](difficulty-meter/windows.md) |
| artwork-background | `fst.shell.artwork-background` | 5 | pending | [spec](artwork-background/spec.md) | [ios](artwork-background/ios.md) · [android](artwork-background/android.md) |
| songs-sort | `fst.songs.sort` | 17 | pending | [spec](songs-sort/spec.md) | [ios](songs-sort/ios.md) · [ipados](songs-sort/ipados.md) |
| songs-filter | `fst.songs.filter` | 29 | pending | [spec](songs-filter/spec.md) | [ios](songs-filter/ios.md) |
| score-accuracy | `fst.score.accuracy.*` | 16 | pending | [spec](score-accuracy/spec.md) | [ios](score-accuracy/ios.md) · [ipados](score-accuracy/ipados.md) · [windows](score-accuracy/windows.md) |
| chopt-paths | `fst.song-detail.paths` | 12 | pending | [spec](chopt-paths/spec.md) | [ios](chopt-paths/ios.md) · [ipados](chopt-paths/ipados.md) |
| shop-offers | `fst.songs.shop` | 14 | pending | [spec](shop-offers/spec.md) | [ios](shop-offers/ios.md) |
| app-navigation | `fst.nav.*` | 6 | pending | [spec](app-navigation/spec.md) | [ios](app-navigation/ios.md) · [ipados](app-navigation/ipados.md) · [android](app-navigation/android.md) |
| profile-selection | `fst.profile.*` | 17 | pending | [spec](profile-selection/spec.md) | [ios](profile-selection/ios.md) · [ipados](profile-selection/ipados.md) · [android](profile-selection/android.md) · [windows](profile-selection/windows.md) |
| songs-instrument-status-chips | `fst.songs.instrument-status.*` | 21 | pending | [spec](songs-instrument-status-chips/spec.md) | [ios](songs-instrument-status-chips/ios.md) · [ipados](songs-instrument-status-chips/ipados.md) |
| song-score-metadata | `fst.songs.metadata.*` | 32 | pending | [spec](song-score-metadata/spec.md) | [ios](song-score-metadata/ios.md) · [ipados](song-score-metadata/ipados.md) |
| notifications | `fst.notifications.*` | 8 | pending | [spec](notifications/spec.md) | [ios](notifications/ios.md) |
| quick-links | `fst.quick-links.*` | 5 | pending | [spec](quick-links/spec.md) | [ios](quick-links/ios.md) |
| songs-section-index | `fst.songs.section-index.*` | 5 | pending | [spec](songs-section-index/spec.md) | [ios](songs-section-index/ios.md) · [windows](songs-section-index/windows.md) |
| first-run | `fst.first-run.*` | 6 | pending | [spec](first-run/spec.md) | [ios](first-run/ios.md) |
| service-status | `fst.service-status.*` | 8 | pending | [spec](service-status/spec.md) | [ios](service-status/ios.md) · [android](service-status/android.md) |
<!-- END GENERATED -->
