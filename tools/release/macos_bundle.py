#!/usr/bin/env python3
"""Offline Mac resource and signed archive-bundle checks (no App Store calls)."""

import argparse
import json
import plistlib
import re
import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ICON = ROOT / "apple/Apps/macOS/Assets.xcassets/AppIcon.appiconset"
SOURCE = ROOT / "apple/Apps/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
MAC = ROOT / "apple/Apps/macOS"
BUNDLE = "com.sfenton.festivalscoretracker.mac"
SIZES = (16, 32, 64, 128, 256, 512, 1024)
SANDBOX = "com.apple.security.app-sandbox"
CLIENT = "com.apple.security.network.client"
USER_FILES = "com.apple.security.files.user-selected.read-only"
REQUIRED_ENTITLEMENTS = {SANDBOX, CLIENT, USER_FILES}
DENIED = {"com.apple.security.network.server", "com.apple.security.temporary-exception.files.absolute-path.read-only",
          "com.apple.security.temporary-exception.files.absolute-path.read-write",
          "com.apple.security.files.user-selected.read-write", "com.apple.security.get-task-allow"}
REQUIRED_REASONS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": "CA92.1",
    "NSPrivacyAccessedAPICategoryFileTimestamp": "C617.1",
    "NSPrivacyAccessedAPICategorySystemBootTime": "35F9.1",
}


def read_plist(path: Path) -> dict:
    """Read one plist, failing explicitly when it is missing or not a dictionary."""
    with path.open("rb") as stream:
        data = plistlib.load(stream)
    if not isinstance(data, dict):
        raise ValueError("%s is not a plist dictionary" % path)
    return data


def png_size(path: Path) -> tuple:
    """Read PNG IHDR dimensions without external packages."""
    with path.open("rb") as stream:
        header = stream.read(24)
    if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise ValueError("%s is not a PNG" % path)
    return struct.unpack(">II", header[16:24])


def resources() -> dict:
    """Validate Mac resources, source icon, category, encryption and required-reason declarations."""
    info = read_plist(MAC / "Release-Info.plist")
    if info.get("LSApplicationCategoryType") != "public.app-category.games" or info.get("ITSAppUsesNonExemptEncryption") is not False:
        raise ValueError("Mac category or encryption declaration is incorrect")
    ent = read_plist(MAC / "FestivalDesktop.entitlements")
    if set(ent) != REQUIRED_ENTITLEMENTS or not all(ent[key] is True for key in REQUIRED_ENTITLEMENTS):
        raise ValueError("Mac sandbox requires outgoing networking and read-only feedback file access")
    privacy = read_plist(MAC / "PrivacyInfo.xcprivacy")
    feedback = privacy.get("NSPrivacyCollectedDataTypes", [])
    types = {"NSPrivacyCollectedDataType" + name for name in
             ("CustomerSupport", "PhotosorVideos", "OtherDiagnosticData")}
    if (privacy.get("NSPrivacyTracking") is not False or privacy.get("NSPrivacyTrackingDomains") != []
            or {entry["NSPrivacyCollectedDataType"] for entry in feedback} != types
            or any(entry["NSPrivacyCollectedDataTypeTracking"] is not False
                   or entry["NSPrivacyCollectedDataTypeLinked"] is not False
                   or entry["NSPrivacyCollectedDataTypePurposes"] != ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]
                   for entry in feedback)):
        raise ValueError("Mac privacy tracking/collection declaration is incorrect")
    reasons = {item["NSPrivacyAccessedAPIType"]: item["NSPrivacyAccessedAPITypeReasons"]
               for item in privacy.get("NSPrivacyAccessedAPITypes", [])}
    if reasons != {key: [value] for key, value in REQUIRED_REASONS.items()}:
        raise ValueError("Mac privacy API reasons do not match the app's use")
    images = json.loads((ICON / "Contents.json").read_text(encoding="utf-8"))["images"]
    expected = {(str(size), scale) for size in (16, 32, 128, 256, 512) for scale in ("1x", "2x")}
    if {(image["size"].split("x")[0], image["scale"]) for image in images} != expected or len(images) != 10:
        raise ValueError("Mac icon catalog must list every 1x/2x slot")
    for image in images:
        size = int(image["size"].split("x")[0]) * int(image["scale"][0])
        if image["idiom"] != "mac" or image["filename"] != "AppIcon-%s.png" % size:
            raise ValueError("Mac icon slot points at the wrong file")
    for size in SIZES:
        if png_size(ICON / ("AppIcon-%s.png" % size)) != (size, size):
            raise ValueError("Mac icon has wrong dimensions: %s" % size)
    if (ICON / "AppIcon-1024.png").read_bytes() != SOURCE.read_bytes():
        raise ValueError("Mac 1024 icon differs from repository source")
    return {"resources": True, "icons": list(SIZES)}


