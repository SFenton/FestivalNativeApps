# Songs Sort — macOS

> **What:** the catalogue order popover. **Read when:** changing Songs or Item Shop sorting.

- `AKSongsSortController` uses a popover from the page tool and a matching menu command. Keep mode, direction and Reset reachable by keyboard. HIG `popovers.md` recommends keeping a small set of related choices near its origin.
- Use the [catalogue sort rules](../../patterns/catalogue-sort.md). A usable choice commits immediately. Do not introduce an Apply step or copy a web draft-discard alert. Shop and Songs retain independent selections.
- Compare the selected Title / Ascending values and available choices before changing direction. Reopen to verify the persisted value; Reset is an action, not a mode.
