# iOS / iPhone Duo bug pass 2 (December 2026)

Tracking file for the post-#880 bug pass. Section 1 is the owner's ask, verbatim. **Never edit Section 1.** Sections 2–5 track how the asks are coalesced, researched, implemented and tested.

- Branch/worktree: `t3/c334bac0` (base `4779e7781`, #880)
- Research/design: Claude Opus 5.5 (high) sub-agents → `plans/2026-12-ios-bug-pass-2/research/S<n>.md`
- Implementation: MAI-Code-2 (xhigh) sub-agents, one worktree per wave
- Testing: GPT-6.1 Terra sub-agents
- Architecture goal (owner): every fix lands in the canonical owner of its behavior so a future change has the smallest blast radius. Each research doc names the single owner, its consumers, and what a future change would touch.
- Scope note: the owner explicitly asked for slab-iPhone chrome in this pass. That overrides the default "don't take iPhone-only work" lane rule for these items only.

---

## 1. Original ask (verbatim, 2026-12-07)

> Another bug pass on iOS.
>
> GENERAL:
> - Several scrolling screens still show the scrollbar; I want *no* screens in the app to show the scrollbar. Find the best way to genericize this to as few sources to edit as possible.
> - On slab iPhones, the bottom tab bar can shrink when scrolling. This should not happen anywhere.
> - On slab iPhones, I'd like:
>   - If no profile selected, the profile icon shows the select profile icon/clicking opens the modal (I believe this is how it happens today)
>   - If profile selected, instead of notifications *and* profile button, profile will just have the notifications chip instead.
>   - Clicking the profile now shows a native dropdown anchored to the button with "Profile" and "Notifications", each taking you to the appropriate landing.
>   - The profile icon should take up the whole chrome area (e.g. no "free border space" around the icon)
>
> BACKGROUND IMAGE:
> - Select SFentonX profile.
> - Songs page -> song -> click SFentonX profile from any leaderboard
> - Observe that background art does not transition back to animated background art, as I would expect. Static art is only for individual song pages.
>
> SETTINGS:
> - Main settings page options descriptions aren't multi-line and cut off on unfolded Duo, may replicate on other form factors
> - On folded iPhone Duo, chevrons go under the system rail just slightly, like the Settings page doesn't fully respect the form factor it's on.
> - Settings sub-pages don't need to display the subtitle that the main settings page already displays for those sub-pages.
>
> MODALS:
> - Section headers ("Instrument Specific", etc.) feel way too far inset; they should either align to the left of their content, or to the end of their corner radii
>
> LEADERBOARDS:
> - Leaderboards bottom footer (first/back/{page num / total num}/next/last) buttons on iPhone Duo should have same height/radius as system Search button and be aligned in that bottom rail similar to how Filter Songs/Sort/Filter on Songs page is, for visual consistency. These elements should also become liquid glass (all form factors)
>
> SUGGESTIONS:
> - With very fast scrolling I can still hit the end of Suggestions page before new content loads, and nothing indicates that we're loading more content.
> - When loading more content, we should see a small white arc spinner horizontally centered (all form factors and orientations) under the content list to indicate loading. It should gracefully grow its container, then fade in, then when content is ready, fade out, shrink its container, and then new suggestions can fade in. Use the app-standard spinner fade-in/out times.
> - At the same time, we need to be more proactive about suggestions fetching in advance. I shouldn't be able to *consistently* reach the bottom of Suggestions.
> - Filter icon should use the same filter icon as Songs page. This button can also have "Filter" to the right of it on iPhone Duo.
>
> HEADERS
> - Root page headers (Songs, Suggestions, Item Shop, Compete, Rivals, Leaderboards, Settings, {Profile}) should always be left aligned and "root page sized". Compete/Rivals/Leaderboards is currently centered and *maybe* slightly smaller than I expect; I have also seen ways to get to the profile page where its header is also centered.
>
> BAND PAGES
> - Band pages don't follow the same unfolded/partial fold layout guidelines and design as solo profile pages and needs a design and impl pass.
>
> NAV FLYOUT
> - Nav flyout system close button should use the gray close button instead of blue.
>
> SONGS
> - Filter Songs and search icon should be white instead of gray.
> - On iPhone Duo folded, this row should only take up the width of a song card; right now it slightly overextends them. Make sure this is a generic solution and not hardcoded pixel width.
>
> PROFILE
> - Profile should be a child of songs tab, not whatever tab navigated to it.
>
> RIVALS
> - Content doesn't fade as it scrolls under Song/Instrument Rivals headers.
>
> FIND RIVAL MODAL
> - Content doesn't fade under Find Rival header.
>
> NOTIFICATIONS MODAL
> - Notifications count doesn't proactively decrement as notifications are observed in the modal.
>
> As before, you aggregate these into distinct issues/tasks, delegate to Opus 5.5 high sub-agents for research/design, and then delegate the output work to MAI-Code-2 xhigh subagents for implementation, with Terra 6.1 running tests after. Design and implement with improving architecture in mind; how can we design and build these fixes such that changes in the future mean a minimal blast radius?

---

## 2. Coalesced research/design tracks

Every owner bullet maps to exactly one item ID.

### S1 — App-wide scroll and tab-bar policy

| ID | Item | Source |
|---|---|---|
| S1.1 | No scroll indicators on any screen. One generic owner, as few call sites as possible; owner override of `scroll-indicators` R1/R3 (documented design decision). | General |
| S1.2 | Slab iPhone: the tab bar never minimizes/shrinks on scroll, on any page. | General |

### S2 — Slab-iPhone account chrome, notifications badge, flyout close

| ID | Item | Source |
|---|---|---|
| S2.1 | No profile selected: profile button shows the select-profile icon and opens the picker (confirm current behavior). | General |
| S2.2 | Profile selected: one avatar button carrying the notifications count chip replaces the separate notifications + profile buttons. | General |
| S2.3 | Tapping the avatar shows a native menu anchored to it: "Profile", "Notifications", each going to its landing. | General |
| S2.4 | The avatar fills the whole chrome button (no padding ring). | General |
| S2.5 | Notifications count decrements as notifications are observed in the modal (not only on close). | Notifications modal |
| S2.6 | Nav flyout Close uses the gray (plain) system close button, not the blue prominent one. | Nav flyout |

### S3 — Navigation ownership, root headers, background art

| ID | Item | Source |
|---|---|---|
| S3.1 | Profile is a child of the Songs tab regardless of the tab it was opened from (Compete precedent for Rivals/Leaderboards). | Profile |
| S3.2 | Root page headers (Songs, Suggestions, Item Shop, Compete, Rivals, Leaderboards, Settings, Profile) are always leading-aligned and root (large-title) sized, on every path. | Headers |
| S3.3 | Song → leaderboard → player profile: background returns to the animated art; static art only on song pages. | Background |

### S4 — Settings layout

| ID | Item | Source |
|---|---|---|
| S4.1 | Main Settings row descriptions wrap (multi-line), all form factors. | Settings |
| S4.2 | Folded Duo: chevrons sit inside the content area, not under the system rail (respect the rail's safe area/margins). | Settings |
| S4.3 | Settings sub-pages drop the subtitle the main page already shows for them. | Settings |

### S5 — Section headings and scroll-edge fades

| ID | Item | Source |
|---|---|---|
| S5.1 | Modal section headers align to the content's leading edge (or the corner-radius end), not deep-inset. | Modals |
| S5.2 | Rivals: content fades as it scrolls under the pinned Song/Instrument Rivals headers. | Rivals |
| S5.3 | Find Rival modal: content fades under its header. | Find Rival |

### S6 — Page tools, bottom rail and glass controls

| ID | Item | Source |
|---|---|---|
| S6.1 | Leaderboards pager footer (first/back/page n of m/next/last): on Duo it joins the bottom rail with the Search button's height/radius, aligned like Songs' Filter Songs/Sort/Filter. | Leaderboards |
| S6.2 | Pager controls become Liquid Glass on all form factors. | Leaderboards |
| S6.3 | Suggestions Filter uses Songs' filter icon; on Duo it may carry a "Filter" label. | Suggestions |
| S6.4 | Songs: Filter Songs field text/placeholder and search icon are white, not gray. | Songs |
| S6.5 | Folded Duo: the Songs tool row spans exactly the song-card width (generic content-width alignment, no hardcoded width). | Songs |

### S7 — Suggestions continuation and loading indicator

| ID | Item | Source |
|---|---|---|
| S7.1 | Fetch further ahead so a fast scroll cannot consistently reach the end. | Suggestions |
| S7.2 | Loading-more footer: small white arc spinner, centered; container grows → spinner fades in → content ready → spinner fades out → container shrinks → new suggestions fade in. App-standard spinner fade timings, all form factors/orientations. | Suggestions |

### S8 — Band pages layout

| ID | Item | Source |
|---|---|---|
| S8.1 | Band pages follow solo profile pages' unfolded/partial-fold (Duo) layout and design; design + implementation pass. | Band pages |

---

## 3. Process and status

1. **Research/design** (Opus 5.5 high): one agent per track writes `research/S<n>.md` with root causes (file:line), the canonical owner and blast radius, the decision (HIG/web/pattern citations), an implementation spec and a test spec. No source edits.
2. **Orchestrator review**: resolve cross-track conflicts, file ownership, implementation waves.
3. **Implementation** (MAI-Code-2 xhigh): one agent per wave in its own worktree; small cohesive commits with `Release-Note-iOS:` trailers.
4. **Testing** (GPT-6.1 Terra): UX + accessibility tests, simulator verification across slab iPhone, Duo folded/unfolded, iPad.
5. **Integration** into this branch; PR to `master`.

| Track | Research | Implementation | Testing | Notes |
|---|---|---|---|---|
| S1 Scroll/tab-bar policy | done ([S1](research/S1.md)) | merged | done (T1–T4) | `UKScrollSurfaces` bases + guard; tab-bar rule renumbered R40 |
| S2 Account chrome/badge | done ([S2](research/S2.md)) | merged | done (T1–T4) | account-menu rule renumbered R41 |
| S3 Nav ownership/headers/background | done ([S3](research/S3.md)) | merged | done (T1–T4) | R37/R38 |
| S4 Settings layout | done ([S4](research/S4.md)) | merged | done (T1–T4) | |
| S5 Headings/fades | done ([S5](research/S5.md)) | merged | done (T1–T4) | |
| S6 Page tools/rail/glass | done ([S6](research/S6.md)) | merged | done (T1–T4) | content-column rule renumbered R39 |
| S7 Suggestions loading | done ([S7](research/S7.md)) | merged | done (T1–T4) | step-0 physical baseline and device p99 gate need a physical device |
| S8 Band pages | done ([S8](research/S8.md)) | merged | done (T1–T4) | |

## 4. Answers and decisions

### Orchestrator decisions (2026-12-07)

- **Host note:** the `apple-hig` skill is not installed on this host; research cites public HIG pages and the HIG passages already quoted in repo docs. Implementers re-route with the skill if their host has it.
- **S5:** accepted as written. Option (a) for modal headings (align with row content, 36 pt from the sheet edge on the 16 pt gutter). One `UKPinnedRowFade` engine for pages and modals; Find Rival, What's New, Feedback and Privacy adopt it; the new guard requires every `UKModalScrollProviding` conformer to adopt or be listed as exempt.
- **S6:** the pager stays page-owned board chrome and is placed on the Duo Search row by `BottomSearchFieldPlacement` (no shell "pager" tool kind). `UKPageToolAppearance` is the single glass owner for pager, Songs/Shop/Suggestions tools. Glass on the pager is an owner-approved variant of surface-materials R1/R2. One `ContentColumnInsets`/`UKContentColumnProviding` guide aligns bottom rows to cards (shared with S4).
- **S7:** accepted as written (2-batch look-ahead, runway 6/10 viewports, chain budget 6, `.boundary` trigger, zero-yield cap 10, shared `UKLoadMoreFooter` under load-transition R17 with 150/400/500 ms timings).
- **Waves:** S7 and S5 implement first (independent). S2 rebases on S5 (both touch `UKNotifications.swift`). S6 waits for S4's rail-inset design (shared content-column guide).
- **S4:** accepted as written. `UKSectionStack` becomes the only writer of horizontal page `additionalSafeAreaInsets` (per pane, every page in each nav, pure `UKPageSafeAreaPolicy`); untitled topic sections drop the subtitle, with a `note:` for guidance that differs from the list row; `settleWrappedText(in:)` replaces the one-pass remeasure; repo-owned `hinge:` driver step. S6 consumes the corrected safe area and must not write horizontal insets.
- **S8:** accepted as written. Band Detail adopts the Profile `.readablePair` grid through a shared `UKProfilePageBody`; supersedes the #555 decision; band pages stay in their owning tab (not re-homed to Songs).
- **Waves (revised):** S4, S6 and S8 implement in parallel with S5/S7. Merge order S5 → S7 → S4 → S6 → S8; later merges rebase on earlier ones. S6 leaves `UKSuggestionsViewController` continuation/footer code to S7 and chrome placement files to S2/S3 except where its spec names them.
- **S3:** accepted as written, including Q1–Q6 defaults (only the selected player's own profile moves to Songs; reset Songs to `Songs › Profile` when opened from another tab; inline-large leading root titles on iPad; window-owned background mode via `UKBackgroundProviding`). S3 also applies `role: .root` to Band Detail's title (one line) so S8 doesn't have to; S8 adds no background registration. S2's avatar menu must open Profile/Notifications through `openRoute`.
- **S1:** accepted as written (no indicators on any app-owned UIKit scroll surface through `Common/UKScrollSurfaces.swift` UK base classes and two guards; macOS keeps system scroll bars; `tabBarMinimizeBehavior = .never` at the root; top nav-bar minimization unchanged, Q4). Because S2–S8 were already implementing, S1 merges **last** and its guard sweeps any raw scroll surface they added.
- **S2:** accepted as written (avatar menu only on standard horizontal tab bars; system `UIBarButtonItem.badge`; Profile item goes through `chromePressProfile()`, which S3 routes; observed = ≥ 90% visible, flushed at scroll idle; flyout Close plain via `UKSystemClose.Surface`). Merges after S5 and S3.
- **Research agents S1/S2** crashed (provider exit 1) after writing their docs; the docs were complete and were imported from their worktrees.

## 5. Log

- 2026-12-07 — Plan written; research wave launched.
- 2026-12-07 — Baseline gates on `9e6e14170`: `pattern_guard` 0 errors, `check_docs` 0 errors. The web source was missing on this host; shallow-cloned `SFenton/FortniteFestivalLeaderboardScraper` master (read-only) at the documented path `~/repos/FortniteFestivalLeaderboardScraper`.
- 2026-12-07 — S5, S6, S7, S8, S4 research landed; S5/S7 implementation started, then S4/S6/S8.
- 2026-12-07 — S3 research landed; S3 implementation started.
- 2026-12-07 — S1/S2 research imported; S1/S2 implementation started. All eight tracks are implementing.
- 2026-12-07 — All eight implementations landed and were merged in order S5 → S7 → S4 → S3 → S6 → S8 → S1 → S2 (S2 finished after S1). Rule-number collisions in `page-tools-and-nav-chrome` resolved: R37/R38 S3, R39 S6 (content column), R40 S1 (tab bar never minimizes), R41 S2 (account menu); references and guard messages updated. S5's `UKPinnedFade*` surfaces now subclass S1's `UKScrollView`/`UKCollectionView`.
- 2026-12-07 — Integrated gates on `cfe4e2d90`: `pattern_guard` 0 errors (1 known-debt warning), `check_docs` 0 errors, `swift build --build-tests` and `ios_sim.py build` pass. `swift test`: 13 hosted failures; 10 fail identically on master `4779e7781`, the other 3 pass in isolation (load flakes). Terra test lanes T1 (slab iPhone + iPad) and T2 (Duo) launched.
- 2026-12-07 — Known evidence gaps: Duo unfolded/book pose switching needs a macOS Accessibility permission this host lacks (agents used debug-simulated unfolded windows); the `apple-hig` skill is not installed here (public HIG pages cited).
- 2026-12-07 — T1 (slab iPhone + iPad) finished: S2, S5, S7, S8 pass; fixes cherry-picked for the S1 test integration, white Songs search foreground (S6), retained-chrome/continuation journeys (S2/S7) and the iPad-rotation Settings journey (S4). One open item: Band Detail's accessibility audit reports an unattributed zero-frame "Potentially inaccessible text"; lane T3 compares it with master and fixes it if it's a regression. T2 (Duo) was blocked by shared simulator capacity after partial passes (folded titles, fold-back rail clearance, Rivals fades, folded pager/filter/card alignment). Its Duo journey repair was cherry-picked, and lane T4 reruns the remaining Duo journeys. All lane commits were rewritten to the no-reply email; head `37920fbe1`.
- 2026-12-07 — T3: the Band Detail audit's unattributed "Potentially inaccessible text" also fails on master `4779e7781`. Master reaches the audit only after an older title assertion is bypassed. So it is pre-existing, not an S3/S8 regression. iPad Band Detail also reports pre-existing unattributed text clipping. No waiver was added; this pass leaves it open as known debt, a follow-up candidate.
- 2026-12-07 — T4 (Duo) passed S1–S3 and S7, including nine unfolded root titles and footer centring in book pose. It repaired test assertions for S4–S6 and S8 (frame rounding, fixture coverage, registering the hosted Settings layout test). Final head gates: `pattern_guard` 0 errors, `check_docs` 0 errors, `swift build --build-tests` passes; the source tree is identical to the one T4 verified with `ios_sim.py build`, unit tests and UI journeys.
- Open after this pass: the pre-existing Band Detail audit debt (T3); S7's physical-device p99 gate; real Device Hub pose switching for Duo, which needs a macOS Accessibility permission on this host. Agents used the `hinge:` driver and simulated unfolded windows instead.
