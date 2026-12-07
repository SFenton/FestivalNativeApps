# iOS / iPhone Duo bug pass (December 2026)

Tracking file for the post-#877 bug pass. Section 1 is the owner's original ask, verbatim. **Never edit Section 1.** Sections 2–4 track how the asks are coalesced, researched, implemented and tested.

- Branch/worktree: `t3-53db1640-09d3c3dc96132e47` (base `5a5325722`, #877)
- Research/design: Claude Opus 5.5 (high) sub-agents → `plans/2026-12-ios-bug-pass/research/R<n>.md`
- Implementation: MAI-Code-2 (xhigh) sub-agents
- Testing: GPT-6.1 Terra sub-agents
- Autonomy: approved for autonomous iteration, related extra work and architecture cleanup.

---

## 1. Original ask (verbatim, 2026-12-06)

> We recently merged up a large iOS pass that featured performance updates. We're now going to focus on a bug pass.
>
> SETTINGS:
> - Selecting a setting highlights the main setting in a weird blue (especially visibile in split view on iPhone Duo). Not neccessary *or* desirable- don't highlight the selected setting at all.
> - If all Settings content fits in a page (e.g. App Settings, split view, iPhone Duo), it doesn't need to be able to scroll- pages (app-wide) only need to scroll if their content overextends the page they're on.
>
> SONGS PAGE:
> - Folded iPhone Duo: a "..." appears, and all that's behind it is the hamburger button.
>   - 1) If we only have one button behind more- shouldn't more just be that button? This doesn't make any sense from a UX perspective.
>   - 2) On every page, we should only show Hamburger *or* Back, and both should *always* appear before the notifications/profile rail on iPhone Duo.
> - Filter/Sort buttons, as well as Filter Songs textbox, don't appear to have the same vertical height as the search button in the rail. They should (and this will therefore impact the border radius of those controls as well)
> - When filter/sorts are active, don't need the little checkmark icon anchored to the buttons.
> - When filtered to an instrument that doesn't have a score, I see "No Lead score for SFentonX" on my song rows. Is that how web behaves? I don't feel like it is.
>
> SONGS FILTER MODAL:
> - Remove "General" and "General Filters..." and "Player Scores" and "Score and..." text/containers. Use sticky headers like the Notifications modal.
> - "Filter Songs" header has no soft edge/etc. like notifications modal does- content just scrolls under it.
> - Clicking a row (Year, Duration, etc.) should take you to a modal sub-page instead of expanding/collapsing content.
>   - Same with Individual charts, All Enabled Charts, etc.
> - Instrument should use the icon-based selector we use elsewhere in the app.
> - Do a p99 120Hz pass on Filter modal and sub-pages. Do we have tests for that/did we test before?
>
> SONGS SORT MODAL:
> - Sort Direction: Up/Down toggle should animate like the system toggle does (e.g. a nice little bounce, then the selected option moves to the other). Are there any system APIs we can use? OSS projects/references?
> - Same header issues as Filter modal. What can be genericized here such that all modals (notifications, sort, filter) all get the same default treatment?
> - When a profile is selected and we're filtered to a specific instrument, we're missing several sorts (% diff from max score, max score diff from max score, etc.); there's only three filtered instrument sort modes available here.
>   - In general, check for parity with web app
> - Do a p99 120Hz pass here too.
>
>
> NOTIFICATIONS:
> - If I scroll too quickly down notifications, sometimes chips ("New High Score", etc.) overlap, or titles won't render, elements get cut off, etc.
>   - Why?
>   - How do we prevent that from happening while retaining p99 120Hz?
> - I scroll to the bottom and clear notifications (SFentonX). I close notifications. I re-open them. I close them without scrolling. Notifications shows a "1" and then clears.
>
> ITEM SHOP
> - Item Shop still has a frosted header while scrolling instead of the soft-edge that most/all other pages have.
> - Even when no filters or sorts are active (beyond the default), the icons are blue.
> - On iPhone Duo, filter/sort should be in a "bottom rail" like they are on Songs List, for UX parity.
>
> SUGGESTIONS:
> - Same Menu complaint as above, but now with a Filter button combined with Menu. To be clear: Menu/Back should *never* be in the same rail as another control.
> - Filter should be in bottom row here like Songs on iPhone Duo for visual consistency. How do we make this generic and re-usable across pages (like Item Shop and Songs mentioned above)?
> - While Suggestions is much smother, I feel like I have to get to the bottom of the screen now to load more content. How can we more proactively load suggestions such that the user never feels like they have to make it to the bottom of the screen to load more?
>   - This is even more evident on iPhone Duo, which runs out of Suggestions much faster when unfolded.
> - Filter Suggestions has the same header issues.
> - Reset Filters doesn't use the same destructive red text/options as other Filter/Sort modals- how do we allow reusability there?
> - p99 120Hz pass here.
>
> LEFT-NAV FLYOUT:
> - "Deselect" is too... tall? I'm not sure, but it looks "bigger" than our username. How can we visually make it so that the username (which it and the icon are fine) appears more "important" than Deselect, while allowing people to deselect?
> - Can we use a system close button ("X") in the header like our modals?
>   - In fact, is is Apple-design for us to, on iPhone Duo, have the left-nav flyout appear *as* a modal that we can close from the controls rail, or should we keep it a left-nav flyout?
>   - If we keep it as-is- corner radiuses should change based on orientation. Folded portrait needs smaller border radii for top left/bottom left, for example, to match the sharper corners; can/would change on rotation/fold orientation.
>
> RIVALS:
> - "Song Rivals" is fine but should be a sticky section header; we should also have "Instrument Rivals" above the Lead/Bass/... sections
>
> RIVALS/LEADERBOARDS:
> - Rivals and Leaderboards pages should be children of the Compete tab, not whatever tab they were navigated from to.
>
> LEADERBOARDS:
> - Potentially generic to multiple pages, may need an overall generic fix:
>   - Open Leaderboards page
>   - Click "View All Leaderboards" on Lead
>   - Observe on unfolded iPhone Duo, back button appears in system rail *and* in left-side page in header. It should only appear in the system rail.
> - Potentially generic to multiple pages, may need an overall generic fix:
>   - Fold iPhone Duo
>   - Open Leaderboards page
>   - Click "View All Leaderboards" on Lead
>   - Unfold iPhone Duo
>   - Observe back, notifications, profile, and quick links in header on left side *and* in system rail
>     - All of these controls on unfolded iPhone Duo should *only* appear in the system rail.
> - I am not sure how I did this, but last night I was able to get to "Lead Rankings" without a split view. It showed two columns: 1,3,5,7... on left, 2,4,6,8... on right.
>   - This is very visually confusing.
>   - Are we *supposed* to be able to get to this view anywhere in the app? If not, how did I get there?
>   - If we *are*, would it make more sense for this layout to use "song-row" ish views, where we have individual rows for entries? I think the column split makes sense and the odds-left evens-right could work this way.
> - Right-side splitview header (Bass Rankings, etc.) does not center its header
> - "{Instrument} Rankings" should show instrument icon to left of header text
> - Unknown User rows don't have a chevron and the scores/ {num / num} text becomes misaligned from other rows
>
> GENERAL:
> - If we added an app setting to control card opacity, without doing any p99 testing, how would that impact our app's performance?
>
> You are to:
> - Write this entire initial plan out to markdown that we can track progress on, so as context compacts, we always have the original ask
> - Analyze all asks, coalesce related asks, and come up with a final research/design tasklist
> - Delegate subagents for research/design on the tasks you decide to Opus 5.5 high
> - Based on the results of those subagents, delegate implementation to MAI-Code-2 xhigh
> - Testing will be done with 6.1 Terra sub-agents.
> - You are approved for autonomous iteration and implementation as you go- if you see extra work related to our asks, architecture cleanup, etc., you are approved to go for it.

