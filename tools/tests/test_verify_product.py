"""Tests for fail-closed page, state and evidence inventory validation."""

import copy
import tempfile
import unittest
from pathlib import Path

from tools.verify_product import PLATFORMS, validate_product


class ProductValidationTests(unittest.TestCase):
    """Ensure missing controls or platform evidence cannot pass parity gates."""

    def setUp(self):
        """Build an isolated, structurally valid pending inventory."""
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.manifest = {
            "schemaVersion": 1,
            "source": {"revision": "a" * 40},
            "platforms": list(PLATFORMS),
            "pages": [
                {"id": "songs", "path": "/songs", "guard": "none", "status": "pending",
                 "source": "FortniteFestivalWeb/src/App.tsx:56"},
                {"id": "song-detail", "path": "/songs/:songId", "guard": "none",
                 "status": "pending", "source": "FortniteFestivalWeb/src/App.tsx:57"},
            ],
            "controls": [
                {"id": "difficulty-meter", "status": "pending",
                 "source": "FortniteFestivalWeb/src/components/songs/metadata/DifficultyBars.tsx:15",
                 "states": ["one", "two", "invalid"], "testId": "fst.songs.difficulty-meter"},
            ],
            "testIds": {"fst.songs.difficulty-meter": "difficulty-meter"},
        }
        for kind in ("pages", "controls"):
            for item in self.manifest[kind]:
                self.spec(item, kind)
        self.paths = {
            "ios": "apple/Apps/iOSUITests/RenderedTests.swift",
            "macos": "apple/Tests/FestivalUITests/AKRenderedTests.swift",
            "android": "android/app/src/androidTest/RenderedTest.kt",
            "windows": "tools/windows/journeys/rendered.json",
        }
        for path in self.paths.values():
            self.write(path, "[]\n" if path.endswith(".json") else "@Test func rendered() {}\n")
        self.write("evidence/shared.txt", "Not platform evidence\n")

    def spec(self, item, kind):
        """Declare and write a canonical spec in the isolated repository."""
        item["spec"] = f".agents/{kind}/{item['id']}/spec.md"
        return self.write(item["spec"], "# Spec\n\nPlatform-neutral behavior.\n")

    def write(self, relative, text):
        """Write a fixture file and return its path."""
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def record(self, states=None, platform="ios"):
        """Create a platform record that can legitimately share files across fields."""
        record = {field: [self.paths[platform]] for field in ("tests", "visual", "accessibility")}
        if states is not None:
            record["states"] = list(states) if isinstance(states, list) else states
        return record

    def complete(self, manifest):
        """Implement the synthetic inventory with all four platforms and every state."""
        for page in manifest["pages"]:
            page["status"] = "implemented"
            page["evidence"] = {platform: self.record(platform=platform) for platform in PLATFORMS}
        for control in manifest["controls"]:
            control["status"] = "implemented"
            control["evidence"] = {
                platform: self.record(control["states"], platform) for platform in PLATFORMS
            }

    def test_synthetic_inventory_is_valid_without_claiming_parity(self):
        """Canonical specs are required even when the inventory is pending."""
        self.assertEqual(validate_product(self.manifest, root=self.root), [])
        self.assertTrue(any("pending page songs" in error
                            for error in validate_product(self.manifest, root=self.root, strict=True)))
        self.assertTrue(any("pending control difficulty-meter" in error
                            for error in validate_product(self.manifest, root=self.root, strict=True)))

    def test_strict_mode_requires_four_platforms_and_all_states(self):
        """A complete synthetic inventory passes, including legitimate shared files."""
        manifest = copy.deepcopy(self.manifest)
        self.complete(manifest)
        (self.root / "evidence/alias.swift").symlink_to(self.root / self.paths["ios"])
        manifest["pages"][0]["evidence"]["ios"]["visual"] = [
            self.paths["ios"], "evidence/alias.swift",
        ]
        before = copy.deepcopy(manifest)
        self.assertEqual(validate_product(manifest, root=self.root, strict=True), [])
        self.assertEqual(manifest, before)
        del manifest["pages"][0]["evidence"]["windows"]
        del manifest["controls"][0]["evidence"]["ios"]["states"][0]
        errors = validate_product(manifest, root=self.root, strict=True)
        self.assertTrue(any("evidence platforms" in error for error in errors))
        self.assertTrue(any("windows: missing test evidence" in error for error in errors))
        self.assertTrue(any("ios: states must cover" in error for error in errors))

    def test_cannot_credit_another_renderer_or_a_non_test_file(self):
        """An otherwise complete record cannot borrow proof from the wrong platform."""
        manifest = copy.deepcopy(self.manifest)
        self.complete(manifest)
        slot = manifest["pages"][0]["evidence"]["macos"]
        for bad in (self.paths["ios"], self.paths["windows"], "evidence/shared.txt", "tools/apple_parity.py"):
            slot["tests"] = [bad]
            errors = validate_product(manifest, root=self.root, strict=True)
            self.assertTrue(any("macos: tests" in error for error in errors), bad)

    def test_a_paired_comparison_is_not_platform_certification(self):
        """Do not promote a limited comparison by flipping the global status."""
        manifest = copy.deepcopy(self.manifest)
        self.complete(manifest)
        record = manifest["pages"][0]["evidence"]["ios"]
        record["scope"] = "duo-unfolded-landscape"
        errors = validate_product(manifest, root=self.root, strict=True)
        self.assertTrue(any("cannot certify a platform" in error for error in errors))
        manifest["pages"][0]["status"] = "pending"
        self.assertEqual(validate_product(manifest, root=self.root), [])
        record["scope"] = "appkit-hosted"
        self.assertTrue(any("invalid comparison scope" in error
                            for error in validate_product(manifest, root=self.root)))

    def test_rejects_duplicate_route_and_unknown_guard(self):
        """Duplicated screens and missing guard rules fail even without strict mode."""
        manifest = copy.deepcopy(self.manifest)
        manifest["pages"][1]["path"] = manifest["pages"][0]["path"]
        manifest["pages"][1]["guard"] = "secret"
        errors = validate_product(manifest, root=self.root)
        self.assertTrue(any("duplicate route" in error for error in errors))
        self.assertTrue(any("unknown route guard" in error for error in errors))

    def test_every_surface_requires_its_own_existing_canonical_spec(self):
        """A missing or wrong canonical path cannot be hidden by another surface's spec."""
        manifest = copy.deepcopy(self.manifest)
        page = manifest["pages"][0]
        control = manifest["controls"][0]
        del page["spec"]
        control["spec"] = page_spec = manifest["pages"][1]["spec"]
        errors = validate_product(manifest, root=self.root)
        self.assertTrue(any("pages[0]: spec must be canonical" in error for error in errors))
        self.assertTrue(any("controls[0]: spec must be canonical" in error for error in errors))
        self.assertTrue((self.root / page_spec).is_file())
        manifest = copy.deepcopy(self.manifest)
        (self.root / manifest["controls"][0]["spec"]).unlink()
        errors = validate_product(manifest, root=self.root)
        self.assertTrue(any("existing repository-local file" in error for error in errors))

    def test_nonlocal_or_empty_specs_are_rejected(self):
        """Absolute, traversal, URL and escaping symlink specs are never accepted."""
        canonical = self.manifest["pages"][0]["spec"]
        outside = self.root.parent / f"{self.root.name}-outside.md"
        outside.write_text("# Outside\n", encoding="utf-8")
        self.addCleanup(outside.unlink)
        for bad in (str(outside), "../outside.md", "https://example.test/spec.md",
                    ".agents/pages/songs/../song-detail/spec.md"):
            with self.subTest(bad=bad):
                manifest = copy.deepcopy(self.manifest)
                manifest["pages"][0]["spec"] = bad
                errors = validate_product(manifest, root=self.root)
                self.assertTrue(any("spec must be canonical" in error for error in errors))
        (self.root / canonical).unlink()
        (self.root / canonical).symlink_to(outside)
        errors = validate_product(self.manifest, root=self.root)
        self.assertTrue(any("repository-local file" in error for error in errors))
        (self.root / canonical).unlink()
        (self.root / canonical).symlink_to(self.root / self.manifest["pages"][1]["spec"])
        errors = validate_product(self.manifest, root=self.root)
        self.assertTrue(any("resolve to its canonical path" in error for error in errors))
        (self.root / canonical).unlink()
        self.write(canonical, " \n")
        errors = validate_product(self.manifest, root=self.root)
        self.assertTrue(any("spec must not be empty" in error for error in errors))

    def test_scaffold_markers_are_rejected_without_requiring_spec_headings(self):
        """Known scaffold signals fail without imposing a guessed prose structure."""
        canonical = self.manifest["pages"][0]["spec"]
        for scaffold in (
            "# Spec\n\n<!-- stub -->\n\nReal-looking body.\n",
            "# Spec\n\n<!--  STUB  -->\n",
            "# Songs — spec stub\n\nBody.\n",
            "# Songs\n\n> **What:** generated placeholder; not investigated.\n",
        ):
            with self.subTest(scaffold=scaffold):
                self.write(canonical, scaffold)
                errors = validate_product(self.manifest, root=self.root)
                self.assertTrue(any("scaffold stub" in error for error in errors))
        self.write(canonical, "# Spec\n\nSome real prose without prescribed headings.\n")
        self.assertEqual(validate_product(self.manifest, root=self.root), [])

    def test_implemented_surface_requires_evidence_even_without_strict(self):
        """Implementation is not certified by a spec or status alone."""
        manifest = copy.deepcopy(self.manifest)
        manifest["pages"][0]["status"] = "implemented"
        manifest["controls"][0]["status"] = "implemented"
        errors = validate_product(manifest, root=self.root)
        self.assertEqual(sum("implemented surface needs per-platform evidence" in error
                             for error in errors), 2)

    def test_present_pending_evidence_accepts_partial_platforms_and_states(self):
        """Pending progress can share paths without certifying the surface or other platforms."""
        manifest = copy.deepcopy(self.manifest)
        manifest["pages"][0]["evidence"] = {"ios": self.record()}
        manifest["controls"][0]["evidence"] = {"macos": self.record(["one"], "macos")}
        before = copy.deepcopy(manifest)
        self.assertEqual(validate_product(manifest, root=self.root), [])
        self.assertEqual(manifest, before)
        errors = validate_product(manifest, root=self.root, strict=True)
        self.assertEqual(len(errors), 3)
        self.assertTrue(all("pending" in error for error in errors))

    def test_pending_evidence_still_rejects_bad_platforms_and_records(self):
        """Supplied pending evidence is validated rather than silently ignored."""
        for evidence in (None, [], {}, {"ipados": self.record()}, {"duo": self.record()},
                         {"ios": None}, {"ios": []}):
            with self.subTest(evidence=evidence):
                manifest = copy.deepcopy(self.manifest)
                manifest["pages"][0]["evidence"] = evidence
                self.assertTrue(validate_product(manifest, root=self.root))

    def test_evidence_fields_must_be_nonempty_local_files(self):
        """Malformed, absent, external and directory evidence fail for pending and implemented."""
        outside = self.root.parent / f"{self.root.name}-outside.txt"
        outside.write_text("outside\n", encoding="utf-8")
        self.addCleanup(outside.unlink)
        (self.root / "evidence/link").symlink_to(outside)
        (self.root / "evidence/directory").mkdir()
        for bad in (None, [], "evidence/shared.txt", [False], ["missing.txt"],
                    [str(outside)], ["../outside.txt"], ["https://example.test/receipt"],
                    ["evidence/link"], ["evidence/directory"], ["evidence\\shared.txt"]):
            for status in ("pending", "implemented"):
                with self.subTest(bad=bad, status=status):
                    manifest = copy.deepcopy(self.manifest)
                    page = manifest["pages"][0]
                    page["status"] = status
                    page["evidence"] = {platform: self.record(platform=platform) for platform in PLATFORMS}
                    page["evidence"]["ios"]["visual"] = bad
                    errors = validate_product(manifest, root=self.root)
                    self.assertTrue(any("ios: visual needs existing repository-local file paths" in error
                                        for error in errors))
        manifest = copy.deepcopy(self.manifest)
        manifest["pages"][0]["evidence"] = {"ios": {"tests": ["evidence/shared.txt"]}}
        errors = validate_product(manifest, root=self.root)
        self.assertTrue(any("ios: visual needs existing" in error for error in errors))
        self.assertTrue(any("ios: accessibility needs existing" in error for error in errors))

    def test_control_states_must_be_typed_distinct_and_known(self):
        """Partial pending states must still name valid declared states."""
        for states in (None, [], "one", [None], [{}], ["one", "one"], ["other"]):
            with self.subTest(states=states):
                manifest = copy.deepcopy(self.manifest)
                manifest["controls"][0]["evidence"] = {"ios": self.record(states)}
                errors = validate_product(manifest, root=self.root)
                self.assertTrue(any("ios: states" in error for error in errors))
        manifest = copy.deepcopy(self.manifest)
        manifest["controls"][0]["evidence"] = {"ios": self.record()}
        errors = validate_product(manifest, root=self.root)
        self.assertTrue(any("ios: states" in error for error in errors))

    def test_page_states_are_well_formed_when_supplied(self):
        """Shared page records may supply states, but malformed states cannot pass."""
        manifest = copy.deepcopy(self.manifest)
        manifest["pages"][0]["evidence"] = {"ios": self.record(["loading"])}
        self.assertEqual(validate_product(manifest, root=self.root), [])
        manifest["pages"][0]["evidence"]["ios"]["states"] = [{}]
        errors = validate_product(manifest, root=self.root)
        self.assertTrue(any("states must be distinct nonempty slugs" in error for error in errors))

    def test_native_source_ids_must_match_static_or_dynamic_registry(self):
        """Handwritten IDs may not silently bypass the semantic test registry."""
        source = self.root / "apple/Sources/Feature/Example.swift"
        source.parent.mkdir(parents=True)
        source.write_text(
            'view.accessibilityIdentifier("fst.songs.row.\\(song.id)")',
            encoding="utf-8",
        )
        self.assertEqual(validate_product(self.manifest, root=self.root), [])
        source.write_text(
            'view.accessibilityIdentifier("fst.song-detail.leaderboard.Solo_Guitar")',
            encoding="utf-8",
        )
        self.assertEqual(validate_product(self.manifest, root=self.root), [])
        source.write_text(
            'view.accessibilityIdentifier("fst.unfamiliar-area.unknown-control")',
            encoding="utf-8",
        )
        errors = validate_product(self.manifest, root=self.root)
        self.assertTrue(any("unregistered native test ID" in error for error in errors))


if __name__ == "__main__":
    unittest.main()
