import Foundation

// MARK: - LicenseManifest

/// One acknowledgeable third-party dependency shown on `LicensesScreen`.
///
/// Mirrors the shape of the web's generated `licenseManifest.ts`
/// (`FortniteFestivalWeb/src/generated/licenseManifest.ts`) closely enough that a future
/// build-time generator could target the same fields, but this app hand-maintains its own
/// (much shorter) list rather than importing the web's npm/NuGet manifest: none of that
/// JavaScript or .NET tooling ships inside the iOS binary, so including it here would
/// misrepresent what this app actually bundles.
struct SoftwareLicense: Identifiable, Hashable {
    let id: String
    let name: String
    /// Package version, or a short role description for a non-versioned entry.
    let versionOrRole: String
    let licenseType: String
    let licenseText: String
    let url: URL?
}

/// The native app's actual third-party software acknowledgements.
///
/// Licenses lists third-party software only: no bundled-asset section and no first-party
/// artwork entries (operator, 2026-09-28, batch 6 — `.agents/pages/licenses/spec.md`).
///
/// `apple/Package.swift` pins the first-party `SFenton/FentonPlatform` foundation,
/// which is not listed here. Add an entry for each external package when it lands
/// so this screen stays in sync with `Package.swift`/`Package.resolved`.
enum LicenseManifest {
    /// External SwiftPM packages. The FentonPlatform foundation is first-party.
    static let thirdPartySoftware: [SoftwareLicense] = []

    /// Whether this build includes any third-party software acknowledgements.
    ///
    /// Settings hides its Licenses row when this is `false` so builds without external
    /// packages do not advertise an empty third-party page; adding an entry to
    /// ``thirdPartySoftware`` reveals the row automatically.
    static var hasThirdPartyLicenses: Bool { !thirdPartySoftware.isEmpty }
}
