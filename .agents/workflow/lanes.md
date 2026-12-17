# Lanes, worktrees and integration

> **What:** the parallel-lane operating model (since 2026-09-27). **Read when:** you are a lane agent, before your first edit. Ownership table: [PROGRESS.md §1](../../PROGRESS.md).

## Model

- Opus 5.5 orchestrates unattended work and is the sole researcher by default. **Tandem research/review passes run only on explicit operator request** through [tandem-delegation](../skills/tandem-delegation/SKILL.md).
- Each lane works in its own git worktree (`../FestivalNativeApps-lanes/<lane>`, branch `lane/<lane>`) and **edits only folders it owns**; it may read anything.
- Shared seams (`AppRoute`, `AppRouteDestination`, `FestivalTabStack`, `Design/`, `Package.swift`, `project.yml`, `tools/**`) are orchestrator-owned: request changes in your final report.
- `.agents/**` is owned by the Docs lane; other lanes may only **add** `pages/<id>/<platform>.md`, `controls/<id>/<platform>.md` or `design/apple/*.md`, then run `python3 .agents/_tools/check_docs.py --fix`.

## Commands

| Need | Command |
|---|---|
| Build iOS app for this worktree | `python3 tools/ios_sim.py build` |
| Screenshot a tab/route (takes the global sim lock) | `python3 tools/ios_sim.py shot --out /tmp/x.png --tab leaderboards` / `--route player:<id>` / `--device ipad` |
| Script taps/swipes/scrolls/sheets, then screenshot ([simulator-driver.md](simulator-driver.md)) | `python3 tools/ios_sim.py drive --tab settings --steps "tap:fst.shell.drawer.open; shot:/tmp/x.png"` |
| Integrate to `master` (rebase, `swift build --build-tests`, iOS build, push, retry ×5) | `tools/lane_integrate.sh` (`--test` also runs `swift test`) |
| Check docs structure | `python3 .agents/_tools/check_docs.py` |
| Preview and install an approved local target | `python3 tools/deploy_app.py list --json` → `deploy <target> --dry-run --json` → `deploy <target> --json` |
| Discover, validate and prepare pull requests | `python3 tools/pr_code.py discover --json` / `app\|service\|all --dry-run --json` |

Debug launch extras: `FST_DEBUG_DRAWER`; `FST_DEBUG_SHEET=profile|songs-filter|songs-sort|suggestions-filter` (`songs-filter-sub:<id>` is reserved for R3); `FST_DEBUG_PROFILE`, `FST_DEBUG_ANONYMOUS`, `FST_DEBUG_KEEP_PROFILE_ROUTES=1` (profile-only tabs and routes stay without a player, so Statistics' momentary no-profile state can be held open). Deep links: `FST_DEBUG_TAB` / `FST_DEBUG_ROUTE` are parsed by `DebugLaunchRoute` in `apple/Sources/FestivalUI/App/FestivalRootView.swift` (routes: `player:<id>`, `playerBands:<id>`, `leaderboards`, `fullRankings`, `bandRankings:<type>`, `shop`, `rivals`, `statistics`, `suggestions`, `compete`, `bands`, `band:<id>`, `manual`, `licenses`).

## Rules

- **Never call `simctl` directly** while lanes run; `tools/ios_sim.py` holds `~/.fst-sim.lock`. One product simulator at a time per host; never touch other projects' devices ([simulators](../platforms/apple/simulators.md)).
- **Never `git stash`** in a worktree: `refs/stash` is one stack shared by every worktree, so concurrent workers pop each other's entries (repeated 2026-10-09 by the #562/#403/#565 Apple workers during a baseline test run). For a before/after or baseline run use `git diff -- <paths> > /tmp/x.patch && git apply -R /tmp/x.patch`, run, then `git apply /tmp/x.patch`, or a throwaway detached `git worktree add` ([windows-relay](windows-relay.md) has the recovery steps).
- Commit small cohesive commits ending with the `Co-Authored-By` trailer; on rebase conflicts keep both sides' intent and never delete another lane's new files.
- Final report: SHAs landed, screenshots taken, open issues, seam changes needed. The orchestrator updates PROGRESS.md.
- PR auto-merge only when the PR author is exactly `SFenton`.
