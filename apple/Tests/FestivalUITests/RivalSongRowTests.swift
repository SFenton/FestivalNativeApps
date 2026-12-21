#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Fixtures

/// One decoded comparison for the rival song row (issue #558).
///
/// - Parameters:
///   - instrument: Chart instrument; an unknown value hides the instrument icon.
///   - userRank: Player's leaderboard rank.
///   - delta: `rankDelta`, positive when the player leads.
/// - Returns: The comparison.
private func songComparison(
    instrument: String = "Solo_Guitar", userRank: Int = 12, delta: Int
) -> RivalSongComparison {
    let json = """
    {"songId":"fixture-pulse","title":"Pulse","artist":"Fixture Band","instrument":"\(instrument)",
     "userInstrument":null,"rivalInstrument":null,
     "userRank":\(userRank),"rivalRank":\(userRank + delta),"rankDelta":\(delta),"userScore":100,"rivalScore":90}
    """
    return try! JSONDecoder().decode(RivalSongComparison.self, from: Data(json.utf8))
}

// MARK: - Standing and label (pattern rival-rows R3/R5)

@Test func rivalSongStandingFollowsRankDelta() {
    #expect(RivalSongStanding(rankDelta: 3) == .playerAhead)
    #expect(RivalSongStanding(rankDelta: -1) == .rivalAhead)
    #expect(RivalSongStanding(rankDelta: 0) == .tied)

    #expect(RivalSongStanding.playerAhead.playerTint == BrandTokens.statusGreen)
    #expect(RivalSongStanding.playerAhead.rivalTint == BrandTokens.statusRed)
    #expect(RivalSongStanding.rivalAhead.playerTint == BrandTokens.statusRed)
    #expect(RivalSongStanding.rivalAhead.rivalTint == BrandTokens.statusGreen)
    #expect(RivalSongStanding.tied.playerTint == FestivalText.primary)
    #expect(RivalSongStanding.tied.rivalTint == FestivalText.primary)
}

/// Colour is never the only signal: the label names who leads (HIG Color). It names the
/// instrument too, because a combo scope lists one song once per instrument (#444).
@Test func rivalSongRowLabelReadsSongRanksAndLeader() {
    #expect(
        RivalSongRowContent.accessibilityLabel(for: songComparison(delta: 1), rivalName: "Ava")
            == "Pulse, Lead, you rank 12, Ava ranks 13, you lead"
    )
    #expect(
        RivalSongRowContent.accessibilityLabel(for: songComparison(delta: -2), rivalName: "Ava")
            == "Pulse, Lead, you rank 12, Ava ranks 10, Ava leads"
    )
    #expect(
        RivalSongRowContent.accessibilityLabel(for: songComparison(delta: 0), rivalName: "Ava")
            == "Pulse, Lead, you rank 12, Ava ranks 12, tied"
    )
    #expect(
        RivalSongRowContent.accessibilityLabel(for: songComparison(instrument: "Unknown", delta: 1), rivalName: "Ava")
            == "Pulse, you rank 12, Ava ranks 13, you lead",
        "an unknown chart is left out"
    )
}

@Test func rivalPillWidthBenchmarkTracksWidestRanksAcrossCards() {
    let benchmark = RivalPillWidthBenchmark(
        playerName: "SFentonX",
        rivalName: "Ava",
        songs: [
            songComparison(userRank: 5, delta: 2),
            songComparison(userRank: 1_240, delta: 10_000),
        ]
    )
    #expect(benchmark.playerSample == "#8888 SFentonX")
    #expect(benchmark.rivalSample == "#88888 Ava")
    #expect(RivalPillWidthBenchmark.firstRunHeadToHead.playerSample == "#88 You")
    #expect(RivalPillWidthBenchmark.firstRunHeadToHead.rivalSample == "#88 \(FirstRunRivalDemoCopy.headToHeadRival)")
}