---

## 2. Coalesced research/design tracks

Every owner bullet maps to exactly one item ID. Questions the owner asked ("Why?", "Do we have tests?", "Is that how web behaves?") are answered in the research doc and summarized in §4.

### R1 — Navigation chrome and rails (Duo-first, app-wide)

Owner: shell chrome (`UIKit/App/Chrome`, `UIKit/App/Shell`, `UKRootViewController+*`, per-page chrome hooks).

| ID | Item | Source |
|---|---|---|
| R1.1 | Overflow "…" holding a single control must become that control (Songs, folded Duo). Generic rule for every overflow. | Songs |
| R1.2 | Exactly one of Menu (hamburger) or Back per page; on Duo it always sits before the notifications/profile rail. | Songs |
| R1.3 | Menu/Back never shares a rail with another control (Suggestions: Menu + Filter). | Suggestions |
| R1.4 | Generic, reusable **bottom page-tools rail** on Duo (Songs precedent) adopted by Item Shop (Filter/Sort) and Suggestions (Filter). | Shop, Suggestions |
| R1.5 | Unfolded Duo: pushed page (Leaderboards → View All on Lead) shows Back in the system rail **and** in the left page header; only the system rail. | Leaderboards |
| R1.6 | Fold → push → unfold leaves Back, notifications, profile and Quick Links in the left header **and** the system rail; on unfolded Duo they appear only in the system rail. Generic chrome re-evaluation on pose change. | Leaderboards |
| R1.7 | Rivals and Leaderboards pages are children of the Compete tab regardless of the tab they were opened from. | Rivals/Leaderboards |

### R2 — Page-tool controls styling and scroll edges

Owner: `UKPageTools`, `UKFloatingPageTools`, `UKBottomSearchField`, Songs/Shop chrome, `UKEdgeFades`.

| ID | Item | Source |
|---|---|---|
| R2.1 | Filter/Sort buttons and the Filter Songs field match the rail search button's height; corner radius follows the height. | Songs |
| R2.2 | No checkmark badge on active Filter/Sort buttons. | Songs |
| R2.3 | Item Shop Filter/Sort icons are tinted only when a non-default filter/sort is active (default state is neutral). One shared "active" rule. | Shop |
| R2.4 | Item Shop header uses the shared soft scroll edge, not a frosted header. | Shop |

### R3 — Shared modal shell + Songs Filter modal redesign

Owner: `UKSheet`, `UKSongsFilterSheet`, `UKSongsForm`, `UKSuggestionsFilterViewController`, `UKNotifications` (header), `UKInstrumentSelector`, `UKSections`.

| ID | Item | Source |
|---|---|---|
| R3.1 | One generic modal treatment (Notifications precedent): soft-edge header that content scrolls beneath, sticky section headers. Applied to Notifications, Songs Filter, Songs Sort, Suggestions Filter (and any other sheet). | Filter, Sort, Suggestions |
| R3.2 | Remove "General"/"General Filters…" and "Player Scores"/"Score and…" containers/subtitles; use sticky section headers. | Filter |
| R3.3 | Row tap (Year, Duration, Individual charts, All Enabled Charts, …) pushes a modal sub-page instead of expanding inline. | Filter |
| R3.4 | Instrument filter uses the icon-based instrument selector. | Filter |
| R3.5 | Reusable destructive "Reset" action used by every filter/sort modal, including Suggestions Filter. | Suggestions |

### R4 — Songs sort and row parity with web

Owner: Songs sort sheet/model (`UKSongsForm`, FestivalCore sort), `UKSongRowView`, `UKSongMetadataViews`.

