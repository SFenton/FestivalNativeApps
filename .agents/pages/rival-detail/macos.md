# Rival Detail — macOS

> **What:** scoped comparison previews. **Read when:** changing Find Rival handoff or split navigation.

- Use `AKRivalDetailController` for both scoped rows and unscoped results. Keep the comparison visible when the same person's name resolves. Follow an explicit keyboard selection even if only the scope changed. See [Rivals](../rivals/macos.md).
- Keep View Profile and each category's View All reachable without a pointer. Opening a full category carries the comparison mode and scope. HIG `keyboards.md` recommends supporting keyboard access to main actions.
- Compare the named account, category headings and song sequence after the comparison settles. An unresolved title alone is not evidence.