#if os(iOS)
@MainActor
@Suite("UIKit rival song row")
struct UIKitRivalSongRowTests {
    @Test("Known art is raised above the icon; an unknown chart leaves the art centred")
    func artworkIsCentredAloneAndRaisedAboveTheInstrument() throws {
        let alone = makeRow(song: songComparison(instrument: "Unknown", delta: 1), width: 390)
        let known = makeRow(song: songComparison(delta: 1), width: 390)
        let leadingAlone = try #require(alone.subviews.first?.subviews.first as? UIStackView)
        let leadingKnown = try #require(known.subviews.first?.subviews.first as? UIStackView)
        let artAlone = try #require(leadingAlone.arrangedSubviews.first as? UKArtworkTileView)
        let artKnown = try #require(leadingKnown.arrangedSubviews.first as? UKArtworkTileView)
        let icon = try #require(leadingKnown.arrangedSubviews.last as? UKInstrumentIconView)
        #expect(leadingAlone.arrangedSubviews.count == 1)
        #expect(leadingKnown.arrangedSubviews.count == 2)
        #expect(icon.instrument == .lead)
        #expect(icon.isAccessibilityElement == false)
        #expect(artAlone.isAccessibilityElement == false)
        #expect(artKnown.isAccessibilityElement == false)
        #expect(abs(artAlone.convert(artAlone.bounds, to: alone).midY - alone.bounds.midY) <= 1)
        #expect(abs(artKnown.convert(artKnown.bounds, to: known).midY - (known.bounds.midY - 14)) <= 1)
        #expect(abs(icon.convert(icon.bounds, to: known).minY - artKnown.convert(artKnown.bounds, to: known).maxY - 6) <= 1)
        #expect(known.isAccessibilityElement)
        #expect(known.accessibilityLabel == "Pulse, Lead, you rank 12, KeyDrifter ranks 13, you lead")
        #expect(known.accessibilityTraits.contains(.button))
    }

    @Test("Short names fit in one row with equal needed pill widths")
    func oneRowEqualNeededWidths() throws {
        let row = makeRow(playerName: "Me", rivalName: "KeyDrifter", delta: 1, width: 330)
        let pills = try #require(row.pillsStack)
        let player = try #require(row.playerPill)
        let rival = try #require(row.rivalPill)
        #expect(pills.axis == .horizontal)
        #expect(pills.distribution == .fill)
        #expect(abs(player.bounds.width - rival.bounds.width) < 0.5)
        // Sized to what the wider chip needs, not stretched to half the card width.
        #expect(player.bounds.width < (pills.bounds.width - 6) / 2 - 1)
        #expect(player.label.numberOfLines == 1)
        #expect(rival.label.numberOfLines == 1)
        #expect(player.label.lineBreakMode == .byTruncatingTail)
        #expect(rival.label.lineBreakMode == .byTruncatingTail)
    }

    @Test("Longer names stack into two equal-width rows sized to fit the wider chip")
    func twoRowEqualNeededWidths() throws {
        let row = makeRow(playerName: "SFentonX", rivalName: "Fixture Rival Golf", delta: 1, width: 330)
        let pills = try #require(row.pillsStack)
        let player = try #require(row.playerPill)
        let rival = try #require(row.rivalPill)
        #expect(pills.axis == .vertical)
        #expect(pills.distribution == .fill)
        #expect(abs(player.bounds.width - rival.bounds.width) < 0.5)
        // Not stretched across unused column width when the wider name fits cleanly.
        #expect(player.bounds.width < pills.bounds.width - 1)
        #expect(abs(player.bounds.height - rival.bounds.height) < 0.5)
    }

    @Test("Ultra-long rival name caps both chips to the card column and ellipsizes on one line")
    func ultraLongNameCapsAndNeverWraps() throws {
        let row = makeRow(
            playerName: "SFentonX",
            rivalName: "UltraLongCompetitiveFestivalPlayerNameThatMustEllipsize",
            delta: 1,
            width: 390
        )
        let pills = try #require(row.pillsStack)
        let player = try #require(row.playerPill)
        let rival = try #require(row.rivalPill)
        #expect(pills.axis == .vertical)
        #expect(abs(player.bounds.width - rival.bounds.width) < 0.5)
        #expect(abs(player.bounds.width - pills.bounds.width) < 0.5)
        #expect(rival.label.numberOfLines == 1)
        #expect(rival.label.lineBreakMode == .byTruncatingTail)
        #expect(abs(player.bounds.height - rival.bounds.height) < 0.5)
    }