| ID | Item | Source |
|---|---|---|
| R4.1 | Sort Direction toggle animates like a system toggle (bounce, selection moves). Research system APIs and OSS references. | Sort |
| R4.2 | With a selected profile and a filtered instrument, offer every web sort mode (% diff from max score, max score diff, …). Full sort-mode parity audit with web. | Sort |
| R4.3 | "No Lead score for SFentonX" on rows when the filtered instrument has no score: confirm web behavior and match it. | Songs |

### R5 — Notifications correctness under fast scroll

Owner: `UKNotifications`, `UKIdentityReuse`, notification badge/read state.

| ID | Item | Source |
|---|---|---|
| R5.1 | Fast scroll: chips overlap, titles don't render, elements clipped. Root cause ("Why?") and a fix that keeps p99 120 Hz. | Notifications |
| R5.2 | Clear at bottom → close → reopen → close without scrolling shows a "1" badge that then clears. Root cause and fix. | Notifications |

### R6 — Leaderboards and Rivals content

Owner: `Features/Leaderboards`, `Features/Rivals/UKRivalsViewController`.

| ID | Item | Source |
|---|---|---|
| R6.1 | Single-pane "Lead Rankings" two-column odd/even layout: is it reachable by design, how was it reached, and what should it be (row-based, column split)? | Leaderboards |
| R6.2 | Right split-pane header ("Bass Rankings") is centered. | Leaderboards |
| R6.3 | "{Instrument} Rankings" header shows the instrument icon before the text. | Leaderboards |
| R6.4 | Unknown User rows: chevron/trailing alignment consistent with other rows (score and n/n columns align). | Leaderboards |
| R6.5 | Rivals: "Song Rivals" becomes a sticky section header; add an "Instrument Rivals" sticky header above Lead/Bass/… | Rivals |

### R7 — Settings, app-wide scrolling and the left-nav flyout

Owner: `Features/Settings`, `UKDrawerViewController`, shared scroll containers.

| ID | Item | Source |
|---|---|---|
| R7.1 | Settings: no selected-row highlight (incl. Duo split view). | Settings |
| R7.2 | App-wide: a page scrolls/bounces only when its content overflows the page. | Settings |
| R7.3 | Flyout: username reads as more important than Deselect; Deselect stays available. | Flyout |
| R7.4 | Flyout: system close ("X") button in the header like modals. | Flyout |
| R7.5 | Flyout on Duo: HIG decision — keep a leading flyout or present as a modal closed from the controls rail. | Flyout |
| R7.6 | If kept: corner radii follow orientation/fold pose (folded portrait has sharper leading corners). | Flyout |

### R8 — Performance and loading

Owner: perf harness (`UIKit/Perf`, `tools/ios_flick_ab.sh`, `tools/uikit_perf.py`), Suggestions continuation.

| ID | Item | Source |
|---|---|---|
| R8.1 | Suggestions loads proactively so the user never reaches the bottom waiting (worse on unfolded Duo). | Suggestions |
| R8.2 | p99 120 Hz pass: Songs Filter modal and sub-pages, Songs Sort modal, Suggestions Filter, Suggestions. Do tests exist? Were these surfaces measured before? | Filter, Sort, Suggestions |
| R8.3 | Analysis: performance impact of a user setting for card opacity (no p99 testing yet). | General |

---

## 3. Process and status

1. **Research/design** (Opus 5.5 high): one agent per track writes `research/R<n>.md` with root causes, owning files, the decision (with HIG/web/pattern citations), an implementation spec and a test spec. No source edits.
2. **Orchestrator review**: resolve cross-track conflicts, fix file-ownership boundaries, order implementation waves.
3. **Implementation** (MAI-Code-2 xhigh): one agent per wave/track in its own worktree; small cohesive commits.
4. **Testing** (GPT-6.1 Terra): UX + accessibility tests, simulator verification (Duo poses), perf where applicable.
5. **Integration** into this branch; PR to `master`.

| Track | Research | Implementation | Testing | Notes |
|---|---|---|---|---|
| R1 Nav chrome & rails | done ([R1](research/R1.md)) | done (implementation branch) | unit/hosted done; device matrix pending test agent | |
| R2 Page-tool styling | done ([R2](research/R2.md)) | done (implementation branch) | unit/hosted done; device matrix pending test agent | |
| R3 Modal shell + Filter | done ([R3](research/R3.md)) | pending | pending | |
| R4 Sort + row parity | done ([R4](research/R4.md)) | pending | pending | |
| R5 Notifications | done ([R5](research/R5.md)) | pending | pending | |
| R6 Leaderboards/Rivals | done ([R6](research/R6.md)) | pending | pending | |
| R7 Settings/scroll/flyout | done ([R7](research/R7.md)) | pending | pending | |
| R8 Perf & loading | done ([R8](research/R8.md)) | pending | pending | |

---

### Orchestrator decisions (2026-12-06, after research)

