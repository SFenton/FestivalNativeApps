#!/usr/bin/env python3
"""Resolve, validate and deploy Festival apps through the supported local targets."""

from __future__ import annotations

import argparse
import ast
import contextlib
import json
import math
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse
from pathlib import Path
from types import SimpleNamespace
from typing import Any, Dict, List, Optional, Sequence, Tuple

# region Configuration

SCHEMA = "fst.deploy-app/v1"
REPO_ROOT = Path(__file__).resolve().parent.parent
APPLE_DIR = REPO_ROOT / "apple"
DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"
MOBILE_BUNDLE_ID = "com.sfenton.festivalscoretracker.native"
MAC_BUNDLE_ID = "com.sfenton.festivalscoretracker.mac"
ANDROID_BUNDLE_ID = "com.festivalscoretracker.android"
ANDROID_APK = REPO_ROOT / "android" / "app" / "build" / "outputs" / "apk" / "debug" / "app-debug.apk"
PROFILE = "195e93ef108143b2975ee46662d4d0e1:SFentonX"

PHYSICAL_IOS: Dict[str, Dict[str, Any]] = {
    "00008160-00022D8230914036": {
        "alias": "iphone18pro",
        "name": "iPhone 18 Pro",
        "aliases": {
            "iphone18pro", "iphone-18-pro", "18pro", "iphone-device", "iphone 18 pro",
        },
    },
    "00008160-000E30D934C00036": {
        "alias": "duo-device",
        "name": "iPhone Duo",
        "aliases": {"duo-device", "iphone-duo", "physical-duo", "iphone duo"},
    },
}
PHYSICAL_RE = re.compile(r"^(?:[0-9a-fA-F]{8}-[0-9a-fA-F]{16}|[0-9a-fA-F]{40})$")
SIMULATOR_RE = re.compile(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-"
    r"[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
)
FORBIDDEN_API_KEY = re.compile(r"(^|[-_])api[-_]?key$", re.IGNORECASE)
FORBIDDEN_SELECTION = re.compile(r"^x[-_]fst[-_]selected[-_]", re.IGNORECASE)
NOTE_KEYS = (
    "FST_DEBUG_TAB",
    "FST_DEBUG_ROUTE",
    "FST_DEBUG_PROFILE",
    "FST_DEBUG_ANONYMOUS",
)

# endregion


# region CLI errors and output


class DeployError(Exception):
    """An expected deployment failure with a deterministic exit code."""

    def __init__(
        self,
        code: int,
        error_code: str,
        message: str,
        hint: Optional[str] = None,
        target: Optional[Dict[str, Any]] = None,
        candidates: Optional[List[str]] = None,
        installed: bool = False,
        launched: bool = False,
    ) -> None:
        """Initialize a deployment error.

        Args:
            code: Numeric CLI exit code.
            error_code: Stable JSON error identifier.
            message: Human-readable failure summary.
            hint: Optional recovery guidance.
            target: Partially resolved target metadata.
            candidates: Ambiguous target identifiers.
            installed: Whether installation completed before the failure.
            launched: Whether launch completed before the failure.
        """
        super().__init__(message)
        self.code = code
        self.error_code = error_code
        self.message = message
        self.hint = hint
        self.target = target
        self.candidates = candidates or []
        self.installed = installed
        self.launched = launched


class ArgumentParser(argparse.ArgumentParser):
    """Argument parser that reports usage failures through the JSON contract."""

    def error(self, message: str) -> None:
        """Raise a usage error instead of exiting directly."""
        raise DeployError(2, "usage", message, "run with --help for usage")


def _git(args: Sequence[str]) -> str:
    """Read git metadata without allowing command failures to abort a read."""
    try:
        result = subprocess.run(
            ["git", "-C", str(REPO_ROOT)] + list(args),
            check=False,
            capture_output=True,
            text=True,
            timeout=10,
        )
        return (result.stdout or "").strip() if result.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        return ""


def _metadata() -> Dict[str, Any]:
    """Return worktree identity used by every deploy response."""
    return {
        "worktree": str(REPO_ROOT),
        "head": _git(["rev-parse", "HEAD"]),
        "branch": _git(["branch", "--show-current"]) or "detached",
        "dirty": bool(
            _git(["status", "--porcelain=v1", "--untracked-files=all"])
        ),
    }


def _error_document(
    command: str,
    error: DeployError,
    dry_run: bool = False,
    configuration: Optional[str] = None,
) -> Dict[str, Any]:
    """Build one failed deploy JSON object."""
    body: Dict[str, Any] = {
        "schema": SCHEMA,
        "command": command,
        "dryRun": dry_run,
        **_metadata(),
        "target": error.target or {},
        "configuration": configuration,
        "bundleId": None,
        "artifact": None,
        "steps": [],
        "installed": error.installed,
        "launched": error.launched,
        "notes": [],
        "result": "failed",
        "error": {
            "code": error.error_code,
            "message": error.message,
            "hint": error.hint,
        },
        "exitCode": error.code,
    }
    if error.candidates:
        body["candidates"] = error.candidates
    return body


def _emit(document: Dict[str, Any], as_json: bool) -> None:
    """Write exactly one JSON object, or concise human diagnostics."""
    if as_json:
        print(json.dumps(document, sort_keys=True))
        return
    if document.get("result") == "failed":
        message = document.get("error", {}).get("message", "deployment failed")
        print("error: %s" % message, file=sys.stderr)
        hint = document.get("error", {}).get("hint")
        if hint:
            print("hint: %s" % hint, file=sys.stderr)
    else:
        print(json.dumps(document, indent=2))


# endregion


# region Registry and target resolution


def _load_json_object(path: Path, label: str) -> Dict[str, str]:
    """Load a JSON object of string values.

    Args:
        path: Input JSON file.
        label: Subject used in errors.

    Returns:
        Empty dictionary when ``path`` is absent, otherwise its decoded object.

    Raises:
        DeployError: The JSON is malformed or not a string map.
    """
    if not path.is_file():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise DeployError(2, "invalid-host-config", "%s: invalid JSON (%s)" % (path, error))
    if not isinstance(data, dict) or not all(
        isinstance(key, str) and isinstance(value, str) for key, value in data.items()
    ):
        raise DeployError(2, "invalid-host-config", "%s: expected a JSON object of strings" % label)
    return {key.lower(): value for key, value in data.items()}


def _literal_string_keys(path: Path, variable: str) -> List[str]:
    """Extract literal string keys from an assigned AST dictionary.

    Args:
        path: Python source to inspect.
        variable: Dict assignment name, annotated or unannotated.

    Returns:
        Literal string keys in source order.
    """
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    for node in ast.walk(tree):
        value = None
        target = None
        if isinstance(node, ast.AnnAssign):
            target, value = node.target, node.value
        elif isinstance(node, ast.Assign):
            value = node.value
            if len(node.targets) == 1:
                target = node.targets[0]
        if isinstance(target, ast.Name) and target.id == variable and isinstance(value, ast.Dict):
            keys: List[str] = []
            for key in value.keys:
                literal = (
                    key.value if isinstance(key, ast.Constant)
                    else key.s if isinstance(key, ast.Str)
                    else None
                )
                if isinstance(literal, str):
                    keys.append(literal)
            return keys
    return []