def command(args) -> subprocess.CompletedProcess:
    """Run a native audit command, returning stdout and stderr separately."""
    return subprocess.run(args, capture_output=True, text=True, check=False)


def audit(app: Path, runner=command, version=None, build=None, sha=None, archive=False) -> dict:
    """Check the signed app; automatic signing uses a development archive before export."""
    info = read_plist(app / "Contents/Info.plist")
    if info.get("CFBundleIdentifier") != BUNDLE or info.get("CFBundlePackageType") != "APPL" \
            or info.get("LSApplicationCategoryType") != "public.app-category.games" \
            or info.get("ITSAppUsesNonExemptEncryption") is not False:
        raise ValueError("Mac bundle identity/category/encryption mismatch")
    if not info.get("CFBundleShortVersionString") or not info.get("CFBundleVersion") \
            or not re.fullmatch(r"[0-9a-f]{40}", str(info.get("FSTGitSHA", ""))):
        raise ValueError("Mac bundle is missing stamped version/build/tag SHA")
    if (version is not None and info.get("CFBundleShortVersionString") != version) \
            or (build is not None and str(info.get("CFBundleVersion")) != str(build)) \
            or (sha is not None and info.get("FSTGitSHA") != sha):
        raise ValueError("Mac bundle stamped version/build/tag SHA mismatch")
    if not (app / "Contents/Resources/PrivacyInfo.xcprivacy").is_file() \
            or not (app / "Contents/Resources/AppIcon.icns").is_file():
        raise ValueError("Mac bundle is missing privacy manifest or compiled icon")
    if any((app / "Contents/Resources" / name).exists() for name in ("Info.plist", "Release-Info.plist")):
        raise ValueError("Mac bundle contains a source Info.plist in Resources")
    if read_plist(app / "Contents/Resources/PrivacyInfo.xcprivacy") != read_plist(MAC / "PrivacyInfo.xcprivacy"):
        raise ValueError("Mac bundle privacy manifest differs from source")
    verified = runner(["codesign", "--verify", "--deep", "--strict", str(app)])
    if verified.returncode:
        raise ValueError("Mac bundle signature verification failed")
    display = runner(["codesign", "-d", "-vv", str(app)])
    authority = r"Authority=Apple Development" if archive else r"Authority=Apple Distribution|Authority=3rd Party Mac Developer"
    if display.returncode or not re.search(authority, display.stderr) \
            or "Signature=adhoc" in display.stderr or not re.search(r"flags=0x[0-9a-f]+\(runtime\)", display.stderr):
        raise ValueError("Mac bundle has the wrong signing identity or lacks hardened runtime")
    result = runner(["codesign", "-d", "--entitlements", ":-", str(app)])
    if result.returncode:
        raise ValueError("cannot read Mac bundle entitlements")
    ent = plistlib.loads(result.stdout.encode())
    if not isinstance(ent, dict) or not all(ent.get(key) is True for key in REQUIRED_ENTITLEMENTS) \
            or any(ent.get(key) for key in DENIED):
        raise ValueError("Mac bundle has incorrect sandbox/network entitlements")
    return {"bundle": BUNDLE, "signed": True, "sandbox": True, "hardened_runtime": True}


def main(argv=None) -> int:
    """Run resource or bundle audit."""
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--resources", action="store_true")
    group.add_argument("--app", type=Path)
    parser.add_argument("--version")
    parser.add_argument("--build")
    parser.add_argument("--sha")
    parser.add_argument("--archive", action="store_true", help="Check Xcode's pre-export development archive")
    args = parser.parse_args(argv)
    try:
        if args.resources and (args.version or args.build or args.sha or args.archive):
            raise ValueError("stamp expectations are only valid for --app")
        print(json.dumps(resources() if args.resources else audit(args.app, version=args.version,
                                                                 build=args.build, sha=args.sha, archive=args.archive)))
        return 0
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException) as err:
        print(json.dumps({"blocked": "macos_bundle_audit", "error": str(err)}))
        return 2


if __name__ == "__main__":
    sys.exit(main())