- **Waves:** I1 = R2 then R1 (one agent: shared chrome files); I2 = R3; I3 = R4 (rebases onto R3's shell for the sort `build()`); I4 = R5; I5 = R6; I6 = R7; I7 = R8. Each in its own worktree; orchestrator merges in order R5 → R3 → R4 → R2/R1 → R6 → R7 → R8.
- **R3 D4:** sub-pages show Back only (HIG Sheets/Modality). **D5:** one "Scores & Full Combos" heading. The owner asked for the word "General" to go: the first sticky heading is **"Song Details"**.
- **R7.1 widened (pattern first):** no visible selected-row highlight in *any* split master list (Settings, Rivals, Leaderboards, Song Detail via `UKSplitSelection`); keep the `.selected` accessibility trait.
- **R7.5:** keep the leading flyout on Duo (not a modal).
- **R4.2-D3:** keep web's missing-scores ordering; fix `pages/songs/spec.md` text.
- **R8.1:** the post-filter top-up is approved as a documented design decision in `pages/suggestions/ios.md`.
- **R2.3:** Apple-only change from gold-when-active to neutral default / blue-fill active; Android/Windows follow-up issues to be filed with R4.3's.
- **R6.1:** keep two columns, one card per row; requires the leaderboards p99 gate.

## 4. Answers to the owner's questions

Short answers; the research docs have the evidence (file:line).

**Songs: "No Lead score for SFentonX" — is that how web behaves?** No. Web renders only the song info for an unscored chart (`SongRow.tsx:271`). Native adds the line in `SongRowPresentation.swift:199` (and `SongProfileSummary.swift:65`). R4.3 removes it, the "not charted" line and the intensity meter on unscored rows; loading/syncing/failed/paused messages stay. Android and Windows have a similar "No score" text → follow-up issues. ([R4](research/R4.md))

**Sort: missing modes with a profile + instrument.** iOS/macOS have 8 modes, web has 16. The 8 missing (Percentage, Season, Intensity, Difficulty, Max Score %, Max Score Diff, Has FC, Last Played) all use data we already load; no new endpoint. ([R4](research/R4.md))

**Sort Direction animation — system APIs / OSS?** `UISegmentedControl` only gets the bouncy sliding glass on iOS 26+, may override our purple under Liquid Glass and can't carry per-segment test IDs; `UISwitch` means on/off, not up/down. Chosen: keep our control and add a sliding purple indicator driven by `UIView.animate(springDuration:bounce:)` / `UISpringTimingParameters(duration:bounce:)` (iOS 17, same springs as system controls), a one-shot `addSymbolEffect(.bounce)` on the new arrow, and `UISelectionFeedbackGenerator`; Reduce Motion → crossfade + haptic. OSS reference: gmarm/BetterSegmentedControl (same technique; not worth the dependency for two segments). ([R4](research/R4.md))

**What can be genericized across modals?** A shared `UKModalListViewController` (native compositional list): Notifications-style sticky section headers, the pinned-heading fade under the title, in-sheet drill-down sub-pages, a shared destructive `addResetSection(title:hint:identifier:action:)`. Songs Filter/Sort, Shop Filter/Sort, Suggestions Filter and History Sort move onto it; Notifications shares its heading/fade engine. Why Filter "had no soft edge": the system soft edge is there but invisible over the glass sheet and opaque cards — Notifications instead fades rows under pinned headings. ([R3](research/R3.md))

**Notifications fast scroll — why?** Each row is measured once and laid out separately, and they don't always use the same inputs: the chip flow sizes its height from one width but places chips using another (chips overlap the next row, since cells don't clip); since #877 the title is the most compressible view, so any height deficit collapses it to 0 (missing titles); fresh rows can be rebuilt after measurement; and the 44 pt estimate vs ~110–200 pt rows amplifies it. A fling creates many fresh rows within a few frames, so the mismatch reaches the screen. It is not the 120 Hz code. Fix removes layout work (one width source, non-collapsible title, traits bound before measuring), so p99 is retained. ([R5](research/R5.md))

**Notifications "1" after clear/reopen — why?** The seen-ID store trims to 200 with `Set.suffix(200)` (arbitrary order) and never prunes IDs that left the 50-row feed, so once past 200 a close can forget rows you just saw; they come back unread on reopen and clear on the next close. Web keeps exactly the seen IDs still in the feed. Fix: same as web, and clear the bell when dismissal starts. ([R5](research/R5.md))

**Lead Rankings odd/even columns — supposed to be reachable? How did I get there?** Yes, by design: full-width rankings in a wide landscape window (iPad landscape, unfolded Duo landscape/book) pair rows #1|#2, #3|#4, but each column was drawn as one tall card, so it read as two lists. Most likely path: the Global Rank / Total Score Rank tile on Statistics or a profile, or a rank notification — both push Full Rankings full width with no list beside it. Fold → View All → unfold may also leave it full width (R1.6). Decision: keep two columns, one card per row (reads across, VoiceOver 1,2,3…). ([R6](research/R6.md))

