#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif
import Foundation
import SwiftUI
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

#if os(macOS)
// MARK: - Hosted layout

/// Any unexpected request fails, so hosted rows never use the network.
@MainActor
private func offlineRowSession() -> FestivalSession {
    FestivalSession(factory: { throw FestivalAPIError.invalidResource })
}

/// A solid magenta image, a colour no other part of the row draws.
private func magentaArtwork() -> CGImage {
    let context = CGContext(
        data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(red: 1, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    return context.makeImage()!
}

/// Host one row at a fixed height; the row's centre alignment centres its content.
@MainActor
private func hostedRow(
    _ song: RivalSongComparison, rivalName: String = "Ava", height: CGFloat = 140,
    typeSize: DynamicTypeSize = .large
) -> NSHostingView<NativeHostedRoot<some View>> {
    nativeHostedView(
        RivalSongRowContent(
            song: song, albumArt: nil, session: offlineRowSession(),
            playerName: "SFentonX", rivalName: rivalName, previewArtwork: magentaArtwork()
        )
        .padding(.horizontal, 16)
        .frame(width: 390, height: height)
        .background(BrandTokens.surfaceFrosted)
        .dynamicTypeSize(typeSize)
        .preferredColorScheme(.dark),
        size: CGSize(width: 390, height: height)
    )
}

/// Vertical extent of the magenta artwork, in host points (top-left origin).
@MainActor
private func artworkRows(in image: CGImage, hostHeight: CGFloat) -> ClosedRange<CGFloat>? {
    let bitmap = NSBitmapImageRep(cgImage: image)
    let scale = CGFloat(image.height) / hostHeight
    var top: Int?
    var bottom: Int?
    for y in 0..<image.height {
        for x in stride(from: 0, to: min(image.width, Int(120 * scale)), by: 2) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            if color.redComponent > 0.8 && color.greenComponent < 0.3 && color.blueComponent > 0.8 {
                top = top ?? y
                bottom = y
                break
            }
        }
    }
    guard let top, let bottom else { return nil }
    return (CGFloat(top) / scale)...(CGFloat(bottom + 1) / scale)
}

/// Art alone is vertically centred; with an instrument icon it sits above it (owner, #558).
@MainActor
@Test func rivalSongRowCentresArtAloneAndStacksItAboveTheIcon() throws {
    let height: CGFloat = 140
    let alone = try #require(artworkRows(
        in: try nativeHostedImage(hostedRow(songComparison(instrument: "Unknown", delta: 1))),
        hostHeight: height
    ))
    let withIcon = try #require(artworkRows(
        in: try nativeHostedImage(hostedRow(songComparison(delta: 1))),
        hostHeight: height
    ))
    let size = RivalSongRowContent.artSize
    #expect(abs((alone.upperBound - alone.lowerBound) - size) <= 2)
    #expect(abs((alone.lowerBound + alone.upperBound) / 2 - height / 2) <= 2)
    // The art + 6 pt + 22 pt icon column is centred, so the art's centre sits 14 pt above.
    #expect(abs((withIcon.lowerBound + withIcon.upperBound) / 2 - (height / 2 - 14)) <= 2)
}

/// The leader's pill is green and the trailer's red; a tie draws neither status colour.
@MainActor
@Test func rivalSongRowTintsStandingPills() throws {
    let ahead = nativeHostedStatusPixels(try nativeHostedImage(hostedRow(songComparison(delta: 1))))
    let behind = nativeHostedStatusPixels(try nativeHostedImage(hostedRow(songComparison(delta: -1))))
    let tied = nativeHostedStatusPixels(try nativeHostedImage(hostedRow(songComparison(delta: 0))))
    #expect(ahead.green > 0 && ahead.red > 0)
    #expect(behind.green > 0 && behind.red > 0)
    #expect(tied.green == 0 && tied.red == 0)
}

// MARK: - Hosted accessibility

/// The realized element carrying the row's combined label, and its frame.
@MainActor
private func rowElement(in host: NSView) -> (label: String, frame: CGRect)? {
    // Hosted macOS SwiftUI surfaces a combined text element's label as its value.
    func spoken(_ object: NSObject) -> String {
        ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"]
            .map { nativeHostedAccessibilityString(object, $0) }
            .first { !$0.isEmpty } ?? ""
    }
    guard let element = nativeHostedAccessibilityElement(in: host, where: {
        spoken($0).contains("you rank 12")
    }) else { return nil }
    return (
        spoken(element),
        nativeHostedAccessibilityFrame(of: element, in: host) ?? .zero
    )
}

/// One element reads the song, both ranks and the leader; the art is hidden and the row
/// keeps a 44 pt target. When both equal-width chips fit on one line, the row stays compact;
/// when a longer rival name cannot fit on one line, the pills stack into two single-line rows.
@MainActor
@Test func rivalSongRowIsOneLabelledElementAndStacksToTwoRowsWhenNeeded() async throws {
    // No instrument icon, so the text column (not the 72 pt art + icon column) sets the height.
    let song = songComparison(instrument: "Unknown", delta: -2)
    let shortName = "Ava"
    let oneRowHost = hostedRow(song, rivalName: shortName, height: 400)
    let oneRowWindow = nativeHostedWindow(oneRowHost, size: CGSize(width: 390, height: 400))
    defer { oneRowWindow.contentView = nil }
    try await nativeHostedSettle(oneRowHost, untilText: ["you rank 12"])
    let oneRow = try #require(rowElement(in: oneRowHost))
    #expect(oneRow.label == RivalSongRowContent.accessibilityLabel(for: song, rivalName: shortName))
    #expect(oneRow.frame.height >= 44)
    #expect(!nativeHostedAccessibility(oneRowHost).texts.contains { $0 == "#12 SFentonX" })

    let longName = "VeryLongRivalDisplayName"
    let twoRowHost = hostedRow(song, rivalName: longName, height: 400)
    let twoRowWindow = nativeHostedWindow(twoRowHost, size: CGSize(width: 390, height: 400))
    defer { twoRowWindow.contentView = nil }
    try await nativeHostedSettle(twoRowHost, untilText: ["you rank 12"])
    let twoRow = try #require(rowElement(in: twoRowHost))
    #expect(twoRow.label == RivalSongRowContent.accessibilityLabel(for: song, rivalName: longName))
    #expect(twoRow.frame.height > oneRow.frame.height + 8)
}
#endif

#if os(iOS)
@MainActor
@Suite("UIKit rival song row")
struct UIKitRivalSongRowTests {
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
