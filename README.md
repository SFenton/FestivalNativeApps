# Festival Native Apps

Native clients for [Festival Score Tracker](https://festivalscoretracker.com):
UIKit on iOS and iPadOS, AppKit on macOS, Kotlin/Jetpack Compose on Android, and C#/WinUI 3 on Windows. The Mac app is a separate native target, not Catalyst.

**Status:** Initial architecture and contract inventory are under construction. No platform or page is currently certified feature-parity with the website. `python3 tools/verify_product.py --strict` must pass before anyone claims parity.

The source-of-truth website and service are in `SFenton/FortniteFestivalLeaderboardScraper`. The initial observations came from commit `47090ef1ab7c2e189b04a1e29cfcf469a4098464` **with additional uncommitted website changes**; any parity claim requires a reproducible source snapshot and re-audit. This repository is separate: do not modify the website to make a native test pass.

## Where to start

- [Agent routing and safety](AGENTS.md)
- [Design, platform, page/control, and testing index](.agents/README.md)
- [Machine-checkable product inventory](contracts/product.json)
- [Deterministic inventory validator](tools/verify_product.py)
- [Every React route and 18 dependent native feature gaps](contracts/parity-backlog.json)
- [Per-page specs and parity status](.agents/pages/README.md) and [deterministic backlog validator](tools/parity_backlog.py)
- [Plan, lanes and progress](PROGRESS.md)
- [Build and launch FestivalDesktop](.agents/platforms/apple/macos.md), [native journeys](.agents/testing/apple/mac-journeys.md) and [120 Hz lab](.agents/testing/apple/mac-perf.md)

Run `python3 tools/parity_backlog.py --list` for prioritized work and every route's native gap. Its default mode checks the 24-route contract in CI; `python3 tools/verify_product.py` separately checks control IDs and certification evidence. Use focused tests during feature work, then full native/coverage gates before certifying a release. `python3 tools/verify_product.py --strict` still requires every page/control state on all four platforms.

Public PWA functionality does **not** require distributing the service's privileged `X-API-Key`. Never put a shared service credential in an app, fixture, log, repository, or build artifact. Local UI automation uses fixtures, not production endpoints that may have side effects.