**p99 120 Hz on Filter/Sort/Suggestions Filter — do we have tests, did we test before?** Suggestions page: yes, it passed on the iPhone 18 Pro on 2026-12-04 (#877), but that harness waits for continuation so it can't catch "had to reach the bottom". Songs Filter, its sub-pages, Songs Sort and Suggestions Filter: never measured — no harness page keys, witness or simulator surface could open a sheet. R8 adds sheet page keys and workloads. ([R8](research/R8.md))

**Suggestions — why do I have to reach the bottom?** Continuation only triggers within 600 pt of the end, only while the list is moving; a fast fling coasts ~2,250 pt, so it hits the end before the batch arrives; nothing loads while stationary; strict filters can add almost nothing per batch; unfolded Duo's two columns make each batch half as tall. Fix: velocity-aware runway, column-aware, chained continuation, stationary trigger and a post-filter top-up. ([R8](research/R8.md))

**Card-opacity setting — perf impact without p99 testing?** Done right, no measurable difference: cards are a solid tint colour at α 0.68 with no blur/mask, and blend cost doesn't depend on alpha (fully opaque is equal or cheaper). Done wrong (view/layer `alpha` → group opacity offscreen pass per card, per-card blur, live slider commits) it could erase #877's gains. Safe path: discrete steps, set only the tint colour's alpha in `RowCardStyle`, accessibility overrides still win, then a device A/B before claiming "no impact". ([R8](research/R8.md))

**Flyout on Duo — modal or flyout?** Keep the leading flyout: HIG Modality/Sheets treat navigation as non-modal and HIG iPhone Duo asks for the same hierarchy across poses. Corners become pose-aware; Close uses the system X; Deselect becomes a smaller neutral control inside a 44 pt target. ([R7](research/R7.md))

## 5. Log

- 2026-12-06 — Plan written; research wave launched.
- 2026-12-06 — All 8 research docs landed; implementation wave launched.
- 2026-12-06 — Filed Android/Windows follow-ups #878 and #879 (R4.3 unscored rows, Last Played, R2.3 trigger fill).
- 2026-12-06 — Host disk filled (125 MB free); I1–I5 and I7 were interrupted. Freed 817 GB by pruning merged worktrees and branches and stale session build caches. I6 (R7) had finished on t3/8f366722. Resumed the rest in their existing worktrees as I1b (22ccf40b), I2b (d72ab02f), I3b (8b22455f), I4b (c80b5718), I5b (91f2bf81) and I7b (7ae9656b).
- 2026-12-06 — Root cause of every agent's simulator bootstatus 148: Xcode 27.3 removed the iOS 26.5/27.0/27.1 runtimes, so the shared product UDIDs no longer exist. Created FST iPhone 18 Pro, iPad Pro 11, iPhone Duo (FST) and Pro Max devices on iOS 27.3, mapped in ~/.fst-sim-devices.json; ios_sim.py reads host overrides (8cef3a022). Verified boot and Songs screenshot. R4 (d60f4b417), R6 (e0a5c96ea), R7 (4681cfa2a) and R1/R2 (d37d8420f) are done; R5 is merged (da1f072d7).
- 2026-12-06 — R1/R2 implementation completed in the combined Apple bug-pass branch; device and accessibility journeys are queued for the test lane.
- 2026-12-06 — Merged R3, R4, R1/R2, R6 and R7 (doc and contract conflicts only). pattern_guard caught R3's UKModalList and R6's Rivals forcing vertical bounce against R7's overflow rule; fixed. swift build, the iOS build and build-for-testing pass. Launched Terra test lanes: Songs (R3/R4/R2), Chrome (R7/R1/R2), Lists (R5/R6). Follow-up to consider: UKModalSectionHeader (R3) and UKPinnedSectionHeaderView (R6) are two pinned-heading implementations.
- 2026-12-06 — Merged R8 (bdb9d2027); renumbered its list-cell-reuse rule to R12. R8's form-build probe and sort scroll-ID line targeted the pre-R3 scroll form; moved the probe into UKModalListViewController.viewDidLoad and dropped the line (the modal list's `listIdentifier` already provides `fst.songs.sort.form`) (fe918595b). iOS build and build-for-testing pass. Launched I8 (perf key 29 + subpage-cycle on the R3 API) and the R8 Suggestions simulator test lane.
- 2026-12-06 — Closed the pinned-heading follow-up without consolidating: `UKPinnedSectionHeaderView` is the page-list heading (wraps `UKSectionHeaderView`, hinge lane; Songs, Rivals) and `UKModalSectionHeader` is the inset-grouped sheet heading (subheadline, optional icon, first-section lift). They are distinct styles, and section-headers.md (R15 vs R6.5) and modal-shell.md R21 already name each as canonical for its context.
- 2026-12-06 — Pushed as draft PR #880. Commit emails rewritten to the GitHub no-reply address (push privacy rule); re-run the same env-filter over origin/master..HEAD after merging any delegate branch.
- 2026-12-06 — Cherry-picked I8 (perf key 29 + subpage-cycle). Lists lane found an R6 regression: the Rivals hub's cards collapse and overlap after one drag, and Quick Links can't reach offscreen sections; fix delegated (F1). The R5 iPhone 18 Pro p99 run was inconclusive: the harness fires gesture 1 while the Notifications sheet is still presenting (zero travel), which rejects every capture; ungraded p99 was about 8.342 ms in both arms. Harness readiness fix and device re-run delegated (F2).
- 2026-12 (orchestrator): The Songs lane found that the Sort direction segments had a 36 pt accessibility frame. Fixed in `fe6860a9e`: the capsule still draws at 36 pt, but each segment's hit area and `accessibilityFrame` now extend to at least 44 pt. Also found six `#if os(iOS)` suites missing from `FestivalMobileUnitTests` in `project.yml`, so they had never compiled on iOS. ModalListShellTests no longer builds against the current API. Delegated F3 (MAI-Code-2) to register and repair them and add an `ios_sim.py unittest` command.
- 2026-12 (orchestrator): Cherry-picked the Lists lane's tests for Notifications fast flings and badge clearing, and for one card per row on wide boards. The iPad Filter audit's "potentially inaccessible text" with no attributed element is not a sheet bug. It disappears once the background fixture rows are removed, and the sheet audits clean in isolation, so it came from dimmed Songs text behind the form sheet. The test setup was changed to isolate the sheet; no product change.
- 2026-12 (orchestrator): The Lists lane found that the folded Duo Bass Rankings title drew left of the board: the painted center was 134 pt against the board's 191 pt. Root cause: `UKPaneTitleView` fitted its content to the bar width, so the content stretched to the 260 pt cap. Fixed in `fd2b397a9` by fitting at the compressed width; the new unit test fails before the fix and passes after on the iOS simulator, and the folded Duo screenshot is now centered. The Lists lane's Rivals regression journeys (`46d2b073f` on t3/e64e05f2) fail on the pre-fix base; I'll cherry-pick them with F1's fix.
- 2026-12 (orchestrator): Cherry-picked the R8 Suggestions journey (fast continuation, and first-card identity after Filter closes). It passes, with its AX5 audit, on iPhone 18 Pro, folded Duo and iPad. Still unverified: strict-filter top-up, cancellation of a load in flight under a sheet, VoiceOver announcements, and `UKObservedPageDragTests` on iOS, which waits on F3's `ios_sim.py unittest`. These go to an R8 follow-up test lane after F3 lands.
- 2026-12 (orchestrator): The Chrome lane (R7/R1/R2) is done and found no product bugs. I cherry-picked its 7 test commits: Settings split selection and overflow, drawer and sheet targets, folded Duo sheet dismissal, refresh, and rail and split journeys, plus fixture read counts in mock_service. They pass on iPhone 18 Pro, folded and unfolded Duo, and iPad. Still open: drawer radii at runtime, book pose, soft edges, Suggestions fitting, the AX5 rail audit, and two unattributed text-clipping warnings in a full folded-Duo audit. The Lists lane is also done: its tests are cherry-picked except the Rivals journeys (`46d2b073f`), which are held for F1. Remaining gaps from both lanes go to a follow-up test lane after F1 and F3.
- 2026-12 (orchestrator): F2 is cherry-picked. The perf driver now waits until a sheet is ready (`viewDidAppear`, end of the transition, content laid out, first batch and scroll range present, 45 s named timeout). One zero-travel first contact is counted as a warm-up; the gates are unchanged. On the iPhone 18 Pro, R5 Notifications contact p99 was 8.3420 ms on the baseline (n=319) and 8.3416 ms with the fix (n=338). Fast-coast p99 was 8.3419 and 8.3420 ms (n≈2408). Both **pass** the 8.3833 ms gate. Next on the device: the R8 Suggestions A/B, keys 26–28, sheet-cycle, toggle-cycle and key 29.
- 2026-12 (orchestrator): Cherry-picked F3: the six iOS-only suites are now in `FestivalMobileUnitTests`, and `python3 tools/ios_sim.py unittest --device D --only Suite [--rebuild]` runs host-app unit suites under the simulator lock. 27/27 pass and no product bugs were found. F3 had relaxed the Sort direction Reduce Motion test to "no spring", which hid a real bug: the crossfade's transition block still animated the thumb's slide. Fixed in `465a34e68` by applying the transform without animation inside the crossfade. The test now also asserts no transform or position animation; it fails before the fix and passes after on the iPhone simulator. The device queue's first baseline run failed with "Missing after screenshot" because a162372f9 predates F2's harness fix that keeps plans alive through the after screenshot. Restarted the queue against base `64751247a` (a162372f9 plus the readiness harness, the same baseline F2 used) and candidate `465a34e68`.
- 2026-12 (orchestrator): The Songs lane found that at AX5 the Individual Charts switches ("Missing Lead Scores", "Has Lead FCs") ran past the card's edge. Cause: `UKToggleRow`'s switch and its wrapping title both had 750 horizontal compression resistance, so Auto Layout squeezed the switch to 54 or 22 pt (natural width 61) instead of wrapping the title. Fixed in `799794ba1`: the trailing accessory now has required compression resistance in the toggle, radio and modal navigation-chevron rows, matching `SettingsToggleRow`. The new `ModalListShellTests.toggleRowKeepsSwitchInsideCardAtAX5` hosts the rows in a modal list at AX5; it fails before the fix and passes after. Rule recorded in modal-shell.md. This is the likely source of the Individual Charts journey's two unattributed Dynamic Type findings; re-run that journey when the Songs lane's commits are cherry-picked.
- 2026-12 (orchestrator): Device queue, partial results on the iPhone 18 Pro (base `64751247a`, candidate `465a34e68`). R8 Suggestions deep-flicks: fast-coast **passes** in both arms (p99 8.3407 ms on the baseline, n=1806, and 8.3415 ms on the candidate, n=2002). Contact **misses** in both arms with p99 16.67 ms: 4 slow intervals of 334 on the baseline and 10 of 348 on the candidate. The miss predates this branch; it is still being investigated. Keys 26 (Songs Filter) and 27 (Sort) deep-flicks are **N/A**: since R3 the sheet's root fits the iPhone, so under R7 it doesn't scroll, and the driver times out at its `range` stage after 45 s. Harness follow-up: report "fits, not applicable" instead of a timeout. Sheet-cycle, toggle-cycle and the key-29 subpages are still valid. The `-a` A/B arms were skipped because their labels collided with attempt 1; they will re-run with new labels.
- 2026-12 (orchestrator): The Songs lane found that on iPad, reopening Sort with Descending saved left the purple thumb under Ascending, although the text and the accessibility selection said Descending. Cause: `UKSortDirectionControl.layoutSubviews` assigned `thumb.frame` while the selection's translation transform was applied, and UIKit leaves `frame` undefined under a non-identity transform. Fixed by sizing the thumb with `bounds`/`center`. The new `UKSortDirectionControlTests.reopenedDescendingKeepsTheThumbUnderDescending` (repeated layout plus a resize) fails before the fix and passes after on the iPhone simulator. A sweep found no other persistent selection transform that is laid out through `frame`.
- 2026-12 (orchestrator): Cherry-picked the Songs lane's 8 test commits. Its 3 reported defects were already fixed by `fe6860a9e`, `799794ba1` and `b2d6ac7ab`. The two visual regressions (`testSortDirectionThumbAfterReopening` and `testIndividualChartsSwitchFitsAtLargestText`) fail before the fixes and pass after on iPhone and iPad.
- 2026-12 (orchestrator): Cherry-picked the Gaps lane's 2 test commits: an anonymous-ranking test that compared unlike row models, and the folded-rail and edge accessibility checks. The open items are recorded as decisions, not bugs:
  - Suggestions keeps `alwaysBounceVertical` because R7 allows it for pull-to-refresh; the brief's "no bounce" check was wrong.
  - Strict-filter fill is accepted when it stops within R8's chain budget and resumes on touch. It stays a GAP until there is a deterministic in-flight fixture, as do the loading announcements R8 §3.1 requires.
  - A Large Content Viewer long press opened Notifications on release, which is standard; showing the viewer itself is unverified.
  - The two folded-Duo AX5 "may clip" warnings are predictions: the filter field's single-line prediction (the screenshot shows it fits) and an unattached `UKRowLabel` from a partly hidden row.
  The lane's iPhone unit run had hosted failures: the notification chip flow, the fast-scroll overflow probe, two split/rail harness tests, Suggestions' compact first batch and two `UKCardViewTests`. The chip tests and the chip-measure change are new on this branch and were never run on iOS before. I-hosted (MAI-Code-2) triages each one as a product fix with proof before and after, or as a test correction with justification.
