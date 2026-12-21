"""Tests for the pattern registry checker (`tools/pattern_guard.py`)."""

import json
import tempfile
import unittest
from pathlib import Path

from tools import pattern_guard as pg


def _write(root: Path, rel: str, text: str) -> None:
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


class PatternGuardTests(unittest.TestCase):
    """The registry must stay truthful and guards must stop parallel implementations."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        _write(self.root, "contracts/product.json", json.dumps({"pages": [{"id": "songs"}], "controls": []}))
        _write(self.root, ".agents/patterns/README.md", "# P\n\n> x\n\n| [edge](edge.md) |\n")
        _write(self.root, ".agents/patterns/edge.md",
               "# Edge\n\n> x\n\n- **R1.** one mechanism\n\n- `edge/apple-mask`\n")
        _write(self.root, "apple/Sources/Design/Fade.swift", "struct EdgeFade {}\nlet x = y.mask { }\n")
        _write(self.root, "apple/Sources/Features/List.swift", "// .mask { } in a comment is fine\nlet a = 1\n")
        self.entry = {
            "id": "edge", "title": "Edge", "status": "current", "doc": ".agents/patterns/edge.md",
            "summary": "s", "canonical": {"apple": [{"path": "apple/Sources/Design/Fade.swift", "symbol": "EdgeFade"}]},
            "guards": [{"id": "apple-mask", "glob": "apple/Sources/**/*.swift", "regex": r"\.mask\s*[({]",
                        "allow": ["apple/Sources/Design/**"], "message": "use EdgeFade (edge R1)"}],
            "related": {"pages": ["songs"]},
        }
        self._save()

    def tearDown(self):
        self.tmp.cleanup()

    def _save(self):
        _write(self.root, "contracts/patterns.json", json.dumps({"schemaVersion": 1, "patterns": [self.entry]}))

    def test_clean_registry_passes(self):
        report = pg.check(self.root, web=None)
        self.assertEqual(report.errors, [])

    def test_new_parallel_mask_fails_with_rule_citation(self):
        _write(self.root, "apple/Sources/Features/List.swift", "let a = b.mask(LinearGradient())\n")
        errors = pg.check(self.root, web=None).errors
        self.assertTrue(any("List.swift:1: edge/apple-mask: use EdgeFade (edge R1)" in e for e in errors), errors)

    def test_debt_is_allowed_but_stale_debt_fails(self):
        _write(self.root, "apple/Sources/Features/List.swift", "let a = b.mask { }\n")
        self.entry["guards"][0]["debt"] = ["apple/Sources/Features/List.swift"]
        self._save()
        report = pg.check(self.root, web=None)
        self.assertEqual(report.errors, [])
        self.assertTrue(any("known debt" in w for w in report.warnings))
        _write(self.root, "apple/Sources/Features/List.swift", "let a = 1\n")
        self.assertTrue(any("no longer violates" in e for e in pg.check(self.root, web=None).errors))

    def test_missing_canonical_symbol_doc_rules_and_router(self):
        self.entry["canonical"]["apple"][0]["symbol"] = "Nope"
        self.entry["related"]["controls"] = ["ghost"]
        self._save()
        _write(self.root, ".agents/patterns/edge.md", "# Edge\n\n> x\n\nno rules\n")
        _write(self.root, ".agents/patterns/README.md", "# P\n\n> x\n")
        errors = "\n".join(pg.check(self.root, web=None).errors)
        for needle in ("symbol `Nope` not found", "numbered Rules block", "not listed in .agents/patterns/README.md",
                       "related control `ghost`", "doc must name guard `edge/apple-mask`"):
            self.assertIn(needle, errors)

    def test_documented_apple_paths_and_symbols_in_active_sections(self):
        doc = self.root / ".agents/patterns/edge.md"
        doc.write_text(
            "# Edge\n\n## Rules\n\n- **R1.** `apple/Sources/Design/Fade.swift` `EdgeFade`\n\n"
            "## Canonical implementation\n\n"
            "| `FestivalUI/Native.swift` `Owner.member()` | `apple/Tests/FestivalUITests/Example.swift` `Example` |\n\n"
            "## Known debt\n\n`apple/Sources/Deleted.swift` `OldOwner`\n\n"
            "## Decision\n\n`apple/Sources/Historical.swift` `HistoricalOwner`\n\n"
            "## Guards\n\n- `edge/apple-mask`\n",
            encoding="utf-8",
        )
        _write(self.root, "apple/Sources/FestivalUI/Native.swift", "struct Owner { func member() {} }\n")
        _write(self.root, "apple/Tests/FestivalUITests/Example.swift", "struct Example {}\n")
        report = pg.check(self.root, web=None)
        self.assertEqual(report.errors, [])
        _write(self.root, "apple/Sources/FestivalUI/Native.swift", "struct Owner {}\n")
        _write(self.root, "apple/Tests/FestivalUITests/Example.swift", "struct Wrong {}\n")
        errors = pg.check(self.root, web=None).errors
        self.assertTrue(any("edge.md:9: pattern edge: documented Apple symbol `member`" in e for e in errors), errors)
        self.assertTrue(any("documented Apple symbol `Example`" in e for e in errors), errors)
        self.assertFalse(any("Deleted.swift" in e or "Historical.swift" in e for e in errors), errors)
        (self.root / "apple/Sources/FestivalUI/Native.swift").unlink()
        errors = pg.check(self.root, web=None).errors
        self.assertTrue(any("documented Apple path `apple/Sources/FestivalUI/Native.swift` does not exist" in e
                            for e in errors), errors)

    def test_documented_apple_paths_distinguish_plain_text_from_code_and_platforms(self):
        report = pg.Report()
        _write(self.root, "apple/Sources/FestivalUI/Native.swift", "struct Owner {}\n")
        doc = (
            "## Canonical implementation\n\n"
            "`apple/Sources/FestivalUI/Native.swift` and `FestivalUI/Native.swift` `Owner`.\n"
            "`apple/Sources/…` is a placeholder; `android/app/Fake.kt` is not an Apple path.\n"
            "A non-code apple/Sources/Missing.swift is not a documented canonical reference.\n"
            "### Agent decision\n\n`Mac/Old.swift` `Historical`\n"
            "## Platform differences\n\n`apple/Sources/Missing.swift` `Missing`\n"
        )
        pg.check_documented_apple_paths(self.entry, self.root, doc, report)
        self.assertEqual(report.errors, [])

    def test_glob_translation(self):
        self.assertTrue(pg.matches("apple/Sources/A/B.swift", ["apple/Sources/**/*.swift"]))
        self.assertTrue(pg.matches("apple/Sources/B.swift", ["apple/Sources/**/*.swift"]))
        self.assertFalse(pg.matches("apple/Tests/B.swift", ["apple/Sources/**/*.swift"]))
        self.assertFalse(pg.matches("apple/Sources/A/B.kt", ["apple/Sources/*.swift"]))

    def test_guard_globs_union_owns_paths_and_deduplicates(self):
        self.entry["guards"][0]["globs"] = [
            "apple/Apps/macOS/**/*.swift", "apple/Sources/**/*.swift",
        ]
        self._save()
        app = "apple/Apps/macOS/FestivalDesktopApp.swift"
        _write(self.root, app, "let a = b.mask { }\n")
        report = pg.Report()
        hits = pg.run_guards(self.entry, self.root, report)
        self.assertEqual([(path, line) for _, path, line, _ in hits], [(app, 1)])
        self.assertEqual(pg.owners({"patterns": [self.entry]}, app), [("edge", "guarded")])
        self.assertEqual(pg.run_guards(self.entry, self.root, pg.Report(), only={app}), hits)

    def test_guard_globs_without_primary_glob(self):
        self.entry["guards"][0].pop("glob")
        self.entry["guards"][0]["globs"] = ["apple/Apps/macOS/**/*.swift"]
        app = "apple/Apps/macOS/FestivalDesktopApp.swift"
        _write(self.root, app, "let a = b.mask { }\n")
        report = pg.Report()
        self.assertEqual([hit[1] for hit in pg.run_guards(self.entry, self.root, report)], [app])

    def test_changed_report_flags_canonical_change_without_doc(self):
        data = {"patterns": [self.entry]}
        text, missing = pg.changed_report(data, ["apple/Sources/Design/Fade.swift"])
        self.assertTrue(missing)
        self.assertIn("not updated", text)
        text, missing = pg.changed_report(data, ["apple/Sources/Design/Fade.swift", ".agents/patterns/edge.md"])
        self.assertFalse(missing)
        self.assertEqual(pg.owners(data, "apple/Sources/Features/List.swift"), [("edge", "guarded")])

    def test_index_skips_superseded(self):
        old = dict(self.entry, id="old", status="superseded")
        text = pg.index({"patterns": [self.entry, old]})
        self.assertIn("[edge]", text)
        self.assertNotIn("[old]", text)

    def test_sync_v4_rejects_v3_copy_and_wrong_trash_colour(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write(
                root,
                "apple/Sources/FestivalUI/Features/Settings/ArtworkCacheSettings.swift",
                'static let confirmLabel = "OK"\n'
                'let old = "Turn off Sync?"\n',
            )
            _write(
                root,
                "apple/Sources/FestivalCore/ArtworkDiskStore.swift",
                'public func other() { let path = "Sync.trash-Artwork-\\(UUID())" }\n',
            )
            _write(root, "apple/Sources/FestivalUI/Mac/AppKit/Features/Settings/AKSettingsControls.swift",
                   "destructive: Bool = false\naccept.hasDestructiveAction = false\n")
            _write(root, "apple/Sources/FestivalUI/Mac/AppKit/Features/Settings/AKSettingsViewController.swift",
                   'AKSettingsControls.confirm("Clear?", confirm: "OK", from: view.window)\n')
            report = pg.Report()
            pg.check_sync_settings_v4_guards(root, report)
            self.assertTrue(any("v3 symbol or copy" in error for error in report.errors))
            self.assertTrue(any("only allowed inside" in error for error in report.errors))
            self.assertTrue(any("Clear confirmation label must be Clear" in error for error in report.errors))
            self.assertTrue(any("native confirmation must default to destructive" in error for error in report.errors))

    def test_sync_v4_accepts_scoped_trash_and_destructive_glyph(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write(
                root,
                "apple/Sources/FestivalCore/ArtworkDiskStore.swift",
                'public func clearArtwork() {\n'
                '    let trash = "Sync.trash-Artwork-\\(UUID().uuidString)"\n'
                '}\n',
            )
            _write(
                root,
                "apple/Sources/FestivalUI/Features/Settings/ArtworkCacheSettings.swift",
                'enum ClearSyncedDataConfirmation { static let confirmLabel = "Clear" }\n'
                'enum ClearAllSyncedDataConfirmation { static let confirmLabel = "Clear" }\n',
            )
            _write(
                root,
                "apple/Sources/FestivalUI/UIKit/Features/Settings/UKArtworkCacheSettings.swift",
                'UIAlertAction(title: ClearSyncedDataConfirmation.confirmLabel, '
                'style: .destructive, handler: nil)\n'
                'let image = UIImage(systemName: "trash")\n'
                "button.tintColor = UKModalStyle.destructive\n",
            )
            _write(root, "apple/Sources/FestivalUI/Mac/AppKit/Features/Settings/AKSettingsControls.swift",
                   "destructive: Bool = true\naccept.hasDestructiveAction = destructive\n")
            _write(root, "apple/Sources/FestivalUI/Mac/AppKit/Features/Settings/AKSettingsViewController.swift",
                   'AKSettingsControls.confirm("Clear?", confirm: ClearSyncedDataConfirmation.confirmLabel, '
                   'from: view.window)\n')
            report = pg.Report()
            pg.check_sync_settings_v4_guards(root, report)
            self.assertEqual(report.errors, [])

    def test_apple_retirement_guard_has_no_exemptions(self):
        entry = next(p for p in pg.load()["patterns"] if p["id"] == "appkit-renderer")
        guard = next(g for g in entry["guards"] if g["id"] == "apple-no-swiftui")
        self.assertEqual(guard["allow"], [])
        self.assertEqual(guard["debt"], [])
        paths = ("apple/Sources/FestivalUI/Feature.swift", "apple/Apps/iOS/App.swift",
                 "apple/Apps/macOS/App.swift", "apple/Tests/FestivalUITests/Native.swift",
                 "tools/template.swift", "tools/generate_tokens.py")
        forbidden = (
            "import SwiftUI", "import Charts", "@_exported import _SwiftUIX",
            "import struct SwiftUI.View", "let value = SwiftUI.Color.red",
            "#if canImport(SwiftUI)", "let host = NSHostingView()", "let host = UIHostingConfiguration()",
            "struct Host: NSViewRepresentable {}", "struct Host: UIViewControllerRepresentable {}",
            "let picker = PhotosPickerItem()", "let image = ImageRenderer()", "struct P: PreviewProvider {}",
            "#Preview { }", "@State private var value = false", "@ViewBuilder var content: some View",
            "struct Host: View {}", "struct Host: ViewModifier {}", "let host = UIHostingSceneDelegate()",
        )
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for path in paths:
                for text in forbidden + ("// import SwiftUI\n", "import PhotosUI\n", "import AppKit\n",
                                         "import UIKit\n", "let picker = PHPickerViewController()\n",
                                         "@Observable final class Model {}", "func view() -> UIView {}"):
                    with self.subTest(path=path, text=text):
                        _write(root, path, text)
                        report = pg.Report()
                        hits = pg.run_guards(entry, root, report, only={path})
                        expected = text in forbidden
                        self.assertEqual([hit[0] for hit in hits if hit[0].endswith("/apple-no-swiftui")],
                                         ["appkit-renderer/apple-no-swiftui"] if expected else [])


class RepositoryRegistryTests(unittest.TestCase):
    """The committed registry passes its own checks (the web tree is optional in CI)."""

    def test_repository_registry_is_clean(self):
        report = pg.check(pg.ROOT, pg.web_root())
        self.assertEqual(report.errors, [])

    def test_page_hiding_scroll_indicators_fails(self):
        """scroll-indicators R1/R3 (#356): a page that hides its indicators breaks the build."""
        entry = next(p for p in pg.load()["patterns"] if p["id"] == "scroll-indicators")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            page = "apple/Sources/FestivalUI/Features/Songs/SongsPage.swift"
            for text, flagged in (
                ("ScrollView { }\n.scrollIndicators(.hidden)\n", True),
                ("List { }.scrollIndicators( .never, axes: .vertical)\n", True),
                ("ScrollView(.vertical, showsIndicators: false) { }\n", True),
                ("ScrollView { }.scrollIndicators(.automatic)\n", False),
                ("// .scrollIndicators(.hidden) is banned here\n", False),
            ):
                _write(root, page, text)
                _write(root, "apple/Sources/FestivalUI/Common/HorizontalCarousel.swift",
                       "ScrollView(.horizontal) { }.scrollIndicators(.hidden)\n")
                report = pg.Report()
                hits = pg.run_guards(entry, root, report)
                self.assertEqual([h[1] for h in hits], [page] if flagged else [], text)

    def test_quick_links_choices_are_built_only_in_the_native_owners(self):
        entry = next(p for p in pg.load()["patterns"] if p["id"] == "quick-links")
        for relative, source, blocked in (
            ("Mac/AppKit/Features/Profile/Other.swift", 'let menu = NSMenu(title: "Quick Links")', True),
            ("Mac/AppKit/Features/Songs/Other.swift", 'let item = NSMenuItem(title: section.title, action: show, keyEquivalent: "")', True),
            ("UIKit/Features/Songs/Other.swift", 'let item = UIBarButtonItem(title: "Quick Links", image: image)', True),
            ("UIKit/Features/Songs/Other.swift", "let page = UKPageToolMenuViewController(choices: choices)", True),
            ("Mac/AppKit/App/AKPageController.swift", 'let menu = NSMenu(title: "Quick Links")', False),
            ("UIKit/App/QuickLinks/UKPageToolMenu.swift", "let page = UKPageToolMenuViewController(choices: choices)", False),
            ("Mac/AppKit/Features/Songs/Other.swift", 'let menu = NSMenu(title: "Sort")', False),
        ):
            with self.subTest(relative=relative, source=source), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                path = "apple/Sources/FestivalUI/" + relative
                _write(root, path, source + "\n")
                hits = pg.run_guards(entry, root, pg.Report(), only={path})
                self.assertEqual([hit[0] for hit in hits], ["quick-links/apple-menu"] if blocked else [])

    def test_appkit_renderer_boundary_rejects_parallel_renderers(self):
        entry = next(p for p in pg.load()["patterns"] if p["id"] == "appkit-renderer")
        native = "apple/Sources/FestivalUI/Mac/AppKit/Features/Songs/AKSongs.swift"
        app = "apple/Apps/macOS/FestivalDesktopApp.swift"
        mobile = "apple/Sources/FestivalUI/UIKit/Features/Songs/UKSongs.swift"
        legacy = "apple/Sources/FestivalUI/Mac/MacRootView.swift"
        cases = (
            (native, "import AppKit\nimport FestivalCore\n", []),
            (native, "import SwiftUI\n", ["apple-no-swiftui", "appkit-no-legacy-renderer"]),
            (native, "import UIKit\n", ["appkit-no-legacy-renderer"]),
            (native, "let host = NSHostingView(rootView: Legacy())\n", ["apple-no-swiftui", "appkit-no-legacy-renderer"]),
            (native, "let host = UIHostingController(rootView: Legacy())\n", ["apple-no-swiftui", "appkit-no-legacy-renderer"]),
            (native, "let host = MacRootView()\n", ["appkit-no-legacy-renderer"]),
            (native, "let host = UKSongsViewController()\n", ["appkit-no-legacy-renderer"]),
            (native, "// import SwiftUI is forbidden in native code\n", []),
            (app, "import SwiftUI\n", ["apple-no-swiftui", "appkit-app-no-swiftui-import"]),
            (app, "let host = NSHostingView(rootView: Legacy())\n", ["apple-no-swiftui", "appkit-app-no-hosting"]),
            (app, "import UIKit\n", ["appkit-app-no-hosting"]),
            (mobile, "import AppKit\n", ["uikit-no-appkit-renderer"]),
            (mobile, "let host = AKPageController()\n", ["uikit-no-appkit-renderer"]),
            (mobile, "let host = MacRootView()\n", ["uikit-no-appkit-renderer"]),
            (mobile, "let host = NSTableView()\n", ["uikit-no-appkit-renderer"]),
            (mobile, "import UIKit\n// import AppKit\n", []),
            (legacy, "import SwiftUI\n", ["apple-no-swiftui"]),
        )
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for path, text, expected in cases:
                with self.subTest(path=path, text=text):
                    _write(root, path, text)
                    report = pg.Report()
                    hits = pg.run_guards(entry, root, report, only={path})
                    self.assertEqual([hit[0].split("/")[-1] for hit in hits], expected)
                    self.assertEqual([hit[3] for hit in hits], ["error"] * len(expected))


if __name__ == "__main__":
    unittest.main()
