#if os(iOS)
import Foundation
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit first-run modal card", .serialized)
struct UKFirstRunModalCardTests {
    private func descendants(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func surface(in view: UIView) throws -> UIView {
        try #require(descendants(in: view).first {
            $0.backgroundColor == UKGroupSectionView.formFill
                && $0.layer.cornerRadius == UKGroupSectionView.formCornerRadius
        })
    }

    private func host(_ views: [UIView]) -> UIWindow {
        let window = UIWindow(frame: CGRect(
            x: 0, y: 0, width: 420, height: 600
        ))
        for (index, view) in views.enumerated() {
            view.frame = CGRect(
                x: 20, y: 40 + CGFloat(index) * 260,
                width: 380, height: 220
            )
            window.addSubview(view)
        }
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }

    @Test("Form fill, radius and inset match the production group card")
    func formSurfaceParity() throws {
        let section = UKFirstRunFormSectionView(
            title: "Demo settings",
            footer: "A helper below the card."
        )
        let reference = UKGroupSectionView(
            "Demo settings", rows: .padded, surface: .form
        )
        let window = host([reference, section])
        defer { window.isHidden = true }

        let card = section.card
        let cardSurface = try surface(in: card)
        let referenceSurface = try surface(in: reference)
        #expect(cardSurface.backgroundColor == referenceSurface.backgroundColor)
        #expect(cardSurface.layer.cornerRadius == referenceSurface.layer.cornerRadius)
        #expect(cardSurface.layer.cornerCurve == .continuous)
        #expect(cardSurface.clipsToBounds)
        #expect(abs(
            card.contentView.frame.minX - cardSurface.frame.minX
                - UKGroupSectionView.formInset
        ) <= 0.001)
        #expect(!card.isAccessibilityElement)
    }

    @Test("Header and footer use native modal geometry and accessibility traits")
    func externalSectionChrome() throws {
        let section = UKFirstRunFormSectionView(
            title: "Filters",
            footer: "Filtering to a single instrument enables more filters.",
            headerIdentifier: "fst.test.heading",
            footerIdentifier: "fst.test.footer"
        )
        let row = UIView()
        row.backgroundColor = .clear
        section.card.contentView.addSubview(row)
        let height = section.fittingHeight(
            width: 320, contentHeight: 44,
            showHeader: true, showFooter: true, compact: false
        )
        section.frame = CGRect(x: 0, y: 0, width: 320, height: height)
        row.frame = section.card.contentView.bounds
        let window = host([section])
        defer { window.isHidden = true }

        let header = section.headerLabel.convert(section.headerLabel.bounds, to: section)
        let card = section.card.convert(section.card.bounds, to: section)
        let footer = section.footerLabel.convert(section.footerLabel.bounds, to: section)
        #expect(header.maxY <= card.minY)
        #expect(footer.minY >= card.maxY)
        #expect(abs(header.minX - 16) <= 0.5)
        #expect(abs(footer.minX - 16) <= 0.5)
        #expect(section.headerLabel.accessibilityTraits == [.header, .staticText])
        #expect(section.headerLabel.accessibilityIdentifier == "fst.test.heading")
        #expect(section.footerLabel.accessibilityIdentifier == "fst.test.footer")
    }

    @Test("Compact section drops the footer before rows and expands cleanly at AX5")
    func compactAndAccessibilityFitLadder() throws {
        let standard = UKFirstRunFormSectionView(
            title: "Per-Instrument Types",
            footer: "Fine-tune one chart at a time."
        )
        let contentHeight: CGFloat = 44
        let standardHeight = standard.fittingHeight(
            width: 294, contentHeight: contentHeight,
            showHeader: true, showFooter: true, compact: false
        )
        standard.setCompactSpacing(true)
        standard.setFooterVisible(false)
        let compactHeight = standard.fittingHeight(
            width: 294, contentHeight: contentHeight,
            showHeader: true, showFooter: false, compact: true
        )
        #expect(compactHeight < standardHeight)
        #expect(compactHeight >= contentHeight + 10)

        standard.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        let axHeight = standard.fittingHeight(
            width: 294, contentHeight: 88,
            showHeader: true, showFooter: true, compact: false
        )
        standard.setCompactSpacing(false)
        standard.setFooterVisible(true)
        standard.frame = CGRect(x: 0, y: 0, width: 294, height: axHeight)
        standard.layoutIfNeeded()
        #expect(!standard.headerLabel.isHidden)
        #expect(!standard.footerLabel.isHidden)
        #expect(standard.headerLabel.bounds.maxY <= standard.card.frame.minY)
        #expect(standard.footerLabel.frame.minY >= standard.card.frame.maxY)
    }

    @Test("Sort Direction is a separate external section card")
    func sortDirectionUsesSeparateCard() throws {
        let demo = UKFirstRunSortDemo(
            configuration: .playerHistory
        )
        demo.frame = CGRect(x: 0, y: 0, width: 360, height: 420)
        demo.firstRunDemoAvailableSizeDidChange(
            .init(size: demo.bounds.size, isSplit: false, reduceMotion: true)
        )
        demo.layoutIfNeeded()
        let sections = descendants(in: demo).compactMap {
            $0 as? UKFirstRunFormSectionView
        }
        #expect(sections.count == 2)
        let cards = Set(sections.map(ObjectIdentifier.init))
        #expect(cards.count == 2)
        #expect(sections.contains {
            $0.headerLabel.text == "Sort Direction"
        })
    }

    @Test("Migrated first-run form cards have no internal header subviews")
    func migratedDemosUseExternalHeaders() throws {
        let demos: [UIView] = [
            UKFirstRunSortDemo(
                configuration: .playerHistory
            ),
            UKFirstRunInstrumentFilterDemo(
                lesson: .songs, instruments: [.lead, .bass]
            ),
            UKFirstRunSuggestionTypesDemo(),
            UKFirstRunInstrumentFilterDemo(
                lesson: .suggestions, instruments: [.lead, .bass]
            ),
            UKFirstRunRankByPreview(),
        ]
        for demo in demos {
            demo.frame = CGRect(x: 0, y: 0, width: 360, height: 420)
            (demo as? any UKFirstRunDemoHosting)?
                .firstRunDemoAvailableSizeDidChange(
                    .init(
                        size: demo.bounds.size,
                        isSplit: false,
                        reduceMotion: true
                    )
                )
            demo.layoutIfNeeded()
            let sections = descendants(in: demo).compactMap {
                $0 as? UKFirstRunFormSectionView
            }
            try #require(!sections.isEmpty)
            for section in sections {
                let internals = descendants(in: section.card.contentView)
                #expect(!internals.contains { $0 is UKSectionHeaderView })
                #expect(!internals.contains {
                    $0.accessibilityTraits.contains(.header)
                })
                #expect(section.headerLabel.frame.maxY <= section.card.frame.minY)
                if !section.footerLabel.isHidden {
                    #expect(section.footerLabel.frame.minY >= section.card.frame.maxY)
                }
            }
        }
    }

    @Test("Increase Contrast promotes the hairline to the one point label border")
    func contrastBorderUpdates() throws {
        let defaults = UserDefaults.standard
        let key = "fst.accessibility.moreContrast"
        let saved = defaults.object(forKey: key)
        defaults.set(false, forKey: key)
        let card = UKFirstRunModalCard()
        let window = host([card])
        defer {
            window.isHidden = true
            if let saved {
                defaults.set(saved, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }
        let cardSurface = try surface(in: card)
        if !UIAccessibility.isDarkerSystemColorsEnabled {
            #expect(abs(cardSurface.layer.borderWidth - 1 / window.screen.scale) < 0.001)
            #expect(cardSurface.layer.borderColor == UIColor.separator.cgColor)
        }

        defaults.set(true, forKey: key)
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)

        #expect(cardSurface.layer.borderWidth == 1)
        #expect(
            cardSurface.layer.borderColor
                == UIColor.label.withAlphaComponent(0.35).cgColor
        )
    }

    @Test("Filter and suggestion forms show only complete rows at standard text sizes without clipping")
    func standardSizeFormsNeverClipRows() throws {
        let cases: [(name: String, demo: UIView & UKFirstRunDemoHosting, size: CGSize)] = [
            (
                "SE landscape Filter Songs",
                UKFirstRunInstrumentFilterDemo(lesson: .songs, instruments: [.lead, .bass]),
                CGSize(width: 294, height: 210)
            ),
            (
                "Pro Max landscape Filter Songs",
                UKFirstRunInstrumentFilterDemo(lesson: .songs, instruments: [.lead, .bass]),
                CGSize(width: 340, height: 250)
            ),
            (
                "iPad portrait Suggestions Per-Instrument Filters",
                UKFirstRunInstrumentFilterDemo(lesson: .suggestions, instruments: [.lead, .bass]),
                CGSize(width: 480, height: 310)
            ),
            (
                "SE landscape Suggestion Types",
                UKFirstRunSuggestionTypesDemo(),
                CGSize(width: 294, height: 210)
            ),
            (
                "SE landscape Rank By",
                UKFirstRunRankByPreview(),
                CGSize(width: 294, height: 210)
            ),
        ]
        for entry in cases {
            entry.demo.traitOverrides.preferredContentSizeCategory = .large
            let window = UIWindow(frame: CGRect(origin: .zero, size: entry.size))
            entry.demo.frame = CGRect(origin: .zero, size: entry.size)
            window.addSubview(entry.demo)
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            entry.demo.updateTraitsIfNeeded()
            #expect(
                entry.demo.firstRunDemoBodyHeight(width: entry.size.width) == nil,
                "\(entry.name) stays in stage fit at standard text size"
            )
            entry.demo.firstRunDemoAvailableSizeDidChange(.init(
                size: entry.size, isSplit: entry.size.width <= 360, reduceMotion: true
            ))
            entry.demo.layoutIfNeeded()
            let section = try #require(
                descendants(in: entry.demo).compactMap { $0 as? UKFirstRunFormSectionView }.first
            )
            #expect(
                section.frame.maxY <= entry.demo.bounds.maxY + 0.5,
                "\(entry.name) fits complete section within stage height"
            )
            let visibleRows = descendants(in: section.card.contentView).filter {
                ($0 is UKToggleRow || $0 is UKRadioRow) && !$0.isHidden
            }
            #expect(!visibleRows.isEmpty, "\(entry.name) keeps at least one complete row")
            for row in visibleRows {
                let rect = row.convert(row.bounds, to: section.card.contentView)
                #expect(
                    rect.maxY <= section.card.contentView.bounds.maxY + 0.5,
                    "\(entry.name) clips no visible row inside card"
                )
            }
            entry.demo.traitOverrides.preferredContentSizeCategory =
                .accessibilityExtraExtraExtraLarge
            entry.demo.updateTraitsIfNeeded()
            #expect(
                (entry.demo.firstRunDemoBodyHeight(width: entry.size.width) ?? 0) > 0,
                "\(entry.name) publishes full scrollable body height at AX5"
            )
        }
    }
}
#endif