- 2026-12 (orchestrator): Cherry-picked F1, the Rivals hub overlap after scroll and Quick Links (`f324fdddb`). The overlap came from stale collection estimates for gate-mounted grids and unsafe cell detachment; Quick Links failed because of a frame lookup in window coordinates. Rivals now uses measured per-card items, stable reuse slots, reconfiguration after mounting, and jumps to offscreen sections through layout attributes. I also cherry-picked the Lists lane's Rivals journeys (`3e6b99114`), merging the conflicting tests by hand. The gates pass and `swift build --build-tests` is clean; pushed.
- 2026-12 (orchestrator): Re-ran the Songs, Shop, UKSongs and Rivals journeys on the iPhone simulator with the mock service. An earlier run had 59 failures, all from NSURLError -1004 because no fixture server was running. This run: 53 passed, 18 failed, 20 skipped. The T journey-triage lane (Terra) is sorting each failure against baseline `5a5325722`: present on the baseline, a test that asserts the old design, a fixture setup problem, or a branch regression. It reports regressions and does not fix product code.
- 2026-12 (orchestrator): Device queue, iPhone 18 Pro, candidate `465a34e68`:
  - Sheet-cycle **misses** on Songs Filter, Songs Sort and Suggestions Filter, with p99 41.67 ms (n = 1,635 to 2,536). Every slow interval is `Unknown` and none are app-late, with 20.8, 25 and 41.7 ms steps, so ProMotion is likely lowering the rate during system sheet animations. A baseline sheet-cycle arm is queued to separate this from a branch regression.
  - The Songs Filter toggle-cycle failed with "Missing in-app transition interval end", a harness issue.
  - The Songs Sort toggle-cycle was inconclusive (n = 90 < 300).
  - A third Suggestions A/B arm (`-c`) is queued.
