# Offline availability

> **What:** shared copy and CTA for explicitly synced offline surfaces. **Read when:** a surface cannot show committed offline data.

Status: **current**, 2026-12-17.

## Rules

- **R1.** Use `OfflineSyncAvailability.make(surface:reason:)`; titles and one actionable sentence are owned by `OfflineSyncCopy.swift`.
- **R2.** Publication provenance pauses precede committed snapshots; only an offline surface without either shows unavailable. The symbol is `wifi.slash`.
- **R3.** Disabled domains and excluded instruments offer `Open Sync Settings`; not-yet-synced data gives connection guidance without a Settings action.
- **R4.** Use `OfflineSyncUnavailableView` / `UKOfflineSyncUnavailableView` with the canonical service status, not an empty state. A page announces once; an inline state does not announce. The CTA stacks at AX sizes and is at least 44 pt.
- **R5.** HIG [Progress indicators](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) and [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) require stable, meaningful state and accessible actions.
- **R6.** The initial Songs consumer uses this outcome only when its catalogue read fails offline and no committed snapshot or publication pause exists. The canonical status provides `wifi.slash` for page and inline placements; the offline guard forbids duplicate type declarations, not calls to the canonical views.
- **R7.** A failed cold Songs page recovers from a committed live catalogue revision for the current publication, without a pending publication or stale disk snapshot. Keep the failed state until that boundary is satisfied; never project mismatched rows onto it.
- **R8.** Recheck committed catalogue provenance after any suspension before adopting rows; a rollover or pending publication observed during the wait invalidates the earlier candidate in both Apple renderers.
- **R9.** Structured offline data uses the canonical SQLite writer and separate reader gate. `offline-meta` owns only ledger keys; `subject_status:*` and `local:*` are never truncated. Offline engines never consult the artwork network gate or Album Art Sync preference.

## Canonical implementation

Apple: `OfflineSyncCopy.swift`, `OfflineSyncUnavailableView.swift`, `UKOfflineSyncUnavailableView.swift`, `OfflineSQLiteStore.swift`.

## Guards

- `offline-availability/offline-single-component`
- `offline-availability/sync-offline-guard`
- `offline-availability/meta-ledger`
- `offline-availability/offline-network-policy`
