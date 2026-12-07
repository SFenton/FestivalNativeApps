# Suggestions — iPadOS notes

> **What:** native iPadOS continuation behavior for the Suggestions tab. **Read when:** changing Suggestions layout, pagination or accessibility on iPad. Behavior: [spec.md](spec.md); shared mobile rules: [ios.md](ios.md).

## Rules

- Use the same `SuggestionPageSource` two-batch look-ahead, 6/10-viewport runway, six-chain budget, unbudgeted boundary claim and 10-batch zero-yield cap as iPhone; regular-width grid layout does not reapply its snapshot for a loading-only change.
- Paginated loading is owned by [load-transition R17](../../patterns/load-transition.md): `UKLoadMoreFooter` reserves an 84 pt bottom inset, centres the prebuilt 36 pt white arc in the safe horizontal region, and hands new cards off after the slot shrink. The page owns no spinner cell.
- Centre the indicator under both grid columns; ignore a horizontal tabletop hinge for this in-content slot. A vertical fold uses the larger side, or the leading side on a tie.
- The busy indicator remains named "Loading more suggestions" with ID `fst.suggestions.loading-more`. It follows the last visible row in the accessibility order, queues loading/loaded announcements, and never moves focus.
- HIG [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators), [Motion](https://developer.apple.com/design/human-interface-guidelines/motion), [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), and [VoiceOver](https://developer.apple.com/design/human-interface-guidelines/voiceover) require a consistent location, purposeful motion, cautious blinking and stable accessible names.

## Tests

- Hosted `UKLoadMoreFooterTests` covers inset ownership, one-time construction, safe-area/fold centring, boundary gating, busy-indicator traversal and Reduce Motion.
- `SuggestionsJourneyTests/testLoadMoreFooterShowsSpinnerThenFadesInRows` and `SuggestionsAccessibilityJourneyTests/testLoadMoreFooterIsAccessibleAtDefaultSizeAndAX5` use the loopback dense fixture and the local generation delay; no production endpoint is called.
