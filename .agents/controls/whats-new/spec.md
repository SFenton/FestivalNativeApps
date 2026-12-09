# What's New changelog (`fst.whats-new.*`) — spec

> **What:** platform-neutral behavior of the launch "What's New" changelog card: content, show-once gate, ordering after first-run carousels, dismissal persistence and replay. **Read when:** changing the changelog, its gate or its Settings replay on any platform. Platform notes: [ios.md](ios.md), [android.md](android.md), [windows.md](windows.md).

Source: `FortniteFestivalWeb/src/changelog.ts`, `src/changelogHash.ts`, `src/components/modals/ChangelogModal.tsx:20-99`, `src/App.tsx:284,553-571,1458-1472`.

## Web behavior

- Content is a list of entries, each a list of `{title, items[]}` sections. Section titles are stored upper case (`ITEM SHOP`) and the card upper-cases them in CSS. The card title is `What's New · <app version>`; the footer has one full-width **Dismiss** and the header a Close (✕); tapping the overlay also dismisses.
- **Gate:** `localStorage['fst:changelog']` holds `{version, hash}`. The card shows when nothing is stored, the value does not parse, or `hash !== changelogHash()` — content, not app version, drives it. `changelogHash` is the precomputed `calculateChangelogHash(changelog)`: a 32-bit `((h << 5) - h) + charCode` over the UTF-16 units of `JSON.stringify(entries)`, printed base 36.
- **Ordering:** `showChangelog = hasNewChangelog && !dismissed && !activeCarouselKey` — a first-run carousel always wins; the card appears after it closes (first launch: Songs carousel, then What's New; `ios/changelog-dismiss.mp4` in the PWA reference).
- **Dismiss** writes `{version: APP_VERSION, hash}` and hides the card for this session. The web has no replay entry point.

## Client contract (all platforms)

- Content is per platform and per released version, not the web changelog (operator, 2026-10-01): the release build generates a bundled `WhatsNew.json` (`{schema, platform, version, baseline, entries:[{version, released, items[]}]}`) from release-note trailers, with one **Version YYMM.DD.NN** section per released version of that platform plus the version being built, holding only that platform's changes. Generation, trailers and the stale-baseline rebuild: [release machine](../../workflow/release-machine.md#versions-notes-and-whats-new).
- **Apple exception (owner, 2026-12-07):** iOS, iPadOS, iPhone Duo and macOS show hardcoded notes (`FestivalCore/ReleaseNotes.swift`: one unheaded entry of category sections, the approved store text) on every install until a later release queries the service. They bundle no `WhatsNew.json`, detect no install channel and have no tester list or channel-pending state; the rules below about decoding and channels apply to Android and Windows. [ios.md](ios.md).
- **Grouping (issue #80):** each entry also carries `groups: [{category, items}]`, already in the web changelog's page order (Songs … General) with prefixes stripped and `category: null` last. Render them verbatim: a heading per group ("Other" for null) under the version heading, bullets word for word; never re-classify notes in the app. When no group has a category, show the bullets without subheadings (the TestFlight notes' rule). A document without `groups` falls back to one uncategorized group of `items`.
- **Tester channel:** the built version's entry may carry `testflight: {since, new, release, vs_release, groups}`. Tester installs replace that entry's section with one **Changes Since Release `<release>`** (or **Changes So Far**) block of `testflight.groups` (falling back to `vs_release`), exactly the TestFlight "What to Test" list; older entries stay as `Version …` sections. Store installs never see it. The tester list keeps every note up to a guard of 400 bullets, so a pre-release "Changes So Far" list (every note since the first build) still reaches its last category and "Other" (issue #670). Known debt: Apple `Changelog.maxTesterItems` and Windows `Changelog.MaxTesterItems` still cap at 120. Before the first store release the generator has no baseline: the built version's section is the platform's first-release line and testers get every note so far. Never show store notes while the channel is still being detected. Channels: Apple = `AppDistributionResolver` (`sandboxReceipt` receipt or StoreKit sandbox; a timeout is provisional, [ios.md](ios.md)); Android = installer package not `com.android.vending`; Windows = `Package.Current.SignatureKind` not `Store` (or unpackaged). The show-once hash covers only the release sections, so the channel never changes the gate.
- Decode bounded (≤ 20 entries, ≤ 40 bullets, ≤ 600 characters each, ≤ 24 groups with categories ≤ 32 characters; versions without bullets are skipped); a missing or invalid document means an empty changelog, and an empty changelog never presents. The gate keeps the web's hash algorithm over the decoded entries, so each new version's content presents once.
- Display section titles in Title Case (native deviation from the CSS upper-casing). Never advertise the deprecated Manual: drop any section or bullet that names it.
- Share the first-run "one sheet at a time" slot: never present over a carousel and never let a carousel present over the card.
- Persist dismissal as a bounded, validated `{version, hash}` record; corrupt data means "show again", never a crash.
- Natives add a Settings → Version → **What's New · Show** replay (the web has none); replay never changes the gate except to record dismissal.
- Debug builds must default to *not* auto-presenting, so screenshot/UI automation is never blocked by an unexpected launch sheet.

## States

| State | Acceptance |
|---|---|
| hidden-seen | Stored hash equals the current hash, or the changelog is empty: nothing presents |
| waiting-for-first-run | Unseen, but a first-run carousel holds the slot: presents after it closes |
| presented | Title with version, one "Version YYMM.DD.NN" section per version (newest first; tester installs: "Changes Since Release …" for the built version; Apple: the hardcoded notes without a version heading), category subheadings, bullets, Dismiss + Close |
| channel-pending | Android and Windows only. Install channel not yet known: a spinner, never the store notes |
| dismissed | Dismiss/Close/swipe persists `{version, hash}`; a relaunch does not present |
| replay | Settings row presents the same card on demand |