def _simulator_devices() -> Dict[str, str]:
    """Return the closed simulator aliases without importing Apple-only modules."""
    source = REPO_ROOT / "tools" / "ios_sim.py"
    devices = _literal_string_dict(source, "DEVICES")
    override = Path(
        os.environ.get(
            "FST_SIM_DEVICES_FILE",
            str(Path.home() / ".fst-sim-devices.json"),
        )
    )
    devices.update(_load_json_object(override, str(override)))
    return devices


def _literal_string_dict(path: Path, variable: str) -> Dict[str, str]:
    """Extract literal string key/value pairs from an assigned AST dictionary."""
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    for node in ast.walk(tree):
        value = None
        target = None
        if isinstance(node, ast.AnnAssign):
            target, value = node.target, node.value
        elif isinstance(node, ast.Assign):
            value = node.value
            if len(node.targets) == 1:
                target = node.targets[0]
        if isinstance(target, ast.Name) and target.id == variable and isinstance(value, ast.Dict):
            result: Dict[str, str] = {}
            for key, item in zip(value.keys, value.values):
                if (
                    isinstance(key, (ast.Constant, ast.Str))
                    and isinstance(item, (ast.Constant, ast.Str))
                    and isinstance(
                        key.value if isinstance(key, ast.Constant) else key.s, str
                    )
                    and isinstance(
                        item.value if isinstance(item, ast.Constant) else item.s, str
                    )
                ):
                    result[key.value if isinstance(key, ast.Constant) else key.s] = (
                        item.value if isinstance(item, ast.Constant) else item.s
                    )
            return result
    return {}


def _android_avds() -> List[str]:
    """Read the annotated Android AVD registry without importing it."""
    return _literal_string_keys(REPO_ROOT / "tools" / "android" / "device.py", "AVDS")


def _physical_match(raw: str) -> Optional[Tuple[str, Dict[str, Any]]]:
    """Resolve a physical alias or registered UDID."""
    folded = raw.casefold()
    for udid, spec in PHYSICAL_IOS.items():
        if folded == udid.casefold() or folded == spec["alias"].casefold() or folded in {
            alias.casefold() for alias in spec["aliases"]
        }:
            return udid, spec
    return None


def _base_target(raw: str, kind: str, alias: str, identifier: str, name: str) -> Dict[str, Any]:
    """Construct target JSON shared by deploy paths."""
    return {
        "input": raw,
        "kind": kind,
        "alias": alias,
        "id": identifier,
        "name": name,
        "available": None,
    }


def resolve_target(
    raw: Optional[str],
    kind: str,
    adb: Optional[str] = None,
    probe: bool = True,
) -> Dict[str, Any]:
    """Resolve a user target against all closed registries.

    Args:
        raw: Target token.
        kind: Optional requested kind, or ``auto``.
        adb: Resolved adb binary for automatic physical-device selection.
        probe: Whether automatic physical-device discovery is permitted.

    Returns:
        Normalized target metadata.

    Raises:
        DeployError: The target is unknown, foreign or ambiguous.
    """
    if not raw:
        raise DeployError(2, "missing-target", "deploy requires TARGET")
    text = raw.strip()
    folded = text.casefold()

    if folded.startswith("physical:"):
        value = text.split(":", 1)[1]
        match = _physical_match(value)
        if not match:
            if PHYSICAL_RE.fullmatch(value):
                raise DeployError(3, "foreign-physical-device", "physical device is not allowlisted: %s" % value)
            raise DeployError(2, "unknown-target", "unknown physical target: %s" % value)
        udid, spec = match
        return _base_target(raw, "apple-physical", spec["alias"], udid, spec["name"])

    if folded.startswith("sim:"):
        value = text.split(":", 1)[1]
        return _resolve_simulator(raw, value)

    if folded.startswith("android-device:"):
        serial = text.split(":", 1)[1].strip()
        if serial.casefold().startswith("emulator-"):
            raise DeployError(3, "android-emulator-refused", "use an android:<AVD> target for emulators")
        if not serial:
            raise DeployError(2, "unknown-target", "android-device: requires a serial")
        return _base_target(raw, "android-device", serial, serial, serial)

    if folded.startswith("android:"):
        avd = text.split(":", 1)[1].strip()
        if avd not in _android_avds():
            raise DeployError(2, "unknown-android-avd", "unknown Android AVD: %s" % avd)
        return _base_target(raw, "android-emu", avd, avd, avd)

    if folded in {"mac", "macos", "desktop"}:
        return _base_target(raw, "macos", "mac", "macos", "macOS")

    if folded == "android":
        return _base_target(raw, "android-emu", "android", "FST_Phone", "FST_Phone")
    if text in _android_avds():
        return _base_target(raw, "android-emu", text, text, text)
    if folded == "android-device":
        if not probe:
            raise DeployError(
                2, "probe-required",
                "bare android-device requires readiness probing; pass android-device:<serial>",
            )
        serials = _probe_android_devices(adb) if adb else []
        if len(serials) > 1:
            raise DeployError(
                8, "ambiguous-target", "multiple physical Android devices connected",
                target=_base_target(raw, "android-device", "android-device", "", "Android device"),
                candidates=serials,
            )
        if not serials:
            raise DeployError(
                7, "target-unavailable", "no physical Android device is connected",
                target=_base_target(raw, "android-device", "android-device", "", "Android device"),
            )
        serial = serials[0]
        return _base_target(raw, "android-device", serial, serial, serial)

    match = _physical_match(text)
    if match:
        udid, spec = match
        if kind == "auto" or kind == "physical":
            return _base_target(raw, "apple-physical", spec["alias"], udid, spec["name"])
    if folded == "duo" and kind == "physical":
        udid, spec = _physical_match("duo-device")  # type: ignore[misc]
        return _base_target(raw, "apple-physical", spec["alias"], udid, spec["name"])
    if folded == "iphone" and kind == "physical":
        udid, spec = _physical_match("iphone18pro")  # type: ignore[misc]
        return _base_target(raw, "apple-physical", spec["alias"], udid, spec["name"])
    if PHYSICAL_RE.fullmatch(text):
        raise DeployError(3, "foreign-physical-device", "physical device is not allowlisted: %s" % text)

    devices = _simulator_devices()
    if kind in {"auto", "sim"} and folded in devices:
        return _base_target(raw, "apple-sim", folded, devices[folded], devices[folded])
    if SIMULATOR_RE.fullmatch(text):
        known = {value.casefold() for value in devices.values()}
        if text.casefold() not in known:
            raise DeployError(3, "foreign-simulator", "simulator is not in the closed allowlist: %s" % text)
        alias = next((key for key, value in devices.items() if value.casefold() == text.casefold()), text)
        return _base_target(raw, "apple-sim", alias, text, alias)
    raise DeployError(2, "unknown-target", "unknown target: %s" % text)


def _resolve_simulator(raw: str, value: str) -> Dict[str, Any]:
    """Resolve a simulator alias or closed raw UUID."""
    devices = _simulator_devices()
    folded = value.casefold()
    if folded in devices:
        return _base_target(raw, "apple-sim", folded, devices[folded], devices[folded])
    if SIMULATOR_RE.fullmatch(value) and value.casefold() in {
        item.casefold() for item in devices.values()
    }:
        alias = next(key for key, item in devices.items() if item.casefold() == value.casefold())
        return _base_target(raw, "apple-sim", alias, value, alias)
    code = 3 if SIMULATOR_RE.fullmatch(value) else 2
    raise DeployError(code, "foreign-simulator" if code == 3 else "unknown-target", "unknown simulator: %s" % value)


