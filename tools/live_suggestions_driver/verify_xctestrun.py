#!/usr/bin/env python3
"""Verify that a live Suggestions UI runner has no app-under-test dependency."""

from __future__ import annotations

import argparse
import json
import plistlib
from pathlib import Path
from typing import Any

APP_IDENTIFIER = "com.sfenton.festivalscoretracker.native"
APP_PRODUCT = "FestivalMobile.app"
RUNNER_IDENTIFIER = "com.sfenton.live-suggestions-gestures.xctrunner"
RUNNER_APP = "LiveSuggestionsGestures-Runner.app"
APP_TARGET_KEYS = {
    "AppBundleIdentifier",
    "ApplicationPath",
    "TargetApplicationBundleIdentifier",
    "TargetApplicationPath",
    "UITargetAppPath",
}


def all_values(value: Any):
    """Yield every scalar value in a nested plist value."""
    if isinstance(value, dict):
        for item in value.values():
            yield from all_values(item)
    elif isinstance(value, list):
        for item in value:
            yield from all_values(item)
    else:
        yield value


def verify(manifest: Path, prepare: bool = False) -> None:
    """Reject any manifest that hosts or installs the normal FST app."""
    with manifest.open("rb") as stream:
        document = plistlib.load(stream)

    configurations = document.get("TestConfigurations")
    if not isinstance(configurations, list) or not configurations:
        raise ValueError("manifest has no TestConfigurations")

    seen_targets = 0
    for configuration in configurations:
        targets = configuration.get("TestTargets", [])
        if not isinstance(targets, list):
            raise ValueError("TestTargets is not a list")
        for target in targets:
            seen_targets += 1
            if not isinstance(target, dict):
                raise ValueError("test target is not a dictionary")
            if not target.get("IsUITestBundle"):
                raise ValueError("test target is not an UI-test bundle")
            if target.get("IsAppHostedTestBundle"):
                raise ValueError("test target is app hosted")
            if not target.get("IsXCTRunnerHostedTestBundle"):
                raise ValueError("test target is not hosted by the XCTest runner")
            product = str(target.get("ProductModuleName") or target.get("BlueprintName") or "")
            if product != "LiveSuggestionsGestures":
                raise ValueError(f"unexpected runner product: {product or '<missing>'}")

            if target.get("TestHostBundleIdentifier") != RUNNER_IDENTIFIER:
                raise ValueError("test host is not the runner's generated xctrunner")
            host = target.get("TestHostPath", "")
            if host not in {f"__TESTROOT__/{config}-{sdk}/{RUNNER_APP}"
                            for config in ("Debug", "Release") for sdk in ("iphoneos", "iphonesimulator")}:
                raise ValueError("test host path is not the generated xctrunner")
            plugin = "PlugIns/LiveSuggestionsGestures.xctest"
            if (set(target.get("DependentProductPaths", [])) != {host, f"{host}/{plugin}"}
                    or target.get("TestBundlePath") != f"__TESTHOST__/{plugin}"):
                raise ValueError("runner lists unexpected installable dependencies")

            for key in APP_TARGET_KEYS:
                if target.get(key):
                    raise ValueError(f"forbidden app dependency key is present: {key}")
            privacy = {"SystemAttachmentLifetime": "keepNever", "UserAttachmentLifetime": "keepAlways",
                       "PreferredScreenCaptureFormat": "screenshots"}
            if prepare:
                target.update(privacy)
            elif any(target.get(key) != value for key, value in privacy.items()):
                raise ValueError("runner is not configured to disable video and discard system attachments")

    if seen_targets != 1:
        raise ValueError(f"expected one test target, found {seen_targets}")

    serialized = json.dumps(document, sort_keys=True)
    if APP_IDENTIFIER in serialized:
        raise ValueError("manifest references the normal FST application bundle")
    if APP_PRODUCT in serialized:
        raise ValueError("manifest references FestivalMobile.app")

    scalar_strings = [value for value in all_values(document) if isinstance(value, str)]
    if any(value.endswith(".app") and RUNNER_APP not in value for value in scalar_strings):
        raise ValueError("manifest references an app product other than the generated XCTest runner")

    if prepare:
        manifest.write_bytes(plistlib.dumps(document))
    print(
        json.dumps(
            {
                "manifest": str(manifest),
                "test_targets": seen_targets,
                "product": "LiveSuggestionsGestures",
                "runner_host": RUNNER_IDENTIFIER,
                "app_under_test": False,
            },
            sort_keys=True,
        )
    )


def parse_args() -> argparse.Namespace:
    """Parse command-line arguments."""
    parser = argparse.ArgumentParser()
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--prepare", action="store_true", help="Enforce media policy on the generated manifest")
    return parser.parse_args()


def main() -> None:
    """Verify one generated xctestrun."""
    args = parse_args()
    verify(args.manifest.resolve(), args.prepare)


if __name__ == "__main__":
    main()
