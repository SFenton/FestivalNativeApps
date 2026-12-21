# Artwork background — macOS

> **What:** backdrop comparisons for native Mac windows. **Read when:** changing artwork visibility or playback.

## Rules

1. `AKBackgroundHost` is decorative, takes no clicks, and exposes no cover or placeholder to accessibility. Use the [shared artwork policy](../../patterns/artwork-background.md) for disk reads and writes, low-power paths and visibility. HIG `voiceover.md` excludes purely decorative images; `accessibility.md` calls for a higher-contrast scheme and reduced automatic/peripheral motion (should).
2. The carousel and focused song cover are local-only under Low Data, Low Power or inactivity; existing local art still displays. The Mac additionally keeps row and header tiles local-only under Low Data, an existing divergence owned by those surfaces. Do not loosen the Mac backdrop veto to match the on-demand mobile cover; this follows the [control states](spec.md#states) and the [artwork invariant](../../../AGENTS.md).
3. `AKBackgroundHost` is pinned inside `content.view`, not the native sidebar: art stops at the sidebar's trailing boundary. Keep the native behind-window material and its navigation legibility. HIG `sidebars.md` says rich content should extend beneath a Liquid Glass sidebar (should); this ambient, dimmed decoration is not rich content, and `materials.md` says not to use Liquid Glass in content (must). The alternative—extending art beneath sidebar labels—would add a material/contrast change outside this control; Duo's rail is separate. See [Mac design](../../design/apple/macos.md#shell-decisions).
4. Use one canvas opacity over black, not an extra dimming layer: `1 - BackdropPresentation.dimming(appMoreContrast: <host preference>, systemIncreased: <live setting>)` is 0.30 or 0.18. Live Reduce Transparency hides art. The first carousel image under Reduce Motion, Disable Animated Artwork or Low Power keeps the normal 0.3 s static `dissolve` (CSS `ease`), but no motion or crossfade; HIG `motion.md` says to make motion optional and purposeful (should).
5. Only Quit flushes artwork persistence; hide, miniaturize and close do not. The main actor captures `FestivalSession.artwork` and `syncStateStore`; the detached work awaits `ArtworkCache.flushPersistence()` (age-gated temp sweep, then guarded disk manifest flush) followed by `SyncStateStore.sweepTemporaryFiles()` without a MainActor hop. The deadline is one second, and the single result is delivered through the main run loop in default, modal and event-tracking modes. A re-entrant Quit cancels only that new request; the original reply always allows termination. The detached flush can continue when it ignores cancellation, but never extends Quit. HIG `windows.md` requires system-defined window appearances (must); lifecycle work does not replace AppKit Quit.
6. The shell observes page-tool notifications from any visible controller in `AKSectionStack.current`. A trailing Song Detail publication can therefore replace its cover through the shell-owned registration; detached pages are ignored, and equal modes preserve the mounted layer. The hook belongs to artwork, not Song Detail.
7. The artwork gate owns its notification center. The Mac backdrop observes generation changes on the session gate's center with a selector observer that is deregistered with the view; the sync engine posts recovery through the session gate and reads preferences from its injected suite. This is plumbing, not a design change; HIG `voiceover.md` and `accessibility.md` keep the artwork decorative and the existing accessibility behavior unchanged.

## Evidence boundaries

- **L (local mounted):** a real `AKBackgroundHost` in an ordered-out window must install locally resolved pixels in a slot or cover; decorative AX must be empty and `hitTest` nil. This proves decoding/mounting, not animation or future writes.
- **A (actual animation/lifecycle):** the bare host injects playback and a clock; assert model-layer facts, CA keys/durations, `currentRaw`, art requests and disk deltas. A7 changes only the injected box and the host's isolated preference domain, not global activation notifications: real `NSApplication` activation wiring is source-verified only.
- **S (composed shell):** `AKMainWindowController` is offscreen and inactive by construction, with isolated preferences and an isolated notification center. It proves content-pane bounds/sidebar boundary, local art, decorative AX in a non-empty window tree and initial song routing—not motion or live activation. The shell capture needs its own sentinel and a backdrop-only patch; an empty AX tree cannot substitute for decorative AX.
- For alpha or pixel measurements record the live system Increase Contrast and Reduce Transparency settings. Use the mean normalized sRGB channel (not WCAG luminance), a solid sRGB fixture and an 8 bpc premultiplied-last sRGB context. Expected channel value is canvas alpha × source channel; tolerance is ±3/255 or ±3%, whichever is larger. Compare a fixed 16×16-pt grid of the host render and the registered window; at least one non-black patch must agree, otherwise a capture that omits layer contents fails and an entirely covered pane is unmeasurable. WCAG luminance is reserved for the separate 4.5:1 text contrast case. A host with system Reduce Transparency is blocked for pixel cases; the 0.30 arm is blocked when system Increase Contrast is on.
- The A17 Detail hook requires a visible page, a same-publication art replacement and a no-request local resolution; an unrelated page and an equal-mode notification must not replace the mounted layer. Mac/Duo pairing compares content geometry and decorative AX, not brightness or color when Duo's live art identity is unknown.

## State and case map

| State / edge | Mac cases | Boundary |
|---|---|---|
| `no-art`, `animated`, `reduced-motion` | A1, A2, A3(a–d) | L/A; still reveal is 0.3 s, carousel crossfade 1.0 s |
| `save-data` | A4a (gate), A4b (Low Data), A4c (Low Power) | A4a belongs to the later P8 slot; other arms prove local display and zero art requests |
| `not-visible` | A5a–c, S2, S3, S4 | Bare-host pause, sheet coverage, close and shell transparency |
| `cold-boot-song`, `foreground-resume` | A6a–b, A7 | Composed initial mode plus bare-host cover timing and pause/resume; activation wiring stays source-only |
| `local-disk`, `sync-off-readable`, `sync-off-no-writes` | A8–A10 | Local disk/memory and no artwork writes under Sync OFF |
| `clear-confirm-cancel`, `clear-confirm-on`, `clear-confirm-off` | A11–A13 | Both Clear actions, copy, announcements, focus and retained mounted pixels |
| Quit, Clear ordering and Detail publication | A14a–f, A17 | Bounded delivery and persistence; visible same-publication art replacement |
| Composition and contrast | S1, A16 | Content-pane boundary, paired geometry and separate row/card contrast |

Live desktop activation, real occlusion, spoken VoiceOver and GUI, real AppKit Quit, and Duo brightness/color parity are separate gates. `AKArtworkEquivalenceTests` and the bare-host Duo pair remain useful local evidence, not substitutes for the composed shell or animation tiers.
