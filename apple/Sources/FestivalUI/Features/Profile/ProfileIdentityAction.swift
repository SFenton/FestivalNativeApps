import FestivalCore
import FestivalDesign

// MARK: - Action

/// The one identity action a player page offers for the account it shows.
///
/// Placement (`.agents/design/apple/nav-accessories.md`): its own header button on
/// iPhone, iPad and Mac; the iPhone Duo rail item otherwise. Paused states (unverified
/// or changed publication) offer no action and stay as footnotes in the page header.
enum ProfileIdentityAction: Hashable {
    /// No profile selected: select this one.
    case select
    /// Another profile is selected: switch to this one (confirmed by the page).
    case switchTo
    /// This is the selected profile: deselect it (confirmed by the page).
    case deselect

    /// Short title for the header button.
    var shortTitle: String {
        switch self {
        case .select: FestivalControlNames.select
        case .switchTo: FestivalControlNames.switchProfile
        case .deselect: "Deselect"
        }
    }

    /// Full title, used for the toolbar item and VoiceOver.
    var title: String {
        switch self {
        case .select: "Select Profile"
        case .switchTo: "Switch To This Profile"
        case .deselect: "Deselect Profile"
        }
    }

    /// Toolbar symbol (the toolbar needs a `Label` so vertical bars can show it).
    var systemImage: String {
        switch self {
        case .select: "person.crop.circle.badge.plus"
        case .switchTo: "arrow.left.arrow.right"
        case .deselect: "person.crop.circle.badge.xmark"
        }
    }

    /// Existing journey-test identifiers, kept from the former in-header buttons.
    var accessibilityIdentifier: String {
        self == .deselect ? "fst.player.deselect" : "fst.player.select"
    }

    /// Identifier of the iPhone Duo rail item (`VerticalBarActionItem`).
    var railAccessibilityIdentifier: String { accessibilityIdentifier + ".rail" }

    /// Select and Switch are the page's primary action; Deselect is secondary.
    var isProminent: Bool { self != .deselect }

    /// Deselect is drawn red, like the web's danger button.
    var isDestructive: Bool { self == .deselect }

    /// The prominent fill every placement draws behind the action (header button and
    /// iPhone Duo rail item alike, issue #351): accent blue for Select and Switch, red
    /// for Deselect (web `btnDanger`, `Colors.statusRed`).
    var prominentFill: BrandColor {
        let rgb = AccentText.prominentFillRGB
        return isDestructive ? BrandTokens.statusRed : BrandColor(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}
