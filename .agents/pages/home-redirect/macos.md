# Home redirect — macOS

> **What:** desktop startup and root ownership. **Read when:** changing the initial sidebar selection or restoring a window.

- With neither a route nor a saved selection, `MacNavigationModel` resolves Songs with an empty path. Open its real root; do not push a second Songs screen or expose a Home action.
- Restoring an available destination is different from a cold launch. Keep the user's window and route where possible (HIG `windows.md`, should). If a previously accessible section disappears, use `MacSidebarPolicy.resolve`.
- On restoration, `AKSidebarViewController` mirrors the resolved selection without navigating: a source-list reload can transiently select Songs, but it must not construct or mount Songs, replace the saved destination or clear the restored path. Cold Songs remains the actual root when there is no saved selection; deliberate fallback still uses the sidebar policy. Genuine selection changes and repeated clicks retain their native navigation behavior (HIG `lists-and-tables.md`, persistent selection feedback, should).
- `AKDuoPageParityTests` checks the anonymous initial selection and the reachable Songs rows. This does not exercise incoming external URLs.
