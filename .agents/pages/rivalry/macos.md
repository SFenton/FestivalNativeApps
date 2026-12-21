# Rivalry — macOS

> **What:** the complete comparison for a category. **Read when:** changing its ordering, score gaps or song actions.

- `AKRivalryController` uses the originating comparison mode and scope. Preserve both ranks and a readable tie or lead; color alone is insufficient (HIG `accessibility.md`, must).
- A comparison row becomes a Song Detail action only after resolving its catalogue song. The fixture's Drift and Echo samples can be readable but unresolved; do not invent a destination or remove their scores.
- `AKDuoPageParityTests` compares Closest Battles. Other categories retain the [shared Rival rules](../rivals/macos.md).