def _find_adb() -> Optional[str]:
    """Find adb on PATH or in standard SDK locations."""
    found = shutil.which("adb")
    if found:
        return found
    roots: List[Path] = []
    for key in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        if os.environ.get(key):
            roots.append(Path(os.environ[key]))
    if os.environ.get("LOCALAPPDATA"):
        roots.append(Path(os.environ["LOCALAPPDATA"]) / "Android" / "Sdk")
    roots.extend((Path.home() / "Library" / "Android" / "sdk", Path.home() / "Android" / "Sdk"))
    executable = "adb.exe" if os.name == "nt" else "adb"
    for root in roots:
        candidate = root / "platform-tools" / executable
        if candidate.is_file():
            return str(candidate)
    return None


def _parse_adb_devices(text: str) -> List[str]:
    """Parse physical serials from ``adb devices`` output."""
    serials: List[str] = []
    for line in text.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device" and not parts[0].startswith("emulator-"):
            serials.append(parts[0])
    return serials


def _probe_android_devices(adb: Optional[str]) -> List[str]:
    """Read connected physical Android serials."""
    if not adb:
        return []
    try:
        result = subprocess.run(
            [adb, "devices"], check=False, capture_output=True, text=True, timeout=20
        )
    except (OSError, subprocess.SubprocessError):
        return []
    return _parse_adb_devices(result.stdout or "") if result.returncode == 0 else []


# endregion


# region Validation and probes


def _parse_env(pairs: Sequence[str]) -> Dict[str, str]:
    """Validate and split repeated KEY=VALUE launch overrides."""
    values: Dict[str, str] = {}
    for pair in pairs:
        key, separator, value = pair.partition("=")
        if not separator or not key:
            raise DeployError(2, "usage", "--env expects KEY=VALUE")
        if FORBIDDEN_API_KEY.search(key) or FORBIDDEN_SELECTION.search(key):
            raise DeployError(3, "forbidden-environment", "environment key is forbidden: %s" % key)
        values[key] = value
    return values


def _validate_environment_configuration(
    target: Dict[str, Any], configuration: str, extras: Dict[str, str]
) -> None:
    """Enforce loopback and physical-service policy."""
    allowed = {
        "apple-sim": {"127.0.0.1", "localhost", "::1"},
        "macos": {"127.0.0.1", "localhost", "::1"},
        "android-emu": {"127.0.0.1", "localhost", "::1", "10.0.2.2"},
    }.get(target["kind"], set())
    for key in ("FST_API_BASE_URL", "FST_ORIGIN"):
        if key not in extras:
            continue
        value = extras[key]
        if configuration != "Debug":
            raise DeployError(
                3, "forbidden-service-origin", "%s is allowed only in Debug" % key
            )
        try:
            parsed = urllib.parse.urlsplit(value)
            host = (parsed.hostname or "").lower()
        except ValueError as error:
            raise DeployError(
                3, "forbidden-service-origin", "%s is invalid: %s" % (key, error)
            )
        if (
            parsed.scheme not in {"http", "https"}
            or parsed.username is not None
            or parsed.password is not None
        ):
            raise DeployError(3, "forbidden-service-origin", "%s is invalid" % key)
        if host not in allowed:
            raise DeployError(
                3,
                "forbidden-service-origin",
                "%s is not allowed for %s" % (key, target["kind"]),
            )


def _validate_profile(raw: Optional[str]) -> Optional[str]:
    """Resolve the named debug profile or preserve an explicit identity."""
    if raw is None:
        return None
    if raw.casefold() == "sfentonx":
        return PROFILE
    account, separator, name = raw.partition(":")
    if not separator or not account or not name:
        raise DeployError(
            2, "invalid-profile", "profile must be sfentonx or accountId:displayName"
        )
    return raw


def _validate_size(raw: Optional[str]) -> None:
    """Validate a Mac window size without importing mac_app."""
    if raw is None:
        return
    match = re.fullmatch(r"(\d+)[xX×](\d+)", raw.replace(" ", ""))
    if not match or any(not 320 <= int(value) <= 8000 for value in match.groups()):
        raise DeployError(2, "invalid-size", "size must be WIDTHxHEIGHT within 320…8000")


def _configuration_default(kind: str) -> str:
    """Return the target-specific build configuration."""
    return "Release" if kind == "apple-physical" else "Debug"


def _validate_args(args: argparse.Namespace, target: Dict[str, Any]) -> Tuple[str, Dict[str, str], Optional[str]]:
    """Validate option applicability and policy.

    Args:
        args: Parsed deploy arguments.
        target: Resolved target metadata.

    Returns:
        ``(configuration, extras, profile)`` after normalization.
    """
    kind = target["kind"]
    configuration = args.configuration or _configuration_default(kind)
    extras = _parse_env(args.env)
    if args.hold is not None and (
        not math.isfinite(args.hold) or args.hold < 0 or args.hold > 300
    ):
        raise DeployError(2, "invalid-hold", "--hold must be between 0 and 300", target=target)
    if kind != "apple-sim":
        if args.app is not None:
            raise DeployError(2, "inapplicable-option", "--app is simulator-only", target=target)
        if args.pose is not None:
            raise DeployError(2, "inapplicable-option", "--pose is duo simulator-only", target=target)
        if args.hold is not None:
            raise DeployError(2, "inapplicable-option", "--hold is simulator-only", target=target)
    else:
        args.hold = 0.0 if args.hold is None else args.hold
    if kind == "apple-sim" and args.pose and target.get("alias") != "duo":
        raise DeployError(2, "inapplicable-option", "--pose is valid only for the duo simulator", target=target)
    if kind != "apple-physical" and args.team is not None:
        raise DeployError(2, "inapplicable-option", "--team is physical-only", target=target)
    if kind == "apple-physical":
        args.team = args.team or os.environ.get("FST_TEAM_ID", "3Q9X8JX23S")
    if kind != "apple-physical" and args.derived_data is not None:
        raise DeployError(2, "inapplicable-option", "--derived-data is physical-only", target=target)
    if kind != "macos" and args.size is not None:
        raise DeployError(2, "inapplicable-option", "--size is macOS-only", target=target)
    if kind != "macos":
        _validate_size(None)
    else:
        _validate_size(args.size)
    if not kind.startswith("android") and args.apk is not None:
        raise DeployError(2, "inapplicable-option", "--apk is Android-only", target=target)
    if kind.startswith("android") and args.profile is not None:
        raise DeployError(2, "inapplicable-option", "--profile is unavailable on Android", target=target)
    if args.apk is not None:
        if not Path(args.apk).is_file():
            raise DeployError(2, "missing-artifact", "APK does not exist: %s" % args.apk, target=target)
        args.no_build = True
    if kind == "apple-sim" and configuration == "Release":
        raise DeployError(3, "release-simulator-refused", "Release simulator deployment is refused", target=target)
    if kind == "apple-physical" and (os.environ.get("CI") or os.environ.get("GITHUB_ACTIONS")):
        raise DeployError(3, "physical-in-ci-refused", "physical deployment is refused in CI", target=target)
    if kind == "apple-physical" and configuration == "Release" and (
        args.tab or args.route or args.profile is not None or extras
    ):
        raise DeployError(
            3, "release-debug-overrides-refused",
            "Release physical deployment cannot use debug overrides", target=target,
        )
    if kind == "macos" and configuration == "Release" and (
        args.tab or args.route or args.profile is not None or args.size or extras
    ):
        raise DeployError(
            3, "release-debug-overrides-refused",
            "Release Mac deployment cannot use debug overrides", target=target,
        )
    if kind.startswith("android") and configuration == "Release":
        raise DeployError(3, "release-android-refused", "Release Android deployment is refused", target=target)
    profile = _validate_profile(args.profile)
    _validate_environment_configuration(target, configuration, extras)
    if kind == "apple-physical" and args.team == "":
        raise DeployError(2, "invalid-team", "--team cannot be empty", target=target)
    expected_kind = {
        "physical": "apple-physical",
        "sim": "apple-sim",
        "macos": "macos",
        "android-emu": "android-emu",
        "android-device": "android-device",
    }.get(args.kind)
    if expected_kind and target["kind"] != expected_kind:
        raise DeployError(
            2, "target-kind-mismatch",
            "--kind does not match the resolved target", target=target,
        )
    return configuration, extras, profile


