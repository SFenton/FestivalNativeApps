#!/usr/bin/env python3
"""Validate the cross-platform page and control inventory without third-party packages."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "contracts" / "product.json"
PLATFORMS = ("ios", "macos", "android", "windows")
EVIDENCE_ROOTS = {
    "ios": ("apple/Tests/", "apple/Apps/iOSUITests/", "apple/Apps/iPadOSUITests/"),
    "macos": ("apple/Tests/", "apple/Apps/macOSUITests/"),
    "android": ("android/app/src/test/", "android/app/src/androidTest/", "android/reports/", "tools/android/"),
    "windows": ("windows/Festival.Core.Tests/", "windows/reports/", "tools/windows/"),
}
COMPARISON_SCOPES = {"ios": "duo-unfolded-landscape", "macos": "appkit-hosted"}
GUARDS = frozenset({"none", "player", "selection", "feature"})
SLUG = re.compile(r"^[a-z][a-z0-9-]*$")
TEST_ID = re.compile(r"^fst\.[a-z][a-z0-9.-]*(?:\.\*)?$")
SOURCE_TEST_ID = re.compile(
    r'(?:\.accessibilityIdentifier\s*\(|\btestTag\s*\('
    r'|\bAutomationProperties\.SetAutomationId\s*\([^,]+,'
    r'|\bAutomationProperties\.AutomationId\s*=)\s*"(?P<id>fst\.[^"]+)"'
)
SOURCE_REF = re.compile(r"^[^:\n]+:\d+$")
NATIVE_SOURCE = (
    "apple/Sources/**/*.swift", "apple/Apps/**/*.swift",
    "android/**/*.kt", "windows/**/*.cs", "windows/**/*.xaml",
)


def unregistered_native_ids(root: Path, registry: dict[str, str]) -> list[str]:
    """Compare literal native accessibility/test IDs with the central registry.

    Args:
        root: Native product repository containing platform source code.
        registry: Declared static IDs or dynamic-family IDs ending in `.*`.

    Returns:
        File/line diagnostics for any ID that is not registered.
    """
    errors: list[str] = []
    for pattern in NATIVE_SOURCE:
        for path in root.glob(pattern):
            if not path.is_file():
                continue
            source = path.read_text(encoding="utf-8")
            for match in SOURCE_TEST_ID.finditer(source):
                token = match.group("id")
                for interpolation in ("\\(", "${", "{"):
                    if interpolation in token:
                        token = token.split(interpolation, 1)[0] + "*"
                        break
                if token not in registry and not any(
                    family.endswith(".*")
                    and token.startswith(family[:-1])
                    and len(token) > len(family) - 1
                    for family in registry
                ):
                    line = source.count("\n", 0, match.start("id")) + 1
                    errors.append(
                        f"{path.relative_to(root)}:{line}: unregistered native test ID {token}"
                    )
    return errors


def _is_nonempty_text(value: Any) -> bool:
    """Return whether a value is a non-blank string.

    Args:
        value: Manifest field to inspect.

    Returns:
        True only for a non-blank string.
    """
    return isinstance(value, str) and bool(value.strip())


def _valid_states(value: Any) -> bool:
    """Return whether a value is a nonempty list of distinct state slugs.

    Args:
        value: Declared or supplied control states.

    Returns:
        True only when every state is a distinct nonempty slug.
    """
    return (
        isinstance(value, list) and bool(value)
        and all(isinstance(state, str) and SLUG.fullmatch(state) for state in value)
        and len(value) == len(set(value))
    )


def _local_file(root: Path, value: Any) -> Path | None:
    """Resolve an existing repository-local file without following escapes.

    Args:
        root: Repository root for relative evidence and spec paths.
        value: Candidate repository-relative POSIX path.

    Returns:
        The existing local file, or None for a missing or nonlocal path.
    """
    if not _is_nonempty_text(value) or "\\" in value or "://" in value:
        return None
    path = Path(value)
    if path.is_absolute() or ".." in path.parts or value.startswith("~"):
        return None
    if len(value) >= 2 and value[1] == ":":
        return None
    try:
        candidate = (root / path).resolve()
        if candidate.is_relative_to(root.resolve()) and candidate.is_file():
            return candidate
    except (OSError, RuntimeError, ValueError):
        return None
    return None


def _check_spec(item: dict[str, Any], *, kind: str, root: Path, prefix: str) -> list[str]:
    """Require the canonical, existing and non-scaffold spec for a surface.

    Args:
        item: Page or control whose spec is declared.
        kind: Inventory collection, ``pages`` or ``controls``.
        root: Root against which specs are resolved.
        prefix: Human-readable path to the item for errors.

    Returns:
        Errors for missing, noncanonical or scaffolded specs.
    """
    identifier = item.get("id")
    if not isinstance(identifier, str) or not SLUG.fullmatch(identifier):
        return []
    canonical = f".agents/{kind}/{identifier}/spec.md"
    spec = item.get("spec")
    if spec != canonical:
        return [f"{prefix}: spec must be canonical path {canonical}"]
    path = _local_file(root, spec)
    if path is None:
        return [f"{prefix}: spec must be an existing repository-local file: {canonical}"]
    if path != root.resolve() / canonical:
        return [f"{prefix}: spec must resolve to its canonical path: {canonical}"]
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as error:
        return [f"{prefix}: cannot read spec {canonical}: {error}"]
    if not text.strip():
        return [f"{prefix}: spec must not be empty: {canonical}"]
    if re.search(r"<!--\s*stub\s*-->", text, re.IGNORECASE) or re.search(
        r"^# [^\n]*\bspec stub\s*$|^>\s*\*\*What:\*\*\s*generated placeholder\b",
        text, re.IGNORECASE | re.MULTILINE,
    ):
        return [f"{prefix}: spec is a scaffold stub: {canonical}"]
    return []


def _platform_file(root: Path, value: Any, platform: str, field: str) -> bool:
    """Require evidence from the named renderer, not an unrelated file or an alias to one."""
    path = _local_file(root, value)
    if path is None or path.stat().st_size == 0:
        return False
    relative = path.relative_to(root.resolve()).as_posix()
    if relative == "tools/apple_parity.py":
        return platform in ("ios", "macos") and field != "tests"
    if not relative.startswith(EVIDENCE_ROOTS[platform]):
        return False
    if field == "visual" and path.suffix in (".png", ".jpg", ".webp"):
        return True
    if platform in ("ios", "macos"):
        if path.suffix != ".swift":
            return False
        if relative.startswith("apple/Tests/"):
            text = path.read_text(encoding="utf-8")
            if platform == "ios" and "import AppKit" in text and "import UIKit" not in text:
                return False
            if platform == "macos" and "import UIKit" in text and "import AppKit" not in text:
                return False
        return True
    return path.suffix in (".kt", ".py", ".json") if platform == "android" else path.suffix in (".cs", ".py", ".json", ".ps1")


def _check_evidence(
    item: dict[str, Any], *, root: Path, prefix: str, states: list[str] | None
) -> list[str]:
    """Check supplied evidence and require four-platform completion when implemented.

    Args:
        item: Page or control from the manifest.
        root: Root against which local evidence paths are resolved.
        prefix: Human-readable path to the item for errors.
        states: Required control states, or None for a page.

    Returns:
        Explanations for incomplete or invalid evidence.
    """
    errors: list[str] = []
    implemented = item.get("status") == "implemented"
    if "evidence" not in item:
        if implemented:
            errors.append(f"{prefix}: implemented surface needs per-platform evidence")
        return errors
    evidence = item.get("evidence")
    if not isinstance(evidence, dict):
        return errors + [f"{prefix}: evidence must be a per-platform object"]
    if implemented and set(evidence) != set(PLATFORMS):
        errors.append(f"{prefix}: evidence platforms must be {', '.join(PLATFORMS)}")
    if not evidence:
        errors.append(f"{prefix}: evidence must contain at least one platform")
    for platform in evidence:
        if platform not in PLATFORMS:
            errors.append(f"{prefix}: unknown evidence platform {platform!r}")
    for platform in PLATFORMS:
        if platform not in evidence:
            if implemented:
                errors.append(f"{prefix}.{platform}: missing test evidence")
            continue
        record = evidence.get(platform)
        if not isinstance(record, dict):
            errors.append(f"{prefix}.{platform}: missing test evidence")
            continue
        if "scope" in record:
            if platform not in COMPARISON_SCOPES or record["scope"] != COMPARISON_SCOPES[platform]:
                errors.append(f"{prefix}.{platform}: invalid comparison scope")
            if implemented:
                errors.append(f"{prefix}.{platform}: a scoped comparison cannot certify a platform")
        required = ("tests", "visual", "accessibility")
        for field in required:
            paths = record.get(field)
            if not isinstance(paths, list) or not paths or not all(
                _platform_file(root, path, platform, field) for path in paths
            ):
                errors.append(f"{prefix}.{platform}: {field} needs existing repository-local file paths")
        if states is not None:
            covered = record.get("states")
            if not _valid_states(covered):
                errors.append(f"{prefix}.{platform}: states must be distinct nonempty slugs")
            elif not set(covered) <= set(states):
                errors.append(f"{prefix}.{platform}: states must belong to {', '.join(states)}")
            elif implemented and set(covered) != set(states):
                errors.append(f"{prefix}.{platform}: states must cover {', '.join(states)}")
        elif "states" in record and not _valid_states(record["states"]):
            errors.append(f"{prefix}.{platform}: states must be distinct nonempty slugs")
    return errors


def validate_product(manifest: Any, *, root: Path, strict: bool = False) -> list[str]:
    """Validate IDs, source links, states, evidence and parity status.

    Args:
        manifest: Parsed JSON document, including page, control and test ID registries.
        root: Repository root containing local specs and test evidence.
        strict: Require all surfaces to be implemented on all platforms.

    Returns:
        A list of actionable validation errors; empty means the selected gate passed.
    """
    if not isinstance(manifest, dict):
        return ["product manifest must be a JSON object"]
    errors: list[str] = []
    if manifest.get("schemaVersion") != 1:
        errors.append("schemaVersion must be 1")
    source = manifest.get("source")
    if not isinstance(source, dict) or not re.fullmatch(
        r"[0-9a-f]{40}", str(source.get("revision", ""))
    ):
        errors.append("source.revision must pin a 40-character git commit")
    if isinstance(source, dict) and "comparisonRevision" in source and not re.fullmatch(
        r"[0-9a-f]{40}", str(source["comparisonRevision"])
    ):
        errors.append("source.comparisonRevision must pin a 40-character git commit")
    if manifest.get("platforms") != list(PLATFORMS):
        errors.append("platforms must list ios, macos, android, windows in that order")
    pages = manifest.get("pages")
    controls = manifest.get("controls")
    ids = manifest.get("testIds")
    if not isinstance(pages, list) or not pages:
        return errors + ["pages must be a nonempty list"]
    if not isinstance(controls, list):
        return errors + ["controls must be a list"]
    if not isinstance(ids, dict):
        return errors + ["testIds must map semantic IDs to page/control IDs"]

    seen_ids: set[str] = set()
    seen_paths: set[str] = set()
    for index, page in enumerate(pages):
        prefix = f"pages[{index}]"
        if not isinstance(page, dict):
            errors.append(f"{prefix}: must be an object")
            continue
        identifier = page.get("id")
        path = page.get("path")
        if not isinstance(identifier, str) or not SLUG.fullmatch(identifier):
            errors.append(f"{prefix}: invalid id")
        elif identifier in seen_ids:
            errors.append(f"{prefix}: duplicate id {identifier}")
        else:
            seen_ids.add(identifier)
        if not isinstance(path, str) or not path.startswith("/") or "//" in path:
            errors.append(f"{prefix}: path must be an absolute route pattern")
        elif path in seen_paths:
            errors.append(f"{prefix}: duplicate route {path}")
        else:
            seen_paths.add(path)
        if not isinstance(page.get("guard"), str) or page["guard"] not in GUARDS:
            errors.append(f"{prefix}: unknown route guard")
        if not isinstance(page.get("source"), str) or not SOURCE_REF.fullmatch(page["source"]):
            errors.append(f"{prefix}: source must contain file:line")
        status = page.get("status")
        if status not in ("pending", "implemented"):
            errors.append(f"{prefix}: status must be pending or implemented")
        if strict and status != "implemented":
            errors.append(f"{prefix}: pending page {identifier}")
        errors.extend(_check_spec(page, kind="pages", root=root, prefix=prefix))
        if status in ("pending", "implemented"):
            errors.extend(_check_evidence(page, root=root, prefix=prefix, states=None))

    for index, control in enumerate(controls):
        prefix = f"controls[{index}]"
        if not isinstance(control, dict):
            errors.append(f"{prefix}: must be an object")
            continue
        identifier = control.get("id")
        if not isinstance(identifier, str) or not SLUG.fullmatch(identifier):
            errors.append(f"{prefix}: invalid id")
        elif identifier in seen_ids:
            errors.append(f"{prefix}: duplicate id {identifier}")
        else:
            seen_ids.add(identifier)
        states = control.get("states")
        if not _valid_states(states):
            errors.append(f"{prefix}: states must be distinct nonempty slugs")
            states = []
        if not isinstance(control.get("source"), str) or not SOURCE_REF.fullmatch(
            control["source"]
        ):
            errors.append(f"{prefix}: source must contain file:line")
        test_id = control.get("testId")
        if not isinstance(test_id, str) or not TEST_ID.fullmatch(test_id):
            errors.append(f"{prefix}: invalid testId")
        elif ids.get(test_id) != identifier:
            errors.append(f"{prefix}: testId is absent or mismatched in registry")
        status = control.get("status")
        if status not in ("pending", "implemented"):
            errors.append(f"{prefix}: status must be pending or implemented")
        if strict and status != "implemented":
            errors.append(f"{prefix}: pending control {identifier}")
        errors.extend(_check_spec(control, kind="controls", root=root, prefix=prefix))
        if status in ("pending", "implemented"):
            errors.extend(_check_evidence(control, root=root, prefix=prefix, states=states))

    for test_id, owner in ids.items():
        if not isinstance(test_id, str) or not TEST_ID.fullmatch(test_id):
            errors.append(f"testIds: invalid ID {test_id}")
        if not isinstance(owner, str) or owner not in seen_ids:
            errors.append(f"testIds: unknown owner {owner}")
    # Every declared page/control implicitly owns the `fst.<id>.*` family, so lanes
    # can add controls under their own page prefix without editing the registry.
    implicit: dict[str, str] = {}
    for item in [*pages, *controls]:
        if isinstance(item, dict) and isinstance(item.get("id"), str):
            implicit[f"fst.{item['id']}.*"] = item["id"]
            implicit[f"fst.{item['id']}"] = item["id"]  # page/control root element
    registry = {**implicit, **ids}
    # A registered family `fst.x.*` also covers its bare root element `fst.x`.
    registry.update({key[:-2]: owner for key, owner in list(registry.items()) if key.endswith(".*")})
    errors.extend(unregistered_native_ids(root, registry))
    return errors


def main(argv: list[str] | None = None) -> int:
    """Run inventory checks and print an accurate parity status.

    Args:
        argv: Command-line arguments; None uses the process arguments.

    Returns:
        Zero for a passing gate, nonzero for missing evidence or invalid input.
    """
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, default=MANIFEST)
    parser.add_argument("--strict", action="store_true",
                        help="Fail unless all surfaces are implemented and evidenced on all four platforms")
    args = parser.parse_args(argv)
    try:
        manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        print(f"Cannot read product manifest: {error}", file=sys.stderr)
        return 2
    errors = validate_product(manifest, root=ROOT, strict=args.strict)
    for error in errors:
        print(f"ERROR: {error}", file=sys.stderr)
    if errors:
        return 1
    pending_pages = sum(page["status"] == "pending" for page in manifest["pages"])
    pending_controls = sum(control["status"] == "pending" for control in manifest["controls"])
    partial = sum(bool(item.get("evidence")) and item["status"] == "pending"
                  for item in manifest["pages"] + manifest["controls"])
    print(
        f"Inventory valid: {len(manifest['pages'])} routes, "
        f"{len(manifest['controls'])} registered controls; "
        f"{pending_pages} pages and {pending_controls} controls not yet certified; "
        f"{partial} pending surfaces have partial evidence."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
