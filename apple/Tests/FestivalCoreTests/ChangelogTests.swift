import Foundation
import Testing
@testable import FestivalCore

// MARK: - Hardcoded notes

/// The sheet shows ``ReleaseNotes`` (owner, 2026-12-07): one unheaded entry of titled
/// category sections, every bullet a sentence, nothing the native filter would drop.
@Test func hardcodedReleaseNotesAreShownAsWritten() {
    #expect(Changelog.entries == ReleaseNotes.entries)
    #expect(Changelog.displayEntries() == ReleaseNotes.entries)
    #expect(Changelog.currentHash != Changelog.emptyHash)
    #expect(ReleaseNotes.entries.count == 1)
    #expect(ReleaseNotes.entries.first?.heading == nil)
    let items = ReleaseNotes.entries.flatMap(\.sections).flatMap(\.items)
    #expect(!items.isEmpty)
    #expect(items.allSatisfy { $0.hasSuffix(".") && !$0.contains("\n") })
    #expect(Set(items).count == items.count)
    #if !os(macOS)
    let titles = ReleaseNotes.entries[0].sections.map(\.title)
    #expect(titles.first == "Songs")
    #expect(titles.last == "General")
    #expect(titles.allSatisfy { !$0.isEmpty })
    #endif
}

// MARK: - Hash

@Test func changelogHashChangesWithContent() {
    let one = [ChangelogEntry(sections: [ChangelogSection(title: "Songs", items: ["y"])])]
    let two = [ChangelogEntry(sections: [ChangelogSection(title: "Songs", items: ["y", "z"])])]
    #expect(Changelog.hash(one) != Changelog.hash(two))
    #expect(Changelog.hash([]) == Changelog.emptyHash)
    #expect(Changelog.hash([]) == "28y")  // "[]": 91 * 31 + 93 = 2914, "28y" in base 36
}

@Test func canonicalJSONMatchesJSONStringifyShape() {
    let entries = [ChangelogEntry(sections: [ChangelogSection(title: "A", items: ["b\"c", "d\\e"])])]
    #expect(
        Changelog.canonicalJSON(entries)
            == #"[{"sections":[{"title":"A","items":["b\"c","d\\e"]}]}]"#
    )
}

@Test func jsonStringEscapesControlCharacters() {
    #expect(Changelog.jsonString("a\nb\tc\r\u{08}\u{0C}\u{01}é") == #""a\nb\tc\r\b\f\u0001é""#)
}

// MARK: - Display

@Test func titleCaseHeadings() {
    #expect(Changelog.titleCase("SONG DETAILS") == "Song Details")
    #expect(Changelog.titleCase("ITEM SHOP") == "Item Shop")
    #expect(Changelog.titleCase("RIVALS AND OF THE WORLD") == "Rivals and of the World")
    #expect(Changelog.titleCase("THE  SHOP") == "The Shop")
    #expect(Changelog.titleCase("In this build vs. release (no release yet)")
        == "In This Build vs. Release (No Release Yet)")
    #expect(Changelog.titleCase("New since 2610.01.03") == "New Since 2610.01.03")
}

@Test func hashIncludesTheHeading() {
    let section = [ChangelogSection(title: "Songs", items: ["y"])]
    #expect(Changelog.hash([ChangelogEntry(heading: "Version 1", sections: section)])
        != Changelog.hash([ChangelogEntry(heading: "Version 2", sections: section)]))
    #expect(Changelog.canonicalJSON([ChangelogEntry(heading: "V", sections: section)])
        == #"[{"title":"V","sections":[{"title":"Songs","items":["y"]}]}]"#)
}

@Test func displayEntriesDropManualContent() {
    let entries = [
        ChangelogEntry(sections: [
            ChangelogSection(title: "MANUAL", items: ["New manual pages."]),
            ChangelogSection(title: "SONGS", items: ["See the Manual for help.", "Faster rows."]),
            ChangelogSection(title: "OTHER", items: ["Read the manual."]),
        ]),
        ChangelogEntry(sections: [ChangelogSection(title: "MANUAL", items: ["x"])]),
    ]
    let shown = Changelog.displayEntries(entries)
    #expect(shown.count == 1)
    #expect(shown[0].sections.map(\.title) == ["SONGS"])
    #expect(shown[0].sections[0].items == ["Faster rows."])
    #expect(Changelog.mentionsManual("Manually") == false)
}

// MARK: - Seen store

private func isolatedDefaults() -> UserDefaults {
    let name = "changelog-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Test func seenStoreShowsUntilDismissedForCurrentHash() {
    let defaults = isolatedDefaults()
    let store = ChangelogSeenStore(defaults: defaults)
    #expect(store.load() == nil)
    #expect(store.shouldShow(hash: "abc"))
    store.markSeen(version: "2610.01.01", hash: "abc")
    #expect(store.load() == ChangelogSeenRecord(version: "2610.01.01", hash: "abc"))
    #expect(store.shouldShow(hash: "abc") == false)
    #expect(store.shouldShow(hash: "other"))
    store.reset()
    #expect(store.shouldShow(hash: "abc"))
}

@Test func seenStoreNeverShowsAnEmptyChangelog() {
    let store = ChangelogSeenStore(defaults: isolatedDefaults())
    #expect(store.shouldShow(hash: Changelog.emptyHash) == false)
}

@Test func seenStoreTreatsCorruptOrOversizedDataAsUnseen() {
    let defaults = isolatedDefaults()
    let store = ChangelogSeenStore(defaults: defaults)
    defaults.set(Data("not json".utf8), forKey: ChangelogSeenStore.storageKey)
    #expect(store.load() == nil)
    defaults.set(Data(repeating: 0x20, count: 2048), forKey: ChangelogSeenStore.storageKey)
    #expect(store.load() == nil)
    defaults.set(
        Data(#"{"version":"1","hash":""}"#.utf8), forKey: ChangelogSeenStore.storageKey
    )
    #expect(store.load() == nil)
    defaults.set(
        Data(#"{"version":"1","hash":"\#(String(repeating: "a", count: 40))"}"#.utf8),
        forKey: ChangelogSeenStore.storageKey
    )
    #expect(store.shouldShow(hash: "abc"))
    store.markSeen(version: String(repeating: "9", count: 100))
    #expect(store.load()?.version.count == 64)
}