def _apple_env(extra: Optional[Dict[str, str]] = None) -> Dict[str, str]:
    """Build an Apple subprocess environment."""
    env = dict(os.environ)
    env["DEVELOPER_DIR"] = DEVELOPER_DIR
    if extra:
        env.update(extra)
    return env


def _run_step(
    steps: List[Dict[str, Any]],
    name: str,
    argv: Sequence[str],
    *,
    cwd: Optional[Path] = None,
    env: Optional[Dict[str, str]] = None,
    timeout: float = 180.0,
    locks: Optional[List[str]] = None,
    check: bool = True,
) -> subprocess.CompletedProcess:
    """Run and record one captured child process step."""
    started = time.monotonic()
    print("+ %s" % " ".join(str(item) for item in argv), file=sys.stderr)
    try:
        result = subprocess.run(
            [str(item) for item in argv],
            cwd=str(cwd) if cwd else None,
            env=env,
            check=False,
            capture_output=True,
            text=True,
            timeout=timeout,
        )
    except (OSError, subprocess.SubprocessError) as error:
        result = subprocess.CompletedProcess(list(argv), 1, "", str(error))
    record = {
        "name": name,
        "argv": [str(item) for item in argv],
        "locks": locks or [],
        "status": "ok" if result.returncode == 0 else "failed",
        "seconds": round(time.monotonic() - started, 3),
        "stderrTail": (result.stderr or result.stdout or "")[-2000:],
    }
    steps.append(record)
    if check and result.returncode != 0:
        raise DeployError(4, "%s-failed" % name, "%s failed" % name)
    return result


def _planned_step(name: str, argv: Sequence[str], locks: Optional[List[str]] = None) -> Dict[str, Any]:
    """Describe one non-executed dry-run step."""
    return {
        "name": name,
        "argv": [str(item) for item in argv],
        "locks": locks or [],
        "status": "planned",
        "seconds": 0,
        "stderrTail": "",
    }


