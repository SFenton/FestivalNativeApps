# Instrument selector — iPhone notes

> **What:** the Apple implementation of the shared instrument selector and where it is used. **Read when:** changing `Design/InstrumentSelector.swift` or adopting it. Behavior: [spec.md](spec.md).

- Rules: `FestivalCore/InstrumentSelection.swift` (pure: available/hidden, effective selection, button state precedence selected > disabled > muted, full-row and centre presses, web auto-compact width rule, cycling with wrap/skip, deferred preview). Tests: `InstrumentSelectionTests`.
- View: `InstrumentSelector` (`Design/InstrumentSelector.swift`, Lane AP5): `.filter` / `.graph` looks, `compact: Bool?` (nil measures), `deferSelection`, `keyboardIcon` (song `sig == "Keyboard"`), optional `panel`, and a `required:` convenience over a non-optional binding. The row is drawn as an overlay of a full-width 64 pt slot whose measured width picks compact mode, so a nine-instrument row can never widen the page (it did once, overflowing Song Detail). Reduce Motion (system or app) removes the panel/selection animation. IDs: `<prefix>.<Instrument rawValue>`, `<prefix>.previous`, `<prefix>.next`, `<prefix>.centre`.
- The optional `panel` opens with the shared accordion motion (pattern [accordion](../../patterns/accordion.md), #561): the space opens, then the panel fades in; clearing fades it out, then the space closes. The row's own selection animation is unchanged. Consumers that reveal Form rows below the selector (Suggestions Filter) drive their own `FestivalAccordionState` from the effective selection instead of a panel.
- On an iPhone (358 pt content) five or more instruments go compact, exactly like the web's `ResizeObserver` rule.
- `UKInstrumentSelectorView` can opt into a guide-only selection duration and CSS ease;
  the production default remains 200 ms ease-out. Compact centre replacement keeps the
  Previous/Next instances, so activating an arrow does not discard VoiceOver focus; an
  arrow-driven first-run chart change announces its new lesson heading. A width-driven
  full/compact rebuild restores the matching identifier (or the first surviving selector
  control) instead of dropping focus. First Run Songs and Suggestions use this opt-in at
  150 ms without writing Settings or issuing work.
- Used on: Song Detail Score History (graph look, required; `fst.song-detail.history.instrument`), Suggestions Filter instrument-specific (`fst.suggestions.filter.instrument-picker`), and Songs Filter (`fst.songs.filter.instrument`, filter look, `deferSelection: true`). Tapping the selected Songs icon clears the instrument and hides the Season/Percentile/Stars/Intensity rows. The player profile has no instrument switcher on the web (its Rank History cards are one instrument each), so none is added. Paths uses a native instrument menu instead (issue #88; [chopt-paths/ios.md](../chopt-paths/ios.md)). Full Rankings' instrument pill may adopt it.
