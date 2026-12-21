# Instrument status chips — macOS

> **What:** selected-player status at compact list widths. **Read when:** changing the native Songs card or status badges.

- `AKSongsList` renders chart icons when the profile panel does not fit. The surrounding song action speaks each chart's status. Scored, no score and not charted are distinct; a blocked or failed score index must not masquerade as no score.
- A wider row can show [profile cards](../../patterns/songs-profile-panel.md) instead. Keep the keyboard instrument variant and accessible names (HIG `icons.md` and `accessibility.md`, should).
- Compare the selected-player Fixture Pulse row with instrument icons on. Its Lead score and unscored Bass cannot be inferred from the album thumbnail or the Shop badge.
- On chip-bearing rows, anchor the 44 pt artwork to the top band, not the centre of the full card. The chip strip starts below the taller of that artwork and the title/subtitle block, with the 8 pt `SongRowLayoutPolicy.chipLinesTopGap`; row measurement reserves the same band and every chip line, including at enlarged text sizes. Keep the song as the sole chart-status accessibility stop and leave the chips decorative ([instrument-chip-rows](../../patterns/instrument-chip-rows.md) R4–R5; HIG `layout.md`, should: adapt to available space and grow rows to avoid overlap; `accessibility.md`, should: preserve text and icon legibility).