def _probe_physical(steps: List[Dict[str, Any]], dry_run: bool) -> Dict[str, Dict[str, Any]]:
    """Read allowlisted CoreDevice physical-device readiness."""
    executable = shutil.which("xcrun")
    if not executable:
        return {}
    with tempfile.TemporaryDirectory(prefix="fst-devicectl-") as folder:
        output = Path(folder) / "devices.json"
        result = _run_step(
            steps,
            "probe",
            [executable, "devicectl", "list", "devices", "--json-output", str(output)],
            timeout=30,
            check=False,
            env=_apple_env(),
        )
        if result.returncode != 0 or not output.is_file():
            return {}
        try:
            data = json.loads(output.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return {}
    found: Dict[str, Dict[str, Any]] = {}
    for device in data.get("result", {}).get("devices", []):
        hardware = device.get("hardwareProperties") or {}
        udid = str(hardware.get("udid", ""))
        registered = next(
            (key for key in PHYSICAL_IOS if key.casefold() == udid.casefold()), None
        )
        if registered is None:
            continue
        connection = device.get("connectionProperties") or {}
        properties = device.get("deviceProperties") or {}
        paired = connection.get("pairingState") == "paired"
        tunnel = str(connection.get("tunnelState", ""))
        developer = properties.get("developerModeStatus")
        spec = PHYSICAL_IOS[registered]
        found[registered.casefold()] = {
            "alias": spec["alias"],
            "name": spec["name"],
            "id": registered,
            "available": paired and tunnel != "unavailable" and developer != "disabled",
            "pairingState": connection.get("pairingState"),
            "tunnelState": connection.get("tunnelState"),
            "developerModeStatus": developer,
        }
    return found


def _probe_simulators(steps: List[Dict[str, Any]]) -> Dict[str, Dict[str, Any]]:
    """Read allowlisted simulator state."""
    executable = shutil.which("xcrun")
    if not executable:
        return {}
    result = _run_step(
        steps,
        "probe",
        [executable, "simctl", "list", "devices", "-j"],
        timeout=30,
        check=False,
        env=_apple_env(),
    )
    if result.returncode != 0:
        return {}
    try:
        data = json.loads(result.stdout or "{}")
    except json.JSONDecodeError:
        return {}
    allowed = _simulator_devices()
    reverse = {value.casefold(): alias for alias, value in allowed.items()}
    found: Dict[str, Dict[str, Any]] = {}
    for runtime, devices in data.get("devices", {}).items():
        for device in devices:
            udid = str(device.get("udid", ""))
            alias = reverse.get(udid.casefold())
            if alias:
                found[udid.casefold()] = {
                    "alias": alias,
                    "id": udid,
                    "name": str(device.get("name", alias)),
                    "available": device.get("isAvailable", True) is True,
                    "state": device.get("state"),
                    "runtime": runtime,
                }
    return found


def _read_pid(path: Path) -> Optional[int]:
    """Read a live-looking pid from a pid file."""
    try:
        pid = int(path.read_text(encoding="utf-8").strip())
        os.kill(pid, 0)
        return pid
    except (OSError, ValueError):
        return None


def _target_readiness(target: Dict[str, Any], steps: List[Dict[str, Any]]) -> bool:
    """Probe one resolved target and annotate it."""
    if target["kind"] == "apple-physical":
        state = _probe_physical(steps, False).get(target["id"].casefold())
        target["available"] = bool(state and state["available"])
        if state:
            target.update(
                {key: state[key] for key in (
                    "pairingState", "tunnelState", "developerModeStatus"
                )}
            )
        return target["available"]
    if target["kind"] == "apple-sim":
        state = _probe_simulators(steps).get(target["id"].casefold())
        target["available"] = bool(state and state["available"])
        if state:
            target["state"] = state.get("state")
        return target["available"]
    if target["kind"] == "macos":
        target["available"] = sys.platform == "darwin"
        return target["available"]
    target["available"] = True
    return True


# endregion


# region Deploy execution


def _ensure_repo_on_sys_path() -> None:
    """Ensure sibling ``tools`` modules are importable without PYTHONPATH."""
    for entry in (str(REPO_ROOT), str(REPO_ROOT / "tools")):
        if entry not in sys.path:
            sys.path.insert(0, entry)


def _simulator_product(
    target: Dict[str, Any],
    app_override: Optional[str],
    allow_fallback: bool = False,
) -> Tuple[Any, str, Path]:
    """Load Apple simulator product metadata and artifact path lazily."""
    _ensure_repo_on_sys_path()
    try:
        from tools import ios_sim
    except (ImportError, ModuleNotFoundError) as error:
        if not allow_fallback:
            raise DeployError(
                69, "host-unsupported",
                "Apple simulator tooling is unavailable: %s" % error,
            )
        selected = SimpleNamespace(
            app_name="FestivalMobile", bundle_id=MOBILE_BUNDLE_ID
        )
        key = app_override or ("ipad" if target["alias"] == "ipad" else "phone")
        return (
            selected,
            key,
            APPLE_DIR / "DerivedData" / "lane" / "Build" / "Products"
            / "Debug-iphonesimulator" / "FestivalMobile.app",
        )
    key = app_override or ios_sim.DEVICE_PRODUCTS.get(target["alias"], "phone")
    try:
        selected = ios_sim.select_product(key, target["alias"])
    except (KeyError, ValueError) as error:
        raise DeployError(2, "invalid-product", str(error), target=target)
    path = (
        ios_sim.derived_data()
        / "Build"
        / "Products"
        / "Debug-iphonesimulator"
        / ("%s.app" % selected.app_name)
    )
    return selected, key, path


def _physical_artifact(configuration: str, derived: Optional[str], target: Dict[str, Any]) -> Path:
    """Return the staged physical Apple source artifact."""
    base = (
        Path(derived)
        if derived
        else APPLE_DIR / "DerivedData" / (
            "device-%s-%s" % (target["id"], configuration)
        )
    )
    return base / "Build" / "Products" / ("%s-iphoneos" % configuration) / "FestivalMobile.app"


def _launch_extra_values(
    args: argparse.Namespace, extras: Dict[str, str], profile: Optional[str]
) -> Dict[str, str]:
    """Combine supported debug launch values."""
    values = dict(extras)
    if args.tab:
        values["FST_DEBUG_TAB"] = args.tab
    if args.route:
        values["FST_DEBUG_ROUTE"] = args.route
    if profile:
        values["FST_DEBUG_PROFILE"] = profile
    return values


def _deploy_physical(
    args: argparse.Namespace,
    target: Dict[str, Any],
    configuration: str,
    extras: Dict[str, str],
    profile: Optional[str],
    steps: List[Dict[str, Any]],
) -> Tuple[Path, bool, bool, List[str]]:
    """Build, stage, install and optionally launch a physical Apple target."""
    artifact = _physical_artifact(configuration, args.derived_data, target)
    notes: List[str] = []
    if args.no_build and not artifact.exists():
        raise DeployError(2, "missing-artifact", "artifact does not exist: %s" % artifact, target=target)
    if args.dry_run:
        planned = [str(artifact), str(artifact)]
        if not args.no_build:
            steps.append(_planned_step("xcodegen", ["xcodegen", "generate", "-q"]))
            steps.append(
                _planned_step(
                    "build",
                    [
                        "xcodebuild", "-project", "FestivalNativeApple.xcodeproj",
                        "-scheme", "FestivalMobile", "-configuration", configuration,
                        "-destination", "id=%s" % target["id"],
                        "-derivedDataPath", str(artifact.parents[3]),
                        "-allowProvisioningUpdates", "DEVELOPMENT_TEAM=%s" % args.team,
                        "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_STYLE=Automatic", "build",
                    ],
                    ["~/.fst-build.lock", "devcap:build"],
                )
            )
        steps.append(_planned_step("stage", ["copytree", planned[0], "FestivalMobile.app"]))
        install = ["xcrun", "devicectl", "device", "install", "app", "--device", target["id"],
                   "<staging>/FestivalMobile.app"]
        steps.append(_planned_step("install", install))
        if not args.no_launch:
            launch_values = _launch_extra_values(args, extras, profile)
            launch_argv = [
                "xcrun", "devicectl", "device", "process", "launch",
                "--terminate-existing",
            ]
            if launch_values:
                launch_argv += ["--environment-variables", json.dumps(launch_values)]
            launch_argv += ["--device", target["id"], MOBILE_BUNDLE_ID]
            steps.append(_planned_step("launch", launch_argv))
        return artifact, False, False, notes

    _ensure_repo_on_sys_path()
    from tools import devcap, ios_sim

    staging = Path(tempfile.mkdtemp(prefix="fst-deploy-app-"))
    staged_app = staging / "FestivalMobile.app"
    try:
        if not args.no_build:
            _run_step(
                steps, "xcodegen", ["xcodegen", "generate", "-q"],
                cwd=APPLE_DIR, env=_apple_env(), timeout=60,
            )
            derived = artifact.parents[3]
            build_argv = [
                "xcodebuild", "-project", "FestivalNativeApple.xcodeproj",
                "-scheme", "FestivalMobile", "-configuration", configuration,
                "-destination", "id=%s" % target["id"],
                "-derivedDataPath", str(derived), "-allowProvisioningUpdates",
                "DEVELOPMENT_TEAM=%s" % args.team,
                "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_STYLE=Automatic", "build",
            ]
            try:
                with ios_sim.build_lock():
                    result = _run_step(
                        steps, "build", build_argv, cwd=APPLE_DIR, env=_apple_env(),
                        timeout=1800, locks=["~/.fst-build.lock", "devcap:build"],
                        check=False,
                    )
                    if result.returncode:
                        raise DeployError(4, "build-failed", "physical Apple build failed", target=target)
                    shutil.copytree(artifact, staged_app, symlinks=True)
                    steps.append({
                        "name": "stage", "argv": ["copytree", str(artifact), str(staged_app)],
                        "locks": ["~/.fst-build.lock", "devcap:build"], "status": "ok",
                        "seconds": 0, "stderrTail": "",
                    })
            except devcap.WaitTimeout as error:
                raise DeployError(75, "lock-timeout", str(error), target=target)
        else:
            started = time.monotonic()
            shutil.copytree(artifact, staged_app, symlinks=True)
            steps.append({
                "name": "stage", "argv": ["copytree", str(artifact), str(staged_app)],
                "locks": [], "status": "ok",
                "seconds": round(time.monotonic() - started, 3), "stderrTail": "",
            })

        with devcap.hold(
            devices=[target["id"]], purpose="deploy %s" % target["name"],
            hold_seconds=None, wait_seconds=float("inf"),
        ):
            install = _run_step(
                steps, "install",
                [
                    "xcrun", "devicectl", "device", "install", "app",
                    "--device", target["id"], str(staged_app),
                ],
                env=_apple_env(), timeout=180, check=False,
            )
            if install.returncode:
                raise DeployError(5, "install-failed", "physical Apple install failed", target=target)
            if args.no_launch:
                return artifact, True, False, notes
            launch_values = _launch_extra_values(args, extras, profile)
            launch_argv = [
                "xcrun", "devicectl", "device", "process", "launch", "--terminate-existing",
            ]
            if launch_values:
                launch_argv += ["--environment-variables", json.dumps(launch_values)]
            launch_argv += ["--device", target["id"], MOBILE_BUNDLE_ID]
            launch = _run_step(
                steps, "launch", launch_argv, env=_apple_env(), timeout=60, check=False
            )
            if launch.returncode:
                text = "%s\n%s" % (launch.stdout, launch.stderr)
                locked = bool(re.search(r"locked|passcode|FBSOpenApplicationErrorDomain", text, re.I))
                if locked:
                    raise DeployError(
                        6, "device-locked", "device is locked", "unlock device and rerun with --no-build",
                        target=target, installed=True,
                    )
                raise DeployError(
                    6, "launch-failed", "physical Apple launch failed",
                    target=target, installed=True,
                )
            return artifact, True, True, notes
    except devcap.WaitTimeout as error:
        raise DeployError(75, "lock-timeout", str(error), target=target)
    finally:
        shutil.rmtree(staging, ignore_errors=True)


def _deploy_simulator(
    args: argparse.Namespace,
    target: Dict[str, Any],
    configuration: str,
    extras: Dict[str, str],
    profile: Optional[str],
    steps: List[Dict[str, Any]],
) -> Tuple[Path, bool, bool, List[str]]:
    """Build, install and launch on an allowlisted Apple simulator."""
    selected, product_key, artifact = _simulator_product(
        target, args.app, allow_fallback=args.dry_run
    )
    notes = [
        "devcap may evict idle simulators after 60 seconds and reap them after 5 minutes"
    ]
    if args.no_build and not artifact.exists():
        raise DeployError(2, "missing-artifact", "artifact does not exist: %s" % artifact, target=target)
    if args.dry_run:
        if not args.no_build:
            steps.append(_planned_step(
                "build",
                [sys.executable, str(REPO_ROOT / "tools" / "ios_sim.py"), "build",
                 "--app", product_key],
            ))
        if args.pose:
            steps.append(_planned_step("pose", ["ios_sim.scripting_preflight", "True"]))
        steps.append(_planned_step("install", ["xcrun", "simctl", "install", target["id"], str(artifact)]))
        if not args.no_launch:
            steps.append(_planned_step(
                "launch", ["xcrun", "simctl", "launch", target["id"], selected.bundle_id]
            ))
        return artifact, False, False, notes
    if not args.no_build:
        result = _run_step(
            steps, "build",
            [
                sys.executable, str(REPO_ROOT / "tools" / "ios_sim.py"),
                "build", "--app", product_key,
            ],
            env=_apple_env(), timeout=1800, check=False,
        )
        if result.returncode:
            raise DeployError(4, "build-failed", "simulator build failed", target=target)
    _ensure_repo_on_sys_path()
    from tools import devcap, ios_sim
    try:
        if args.pose:
            with contextlib.redirect_stdout(sys.stderr):
                preflight = ios_sim.scripting_preflight(True)
            steps.append({
                "name": "pose", "argv": ["ios_sim.scripting_preflight", "True"],
                "locks": [], "status": "ok" if preflight == 0 else "failed",
                "seconds": 0, "stderrTail": "",
            })
            if preflight:
                raise DeployError(
                    7, "accessibility-permission",
                    "Accessibility permission is required for Duo pose scripting", target=target,
                )
        with ios_sim.sim_lock(target["id"], "deploy"):
            with contextlib.redirect_stdout(sys.stderr):
                try:
                    ios_sim.boot_exclusive(target["id"])
                except (SystemExit, subprocess.CalledProcessError) as error:
                    raise DeployError(7, "target-unavailable", str(error), target=target)
            if args.pose:
                with contextlib.redirect_stdout(sys.stderr):
                    problem = ios_sim.require_pose(target["id"], args.pose, set_pose=True)
                if problem is not None:
                    raise DeployError(7, "pose-mismatch", problem, target=target)
            install = _run_step(
                steps, "install",
                ["xcrun", "simctl", "install", target["id"], str(artifact)],
                env=_apple_env(), timeout=180, check=False,
            )
            if install.returncode:
                raise DeployError(5, "install-failed", "simulator install failed", target=target)
            launched = False
            if not args.no_launch:
                _run_step(
                    steps, "terminate",
                    ["xcrun", "simctl", "terminate", target["id"], selected.bundle_id],
                    env=_apple_env(), timeout=30, check=False,
                )
                values = _launch_extra_values(args, extras, profile)
                launch_env = _apple_env(
                    {"SIMCTL_CHILD_%s" % key: value for key, value in values.items()}
                )
                launch = _run_step(
                    steps, "launch",
                    ["xcrun", "simctl", "launch", target["id"], selected.bundle_id],
                    env=launch_env, timeout=60, check=False,
                )
                if launch.returncode:
                    raise DeployError(
                        6, "launch-failed", "simulator launch failed",
                        target=target, installed=True,
                    )
                launched = True
            if args.hold:
                time.sleep(args.hold)
            return artifact, True, launched, notes
    except devcap.WaitTimeout as error:
        raise DeployError(75, "lock-timeout", str(error), target=target)


def _deploy_macos(
    args: argparse.Namespace,
    target: Dict[str, Any],
    configuration: str,
    steps: List[Dict[str, Any]],
) -> Tuple[Path, bool, bool, List[str]]:
    """Build and optionally launch the native host app."""
    artifact = (
        APPLE_DIR / "DerivedData" / "mac" / "Build" / "Products"
        / configuration / "FestivalDesktop.app"
    )
    tool = REPO_ROOT / "tools" / "mac_app.py"
    build_argv = [
        sys.executable, str(tool), "build", "--configuration", configuration,
    ]
    if args.no_build and not artifact.exists():
        raise DeployError(2, "missing-artifact", "artifact does not exist: %s" % artifact, target=target)
    if args.dry_run:
        if not args.no_build:
            steps.append(_planned_step("build", build_argv))
        if not args.no_launch:
            steps.append(_planned_step("launch", _mac_launch_argv(args, tool, configuration)))
        return artifact, False, False, []
    if not args.no_build:
        result = _run_step(
            steps, "build", build_argv, env=_apple_env(), timeout=1800, check=False
        )
        if result.returncode:
            raise DeployError(4, "build-failed", "Mac build failed", target=target)
    if args.no_launch:
        return artifact, True, False, []
    launch = _run_step(
        steps, "launch", _mac_launch_argv(args, tool, configuration),
        env=_apple_env(), timeout=120, check=False,
    )
    if launch.returncode:
        raise DeployError(6, "launch-failed", "Mac launch failed", target=target)
    return artifact, True, True, []


def _mac_launch_argv(args: argparse.Namespace, tool: Path, configuration: str) -> List[str]:
    """Build the mac_app launch command with all applicable overrides."""
    argv = [
        sys.executable, str(tool), "launch", "--configuration", configuration,
    ]
    for flag in ("tab", "route", "profile", "size"):
        value = getattr(args, flag)
        if value:
            argv += ["--%s" % flag, value]
    for pair in args.env:
        argv += ["--env", pair]
    return argv


def _android_failure_code(returncode: int, installing: bool) -> int:
    """Map delegated Android tool return codes."""
    if returncode == 124:
        return 75
    if returncode == 3:
        return 5 if installing else 6
    return 5 if installing else 6


@contextlib.contextmanager
def _android_hold(serial: Optional[str]):
    """Hold one physical Android device when devcap is usable."""
    if serial is None or os.name == "nt":
        yield
        return
    _ensure_repo_on_sys_path()
    try:
        from tools import devcap
    except ImportError:
        yield
        return
    try:
        with devcap.hold(
            devices=["android-%s" % serial], purpose="deploy Android",
            hold_seconds=None, wait_seconds=float("inf"),
        ):
            yield
    except devcap.WaitTimeout as error:
        raise DeployError(75, "lock-timeout", str(error))


def _android_am_command(args: argparse.Namespace, values: Dict[str, str]) -> str:
    """Build the quoted Android activity manager launch command."""
    command = [
        "am", "start", "-W", "-S", "--activity-clear-task", "-n",
        "%s/.MainActivity" % ANDROID_BUNDLE_ID,
    ]
    for key, value in values.items():
        command += ["--es", key, value]
    return " ".join(shlex.quote(item) for item in command)


def _deploy_android(
    args: argparse.Namespace,
    target: Dict[str, Any],
    configuration: str,
    extras: Dict[str, str],
    profile: Optional[str],
    adb: Optional[str],
    steps: List[Dict[str, Any]],
) -> Tuple[Path, bool, bool, List[str]]:
    """Build and install/launch an Android emulator or physical device."""
    apk = Path(args.apk) if args.apk else ANDROID_APK
    if not adb and not (args.dry_run and args.no_probe):
        raise DeployError(
            69, "host-unsupported", "adb is unavailable",
            "use tools/win_relay.py on sfenton-music", target,
        )
    if args.no_build and not apk.is_file():
        raise DeployError(2, "missing-artifact", "APK does not exist: %s" % apk, target=target)
    build_tool = REPO_ROOT / "tools" / "android" / "fst_android.py"
    if args.dry_run:
        if not args.no_build and args.apk is None:
            steps.append(_planned_step(
                "build", [sys.executable, str(build_tool), "build"]
            ))
        if target["kind"] == "android-emu":
            if args.no_launch:
                argv = [
                    sys.executable, str(build_tool), "device", "install", str(apk),
                    "--avd", target["id"],
                ]
                steps.append(_planned_step("install", argv))
            else:
                argv = [
                    sys.executable, str(build_tool), "device", "launch",
                    "--avd", target["id"], "--apk", str(apk),
                ]
                if args.tab:
                    argv += ["--tab", args.tab]
                if args.route:
                    argv += ["--route", args.route]
                for pair in args.env:
                    argv += ["--extra", pair]
                steps.append(_planned_step("launch", argv))
        else:
            steps.append(_planned_step(
                "install", [adb or "<adb>", "-s", target["id"], "install", "-r", "-t", "-g", str(apk)]
            ))
            if not args.no_launch:
                am_cmd = _android_am_command(
                    args, _launch_extra_values(args, extras, None)
                )
                steps.append(_planned_step(
                    "launch", [adb or "<adb>", "-s", target["id"], "shell", am_cmd]
                ))
        return apk, False, False, []
    if not args.no_build and args.apk is None:
        build = _run_step(
            steps, "build", [sys.executable, str(build_tool), "build"],
            timeout=1800, check=False,
        )
        if build.returncode:
            raise DeployError(4, "build-failed", "Android build failed", target=target)
    if not apk.is_file():
        raise DeployError(2, "missing-artifact", "APK does not exist: %s" % apk, target=target)
    if target["kind"] == "android-emu":
        if args.no_launch:
            argv = [
                sys.executable, str(build_tool), "device", "install", str(apk),
                "--avd", target["id"],
            ]
            result = _run_step(steps, "install", argv, timeout=600, check=False)
            if result.returncode:
                raise DeployError(
                    _android_failure_code(result.returncode, True),
                    "lock-timeout" if result.returncode == 124 else "install-failed",
                    "Android emulator install failed", target=target,
                )
            return apk, True, False, []
        argv = [
            sys.executable, str(build_tool), "device", "launch",
            "--avd", target["id"], "--apk", str(apk),
        ]
        if args.tab:
            argv += ["--tab", args.tab]
        if args.route:
            argv += ["--route", args.route]
        for pair in args.env:
            argv += ["--extra", pair]
        result = _run_step(steps, "launch", argv, timeout=600, check=False)
        if result.returncode:
            raise DeployError(
                _android_failure_code(result.returncode, False),
                "lock-timeout" if result.returncode == 124 else "launch-failed",
                "Android emulator launch failed", target=target, installed=True,
            )
        return apk, True, True, []

    assert adb is not None
    with _android_hold(target["id"]):
        install_argv = [adb, "-s", target["id"], "install", "-r", "-t", "-g", str(apk)]
        install = _run_step(steps, "install", install_argv, timeout=180, check=False)
        if install.returncode and re.search(
            r"INSTALL_FAILED_VERSION_DOWNGRADE|INSTALL_FAILED_UPDATE_INCOMPATIBLE",
            "%s\n%s" % (install.stdout, install.stderr),
        ):
            uninstall = _run_step(
                steps, "uninstall", [adb, "-s", target["id"], "uninstall", ANDROID_BUNDLE_ID],
                timeout=60, check=False,
            )
            if uninstall.returncode == 0:
                install = _run_step(steps, "install", install_argv, timeout=180, check=False)
        if install.returncode:
            raise DeployError(5, "install-failed", "Android device install failed", target=target)
        if args.no_launch:
            return apk, True, False, []
        values = dict(extras)
        if args.tab:
            values["FST_DEBUG_TAB"] = args.tab
        if args.route:
            values["FST_DEBUG_ROUTE"] = args.route
        launch = _run_step(
            steps, "launch",
            [adb, "-s", target["id"], "shell", _android_am_command(args, values)],
            timeout=60, check=False,
        )
        if launch.returncode:
            raise DeployError(
                6, "launch-failed", "Android device launch failed",
                target=target, installed=True,
            )
        return apk, True, True, []


# endregion


# region Commands


def _list_document(no_probe: bool) -> Dict[str, Any]:
    """Build the read-only target inventory."""
    notes: List[str] = []
    steps: List[Dict[str, Any]] = []
    if no_probe:
        physical: Dict[str, Dict[str, Any]] = {}
        simulators: Dict[str, Dict[str, Any]] = {}
        mac = {
            "alias": "mac",
            "available": False,
            "debugArtifactExists": (
                APPLE_DIR / "DerivedData" / "mac" / "Build" / "Products"
                / "Debug" / "FestivalDesktop.app"
            ).exists(),
            "releaseArtifactExists": (
                APPLE_DIR / "DerivedData" / "mac" / "Build" / "Products"
                / "Release" / "FestivalDesktop.app"
            ).exists(),
            "runningPid": _read_pid(Path.home() / ".fst-mac-app.pid"),
        }
        physical_devices = [
            {
                "alias": spec["alias"], "name": spec["name"], "id": udid,
                "available": False, "pairingState": None, "tunnelState": None,
                "developerModeStatus": None,
            }
            for udid, spec in PHYSICAL_IOS.items()
        ]
        simulator_devices = [
            {
                "alias": alias, "id": udid, "name": alias, "available": False, "state": None,
            }
            for alias, udid in _simulator_devices().items()
        ]
        notes.append("readiness probes skipped by --no-probe")
        android = {
            "adbAvailable": _find_adb() is not None,
            "emulators": _android_avds(),
            "devices": [],
        }
    else:
        physical = _probe_physical(steps, False)
        simulators = _probe_simulators(steps)
        physical_devices = [
            physical.get(udid.casefold(), {
                "alias": spec["alias"], "name": spec["name"], "id": udid,
                "available": False, "pairingState": None, "tunnelState": None,
                "developerModeStatus": None,
            })
            for udid, spec in PHYSICAL_IOS.items()
        ]
        simulator_devices = [
            simulators.get(udid.casefold(), {
                "alias": alias, "id": udid, "name": alias,
                "available": False, "state": None,
            })
            for alias, udid in _simulator_devices().items()
        ]
        if not shutil.which("xcrun"):
            notes.append("xcrun is unavailable; Apple targets are reported unavailable")
        mac = {
            "alias": "mac",
            "available": sys.platform == "darwin",
            "debugArtifactExists": (
                APPLE_DIR / "DerivedData" / "mac" / "Build" / "Products"
                / "Debug" / "FestivalDesktop.app"
            ).exists(),
            "releaseArtifactExists": (
                APPLE_DIR / "DerivedData" / "mac" / "Build" / "Products"
                / "Release" / "FestivalDesktop.app"
            ).exists(),
            "runningPid": _read_pid(Path.home() / ".fst-mac-app.pid"),
        }
        adb = _find_adb()
        android = {
            "adbAvailable": adb is not None,
            "emulators": _android_avds(),
            "devices": _probe_android_devices(adb),
        }
    return {
        "schema": SCHEMA,
        "command": "list",
        "physical": physical_devices,
        "simulators": simulator_devices,
        "macos": mac,
        "android": android,
        "notes": notes,
        "result": "ok",
        "exitCode": 0,
    }


def _bundle_id(kind: str, override: Optional[str] = None) -> str:
    """Return the target package identifier."""
    if override:
        return override
    if kind.startswith("android"):
        return ANDROID_BUNDLE_ID
    if kind == "macos":
        return MAC_BUNDLE_ID
    return MOBILE_BUNDLE_ID


def _artifact_for_target(
    args: argparse.Namespace, target: Dict[str, Any], configuration: str
) -> Path:
    """Compute the selected target's expected artifact without mutating."""
    if target["kind"] == "apple-physical":
        return _physical_artifact(configuration, args.derived_data, target)
    if target["kind"] == "apple-sim":
        return _simulator_product(
            target, args.app, allow_fallback=args.dry_run
        )[2]
    if target["kind"] == "macos":
        return (
            APPLE_DIR / "DerivedData" / "mac" / "Build" / "Products"
            / configuration / "FestivalDesktop.app"
        )
    return Path(args.apk) if args.apk else ANDROID_APK


def _deploy_document(args: argparse.Namespace) -> Tuple[Dict[str, Any], int]:
    """Resolve and execute one deployment request."""
    adb = _find_adb()
    try:
        target = resolve_target(
            args.target, args.kind, adb, probe=not args.no_probe
        )
    except DeployError as error:
        return _error_document("deploy", error, args.dry_run), error.code
    configuration, extras, profile = ("", {}, None)
    try:
        configuration, extras, profile = _validate_args(args, target)
        steps: List[Dict[str, Any]] = []
        if not args.no_probe:
            if not _target_readiness(target, steps):
                raise DeployError(7, "target-unavailable", "target is unavailable", target=target)
        else:
            target["available"] = None
        artifact = _artifact_for_target(args, target, configuration)

        installed = False
        launched = False
        notes: List[str] = []
        bundle_override: Optional[str] = None
        if target["kind"] == "apple-physical":
            artifact, installed, launched, notes = _deploy_physical(
                args, target, configuration, extras, profile, steps
            )
        elif target["kind"] == "apple-sim":
            selected, _, _ = _simulator_product(
                target, args.app, allow_fallback=args.dry_run
            )
            bundle_override = getattr(selected, "bundle_id", None)
            artifact, installed, launched, notes = _deploy_simulator(
                args, target, configuration, extras, profile, steps
            )
        elif target["kind"] == "macos":
            artifact, installed, launched, notes = _deploy_macos(
                args, target, configuration, steps
            )
        else:
            artifact, installed, launched, notes = _deploy_android(
                args, target, configuration, extras, profile, adb, steps
            )
        document = {
            "schema": SCHEMA,
            "command": "deploy",
            "dryRun": args.dry_run,
            **_metadata(),
            "target": target,
            "configuration": configuration,
            "bundleId": _bundle_id(target["kind"], bundle_override),
            "artifact": str(artifact),
            "steps": steps,
            "installed": installed,
            "launched": launched,
            "notes": notes,
            "result": "planned" if args.dry_run else "ok",
            "error": None,
            "exitCode": 0,
        }
        return document, 0
    except DeployError as error:
        if not error.target:
            error.target = target
        document = _error_document(
            "deploy", error, args.dry_run, configuration or None
        )
        document["steps"] = steps if "steps" in locals() else []
        return document, error.code
    except (OSError, ImportError, ModuleNotFoundError) as error:
        failure = DeployError(69, "host-unsupported", str(error), target=target)
        document = _error_document(
            "deploy", failure, args.dry_run, configuration or None
        )
        document["steps"] = steps if "steps" in locals() else []
        return document, failure.code


def build_parser() -> argparse.ArgumentParser:
    """Create the deployment CLI parser."""
    parser = ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    list_parser = sub.add_parser("list", aliases=["targets"])
    list_parser.add_argument("--json", action="store_true")
    list_parser.add_argument("--no-probe", action="store_true")
    deploy = sub.add_parser("deploy")
    deploy.add_argument("target")
    deploy.add_argument(
        "--kind",
        choices=("auto", "physical", "sim", "macos", "android-emu", "android-device"),
        default="auto",
    )
    deploy.add_argument("--configuration", choices=("Debug", "Release"))
    deploy.add_argument("--team")
    deploy.add_argument("--app", choices=("phone", "ipad"))
    deploy.add_argument("--pose", choices=("folded", "unfolded", "half"))
    deploy.add_argument("--hold", type=float)
    deploy.add_argument("--derived-data")
    deploy.add_argument("--size")
    deploy.add_argument("--profile")
    deploy.add_argument("--apk")
    deploy.add_argument("--no-build", action="store_true")
    deploy.add_argument("--no-launch", action="store_true")
    deploy.add_argument("--tab")
    deploy.add_argument("--route")
    deploy.add_argument("--env", action="append", default=[])
    deploy.add_argument("--dry-run", action="store_true")
    deploy.add_argument("--no-probe", action="store_true")
    deploy.add_argument("--json", action="store_true")
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    """Run the deployment CLI."""
    raw_argv = list(argv) if argv is not None else sys.argv[1:]
    parser = build_parser()
    try:
        args = parser.parse_args(raw_argv)
        if args.command in {"list", "targets"}:
            document = _list_document(args.no_probe)
            _emit(document, args.json)
            return document["exitCode"]
        document, code = _deploy_document(args)
        _emit(document, args.json)
        return code
    except DeployError as error:
        as_json = "--json" in raw_argv
        document = _error_document("deploy", error)
        _emit(document, as_json)
        return error.code


# endregion


if __name__ == "__main__":
    sys.exit(main())
