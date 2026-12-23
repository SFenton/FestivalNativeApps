# Apple API lookup

> **What:** how to confirm an Apple API exists, and on which OS versions, before using it. **Read when:** writing or changing Swift that calls an Apple API you have not confirmed in this repository or the SDK.

## Look it up

1. **Search the repository first.** Shipping code that already calls the API shows the house usage and its fallback.
2. **Sosumi, when its tools are available** (an MCP server named `sosumi`): `searchAppleDocumentation` finds the page, then `fetchAppleDocumentation` reads it by path, for example `/documentation/uikit/uibutton`. Read the page; a search result alone is not enough.
3. **The SDK decides.** Use it when Sosumi is missing, or when a page is unclear or disagrees with the compiler:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)   # Mac app: --sdk macosx
grep -rn 'glassButtonConfiguration' "$SDK/System/Library/Frameworks/UIKit.framework/Headers"
```

UIKit and AppKit are mostly declared in `Headers/*.h`; SwiftUI is in `Modules/*.swiftmodule/*.swiftinterface`.

## Rules

- Use only symbols you have seen on a documentation page, in the SDK or in this repository. If you cannot find one, say so; never guess a name or a parameter.
- Compare each symbol's availability with the deployment targets in `apple/project.yml`. A newer symbol needs `if #available` (or `@available`) and a working fallback: calling it without one is a compile error, not a no-op.
- Search with Apple API names only. Sosumi is a public web service: never send it repository code, file paths, service URLs, profile data or credentials.
- Sosumi covers API facts. Design decisions still go through the `apple-hig` skill ([AGENTS.md](../../../AGENTS.md)), and Duo facts start at [duo.md](duo.md).

## Compile what you changed

`swift build` and `swift test` compile for the Mac host, so they skip every `#if os(iOS)` file. A pass there says nothing about UIKit code.

| Changed | Compile with |
|---|---|
| UIKit or other iOS-only code | `python3 tools/ios_sim.py build` |
| Mac app | `python3 tools/mac_app.py build` |
| Code shared by both | Both commands |

Both tools wait for the shared build slot ([capacity](capacity.md)); let them wait rather than calling `xcodebuild` around them. Fix the errors your change caused before reporting it done, and report errors that were already there. If you could not build, say so. The build comes on top of the tests in [build-and-run](build-and-run.md).
