# Apple platforms router

> **What:** UIKit mobile and native SwiftUI Mac architecture and runtime facts. **Read when:** building, running or structuring Apple code.

| File | Read when |
|---|---|
| [architecture.md](architecture.md) | Package/target layout, network client, caches, shared components, performance rules and numbers (`tools/apple_perf.py`) |
| [build-and-run.md](build-and-run.md) | Building, launching against live or fixture service, launch-screen prerequisite |
| [api-docs.md](api-docs.md) | Confirming an Apple API and its availability; which build compiles which code |
| [simulators.md](simulators.md) | Which simulator to use and the one-at-a-time rules |
| [capacity.md](capacity.md) | Machine-wide simulator, device and build slots shared with other repos (`tools/devcap.py`) |
| [duo.md](duo.md) | iPhone Duo simulator/posture facts |
| [macos.md](macos.md) | macOS signing and GUI-automation limits on this host |
| [uikit-port.md](uikit-port.md) | The UIKit iOS/iPadOS renderer: shape, seams, ownership and tools |

Design decisions: [design/apple/](../../design/apple/README.md); HIG lookups go through the installed `apple-hig` skill (route with `python3 ~/.claude/skills/apple-hig/scripts/hig_route.py --request-file <req.txt>`), Duo adaptation through its `/duo` workflow ([AGENTS.md](../../../AGENTS.md)). Tests: [testing/apple/](../../testing/apple/README.md).