- 2026-12 (orchestrator): The device queue's key-29 subpage-cycle captures could not be scored: "Invalid in-app transition begin marker". The driver mapped `subpage-cycle` to kind 0, which the scorer rejects. Fixed in `ff916ad9b`: subpage-cycle is now kind 3, and the scorer requires each marker's kind to match the plan's workload. The new pytest fails before the fix and passes after.
  The Songs Filter toggle-cycle failed because its `shop-available` switch moved to the Item Shop sub-page in R3. The driver threw "control not found" after it had written the begin marker, and the scorer reported only "missing end". F5 owns that fix, toggle-cycle on Filter sub-pages, and reporting sheets that fit (Songs Filter/Sort and the Year sub-page) as not applicable.
  Still open:
  - The Individual Charts sub-page scroll left one `NativePageDrag` interval open.
  - The Suggestions Filter toggle misses at exactly 16.67 ms (60 Hz) while system switches animate; a baseline arm is needed.
- 2026-12 (orchestrator): Cherry-picked F4 (`5b0d32798`). On iPhone, the Sort direction's adjacent title and detail labels triggered XCTest's unattributed "Potentially inaccessible text" (`elementDetection`). The two labels are now one `.staticText` element ("Descending, Z–A, high to low"); the arrow buttons keep their labels, selected traits and 44 pt targets.
  On iPad, the same finding came from dimmed Songs text behind the form sheet. `194344bd8` had already set `FST_UI_TEST_FULL_SCREEN_SHEETS`, but no product code read it, so that isolation did nothing. F4 adds the Debug-only hook in `UKSheet`. Trade-off: iPad sheet audits run at full-screen width, and form-sheet width stays covered by the layout journeys.
  Results: iPhone Shop Sort and Songs Sort reopen audits 2/2, iPad 2/2, `UKSortDirectionControlTests` 4/4. The thumb fixes (`placeThumb` with bounds and center, and Reduce Motion's `performWithoutAnimation`) are preserved.
- 2026-12 (orchestrator): Third R8 Suggestions A/B arm (`-c`) on the iPhone 18 Pro. Both arms **pass**: contact p99 8.3416 ms on the baseline (n=320) vs 8.3418 ms on the candidate (n=324), and fast-coast 8.3414 vs 8.3417 ms (n≈1,800–2,000). Arm `-b` missed contact in both arms, so the earlier miss is run-to-run noise at the 16.67 ms boundary and was already there before this branch. **Suggestions perf: no regression.**
  The baseline sheet-cycle arms (`64751247a`) could not be scored ("Missing after screenshot"): that baseline's harness keeps only scroll plans alive through the after screenshot. A fair transition A/B needs a baseline built from `5a5325722` with the current perf driver and tools transplanted in. That, and checking whether idle settle frames (41.7 ms, max 371 ms) are being graded as slow intervals, go to the follow-up harness lane after F5.

#### 2026-12-06 — K29 Individual Charts open drag interval (`47020e81c`)

- v1 trace (`k29-score.individual-scroll`): 20 gestures, 10 `NativePageDrag` Begin (forward flicks only), 0 End, 0 coasts → scorer "Missing shared page interval end".
- Fix: the drag witness now closes as invalid when UIKit ends the pan without `willEndDragging` (async after `.ended`), when a new touch supersedes it, and when its owner deallocates. Valid drags still close only from `willEndDragging`.
- v2 device run (`k29-score.individual-scroll-v2`, iPhone 18 Pro): 10 Begin / 10 End `completed=0`, each End ~2 ms after `PerfTouchGestureEnded` — proving the Individual Charts collection never reports `willEndDragging`/coast to the proxy. Now unscored with "Perf driver marker overlaps an earlier gesture contact" because reverse flicks (start offset 473 of a 543 pt range; deep-flicks needs 1,296) emit no contact at all.
- **F6 inputs:** (1) why the sub-page's pan ends without a UIKit drag (sheet/subpage gesture arbitration or driver touch placement); (2) reverse flicks from the range bottom never Begin; (3) the scorer pairs resets to contacts by index, so a missing contact misaligns every later marker — report "gesture produced no drag" explicitly; (4) short sub-pages (range < required) should get a sized plan or N/A, like F5's fitting-sheet rule.

- **Triage #9 resolved (orchestrator).** `testIndividualChartsAtLargestText`'s element-less AX5 Dynamic Type issue is an iOS 26.5 auditor report with no element. Bisecting found one real gap: modal section-header instrument icons were fixed 20 pt. They now scale with `.subheadline` (`UKModalSectionHeader.iconSide(for:)`, hosted `ModalListShellTests.headerIconScalesWithText`), but the issue remained. The journey now accepts it only as `unattributed-dynamic-type-page-growth`: the heading and a switch row are ≥ 1.35x taller than at the default size in the same run. AX5 journeys: 3/3 passed.

- **I-hosted integrated (`729132233` → cherry-picked).**
  - **Product fix:** notification chips are now kept inside their measured row. Fitting uses the larger of the cell and content safe-area insets, each chip flow sets an explicit height and has required vertical compression resistance, and the overflow probe counts only fitted frames.
  - **Corrected tests:** six stale expectations (chip refit on width change, fast-scroll probe, split rail Back, folded Full Rankings reshape timing, and two Suggestions geometries that now use a DEBUG-only fixed-count fixture).
  - **Results:** `UIKitLayoutReuseTests`, `UKCardViewTests` and `ModalListShellTests` on iPhone: 105 passed. The chip screenshot shows them inside the rows.

- **F6 integrated (18 commits through `29c0bd1cc`).** This is the fair A/B against a transplanted-harness baseline (`5a5325722` with identical perf tools, `39af1923d`).
  - **No regression from the bug pass.**
    - Songs Filter and Sort sheet-cycle p99: 41.67 ms on both arms (one Sort baseline run was bimodal at 29.17 ms and repeated at 41.67).
    - Suggestions Filter sheet: 25.00 ms on both arms.
    - Every remaining miss falls inside a system sheet transition. Presentation and dismissal are now separate report-only windows, so idle settle no longer counts.
  - **Toggle plans:** each plan now runs 64 real alternating actions (n 1,377–1,702).
  - **UISwitch frame rate:** system `UISwitch` animations run at 16.67 ms on both arms with no late app frames. This is the system control's 60 Hz rate, not an app regression.
  - **K29 Individual Charts:**
    - deep-flicks is N/A for the 543 pt range.
    - A range-sized contact plan gave 20/20 valid ±453 pt drags.
    - Compositional collection pans can end without `willEndDragging`. The pan `.ended` fallback now completes the witness, and travel is recorded even when the drag is invalid.
    - Zero-travel gestures report `gesture-produced-no-drag:<index>`.
  - **Device gate:** p99 ≤ 8.38 ms is unmet only inside system transitions and system controls, the same on the baseline. This is a platform limit, documented in `.agents/testing/apple/device-perf.md`.
- **2026-12-06 Duo device A/B, unfolded (book pose, 120 Hz):**
  - **Setup:** candidate `6977a6f35`, baseline `9b39a901d` (transplanted harness plus the same idle-timer line). The driver and plan files are byte-identical.
  - **Harness fixes:**
    - Perf captures set `isIdleTimerDisabled` (flag-only), so the 5-minute auto-lock cannot blank a run.
    - The Duo's devicectl `marketingName` is now plain "iPhone"; it is accepted only for its pinned UDID.
  - **No regression.** p99 values, candidate vs baseline:

    | Workload | Candidate | Baseline |
    |---|---|---|
    | Songs Filter sheet-cycle | 33.34 ms | 33.34 ms |
    | Songs Sort sheet-cycle | 33.34 ms | 41.67 ms |
    | Suggestions Filter sheet-cycle | 33.34 ms | 33.34 ms |
    | Songs Sort toggle-cycle (64 actions) | 16.67 ms (n 1,700) | 16.67 ms (n 1,457) |
    | Songs flicks contact | 8.34 ms | 25.00 ms |
    | Suggestions flicks contact | 16.67 ms | 25.00 ms |
    | Suggestions deep-flicks contact | 8.34 ms | 8.34 ms |
    | Songs deep-flicks contact | 16.67 ms | 16.67 ms |

  - **Sheet-cycle misses:** all are `unknown`, inside system sheet transitions.
  - **Flick n:** 146–251, below the 300 needed for a scored verdict, so the flick runs are inconclusive.
  - **Discarded run:** one candidate Songs flicks capture recorded a `NativePageDrag` on route 26 (Songs Filter) 8.6 s after `PerfPlanComplete`. The plan never opens that sheet, so this was an outside touch. The rerun was clean.
