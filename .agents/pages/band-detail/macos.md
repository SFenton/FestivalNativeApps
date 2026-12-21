# Band detail — macOS

> **What:** native AppKit Band Detail, its safe reads and accessibility. **Read when:** changing `AKBandDetailController` or band links.

- The page requires `bandType` and `teamKey` from a known row. A bare `bandId` shows `fst.band.unresolved` and never calls the blocked bare band or team-ranking endpoints; see [service safety](../../platforms/service-safety.md).
- The safe board, history and songs reads run independently after detail resolves. Members open viewed players; summary and statistics use the player lane's native stat tiles. The order is Members, Band Summary, Band Statistics, Rank History, Five Best Songs and Five Worst Songs; Quick Links follows that order.
- Best/Worst songs use the catalogue title and artist when known and open Song Detail only once resolved; an unresolved catalogue song remains readable plain text rather than a broken route.
- A warmed page retains its current members and song rows through refresh and a same-publication scrape freeze; cold failures retain their independent Retry states. Members speak "View {name}" and chart names; known song actions and unknown song text include the percentile and rank, while an unresolved title is "Unknown Song".
- Track an in-flight detail refresh separately from the displayed payload. On return resume a cancelled refresh even when the last good detail is still visible. Do not restart settled reads solely because the window reappears.
- Settings › Experimental Ranks gates the Rank By toolbar/menu and rank tiles live. The menu and toolbar use the same `BandRankingMetric` selection; turning the setting off coerces to Total Score without overwriting a saved experimental metric, which returns when enabled again.
- Native history uses the shared rank scale, date labels, readable point values and Older/Newer controls. Member chart artwork is bundled and decorative; the button speaks the chart names. The page never selects a band profile.
- HIG `references/hig/lists-and-tables.md`: "Make each row easy to scan"; `references/hig/buttons.md`: "Use a prominent style for the most likely action"; `references/hig/accessibility.md`: "Make all of your app's controls accessible". Stable IDs follow `fst.band.*`.
- HIG `references/hig/loading.md`: "Keep it usable while loading" (should); `references/hig/labels.md`: keep labels concise and understandable (should).