    @Test("Shared benchmark keeps chip widths and row count identical across cards")
    func sharedBenchmarkAlignsWidthsAcrossCards() throws {
        let narrowRankSong = songComparison(userRank: 5, delta: 1)
        let wideRankSong = songComparison(userRank: 1_240, delta: 10_000)
        let benchmark = RivalPillWidthBenchmark(
            playerName: "SFentonX",
            rivalName: "Ava",
            songs: [narrowRankSong, wideRankSong]
        )
        let cardOneRow = makeRow(
            song: narrowRankSong, playerName: "SFentonX", rivalName: "Ava",
            width: 390, pillBenchmark: benchmark
        )
        let cardTwoRow = makeRow(
            song: wideRankSong, playerName: "SFentonX", rivalName: "Ava",
            width: 390, pillBenchmark: benchmark
        )
        let p1 = try #require(cardOneRow.playerPill)
        let r1 = try #require(cardOneRow.rivalPill)
        let p2 = try #require(cardTwoRow.playerPill)
        let r2 = try #require(cardTwoRow.rivalPill)
        #expect(try #require(cardOneRow.pillsStack).axis == (try #require(cardTwoRow.pillsStack)).axis)
        #expect(abs(p1.bounds.width - r1.bounds.width) < 0.5)
        #expect(abs(p2.bounds.width - r2.bounds.width) < 0.5)
        #expect(abs(p1.bounds.width - p2.bounds.width) < 0.5)
    }

    @Test("Every row's delta column shares the same trailing edge")
    func deltaColumnsAlign() throws {
        let first = makeRow(delta: 1, width: 390)
        let second = makeRow(delta: 9_999, width: 390)
        let firstDelta = try #require(first.deltaColumn)
        let secondDelta = try #require(second.deltaColumn)
        let firstFrame = first.convert(firstDelta.bounds, from: firstDelta)
        let secondFrame = second.convert(secondDelta.bounds, from: secondDelta)
        #expect(abs(firstFrame.maxX - secondFrame.maxX) < 0.5)
        #expect(abs(firstDelta.bounds.width - secondDelta.bounds.width) < 0.5)
    }

    @Test("AX5 stacks single-line equal-width pills without wrapping or splitting VoiceOver")
    func accessibilityTextStacksWithoutWrappingOrSplittingVoiceOver() throws {
        let row = makeRow(
            delta: -2,
            width: 390,
            contentSize: .accessibilityExtraExtraExtraLarge
        )
        let pills = try #require(row.pillsStack)
        let player = try #require(row.playerPill)
        let rival = try #require(row.rivalPill)
        #expect(pills.axis == .vertical)
        #expect(pills.distribution == .fill)
        #expect(abs(player.bounds.width - rival.bounds.width) < 0.5)
        #expect(player.label.numberOfLines == 1)
        #expect(rival.label.numberOfLines == 1)
        #expect(abs(player.bounds.height - rival.bounds.height) < 0.5)
        #expect(row.isAccessibilityElement)
        #expect(row.accessibilityLabel ==
            "Pulse, Lead, you rank 12, KeyDrifter ranks 10, KeyDrifter leads"
        )
    }

    private func makeRow(
        song: RivalSongComparison? = nil,
        playerName: String = "Me",
        rivalName: String = "KeyDrifter",
        delta: Int = 1,
        width: CGFloat,
        contentSize: UIContentSizeCategory = .large,
        pillBenchmark: RivalPillWidthBenchmark? = nil
    ) -> UKRivalSongRowView {
        let session = FestivalSession(
            factory: { throw FestivalAPIError.invalidResource }
        )
        let row = UKRivalSongRowView(
            song: song ?? songComparison(delta: delta),
            albumArt: nil,
            session: session,
            playerName: playerName,
            rivalName: rivalName,
            opensSong: true,
            pillBenchmark: pillBenchmark
        )
        row.translatesAutoresizingMaskIntoConstraints = true
        row.traitOverrides.preferredContentSizeCategory = contentSize
        row.frame = CGRect(
            x: 0, y: 0, width: width,
            height: contentSize.isAccessibilityCategory ? 420 : 140
        )
        row.updateTraitsIfNeeded()
        row.pillsStack?.updateTraitsIfNeeded()
        row.setNeedsLayout()
        row.layoutIfNeeded()
        row.layoutIfNeeded()
        let fitted = row.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        row.frame = CGRect(x: 0, y: 0, width: width, height: ceil(fitted.height))
        row.setNeedsLayout()
        row.layoutIfNeeded()
        return row
    }
}
#endif
