#!/usr/bin/env python3
"""Capture and compare representative AppKit and unfolded Duo states, not platform certification."""

from __future__ import annotations

import argparse
from contextlib import ExitStack
from dataclasses import dataclass
from datetime import datetime
import errno
from functools import wraps
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import uuid

from tools import ios_sim
from tools.release.macos_bundle import png_size

ROOT = Path(__file__).resolve().parents[1]
RIVAL = "f1c749eb07c32578cfa3e59ec38c03a8"
PLAYER = "fixture-player-1:Fixture Player 1"
RIVALS = {"rivals", "all-rivals", "rival-detail", "rivalry", "compete"}
DETAIL = {"song-leaderboard", "song-band-leaderboard", "player-history", "chopt-paths"}
#: IDs whose isolated Duo capture may clear persisted seen state.
SEEN_RESET = frozenset({"notifications"})
NOTIFICATION_STATES = ("unread", "all-read")
DUO_AX_PREFIX = r"(?:0x[0-9a-fA-F]+,\s*)?(?:\{\{[^}]+\},\s*\{[^}]+\}\},\s*)?"
DUO_NOTIFICATION_LIST = re.compile(
    r"^(?P<i>[ \t]*)CollectionView,\s*" + DUO_AX_PREFIX
    + r"identifier:\s*'fst\.notifications\.list'(?:,|$)"
)
DUO_NOTIFICATION_HEADING = re.compile(
    r"^\s*StaticText,\s*" + DUO_AX_PREFIX
    + r"(?:identifier:\s*'[^']*',\s*)?label:\s*'(New|Older)'(?:,|$)"
)
DUO_NOTIFICATION_ROW = re.compile(
    r"^\s*Button,\s*" + DUO_AX_PREFIX
    + r"identifier:\s*'(fst\.notifications\.row\.[^']+)'(?:,|$)"
)
DUO_NOTIFICATION_ROW_ID = re.compile(r"identifier:\s*'(fst\.notifications\.row\.[^']*)'")
DUO_NOTIFICATION_FLAT_BOUNDARY = re.compile(
    r"^(?:Window,|Toolbar,|NavigationBar,|CollectionView,|Path to element:|Query chain:)"
)

# Controls intentionally owned by an already captured, populated page or sheet.
OWNERS = {
    "difficulty-meter": "song-detail", "score-accuracy": "song-leaderboard",
    "star-rating": "song-band-leaderboard", "instrument-selector": "chopt-paths",
    "shop-offers": "shop",
}

# Ordered landmarks; a pair names the Mac and Duo variants respectively.
LANDMARKS = {
    "home-redirect": ["fst.songs.list", "fst.songs.row.fixture-pulse"],
    "songs": ["fst.songs.row.fixture-orbit", "fst.songs.row.fixture-pulse"],
    "song-detail": ["fst.song-detail.hero-title", "fst.song-detail.intensity", "fst.song-detail.history.row.0"],
    "song-band-leaderboard": ["fst.song-band-leaderboard.rows", "Band 1 Member A", "94,500"],
    "song-leaderboard": ["fst.song-leaderboard.rows", "fst.song-leaderboard.row.fixture-player-1", "99,900"],
    "player-history": ["fst.history.row.0", "850,000", "fst.history.row.1", "826,000"],
    "player-profile": ["fst.player.stat.overview.full-combos", "66.6%", "95.4%"],
    "statistics": ["fst.player.stat.overview.songs-played", "fst.player.stat.overview.avg-accuracy", "97.9%"],
    "rivals": ["Common Rivals", "Fixture Rival Golf", "Fixture Rival Echo"],
    "all-rivals": ["fst.all-rivals.title", "Ahead", "Fixture Rival Golf", "Behind", "Fixture Rival Foxtrot"],
    "rival-detail": ["fst.rival-detail.title", "Fixture Rival Golf", "Closest Battles", "fst.rival-detail.category.closest_battles.view-all"],
    "rivalry": ["fst.rivalry.title", "Closest Battles", "Fixture Drift", "Fixture Pulse"],
    "suggestions": ["fst.suggestions.category.", "fst.suggestions.row.fixture-"],
    "shop": ["fst.shop.external.fixture-orbit", "fst.shop.external.fixture-pulse"],
    "leaderboards": ["fst.leaderboards.card.Solo_Guitar", "Your rank, 1st", "Fixture Player 1",
                     "Fixture Player 2", "88,000,000", "fst.leaderboards.card.Solo_Guitar.view-all"],
    "full-rankings": ["fst.full-rankings.ranked-count", "3 ranked players", "fst.rankings.row.fixture-player-1"],
    "band-rankings": ["fst.band-rankings.ranked-count", "fst.band-rankings.row.fixture-team-1", "49,500,000"],
    "player-bands": ["fst.player-bands.group-picker", "fst.player-bands.row.fixture-band-1", "12 songs together"],
    "bands": ["fst.bands.your-bands", "fst.bands.rankings.Band_Duets", "fst.bands.rankings.Band_Quad"],
    "band-detail": ["fst.band.member.fixture-band-1-a", "fst.band.member.fixture-band-1-b", "Band Summary"],
    "compete": ["fst.compete.leaderboard-card.0f.view-all", "fst.compete.leaderboard-card.Solo_Guitar.view-all"],
    "settings": [("fst.settings.reduce-motion", "fst.settings.topic.accessibility"), "fst.settings.reset"],
    "licenses": ["fst.licenses.empty", "no external Swift package dependencies"],
    "difficulty-meter": [f"Difficulty {level} of 7" for level in (3, 4, 5, 2)],
    "artwork-background": [],
    "songs-sort": ["fst.songs.sort.mode", "Title", "Artist", "Year", "fst.songs.sort.direction.ascending"],
    "songs-filter": ["fst.songs.filter.year", "fst.songs.filter.duration", "fst.songs.filter.shop"],
    "score-accuracy": ["fst.song-leaderboard.row.fixture-player-2", "Full combo", "98%"],
    "star-rating": ["fst.song-band-leaderboard.row.", "5 stars"],
    "instrument-selector": ["fst.paths.instrument", "Lead", "fst.paths.difficulty", "Expert"],
    "chopt-paths": ["fst.paths.image", "Lead Expert CHOpt path"],
    "shop-offers": ["Fixture Orbit", "Leaving Tomorrow", "Fixture Pulse", "New"],
    "app-navigation": [("fst.nav.songs", "fst.shell.drawer.songs"), ("fst.nav.suggestions", "fst.shell.drawer.suggestions")],
    "profile-selection": ["fst.profile.search", "fst.profile.result.fixture-player-1", "fst.profile.result.fixture-player-2"],
    "songs-instrument-status-chips": ["fst.songs.row.fixture-pulse", "Lead, scored", "Bass, no score", "Pro Bass, not charted"],
    "song-score-metadata": ["fst.songs.row.fixture-pulse", "Score 99,900", "Accuracy 97.9 percent", "Top 4%", "5 stars"],
    "notifications": ["fst.notifications.row.fixture-notif-1", "fst.notifications.row.fixture-notif-2"],
    "quick-links": ["fst.leaderboards.card.Solo_Drums", "fst.leaderboards.card.Solo_Drums.view-all"],
    "songs-section-index": [("fst.songs.section.13 | AXHeading | M", "fst.songs.section-bar', label: 'M'"),
                            "Mirage Garden"],
    "first-run": ["Song List", "fst.first-run.dots", "fst.first-run.next"],
    "service-status": ["Songs unavailable", ("fst.status.retry", "fst.service-status.retry"), "Retry"],
    "global-search": ["fst.global-search.result.song", "Fixture Pulse", "fst.global-search.result.player", "Fixture Player 1"],
    "whats-new": [("fst.whats-new.item", "fst.whats-new.list")],
    "feedback-form": ["fst.settings.feedback.field.title", "fst.settings.feedback.field.description", "fst.settings.feedback.field.repro"],
    "privacy-policy": ["fst.privacy-policy.effective-date", "fst.privacy-policy.section.overview", "fst.privacy-policy.section.information-collected"],
}

DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"
GIT = "/Library/Developer/CommandLineTools/usr/bin/git"
SWIFT = DEVELOPER_DIR + "/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift"
XCODEBUILD = DEVELOPER_DIR + "/usr/bin/xcodebuild"
SANDBOX_EXEC = "/usr/bin/sandbox-exec"
PS = "/bin/ps"
APPROVED_ISOLATION_SHA256 = frozenset()
DROP_ENV = re.compile(r"^(TEST_RUNNER_)?FST_|^GIT_|^DYLD_|^SWT_")
NETWORK_ENV = {
    **{key: "http://127.0.0.1:9" for key in
       ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy")},
    "NO_PROXY": "127.0.0.1,localhost,::1", "no_proxy": "127.0.0.1,localhost,::1",
}
FIXED_ENV = {
    "DEVELOPER_DIR": DEVELOPER_DIR, "GIT_OPTIONAL_LOCKS": "0", "GIT_ALLOW_PROTOCOL": "file",
    "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0",
    "GIT_NO_LAZY_FETCH": "1", "NO_COLOR": "1", **NETWORK_ENV,
}
FETCH = re.compile(r"^(Fetching|Fetched|Cloning|Cloned|Updating|Updated|Resolving|Resolved|"
                   r"Computing version for|Working copy of) ")
CSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")
FORBIDDEN = re.compile(r"✘|recorded an issue|known issue|expected issue|failed after|skipped|"
                       r"AX GAP|Some test targets reported failures|with 0 tests", re.I)
ZERO_MATCH = "No matching test cases were run"
ID_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\.\S+$")
LABEL_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
EVENT_RE = re.compile(r"^[\u0080-\U0010ffff] ")
VARIANT = re.compile(r"^[\u0080-\U0010ffff][\ufe0e\ufe0f]")


@dataclass(frozen=True)
class ArmSuite:
    """A declared Swift Testing suite and its exact log name."""

    id: str
    log_name: str
    exact: bool


@dataclass(frozen=True)
class Selector:
    """A literal test signature, its ordered cases and its capture ownership."""

    suite: str
    signature: str
    role: str
    labels: tuple = ()
    kinds: tuple = ()
    cases: tuple = ()
    stems: frozenset = frozenset()
    alias_of: tuple | None = None


@dataclass(frozen=True)
class Timeouts:
    """Bounded command and cleanup deadlines, in seconds."""

    build: float = 3600
    list: float = 300
    probe: float = 60
    selector: float = 600
    overrides: tuple = ()
    natural_exit: float = 5
    grace: float = 5
    poll: float = 0.25


@dataclass(frozen=True)
class Arm:
    """A registered one-selector-per-process native test arm."""

    name: str
    output: str
    suites: tuple
    selectors: tuple
    artifact: str | None
    empty_ax_stems: frozenset
    required_promoted_stems: frozenset
    required_products: tuple
    render_env: tuple
    timeouts: Timeouts
    schema: str
    mode: str


@dataclass(frozen=True)
class ExecResult:
    """The bounded result of one subprocess and its process hygiene."""

    exit: int
    timed_out: bool
    hygiene: dict
    captured: str | None


class ArmRefusal(ValueError):
    """An invalid invocation that must leave no file or process."""


class ArmInfrastructureError(ValueError):
    """An unobserved infrastructure condition; never a test-level failure."""


PAGE_SUITE = "FestivalUITests.AKDuoPageParityTests"
CONTROL_SUITE = "FestivalUITests.AKDuoControlParityTests"
PAGE_IDS = ("home-redirect", "songs", "song-detail", "song-band-leaderboard", "song-leaderboard",
            "player-history", "player-profile", "rivals", "all-rivals", "rival-detail", "rivalry",
            "statistics", "suggestions", "shop", "leaderboards", "full-rankings", "band-rankings",
            "player-bands", "bands", "band-detail", "compete", "settings", "licenses")


def _selector(suite, signature, *stems, **kwargs):
    """Construct a literal canonical selector with an immutable stem set."""
    return Selector(suite, signature, "canonical", stems=frozenset(stems), **kwargs)


MAC_ARM = Arm(
    "mac", "mac",
    (ArmSuite(PAGE_SUITE, "AKDuoPageParityTests", True),
     ArmSuite(CONTROL_SUITE, "AKDuoControlParityTests", True)),
    (
        _selector(PAGE_SUITE, "pairedPage(_:)", *PAGE_IDS, labels=("page",), kinds=("string",),
                  cases=tuple((page,) for page in PAGE_IDS)),
        Selector(PAGE_SUITE, "rivalDetailPairedPage()", "alias", stems=frozenset({"rival-detail"}),
                 alias_of=("pairedPage(_:)", "rival-detail")),
        _selector(CONTROL_SUITE, "compactSongCardsExposeChartStatusOrScoreMetadata(icons:)",
                  "songs-instrument-status-chips", "song-score-metadata", labels=("icons",), kinds=("bool",),
                  cases=(("true",), ("false",))),
        _selector(CONTROL_SUITE, "mountedSongsBackdropRemainsDecorative()", "artwork-background"),
        _selector(CONTROL_SUITE, "songsSortMountedOwnerAndNamedActions()", "songs-sort",
                  "songs-sort-changed-mode", "songs-sort-changed-direction", "songs-sort-applied"),
        _selector(CONTROL_SUITE, "songsFilterMountedOwnerAndNamedActions()", "songs-filter", "songs-filter-shop"),
        _selector(CONTROL_SUITE, "fixturePulsePathsOpenFromMountedSongDetail()", "chopt-paths"),
        _selector(CONTROL_SUITE, "profileSelectionMountedPickerAndFixtureResult()", "profile-selection"),
        _selector(CONTROL_SUITE, "notificationsMountedFixturePlayerRows()", "notifications"),
        _selector(CONTROL_SUITE, "firstRunMountedSongsGuide()", "first-run"),
        _selector(CONTROL_SUITE, "whatsNewMountedChangelog()", "whats-new"),
        _selector(CONTROL_SUITE, "privacyPolicyMountedFromSettings()", "privacy-policy"),
        _selector(CONTROL_SUITE, "feedbackBugMountedFromSettings()", "feedback-form"),
        _selector(CONTROL_SUITE, "globalSearchFixtureResultsAreMountedAndReachable()", "global-search"),
        _selector(CONTROL_SUITE, "serviceStatusTrue503AndExplicitRetry()", "service-status", "service-status-retry"),
        _selector(CONTROL_SUITE, "quickLinksRealMenuOrderAndLanding()", "quick-links"),
        _selector(CONTROL_SUITE, "appNavigationSidebarSelectionAndReachableOrder()", "app-navigation"),
        _selector(CONTROL_SUITE, "songsSectionIndexNativeQuickLinksEquivalent()", "songs-section-index-before",
                  "songs-section-index", "songs-section-index-levels"),
    ),
    r"^ak-paired-([a-z0-9-]+)\.(png|ax\.txt)$", frozenset({"artwork-background"}),
    frozenset(OWNERS.get(name, name) for name in LANDMARKS),
    ("FestivalUITests.xctest/Contents/MacOS/FestivalUITests",),
    ("FST_AK_RENDER_OUT", "FST_AK_AX_OUT"), Timeouts(overrides=(("pairedPage(_:)", 1200),)),
    "apple-parity-mac/selector-process/1", "one-selector-per-process",
)
ARM_COMMANDS = {"mac": MAC_ARM}


def _digest(data):
    """Hash bytes without normalizing their wire representation."""
    return hashlib.sha256(data).hexdigest()


def _json(data):
    """Encode canonical, stable receipt data."""
    return json.dumps(data, sort_keys=True, ensure_ascii=False, separators=(",", ":"))


def _load(path):
    """Read a JSON file without accepting duplicate keys."""
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"duplicate JSON key: {key}")
            result[key] = value
        return result
    return json.loads(path.read_text(), object_pairs_hook=unique)


def _write(path, value):
    """Write a JSON file exclusively without replacing an existing output."""
    with path.open("x") as stream:
        stream.write(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def _inside(path, parent):
    """Return whether a resolved path is inside another resolved path."""
    return path == parent or parent in path.parents


def _paths(folder, arm):
    """Return all reserved paths for an arm."""
    base = folder / arm.output
    return {key: Path(str(base) + suffix) for key, suffix in {
        "output": "", "json": ".json", "tmp": ".json.tmp", "log": ".log", "runs": ".runs",
        "stage": ".stage", "failed": ".failed", "build": ".build",
    }.items()}


def _is_link(path):
    """Report whether one archive component is a symlink; fail closed on any undecidable lookup."""
    try:
        return stat.S_ISLNK(os.lstat(path).st_mode)
    except (FileNotFoundError, NotADirectoryError):
        return False


def _archive_path(path, folder):
    """Reject an archive path or symlink whose resolved target escapes its folder."""
    path = Path(path)
    if not _inside(path.absolute(), folder):
        raise ValueError(f"archive path escapes folder: {path.name}")
    current = folder
    pending = list(path.relative_to(folder).parts)
    links = 0
    while pending:
        part = pending.pop(0)
        if part == "..":
            if current == folder:
                raise ValueError(f"archive path escapes folder: {path.name}")
            current = current.parent
        elif part != ".":
            candidate = current / part
            if _is_link(candidate):
                links += 1
                if links > 40:
                    raise ValueError(f"invalid archive path: {path.name}")
                target = Path(os.readlink(candidate))
                if target.is_absolute():
                    if not _inside(target, folder):
                        raise ValueError(f"archive path escapes folder: {path.name}")
                    pending = list(target.relative_to(folder).parts) + pending
                    current = folder
                else:
                    pending = list(target.parts) + pending
            else:
                current = candidate
    return path


def _archive_layout(folder, arm, *, legacy=False):
    """Check reserved paths and nested archive components before opening any of them."""
    folder = Path(folder).resolve()
    paths = _paths(folder, arm)
    for path in paths.values():
        if not legacy or path in (paths["output"], paths["json"], paths["log"]):
            _archive_path(path, folder)
    for key in ("runs", "output"):
        root = paths[key]
        if legacy and key == "runs":
            continue
        if not root.exists() or not root.is_dir():
            continue
        if legacy:
            for path in root.glob("ak-paired-*"):
                _archive_path(path, folder)
            continue
        for parent, dirs, files in os.walk(root, followlinks=False):
            for name in dirs + files:
                _archive_path(Path(parent) / name, folder)
    return paths


def _mac_archive(folder):
    """Detect Mac formats without following any escaping marker or receipt path."""
    folder = Path(folder).resolve()
    paths = _paths(folder, MAC_ARM)
    _archive_path(paths["json"], folder)
    data = json.loads(paths["json"].read_text())
    if not isinstance(data, dict):
        raise ValueError("invalid Mac receipt")
    markers = ("runs", "build", "stage", "failed")
    for key in markers:
        _archive_path(paths[key], folder)
    has_marker = any(paths[key].exists() for key in markers)
    if "schema" in data or has_marker:
        _archive_layout(folder, MAC_ARM)
        if set(data) == {"log", "files"}:
            raise ValueError("hybrid Mac receipt")
        return data, True
    if set(data) == {"log", "files"}:
        _archive_path(paths["log"], folder)
        if paths["log"].exists():
            return data, False
    raise ValueError("invalid Mac receipt")


def _legacy_archive(function):
    """Constrain the legacy glob and log without changing the moved receipt body."""
    @wraps(function)
    def checked(folder):
        folder = Path(folder).resolve()
        _archive_layout(folder, MAC_ARM, legacy=True)
        return function(folder)
    return checked


def _compare_duo_paths(folder, ids):
    """Confine only the Duo members that the unchanged comparison loop consumes."""
    for name in ids:
        stem = folder / "duo" / OWNERS.get(name, name)
        for suffix in (".log", ".frame", ".ax", ".png"):
            _archive_path(stem.with_suffix(suffix), folder)


def _compare_row_paths(folder, mac, duo):
    """Confine one comparison row's consumed paths, in first-use order, before the row opens any."""
    for path in (duo.with_suffix(".log"), duo.with_suffix(".frame"), duo.with_suffix(".ax"),
                 duo.with_suffix(".png"), mac.with_suffix(".png"), mac.with_suffix(".ax.txt")):
        _archive_path(path, folder)


def _totals(arm):
    """Compute arm counts from selectors, never from a hardcoded inventory."""
    canonical = [s for s in arm.selectors if s.role == "canonical"]
    stems = set().union(*(s.stems for s in canonical))
    return {"selectors": len(arm.selectors), "canonical": len(canonical),
            "alias": len(arm.selectors) - len(canonical),
            "cases": sum(max(1, len(s.cases)) for s in arm.selectors),
            "canonical_cases": sum(max(1, len(s.cases)) for s in canonical),
            "promoted_stems": len(stems), "promoted_files": 2 * len(stems)}


def render(s, case):
    """Render all case labels, preserving raw values and exact delimiters."""
    n = len(s.labels)
    values = []
    for label, kind, value in zip(s.labels, s.kinds, case):
        values.append(f'{label} → ' + (f'"{value}"' if kind == "string" else value))
    return (f"◇ Test case passing {n} argument{'' if n == 1 else 's'} "
            + ", ".join(values) + f" to {s.signature} started.")


def decompose(line, s):
    """Decompose exact case grammar, without searching for a suffix in a value."""
    n = len(s.labels)
    if not n:
        return None
    prefix = f"◇ Test case passing {n} argument{'' if n == 1 else 's'} "
    suffix = f" to {s.signature} started."
    if not line.startswith(prefix) or not line.endswith(suffix) or len(line) <= len(prefix) + len(suffix):
        return None
    body = line[len(prefix):-len(suffix)]
    values = []
    for i, (label, kind) in enumerate(zip(s.labels, s.kinds)):
        start = label + " → "
        if not body.startswith(start):
            return None
        body = body[len(start):]
        if i + 1 < n:
            delimiter = ", " + s.labels[i + 1] + " → "
            if delimiter not in body:
                return None
            value, body = body.split(delimiter, 1)
            body = s.labels[i + 1] + " → " + body
        else:
            value = body
        if kind == "string":
            if len(value) < 2 or value[0] != '"' or value[-1] != '"' or '"' in value[1:-1] or "\\" in value[1:-1]:
                return None
            value = value[1:-1]
        elif kind == "bool" and value not in ("true", "false"):
            return None
        elif kind == "raw" and not value:
            return None
        values.append(value)
    return tuple(values)


def validate_arm(arm):
    """Reject ambiguous, malformed or undeclared arm data before any I/O."""
    if not re.fullmatch(r"[a-z][a-z0-9-]*", arm.output):
        raise ValueError("invalid arm output")
    suites = {s.id for s in arm.suites}
    signatures = [s.signature for s in arm.selectors]
    if len(set(signatures)) != len(signatures) or len(suites) != len(arm.suites):
        raise ValueError("duplicate selector or suite")
    by_sig = {s.signature: s for s in arm.selectors}
    for s in arm.selectors:
        if s.suite not in suites or s.role not in {"canonical", "alias"}:
            raise ValueError(f"{s.signature}: undeclared suite or role")
        if (not s.cases) != (not s.labels) or len(s.kinds) != len(s.labels):
            raise ValueError(f"{s.signature}: labels and cases disagree")
        if len(set(s.labels)) != len(s.labels) or any(not LABEL_RE.fullmatch(l) for l in s.labels):
            raise ValueError(f"{s.signature}: invalid or duplicate label")
        if s.cases and len(s.cases) < 2:
            raise ValueError(f"{s.signature}: a parameterized selector needs two cases")
        if any(k not in {"string", "bool", "raw"} for k in s.kinds):
            raise ValueError(f"{s.signature}: invalid kind")
        seen = set()
        rendered = set()
        for case in s.cases:
            if len(case) != len(s.labels):
                raise ValueError(f"{s.signature}: case length")
            for kind, value in zip(s.kinds, case):
                if not isinstance(value, str) or "\r" in value or "\n" in value:
                    raise ValueError(f"{s.signature}: invalid value")
                if kind == "string" and ('"' in value or "\\" in value):
                    raise ValueError(f"{s.signature}: invalid string value")
                if kind == "bool" and value not in ("true", "false"):
                    raise ValueError(f"{s.signature}: invalid bool value")
                if kind == "raw" and not value:
                    raise ValueError(f"{s.signature}: empty raw value")
                if any(", " + label + " → " in value for label in s.labels):
                    raise ValueError(f"{s.signature}: case delimiter collision")
            line = render(s, case)
            if case in seen or line in rendered or decompose(line, s) != case:
                raise ValueError(f"{s.signature}: duplicate or non-round-tripping case")
            seen.add(case)
            rendered.add(line)
        if s.alias_of is not None:
            target = by_sig.get(s.alias_of[0])
            if (s.role != "alias" or target is None or target.role != "canonical"
                    or s.alias_of[1] not in target.stems or s.stems != frozenset({s.alias_of[1]})):
                raise ValueError(f"{s.signature}: invalid alias")
        elif s.role == "alias":
            raise ValueError(f"{s.signature}: alias target missing")
        if arm.artifact is None and (s.stems or arm.render_env):
            raise ValueError(f"{s.signature}: artifact-free arm has output")
    if arm.artifact is not None:
        re.compile(arm.artifact)
    canonical = set().union(*(s.stems for s in arm.selectors if s.role == "canonical"))
    if not (arm.empty_ax_stems | arm.required_promoted_stems) <= canonical:
        raise ValueError("undeclared empty or required stem")
    if any(sig not in by_sig for sig, _ in arm.timeouts.overrides):
        raise ValueError("timeout override names an undeclared selector")
    if arm.mode != "one-selector-per-process":
        raise ValueError("unsupported arm mode")


def mac_env(arm, *, out=None):
    """Scrub child environment and apply fixed offline network boundaries."""
    env = dict(os.environ)
    stripped = sorted(key for key in env if DROP_ENV.search(key) or key in {"FORCE_COLOR", "CLICOLOR_FORCE"})
    for key in stripped:
        del env[key]
    env.update(FIXED_ENV)
    if out is not None:
        for key in arm.render_env:
            env[key] = str(out)
    return env, stripped


def _profile(profile, folder, root):
    """Read a private, regular, approved UTF-8 sandbox profile without path transport."""
    if profile is None:
        raise ArmRefusal("isolation profile required")
    path = Path(profile)
    try:
        resolved = path.absolute().resolve()
    except RuntimeError as error:
        raise ArmRefusal("invalid isolation profile path") from error
    if _inside(resolved, root.resolve()) or _inside(resolved, folder.resolve()):
        raise ArmRefusal("isolation profile must be outside repository and folder")
    try:
        mode = path.lstat().st_mode
    except OSError as error:
        raise ArmRefusal("isolation profile is missing or unreadable") from error
    if not stat.S_ISREG(mode) or mode & (stat.S_IWGRP | stat.S_IWOTH):
        raise ArmRefusal("isolation profile must be a non-writable regular file, not a symlink")
    data = path.read_bytes()
    digest = _digest(data)
    if digest not in APPROVED_ISOLATION_SHA256:
        raise ArmRefusal("isolation profile is not approved")
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as error:
        raise ArmRefusal("isolation profile is not UTF-8") from error
    if len(data) > 65536 or any(c in text for c in ("\0", "\r", "\n")):
        raise ArmRefusal("isolation profile must be at most 64 KiB and have no NUL, CR or LF")
    return text, digest


def classify(argv):
    """Classify only declared command forms before any process is spawned."""
    if not argv:
        raise ValueError("empty command")
    executable = Path(argv[0]).name
    if executable == "swift" and len(argv) > 1:
        if argv[1] == "test":
            return "runtime"
        if argv[1] == "build" or argv[1] == "--version":
            return "compile"
    if executable == "git" or executable == "xcodebuild" or executable == "python3":
        return "compile"
    raise ValueError(f"unclassified command: {argv[0]}")


def _version(path, env, arm=None, api=None, folder=None, version=None):
    """Pin an explicit binary and its version, never an xcrun shim."""
    arm = arm or Arm("probe", "probe", (), (), None, frozenset(), frozenset(), (), (), Timeouts(),
                     "", "one-selector-per-process")
    if version is not None:
        pass
    elif Path(path).name in {"sandbox-exec", "ps"}:
        version = "-"
    else:
        result = _capture([path, "--version" if Path(path).name != "xcodebuild" else "-version"],
                          env, arm, api or _real_os(), folder or Path(tempfile.gettempdir()), 60)
        version = (result.captured or "").strip()
    real = str(Path(path).resolve())
    return {"path": path, "realpath": real, "sha256": _digest(Path(real).read_bytes()),
            "version": version}


def _ps(timeout):
    """Sample process identities without selecting by command or name."""
    result = subprocess.run([PS, "-axww", "-o", "pid=,ppid=,pgid=,uid=,stat=,lstart=,command="],
                            env={**os.environ, "LC_ALL": "C"}, stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=timeout, check=True)
    return _parse_ps(result.stdout)


def _parse_ps(text):
    """Parse fixed-width ps tokens and the command remainder."""
    rows = {}
    for line in text.splitlines():
        fields = line.strip().split(None, 10)
        if len(fields) != 11:
            continue
        try:
            pid, ppid, pgid, uid = (int(x) for x in fields[:4])
            start = datetime.strptime(" ".join(fields[5:10]), "%a %b %d %H:%M:%S %Y")
        except (ValueError, TypeError):
            continue
        rows[pid] = {"pid": pid, "ppid": ppid, "pgid": pgid, "uid": uid, "stat": fields[4],
                     "lstart": start, "command": fields[10]}
    return rows


def _snapshot(api, timeout):
    """Normalize real and seamed process snapshots without changing identities."""
    value = api.ps(timeout)
    if isinstance(value, str):
        return _parse_ps(value)
    if isinstance(value, list):
        value = {row["pid"]: row for row in value}
    rows = {}
    for pid, row in value.items():
        row = dict(row)
        row.setdefault("pid", int(pid))
        if isinstance(row.get("lstart"), str):
            row["lstart"] = datetime.strptime(row["lstart"], "%a %b %d %H:%M:%S %Y") if row["lstart"][:3] in {
                "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"} else datetime.fromisoformat(row["lstart"])
        rows[int(pid)] = row
    return rows


def _hygiene():
    """Create an empty hygiene record."""
    return {"reaped": [], "escaped": [], "survivors": [], "reap_timeout": False}


def _identity(row):
    """Return only kernel identity fields."""
    return row["pid"], row["uid"], row["lstart"]


def _record(row, profile):
    """Record identities and redact the exact profile text from process commands."""
    result = dict(row)
    result["lstart"] = result["lstart"].isoformat(sep=" ")
    if profile:
        result["command"] = result["command"].replace(profile, "<profile>")
    return result


def _lineage(rows, root, identities):
    """Grow known identities to a fixed point in one snapshot."""
    if root not in rows:
        raise ArmInfrastructureError("root vanished while unreaped")
    initial = rows[root]
    if initial["pgid"] != root:
        raise ArmInfrastructureError("root is not its process-group leader")
    identities.setdefault(root, _identity(initial))
    changed = True
    while changed:
        changed = False
        for pid, row in rows.items():
            if pid in identities and _identity(row) != identities[pid]:
                continue
            if row["pgid"] == root:
                parent = True
            else:
                parent = row["ppid"] in identities and row["ppid"] in rows
                if parent:
                    p = rows[row["ppid"]]
                    parent = _identity(p) == identities[row["ppid"]] and row["lstart"] >= p["lstart"]
            if parent and pid not in identities:
                identities[pid] = _identity(row)
                changed = True
    return {pid: rows[pid] for pid in identities if pid in rows and _identity(rows[pid]) == identities[pid]}


def _alive(rows, root):
    """Return alive lineage rows, excluding a zombie root."""
    return {pid: row for pid, row in rows.items() if row["stat"][:1] != "Z" and pid != root}


def _signal(os_api, pgid, sig, hygiene):
    """Send the sole permitted signal to the unreaped root process group."""
    if pgid in {os.getpid(), os.getppid()}:
        raise ArmInfrastructureError("process group is an ancestor")
    try:
        os_api.killpg(pgid, sig)
    except ProcessLookupError as error:
        if error.errno != errno.ESRCH:
            raise ArmInfrastructureError(f"killpg: {error}") from error
        hygiene["reaped"].append({"signal": "no members"})
    except OSError as error:
        raise ArmInfrastructureError(f"killpg: {error}") from error


def mac_exec(cmd, *, env, sink, timeout, arm, phase, _os=None, profile=None):
    """Run a classified command with bounded, group-only process hygiene."""
    api = _os or _real_os()
    root = Path(api.root).resolve()
    actual = classify(cmd)
    if phase != actual:
        raise ArmRefusal(f"command phase mismatch: {phase} != {actual}")
    profile_text = None
    if actual == "runtime":
        if not isinstance(profile, (str, bytes)):
            raise ArmRefusal("runtime requires approved isolation bytes")
        if isinstance(profile, str):
            try:
                profile = profile.encode("utf-8")
            except UnicodeEncodeError as error:
                raise ArmRefusal("profile is not UTF-8") from error
        if _digest(profile) not in APPROVED_ISOLATION_SHA256:
            raise ArmRefusal("runtime isolation profile is not approved")
        try:
            profile_text = profile.decode("utf-8")
        except UnicodeDecodeError as error:
            raise ArmRefusal("profile is not UTF-8") from error
        if len(profile) > 65536 or any(c in profile_text for c in ("\0", "\r", "\n")):
            raise ArmRefusal("invalid isolation profile text")
        cmd = [SANDBOX_EXEC, "-p", profile_text, *cmd]
    hygiene = _hygiene()
    identities = {}
    proc = None
    interrupted = False
    timed_out = False
    failures = []
    ancestors = {os.getpid(), os.getppid()}
    returncode = None
    deadline = api.monotonic() + timeout
    try:
        stdout, stderr = sink if isinstance(sink, tuple) else (sink, subprocess.STDOUT)
        proc = api.popen(cmd, cwd=root, env=env, stdin=subprocess.DEVNULL, stdout=stdout,
                         stderr=stderr, start_new_session=True)
        if proc.pid in {os.getpid(), os.getppid()}:
            raise ArmInfrastructureError("process target is an ancestor")
        while True:
            remaining = min(10, deadline - api.monotonic())
            if remaining <= 0:
                timed_out = True
                break
            rows = _snapshot(api, remaining)
            parent = os.getpid()
            seen = set()
            while parent in rows and parent not in seen:
                seen.add(parent)
                parent = rows[parent]["ppid"]
                ancestors.add(parent)
            known = _lineage(rows, proc.pid, identities)
            if proc.pid in ancestors:
                raise ArmInfrastructureError("process target is an ancestor")
            if proc.pid not in known or known[proc.pid]["stat"][:1] == "Z":
                break
            if _os is not None and getattr(proc, "returncode", None) is not None:
                break
            api.sleep(min(arm.timeouts.poll, remaining))
    except KeyboardInterrupt:
        interrupted = True
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        failures.append(str(error))
    finally:
        if proc is not None:
            def phase(seconds):
                limit = api.monotonic() + seconds
                rows = {}
                while True:
                    remaining = min(10, limit - api.monotonic())
                    if remaining <= 0:
                        return rows
                    try:
                        rows = _lineage(_snapshot(api, remaining), proc.pid, identities)
                    except (OSError, subprocess.SubprocessError, ValueError) as error:
                        failures.append(str(error))
                        return rows
                    if not _alive(rows, proc.pid):
                        return rows
                    api.sleep(min(arm.timeouts.poll, remaining))
            try:
                known = phase(arm.timeouts.natural_exit) if not (timed_out or failures or interrupted) else {}
                group = lambda rows: [row for row in _alive(rows, proc.pid).values() if row["pgid"] == proc.pid]
                if timed_out or failures or interrupted or group(known):
                    if group(known) or timed_out or failures or interrupted:
                        hygiene["reaped"] = [_record(row, profile_text) for row in _alive(known, proc.pid).values()]
                        if proc.pid not in ancestors and (not failures or not any("root vanished" in value for value in failures)):
                            _signal(api, proc.pid, signal.SIGTERM, hygiene)
                        known = phase(arm.timeouts.grace)
                if group(known) and proc.pid not in ancestors:
                    _signal(api, proc.pid, signal.SIGKILL, hygiene)
                    known = phase(arm.timeouts.grace)
                try:
                    known = _lineage(_snapshot(api, 10), proc.pid, identities)
                except (OSError, subprocess.SubprocessError, ValueError) as error:
                    failures.append(str(error))
                alive = _alive(known, proc.pid)
                hygiene["escaped"] = [_record(r, profile_text) for r in alive.values() if r["pgid"] != proc.pid]
                hygiene["survivors"] = [_record(r, profile_text) for r in alive.values() if r["pgid"] == proc.pid]
            except (OSError, subprocess.SubprocessError, ValueError) as error:
                failures.append(str(error))
            try:
                returncode = api.reap(proc, arm.timeouts.grace)
            except (subprocess.TimeoutExpired, TimeoutError):
                hygiene["reap_timeout"] = True
            except (OSError, subprocess.SubprocessError) as error:
                failures.append(str(error))
    if interrupted:
        raise KeyboardInterrupt
    if failures or hygiene["escaped"] or hygiene["survivors"] or hygiene["reap_timeout"] or timed_out:
        failure = ArmInfrastructureError(failures[0] if failures else "process timeout or leaked lineage")
        failure.hygiene, failure.timed_out = hygiene, timed_out
        raise failure
    if hygiene["reaped"] and not timed_out and not failures and not interrupted:
        failure = ArmInfrastructureError("process lineage required cleanup after normal exit")
        failure.hygiene, failure.timed_out = hygiene, timed_out
        raise failure
    captured = None
    stdout = sink[0] if isinstance(sink, tuple) else sink
    if hasattr(stdout, "seek") and not isinstance(getattr(stdout, "name", None), (str, bytes)):
        stdout.seek(0)
        data = stdout.read()
        captured = data.decode() if isinstance(data, bytes) else data
    if returncode is None and proc is not None:
        returncode = proc.returncode
    return ExecResult(returncode if returncode is not None else 1, timed_out, hygiene, captured)


def _real_os():
    """Expose only explicitly permitted OS primitives to the offline seam."""
    class RealOS:
        root = ROOT
        popen = staticmethod(subprocess.Popen)
        ps = staticmethod(_ps)
        killpg = staticmethod(os.killpg)
        reap = staticmethod(lambda proc, timeout: proc.wait(timeout=timeout))
        sleep = staticmethod(time.sleep)
        monotonic = staticmethod(time.monotonic)
    return RealOS()


def _capture(cmd, env, arm, api, folder, timeout):
    """Capture a compile probe in unnamed private storage."""
    with tempfile.TemporaryFile(dir=folder) as sink:
        result = mac_exec(cmd, env=env, sink=sink, timeout=timeout, arm=arm, _os=api, phase="compile")
    if result.exit:
        raise ArmInfrastructureError(f"probe exited {result.exit}: {cmd[0]}")
    return result


def _tree(path, exclude=()):
    """Return a sorted recursive file and link manifest."""
    result = []
    if not path.exists():
        return result
    def visit(p):
        rel = str(p.relative_to(path))
        mode = p.lstat().st_mode
        if stat.S_ISLNK(mode):
            result.append([rel, "L", oct(stat.S_IMODE(mode)), os.readlink(p)])
        elif stat.S_ISDIR(mode):
            result.append([rel, "D", oct(stat.S_IMODE(mode)), ""])
            for item in sorted(p.iterdir()):
                if item.name not in exclude or item.parent != path:
                    visit(item)
        elif stat.S_ISREG(mode):
            result.append([rel, "F", oct(stat.S_IMODE(mode)), p.read_bytes()])
        else:
            raise ArmInfrastructureError(f"unsupported filesystem entry: {rel}")
    for item in sorted(path.iterdir()):
        if item.name not in exclude:
            visit(item)
    return result


def _tree_sha(path, exclude=()):
    """Hash an entire recursive tree, including modes and symlink targets."""
    digest = hashlib.sha256()
    for fields in _tree(path, exclude):
        for field in fields:
            data = field if isinstance(field, bytes) else os.fsencode(field)
            digest.update(len(data).to_bytes(8, "big"))
            digest.update(data)
    return digest.hexdigest()


def _git_config(path, env, arm=None, api=None, folder=None):
    """Read explicit git config without includes or repository discovery."""
    if arm is None:
        arm = Arm("probe", "probe", (), (), None, frozenset(), frozenset(), (), (), Timeouts(),
                  "", "one-selector-per-process")
    result = _capture([GIT, "config", "--no-includes", "--file", str(path), "--list", "--null"],
                      env, arm, api or _real_os(), folder or Path(tempfile.gettempdir()), arm.timeouts.probe)
    entries = []
    for item in (result.captured or "").split("\0"):
        if not item:
            continue
        key, sep, value = item.partition("\n")
        if not sep:
            key, sep, value = item.partition("=")
        entries.append((key, value))
    return entries


def _seed_refusals(seed, folder, root):
    """Check private seed and output paths before locking or creating anything."""
    if seed is None:
        raise ArmRefusal("seed required")
    seed, folder = Path(seed).resolve(), Path(folder).resolve()
    if _inside(seed, root) or _inside(seed, folder) or _inside(folder, root):
        raise ArmRefusal("seed and folder must be private and outside the repository")
    ck = seed / "checkouts"
    mirrors = sorted((seed / "repositories").glob("FentonPlatform-*"))
    if (not (ck / "FentonPlatform").is_dir() or not (seed / "repositories").is_dir()
            or len(mirrors) != 1 or not mirrors[0].is_dir() or not (seed / "workspace-state.json").is_file()
            or any(item.name != "FentonPlatform" for item in ck.iterdir())):
        raise ArmRefusal("seed must contain only FentonPlatform checkout, one mirror and workspace-state")
    return seed, mirrors[0]


def _binary_state(path):
    """Re-hash a binary without spawning a second version probe."""
    real = str(Path(path).resolve())
    return {"path": path, "realpath": real, "sha256": _digest(Path(real).read_bytes())}


def _manifest_diff(before, after, prefix=""):
    """Name the first changed key in the in-memory manifests."""
    if isinstance(before, dict) and isinstance(after, dict):
        for key in sorted(set(before) | set(after)):
            if key not in before or key not in after:
                return prefix + key
            if before[key] != after[key]:
                return _manifest_diff(before[key], after[key], prefix + key + ".")
    if isinstance(before, list) and isinstance(after, list):
        for index, (left, right) in enumerate(zip(before, after)):
            if left != right:
                return prefix + str(index)
        if len(before) != len(after):
            return prefix + "length"
    return prefix.rstrip(".")


def _confine(scratch, ck, mirror):
    """Reject symlink escapes and disallowed repository entries before reads."""
    expected = {ck: "dir", ck / ".git": "dir", ck / ".git/config": "file",
                ck / ".git/objects": "dir", ck / ".git/objects/info": "dir",
                mirror: "dir", mirror / "config": "file", mirror / "objects": "dir",
                mirror / "objects/info": "dir", scratch / "workspace-state.json": "file"}
    alternate = ck / ".git/objects/info/alternates"
    if alternate.exists() or alternate.is_symlink():
        expected[alternate] = "file"
    for path, kind in expected.items():
        mode = path.lstat().st_mode
        if (kind == "dir" and not stat.S_ISDIR(mode)) or (kind == "file" and not stat.S_ISREG(mode)):
            raise ArmInfrastructureError(f"seed: invalid entry {path.relative_to(scratch)}")
    for path in [scratch / "checkouts", scratch / "repositories", scratch / "workspace-state.json"]:
        if path.is_symlink() or not path.exists():
            raise ArmInfrastructureError(f"seed: invalid top-level entry {path.name}")
        if path.is_dir():
            for parent, dirs, files in os.walk(path, followlinks=False):
                for name in dirs + files:
                    item = Path(parent) / name
                    if item.name == "http-alternates" or (item == mirror / "objects/info/alternates" and os.path.lexists(item)):
                        raise ArmInfrastructureError(f"seed: forbidden alternates {item.relative_to(scratch)}")
                    if item.is_symlink() and not _inside(item.resolve(strict=True), scratch.resolve()):
                        raise ArmInfrastructureError(f"seed: escaping symlink {item.relative_to(scratch)}")


def _local_seed_path(value, suffix):
    """Recognize a local Git path with the exact mirror suffix, never a URL or SCP origin."""
    return (isinstance(value, str) and bool(value) and not re.match(r"^[^/]+:", value)
            and value.endswith(suffix))


def prepare_seed(seed, scratch, *, env, arm, _os=None):
    """Copy, confine and re-link the only three supported SwiftPM seed entries."""
    api = _os or _real_os()
    root = Path(api.root).resolve()
    folder = scratch.parent.parent if scratch.parent.name.endswith(".build") else scratch.parent
    seed, mirror_source = _seed_refusals(seed, folder, root)
    result = {"probes": [], "revision": None, "ignored_entries": 0, "rewrites": {}, "binaries": {}}
    try:
        resolved = _load(root / "apple/Package.resolved")
        pins = resolved["pins"]
        dependency = next(p for p in pins if p["identity"] == "fentonplatform")
        location, revision = dependency["location"], dependency["state"]["revision"]
        result["revision"] = revision
        result["ignored_entries"] = len(list(seed.iterdir())) - 3
        for src, dst in (
            (seed / "checkouts/FentonPlatform", scratch / "checkouts/FentonPlatform"),
            (mirror_source, scratch / "repositories" / mirror_source.name),
            (seed / "workspace-state.json", scratch / "workspace-state.json"),
        ):
            dst.parent.mkdir(parents=True, exist_ok=True)
            if src.is_dir():
                shutil.copytree(src, dst, symlinks=True)
            else:
                shutil.copy2(src, dst, follow_symlinks=False)
        ck = scratch / "checkouts/FentonPlatform"
        mirror = scratch / "repositories" / mirror_source.name
        _confine(scratch, ck, mirror)
        core = {"core." + key for key in ("repositoryformatversion", "filemode", "bare", "logallrefupdates",
                "ignorecase", "precomposeunicode", "symlinks", "longpaths", "fsmonitor")}
        for config, is_mirror in ((ck / ".git/config", False), (mirror / "config", True)):
            pairs = _git_config(config, env, arm, api, scratch.parent)
            result["probes"].append({"argv": [GIT, "config", "--no-includes", "--file",
                str(config.relative_to(scratch)), "--list", "--null"], "exit": 0, "output": "<redacted>"})
            keys = [k for k, _ in pairs]
            if len(keys) != len(set(keys)):
                raise ArmInfrastructureError("seed: duplicate config key")
            allowed = core | {"remote.origin.url", "remote.origin.fetch"}
            allowed |= {"remote.origin.tagopt", "remote.origin.mirror"} if is_mirror else set()
            if any(k not in allowed and (is_mirror or not re.fullmatch(r"branch\..+\.(remote|merge)", k)) for k in keys):
                raise ArmInfrastructureError("seed: disallowed git config key")
            values = dict(pairs)
            if values.get("core.fsmonitor", "false") != "false" or values.get("core.bare") != str(is_mirror).lower():
                raise ArmInfrastructureError("seed: wrong bare or fsmonitor")
            origin = values.get("remote.origin.url")
            if is_mirror and origin != location:
                raise ArmInfrastructureError("seed: mirror origin differs")
            if not is_mirror and origin != location and not _local_seed_path(origin, "/repositories/" + mirror.name):
                raise ArmInfrastructureError("seed: checkout origin differs")
            if is_mirror and keys.count("remote.origin.url") != 1:
                raise ArmInfrastructureError("seed: mirror origin must occur once")
            if not is_mirror and keys.count("remote.origin.url") != 1:
                raise ArmInfrastructureError("seed: checkout origin must occur once")
        alt = ck / ".git/objects/info/alternates"
        if alt.exists():
            lines = alt.read_text().splitlines()
            if len(lines) != 1 or not _local_seed_path(lines[0], "/repositories/" + mirror.name + "/objects"):
                raise ArmInfrastructureError("seed: invalid alternates")
            target = str(mirror.resolve() / "objects")
            tmp = alt.with_name("alternates.tmp-" + uuid.uuid4().hex)
            with tmp.open("x") as stream:
                stream.write(target + "\n")
            os.replace(tmp, alt)
            result["rewrites"]["alternates"] = "repositories/" + mirror.name + "/objects"
        origin = dict(_git_config(ck / ".git/config", env, arm, api, scratch.parent)).get("remote.origin.url")
        if origin != location:
            cmd = [GIT, "config", "--file", str(ck / ".git/config"), "remote.origin.url", str(mirror.resolve())]
            value = _capture(cmd, env, arm, api, scratch.parent, arm.timeouts.probe)
            result["probes"].append({"argv": [str(Path(v).relative_to(scratch)) if v.startswith(str(scratch))
                                              else v for v in cmd], "exit": value.exit, "output": value.captured or ""})
            result["rewrites"]["origin"] = "repositories/" + mirror.name
        _confine(scratch, ck, mirror)
        commands = [
            [GIT, "--git-dir", str(ck / ".git"), "--work-tree", str(ck), "rev-parse", "--absolute-git-dir"],
            [GIT, "--git-dir", str(ck / ".git"), "--work-tree", str(ck), "rev-parse", "HEAD"],
            [GIT, "--git-dir", str(ck / ".git"), "--work-tree", str(ck), "cat-file", "-e", revision + "^{tree}"],
            [GIT, "--git-dir", str(ck / ".git"), "--work-tree", str(ck), "status", "--porcelain=v1", "-uall"],
            [GIT, "--git-dir", str(mirror), "cat-file", "-e", revision + "^{commit}"],
            [GIT, "--git-dir", str(mirror), "fsck", "--full", "--no-reflogs", "--no-dangling", revision],
        ]
        for index, cmd in enumerate(commands):
            value = _capture(cmd, env, arm, api, scratch.parent, arm.timeouts.probe)
            output = value.captured or ""
            result["probes"].append({"argv": [str(Path(v).relative_to(scratch)) if v.startswith(str(scratch))
                                               else v for v in cmd], "exit": value.exit, "output": output})
            if (index == 0 and output.strip() != str((ck / ".git").resolve())) or (index == 1 and output.strip() != revision) or (index == 3 and output.strip()):
                raise ArmInfrastructureError("seed: git probe mismatch")
        workspace = _load(scratch / "workspace-state.json")
        if workspace.get("version") != 7 or len(workspace.get("object", {}).get("dependencies", [])) != 1:
            raise ArmInfrastructureError("seed: invalid workspace state")
        dep = workspace["object"]["dependencies"][0]
        if (dep.get("packageRef", {}).get("identity") != "fentonplatform" or dep.get("packageRef", {}).get("kind") != "remoteSourceControl"
                or dep.get("packageRef", {}).get("location") != location or dep.get("state", {}).get("name") != "sourceControlCheckout"
                or dep.get("state", {}).get("checkoutState", {}).get("revision") != revision
                or dep.get("subpath") != "FentonPlatform"
                or workspace["object"].get("artifacts") != [] or workspace["object"].get("prebuilts") != []):
            raise ArmInfrastructureError("seed: dependency mismatch")
        result["dependency_tree_sha256"] = _tree_sha(ck, (".git",))
        result["binaries"] = {"git": _version(GIT, env, arm, api, scratch.parent)}
        return result
    except (OSError, ValueError, KeyError, StopIteration, RuntimeError, subprocess.SubprocessError) as error:
        failure = ArmInfrastructureError(f"seed: {error}")
        failure.seed_probes = result
        raise failure from error


def input_manifest(root, scratch, env, _os):
    """Hash tracked, untracked and ignored Apple inputs plus product and interpreter pins."""
    root = Path(root)
    api = _os or _real_os()
    arm = Arm("probe", "probe", (), (), None, frozenset(), frozenset(), (), (), Timeouts(),
              "", "one-selector-per-process")
    def probe(cmd):
        return _capture(cmd, env, arm, api, scratch.parent, arm.timeouts.probe).captured or ""
    def entry(path):
        mode = path.lstat().st_mode
        name = str(path.relative_to(root))
        if stat.S_ISLNK(mode):
            return [name, "link", path.lstat().st_size, os.readlink(path)]
        if stat.S_ISDIR(mode):
            return [name, "dir", 0, ""]
        if stat.S_ISREG(mode):
            return [name, "file", path.stat().st_size, _digest(path.read_bytes())]
        return [name, "other", path.lstat().st_size, ""]
    apple = []
    for parent, dirs, files in os.walk(root / "apple", followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in {".build", "DerivedData"})
        for name in sorted(dirs + files):
            if name == "default.profraw":
                continue
            apple.append(entry(Path(parent) / name))
    apple.sort()
    files = [root / "tools/mock_service.py", root / "tools/apple_parity.py", root / "contracts/product.json"]
    fixtures = sorted((root / "contracts/fixtures").glob("**/*"))
    if not any(p.is_file() for p in fixtures):
        raise ArmInfrastructureError("manifest: fixtures are empty")
    files.extend(fixtures)
    executable = shutil.which("python3", path=env.get("PATH", ""))
    if not executable:
        raise ArmInfrastructureError("manifest: python3 missing")
    interpreter = _version(executable, env, arm, api, scratch.parent)
    checkout = scratch / "checkouts/FentonPlatform"
    git = [GIT, "--git-dir", str(checkout / ".git"), "--work-tree", str(checkout)]
    return {"apple": apple, "git": {"HEAD": probe([GIT, "rev-parse", "HEAD"]).strip(),
            "status": probe([GIT, "status", "--porcelain=v1", "-uall", "--", "apple", "contracts",
                             "tools/mock_service.py", "tools/apple_parity.py"])},
            "files": [entry(p) for p in files], "interpreter": interpreter,
            "seed": {"dependency_tree_sha256": _tree_sha(checkout, (".git",)),
                     "HEAD": probe(git + ["rev-parse", "HEAD"]).strip()}}


def product_pin(bin_dir, arm):
    """Hash every product entry and require real executable test products."""
    bin_dir = Path(bin_dir)
    entries = sum(len(dirs) + len(files) for _, dirs, files in os.walk(bin_dir, followlinks=False))
    if not entries:
        raise ArmInfrastructureError("empty product tree")
    required = {}
    for name in arm.required_products:
        file = bin_dir / name
        if not file.is_file() or file.is_symlink() or not file.stat().st_mode & 0o111:
            raise ArmInfrastructureError(f"missing executable product: {name}")
        required[name] = _digest(file.read_bytes())
    for path in bin_dir.glob("*.xctest"):
        executable = path / "Contents/MacOS" / path.stem
        if not executable.is_file() or executable.is_symlink() or not executable.stat().st_mode & 0o111:
            raise ArmInfrastructureError(f"xctest lacks executable: {path.name}")
    return {"tree_sha256": _tree_sha(bin_dir), "entries": entries, "required": required}


def discover_selectors(list_text, arm):
    """Discover exact Swift Testing IDs and build one fixed-boundary filter per selector."""
    if "\x1b" in list_text or VARIANT.search(list_text):
        raise ArmInfrastructureError("ESC or unobserved event variant in list")
    if ZERO_MATCH in list_text:
        raise ArmInfrastructureError(ZERO_MATCH)
    lines = [line for line in list_text.splitlines() if line]
    if any(not ID_RE.fullmatch(line) for line in lines) or len(lines) != len(set(lines)):
        raise ArmInfrastructureError("invalid or duplicate test ID")
    found = {}
    for suite in arm.suites:
        suite_lines = [line for line in lines if line.startswith(suite.id + "/")]
        expected = [suite.id + "/" + s.signature for s in arm.selectors if s.suite == suite.id]
        if suite.exact and set(suite_lines) != set(expected):
            raise ArmInfrastructureError(f"exact suite inventory differs: {suite.id}")
        for s in arm.selectors:
            if s.suite != suite.id:
                continue
            ident = suite.id + "/" + s.signature
            if lines.count(ident) != 1:
                raise ArmInfrastructureError(f"missing or duplicate selector: {ident}")
            pattern = "^" + re.escape(ident) + "(?:/|$)"
            if (pattern[1:-7] != re.escape(ident) or pattern.count("|") != 1
                    or len([line for line in lines if re.search(pattern, line)]) != 1):
                raise ArmInfrastructureError(f"ambiguous filter: {ident}")
            found[s.signature] = (ident, pattern)
    return found


def _fetch(text):
    """Scan every physical line, stripping CSI only for fetch classification."""
    return any(FETCH.match(CSI.sub("", line).lstrip()) for line in re.split(r"[\r\n]", text))


def _event(line):
    """Return whether a line belongs to the observed event grammar."""
    return bool(EVENT_RE.match(line))


def grade_selector_log(text, selector, arm, *, exit):
    """Grade exact event order and per-label cases, with infrastructure precedence."""
    if "\x1b" in text or any(VARIANT.match(line) for line in text.splitlines()):
        raise ArmInfrastructureError("ESC or unobserved event variant in selector log")
    if _fetch(text):
        raise ArmInfrastructureError("fetch in selector log")
    if ZERO_MATCH in text:
        raise ArmInfrastructureError(ZERO_MATCH)
    lines = text.splitlines()
    starts = [i for i, line in enumerate(lines) if line == "◇ Test run started."]
    versions = [i for i, line in enumerate(lines) if line.startswith("↳ Testing Library Version:")]
    event_lines = [line for line in lines if _event(line)]
    if (len(starts) != 1 or len(versions) != 1 or starts[0] >= versions[0]
            or event_lines[:2] != ["◇ Test run started.", "↳ Testing Library Version: 2503"]):
        raise ArmInfrastructureError("missing, duplicated or misplaced run start/version")
    if lines[versions[0]] != "↳ Testing Library Version: 2503":
        raise ArmInfrastructureError("wrong testing library version")
    suite = next(s for s in arm.suites if s.id == selector.suite)
    events = [line for line in lines if _event(line)]
    n = len(selector.cases)
    expected = [("run", "◇ Test run started."), ("run", "↳ Testing Library Version: 2503"),
                ("run", "↳ Target Platform: "), ("suite", f"◇ Suite {suite.log_name} started."),
                ("function", f"◇ Test {selector.signature} started.")]
    expected.extend(("case", render(selector, case)) for case in selector.cases)
    expected.extend([("function", f"✔ Test {selector.signature} " +
                     (f"with {n} test cases " if n else "") + "passed after "),
                     ("suite", f"✔ Suite {suite.log_name} passed after "),
                     ("run", "✔ Test run with 1 test in 1 suite passed after ")])
    failures = []
    if exit:
        failures.append(f"selector exited {exit}")
    if FORBIDDEN.search(text):
        failures.append("forbidden test output")
    target = ""
    for index, (kind, line) in enumerate(expected):
        got = events[index] if index < len(events) else "<missing>"
        if index == 2:
            matched = got.startswith(line) and len(got) > len(line)
            if matched:
                target = got[len(line):]
        elif index in (len(expected) - 3, len(expected) - 2, len(expected) - 1):
            matched = bool(re.fullmatch(re.escape(line) + r"[0-9]+(?:\.[0-9]+)? seconds\.", got))
        else:
            matched = got == line
        if not matched:
            failures.append(f"event {index + 1}: expected {kind}, got {got}")
    for extra in events[len(expected):]:
        failures.append(f"event {len(expected) + 1}: expected <end>, got {extra}")
    cases_seen = []
    for line in events:
        if line.startswith("◇ Test case passing "):
            parsed = decompose(line, selector)
            cases_seen.append(list(parsed) if parsed is not None else None)
    if cases_seen != [list(c) for c in selector.cases]:
        failures.append("case labels or order differ")
    return {"events": {"run": 4, "suite": 2, "function": 2, "case": n},
            "target_platform": target, "cases_seen": cases_seen, "failures": failures}


def grade_artifacts(directory, selector, arm):
    """Grade exact regular capture pairs and empty decorative AX."""
    directory = Path(directory)
    if not directory.is_dir() or directory.is_symlink():
        return {"files": {}, "failures": ["missing or symlinked run directory"]}
    files = {}
    failures = []
    if arm.artifact is None:
        return {"files": {}, "failures": ["artifact-free run directory is not empty"] if list(directory.iterdir()) else []}
    pairs = {}
    for path in sorted(directory.iterdir()):
        match = re.fullmatch(arm.artifact, path.name)
        if not match or path.is_symlink() or not path.is_file():
            failures.append(f"invalid artifact: {path.name}")
            continue
        stem, ext = match.groups()
        pairs.setdefault(stem, set()).add(ext)
        data = path.read_bytes()
        files[path.name] = _digest(data)
        if ext == "png":
            if (len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR"
                    or not int.from_bytes(data[16:20], "big") or not int.from_bytes(data[20:24], "big")):
                failures.append(f"invalid PNG: {path.name}")
        elif stem in arm.empty_ax_stems:
            if data:
                failures.append(f"decorative AX is not empty: {path.name}")
        else:
            try:
                if not data or not data.decode("utf-8"):
                    failures.append(f"empty AX: {path.name}")
            except UnicodeDecodeError:
                failures.append(f"invalid UTF-8 AX: {path.name}")
    if set(pairs) != selector.stems or any(ext != {"png", "ax.txt"} for ext in pairs.values()):
        failures.append("capture stems or pairs differ")
    return {"files": files, "failures": failures}


def _flags(build):
    """Return the fixed flags shared by compilation, listing and each selector."""
    return ["--package-path", "apple", "--scratch-path", str(build / "scratch"), "--cache-path",
            str(build / "cache"), "--config-path", str(build / "config"), "--security-path",
            str(build / "security"), "--disable-dependency-cache", "--disable-automatic-resolution"]


def _commands(arm, build, discovered=None):
    """Compute exact argv and selectors without a moving process or optional flags."""
    flags = _flags(build)
    selectors = {}
    if discovered is not None:
        for s in arm.selectors:
            selectors[s.signature] = [SWIFT, "test", *flags, "--skip-build", "--disable-xctest",
                                      "--enable-swift-testing", "--no-parallel", "--filter",
                                      discovered[s.signature][1]]
    return {"toolchain": [[SWIFT, "--version"], [XCODEBUILD, "-version"]],
            "build": [SWIFT, "build", *flags, "--build-tests", "--jobs", "4"],
            "list": [SWIFT, "test", "list", *flags, "--skip-build", "--disable-xctest",
                     "--enable-swift-testing"], "selectors": selectors}


def _argv(cmd, build, profile=False):
    """Record build-relative argv and redact a verified profile payload."""
    output = []
    for i, arg in enumerate(cmd):
        if profile and i == 2 and cmd[0] == SANDBOX_EXEC:
            output.append("<profile>")
        elif isinstance(arg, str) and arg.startswith(str(build) + "/"):
            output.append(str(Path(arg).relative_to(build)))
        else:
            output.append(arg)
    return output


def _timeout(arm, selector):
    """Apply the only declared timeout override."""
    return dict(arm.timeouts.overrides).get(selector.signature, arm.timeouts.selector)


def _check_manifest(before, after):
    """Abort with the first changed manifest key."""
    if _digest(_json(before).encode()) != _digest(_json(after).encode()):
        key = _manifest_diff(before, after)
        raise ArmInfrastructureError(f"manifest changed: {key}")


def _recheck_binaries(binaries):
    """Re-hash initial binary pins without spawning version probes again."""
    for name, pin in binaries.items():
        state = _binary_state(pin["path"])
        if any(state[key] != pin[key] for key in state):
            raise ArmInfrastructureError(f"manifest changed: binaries.{name}")
    return binaries


def _run_name(index, selector):
    """Return the exact run inventory name."""
    suite = selector.suite.rsplit(".", 1)[-1]
    return f"{index:02d}-{suite}.{selector.signature.split('(', 1)[0]}"


def _inventory(arm):
    """Return the exact base inventory plus each selector log and directory."""
    names = {"toolchain.txt", "seed.json", "manifest-0.json", "build.log", "pin.json", "list.log", "runs.json"}
    for index, selector in enumerate(arm.selectors, 1):
        name = _run_name(index, selector)
        names.update((name + ".log", name))
    return names


def _precheck(folder, arm, seed, profile, root):
    """Refuse all invalid paths and existing arm paths before locking or writing."""
    validate_arm(arm)
    folder = Path(folder).resolve()
    if not folder.is_dir() or _inside(folder, root.resolve()):
        raise ArmRefusal("folder must exist outside the repository")
    paths = _paths(folder, arm)
    seed, _ = _seed_refusals(seed, folder, root)
    _profile(profile, folder, root)
    if any(p.exists() or p.is_symlink() for p in paths.values()):
        raise ArmRefusal("arm output already exists")
    return folder, paths, seed


def _record_runs(path, records):
    """Replace only runs.json using an exclusive temporary file."""
    tmp = path.with_name("runs.json.tmp")
    with tmp.open("x") as stream:
        stream.write(json.dumps(records, indent=2, ensure_ascii=False) + "\n")
    os.replace(tmp, path)


def _quarantine(paths, state, failure):
    """Move all arm state to exactly one failed directory and retain failure data."""
    failed = paths["failed"]
    failed.mkdir(exist_ok=False)
    for source, name in ((paths["stage"] / "runs", "runs"), (paths["runs"], "runs"),
                         (paths["stage"] / "promoted", "promoted"), (paths["output"], "promoted")):
        if source.exists() and not (failed / name).exists():
            shutil.move(str(source), str(failed / name))
    for path in (paths["json"], paths["tmp"], paths["stage"] / "runs/runs.json.tmp"):
        if path.exists():
            path.unlink()
    if paths["stage"].exists():
        paths["stage"].rmdir()
    runs = failed / "runs"
    runs.mkdir(exist_ok=True)
    if (runs / "runs.json.tmp").exists():
        (runs / "runs.json.tmp").unlink()
    if not (runs / "runs.json").exists():
        _record_runs(runs / "runs.json", state["selectors"])
    if "seed_probes" in state:
        failure["seed_probes"] = state["seed_probes"]
    failure["completed"] = len(state["selectors"])
    with (runs / "failure.json").open("x") as stream:
        stream.write(json.dumps(failure, indent=2, ensure_ascii=False) + "\n")


def _alias_records(arm, runs):
    """Compute alias comparisons without making byte-equality a gate."""
    aliases = []
    canonical = {s.signature: s for s in arm.selectors if s.role == "canonical"}
    for index, s in enumerate(arm.selectors, 1):
        if s.role != "alias":
            continue
        source = canonical[s.alias_of[0]]
        source_index = arm.selectors.index(source) + 1
        stem = s.alias_of[1]
        names = [f"ak-paired-{stem}.png", f"ak-paired-{stem}.ax.txt"]
        if arm.artifact:
            def matching(directory):
                return [next((p for p in directory.iterdir() if re.fullmatch(arm.artifact, p.name)
                              and re.fullmatch(arm.artifact, p.name).group(1) == stem
                              and re.fullmatch(arm.artifact, p.name).group(2) == ext), None)
                        for ext in ("png", "ax.txt")]
            a = matching(runs / _run_name(index, s))
            b = matching(runs / _run_name(source_index, source))
        else:
            a = b = [None, None]
        values = [(_digest(p.read_bytes()) if p is not None and p.is_file() else None) for p in a + b]
        aliases.append({"signature": s.signature, "of": s.alias_of[0], "stem": stem, "passed": True,
                        "compare": {"png_equal": a[0] is not None and b[0] is not None and values[0] == values[2],
                                    "ax_equal": a[1] is not None and b[1] is not None and values[1] == values[3],
                                    "canonical": {"png": values[2], "ax": values[3]},
                                    "alias": {"png": values[0], "ax": values[1]}}})
    return aliases


def run_arm(folder, arm, *, seed, isolation_profile, _os=None):
    """Run one isolated process per selector, promote only complete passing arms."""
    api = _os or _real_os()
    root = Path(api.root).resolve()
    try:
        folder, paths, seed = _precheck(folder, arm, seed, isolation_profile, root)
    except ArmRefusal:
        return 2
    profile, profile_sha = _profile(isolation_profile, folder, root)
    env, stripped = mac_env(arm)
    state = {"selectors": []}
    phase, index, selector_name = "lock", None, None
    failure = {"phase": phase, "index": index, "selector": selector_name, "exit": 1, "timed_out": False,
               "class": "infrastructure", "reason": "", "completed": False, "build_removed": False,
               "hygiene": _hygiene()}
    build = paths["build"]
    lock = ios_sim.build_lock()
    def quarantine():
        """Quarantine while the arm lock is held, reporting any quarantine failure."""
        try:
            _quarantine(paths, state, failure)
        except (OSError, ValueError) as error:
            print(f"quarantine failed: {error}", file=sys.stderr)
            return False
        return True
    def has_state():
        """Return whether a failure has arm state to quarantine."""
        return any(paths[key].exists() or paths[key].is_symlink()
                   for key in ("stage", "runs", "output", "json", "tmp")) or build.exists()
    with ExitStack() as stack:
        try:
            stack.enter_context(lock)
            if any(p.exists() or p.is_symlink() for p in paths.values()):
                raise ArmRefusal("arm output already exists")
            paths["stage"].mkdir(exist_ok=False)
            runs = paths["stage"] / "runs"
            runs.mkdir(exist_ok=False)
            _record_runs(runs / "runs.json", [])
            build.mkdir(exist_ok=False)
            for name in ("scratch", "cache", "config", "security"):
                (build / name).mkdir(exist_ok=False)
            commands = _commands(arm, build)
            phase = "toolchain"
            versions = {}
            with (runs / "toolchain.txt").open("x") as sink:
                for cmd in commands["toolchain"]:
                    result = _capture(cmd, env, arm, api, paths["stage"], arm.timeouts.probe)
                    sink.write(result.captured or "")
                    if result.exit:
                        raise ArmInfrastructureError("toolchain probe failed")
                    versions[Path(cmd[0]).name] = (result.captured or "").strip()
            phase = "seed"
            try:
                seed_record = prepare_seed(seed, build / "scratch", env=env, arm=arm, _os=api)
            except ArmInfrastructureError as error:
                state["seed_probes"] = getattr(error, "seed_probes", {"error": str(error)})
                raise
            binaries = {"git": seed_record["binaries"]["git"],
                        "swift": _version(SWIFT, env, arm, api, paths["stage"], versions["swift"]),
                        "xcodebuild": _version(XCODEBUILD, env, arm, api, paths["stage"], versions["xcodebuild"]),
                        "sandbox-exec": _version(SANDBOX_EXEC, env, arm, api, paths["stage"]),
                        "ps": _version(PS, env, arm, api, paths["stage"])}
            seed_record["binaries"] = {"git": binaries["git"]}
            _write(runs / "seed.json", seed_record)
            phase = "manifest"
            manifest = input_manifest(root, build / "scratch", env, api)
            manifest["binaries"] = binaries
            _write(runs / "manifest-0.json", manifest)
            manifest_digest = _digest((runs / "manifest-0.json").read_bytes())
            phase = "build"
            with (runs / "build.log").open("x") as sink:
                result = mac_exec(commands["build"], env=env, sink=sink, timeout=arm.timeouts.build, arm=arm, _os=api, phase="compile")
            if result.exit or _fetch((runs / "build.log").read_text()):
                raise ArmInfrastructureError("build failed or fetched")
            link = build / "scratch/debug"
            if not link.is_symlink() or os.readlink(link) != "out/Products/Debug":
                raise ArmInfrastructureError("wrong debug symlink")
            manifest1 = input_manifest(root, build / "scratch", env, api)
            manifest1["binaries"] = _recheck_binaries(binaries)
            _check_manifest(manifest, manifest1)
            pin = {"bin_subpath": "out/Products/Debug", "products": product_pin(build / "scratch/out/Products/Debug", arm),
                   "toolchain_sha256": _digest((runs / "toolchain.txt").read_bytes()), "testing_library": "2503",
                   "seed": {k: seed_record[k] for k in ("revision", "dependency_tree_sha256")},
                   "manifest_sha256": manifest_digest, "developer_dir": DEVELOPER_DIR, "binaries": binaries,
                   "isolation": {"profile_sha256": profile_sha}}
            _write(runs / "pin.json", pin)
            phase = "list"
            with (runs / "list.log").open("x") as sink:
                result = mac_exec(commands["list"], env=env, sink=sink, timeout=arm.timeouts.list, arm=arm,
                                  _os=api, phase="runtime", profile=profile)
            list_text = (runs / "list.log").read_text()
            if result.exit or _fetch(list_text):
                raise ArmInfrastructureError("list failed or fetched")
            discovered = discover_selectors(list_text, arm)
            commands = _commands(arm, build, discovered)
            for index, selector in enumerate(arm.selectors, 1):
                selector_name = selector.signature
                phase = "selector"
                name = _run_name(index, selector)
                directory = runs / name
                directory.mkdir(exist_ok=False)
                selector_env, _ = mac_env(arm, out=directory)
                cmd = commands["selectors"][selector.signature]
                with (runs / (name + ".log")).open("x") as sink:
                    result = mac_exec(cmd, env=selector_env, sink=sink, timeout=_timeout(arm, selector), arm=arm,
                                      _os=api, phase="runtime", profile=profile)
                log = (runs / (name + ".log")).read_text()
                grade = grade_selector_log(log, selector, arm, exit=result.exit)
                artifacts = grade_artifacts(directory, selector, arm)
                failures = grade["failures"] + artifacts["failures"]
                if failures and failure["class"] != "test":
                    failure.update({"class": "test", "reason": failures[0], "index": index, "selector": selector.signature})
                record = {"index": index, "suite": selector.suite, "signature": selector.signature, "role": selector.role,
                          "discovered_id": discovered[selector.signature][0], "filter": discovered[selector.signature][1],
                          "argv": _argv([SANDBOX_EXEC, "-p", "<profile>", *cmd], build, True),
                          "exit": result.exit, "timed_out": result.timed_out,
                          "events": grade["events"], "target_platform": grade["target_platform"],
                          "cases_seen": grade["cases_seen"], "log_sha256": _digest(log.encode()),
                          "files": artifacts["files"], "manifest_sha256": manifest_digest,
                          "pin_ok": True, "hygiene": result.hygiene, "failures": failures}
                state["selectors"].append(record)
                _record_runs(runs / "runs.json", state["selectors"])
                if failures:
                    failure["hygiene"] = result.hygiene
                current = input_manifest(root, build / "scratch", env, api)
                current["binaries"] = _recheck_binaries(binaries)
                _check_manifest(manifest, current)
                if product_pin(build / "scratch/out/Products/Debug", arm) != pin["products"]:
                    raise ArmInfrastructureError("product pin changed after selector")
            if any(record["failures"] for record in state["selectors"]):
                raise ValueError("test-level selector failure")
            phase = "promotion"
            promoted = paths["stage"] / "promoted"
            promoted.mkdir(exist_ok=False)
            canonical = set()
            for index, selector in enumerate(arm.selectors, 1):
                if selector.role != "canonical":
                    continue
                for source in sorted((runs / _run_name(index, selector)).iterdir()):
                    with (promoted / source.name).open("xb") as target:
                        target.write(source.read_bytes())
                canonical.update(selector.stems)
            if not arm.required_promoted_stems <= canonical:
                raise ArmInfrastructureError("missing required promoted stems")
            if arm.artifact is None and list(promoted.iterdir()):
                raise ArmInfrastructureError("artifact-free arm promoted files")
            phase = "cleanup"
            shutil.rmtree(build)
            failure["build_removed"] = not build.exists()
            if not failure["build_removed"]:
                raise ArmInfrastructureError("build was not removed")
            phase = "sweep"
            rows = _snapshot(api, 10)
            recorded = set()
            for record in state["selectors"]:
                for key in ("reaped", "escaped", "survivors"):
                    for row in record["hygiene"][key]:
                        recorded.add((row["pid"], row["uid"], row["lstart"]))
            if any(row["stat"][:1] != "Z" and (row["pid"], row["uid"], row["lstart"].isoformat(sep=" ")) in recorded
                   for row in rows.values()):
                raise ArmInfrastructureError("lineage remains alive at arm sweep")
            phase = "rename"
            os.rename(runs, paths["runs"])
            os.rename(promoted, paths["output"])
            paths["stage"].rmdir()
            phase = "receipt"
            receipt = _receipt(folder, arm, require_json=False, stripped=stripped)
            with paths["tmp"].open("x") as stream:
                stream.write(json.dumps(receipt, indent=2, ensure_ascii=False) + "\n")
            os.replace(paths["tmp"], paths["json"])
            if arm_receipt(folder, arm) != _load(paths["json"]):
                raise ArmInfrastructureError("self-check mismatch")
            return 0
        except ArmRefusal:
            return 2
        except KeyboardInterrupt:
            if has_state():
                failure.update(phase=phase, index=index, selector=selector_name, reason="interrupted",
                               **{"class": "interrupted"})
                if build.exists():
                    try:
                        shutil.rmtree(build)
                        failure["build_removed"] = not build.exists()
                    except OSError as error:
                        failure["reason"] += f": {error}"
                if not quarantine():
                    return 1
            raise
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            failure.update(phase=phase, exit=1)
            if isinstance(error, ArmInfrastructureError):
                failure["hygiene"] = getattr(error, "hygiene", failure["hygiene"])
                failure["timed_out"] = getattr(error, "timed_out", failure["timed_out"])
            if (failure["class"] != "test" or not isinstance(error, ValueError)
                    or isinstance(error, ArmInfrastructureError) or str(error) != "test-level selector failure"):
                failure.update(index=index, selector=selector_name, reason=str(error), **{"class": "infrastructure"})
            if build.exists():
                try:
                    shutil.rmtree(build)
                    failure["build_removed"] = not build.exists()
                except OSError as cleanup:
                    failure["reason"] += f"; cleanup: {cleanup}"
            if has_state():
                quarantine()
            return 1


def _receipt(folder, arm, *, require_json, stripped=None):
    """Recompute a v2 receipt from archived artifacts only."""
    validate_arm(arm)
    folder = Path(folder).resolve()
    paths = _archive_layout(folder, arm)
    if not folder.is_dir() or not paths["runs"].is_dir() or not paths["output"].is_dir():
        raise ValueError("missing arm receipt layout")
    if require_json and not paths["json"].is_file():
        raise ValueError("missing arm receipt")
    if any(p.exists() or p.is_symlink() for key, p in paths.items() if key in {"build", "stage", "failed", "log", "tmp"}):
        raise ValueError("unexpected arm staging or failure layout")
    runs = paths["runs"]
    if {p.name for p in runs.iterdir()} != _inventory(arm):
        raise ValueError("arm run inventory differs")
    pin = _load(runs / "pin.json")
    pin_keys = {"bin_subpath", "products", "toolchain_sha256", "testing_library", "seed", "manifest_sha256",
                "developer_dir", "binaries", "isolation"}
    if (set(pin) != pin_keys or pin["bin_subpath"] != "out/Products/Debug"
            or not isinstance(pin["products"].get("entries"), int) or pin["products"]["entries"] <= 0
            or not set(arm.required_products) <= set(pin["products"].get("required", {}))
            or pin["testing_library"] != "2503" or pin["developer_dir"] != DEVELOPER_DIR):
        raise ValueError("invalid product pin")
    if pin["isolation"].get("profile_sha256") not in APPROVED_ISOLATION_SHA256:
        raise ValueError("receipt isolation profile is not approved")
    seed_record = _load(runs / "seed.json")
    if pin["seed"] != {key: seed_record[key] for key in ("revision", "dependency_tree_sha256")}:
        raise ValueError("seed pin differs")
    manifest_hash = _digest((runs / "manifest-0.json").read_bytes())
    if pin["manifest_sha256"] != manifest_hash:
        raise ValueError("manifest pin differs")
    manifest = _load(runs / "manifest-0.json")
    if manifest.get("binaries") != pin["binaries"]:
        raise ValueError("manifest binary pins differ")
    tool_hash = _digest((runs / "toolchain.txt").read_bytes())
    if tool_hash != pin["toolchain_sha256"]:
        raise ValueError("toolchain pin differs")
    if set(pin["binaries"]) != {"git", "swift", "xcodebuild", "sandbox-exec", "ps"}:
        raise ValueError("binary pin inventory differs")
    if set(pin["products"]) != {"tree_sha256", "entries", "required"}:
        raise ValueError("product pin inventory differs")
    for key, path in (("git", GIT), ("swift", SWIFT), ("xcodebuild", XCODEBUILD),
                      ("sandbox-exec", SANDBOX_EXEC), ("ps", PS)):
        binary = pin["binaries"][key]
        if set(binary) != {"path", "realpath", "sha256", "version"} or binary["path"] != path:
            raise ValueError("binary path pin differs")
        if not isinstance(binary["sha256"], str) or len(binary["sha256"]) != 64 or not binary["realpath"] or not binary["version"]:
            raise ValueError("binary pin is incomplete")
    if seed_record.get("binaries", {}).get("git") != pin["binaries"]["git"]:
        raise ValueError("seed git pin differs")
    list_text = (runs / "list.log").read_text()
    if _fetch((runs / "build.log").read_text()) or _fetch(list_text):
        raise ArmInfrastructureError("fetch in archived logs")
    discovered = discover_selectors(list_text, arm)
    records = _load(runs / "runs.json")
    if not isinstance(records, list) or len(records) != len(arm.selectors):
        raise ValueError("run records differ")
    commands = _commands(arm, paths["build"], discovered)
    for index, (selector, record) in enumerate(zip(arm.selectors, records), 1):
        name = _run_name(index, selector)
        if (record["index"] != index or record["suite"] != selector.suite or record["signature"] != selector.signature
                or record["role"] != selector.role or record["discovered_id"] != discovered[selector.signature][0]
                or record["filter"] != discovered[selector.signature][1]):
            raise ValueError("selector receipt differs")
        command = [SANDBOX_EXEC, "-p", "<profile>", *commands["selectors"][selector.signature]]
        if record["argv"] != _argv(command, paths["build"], True):
            raise ValueError("selector argv differs")
        if record["exit"] != 0 or record["timed_out"] is not False or record["failures"] != []:
            raise ValueError("nonpassing selector receipt")
        text = (runs / (name + ".log")).read_text()
        if _digest(text.encode()) != record["log_sha256"]:
            raise ValueError("selector log changed")
        grade = grade_selector_log(text, selector, arm, exit=0)
        if grade["failures"] or any(grade[k] != record[k] for k in ("events", "target_platform", "cases_seen", "failures")):
            raise ValueError("selector grade differs")
        artifacts = grade_artifacts(runs / name, selector, arm)
        if artifacts["failures"] or artifacts["files"] != record["files"]:
            raise ValueError("selector artifacts differ")
        if record["manifest_sha256"] != manifest_hash or record["pin_ok"] is not True:
            raise ValueError("selector pin differs")
        hygiene = record["hygiene"]
        if (set(hygiene) != {"reaped", "escaped", "survivors", "reap_timeout"} or hygiene["reap_timeout"] is not False
                or any(hygiene[key] != [] for key in ("reaped", "escaped", "survivors"))):
            raise ValueError("selector hygiene differs")
    promoted = {}
    canonical = set()
    for index, selector in enumerate(arm.selectors, 1):
        if selector.role != "canonical":
            continue
        canonical.update(selector.stems)
        for name, digest in records[index - 1]["files"].items():
            if name in promoted and promoted[name] != digest:
                raise ValueError("duplicate promoted file")
            target = paths["output"] / name
            if target.is_symlink() or not target.is_file() or _digest(target.read_bytes()) != digest:
                raise ValueError("promoted content differs")
            promoted[name] = digest
    if {p.name for p in paths["output"].iterdir()} != set(promoted) or not arm.required_promoted_stems <= canonical:
        raise ValueError("promoted inventory differs")
    if arm.artifact is not None and len(promoted) != 2 * len(canonical):
        raise ValueError("promoted stems differ")
    if arm.artifact is None and promoted:
        raise ValueError("artifact-free arm promoted files")
    aliases = _alias_records(arm, runs)
    for index, selector in enumerate(arm.selectors, 1):
        if selector.role == "alias" and records[index - 1]["failures"]:
            raise ValueError("alias did not pass")
    recorded_commands = {k: ([_argv(c, paths["build"]) for c in v]
                             if k == "toolchain" else _argv(v, paths["build"]))
                         for k, v in commands.items() if k != "selectors"}
    recorded_commands["list"] = _argv([SANDBOX_EXEC, "-p", "<profile>", *commands["list"]], paths["build"], True)
    receipt = {"schema": arm.schema, "mode": arm.mode, "arm": arm.name, "developer_dir": DEVELOPER_DIR,
               "testing_library": "2503", "toolchain_sha256": tool_hash, "seed": pin["seed"],
               "manifest_sha256": manifest_hash, "pin_sha256": _digest((runs / "pin.json").read_bytes()),
               "list_sha256": _digest(list_text.encode()), "stripped_env_keys": stripped or [],
               "network_env": NETWORK_ENV, "order": [s.signature for s in arm.selectors],
               "selectors": records, "aliases": aliases, "totals": _totals(arm), "promoted": promoted,
               "build_removed": True, "commands": recorded_commands,
               "binaries": pin["binaries"], "isolation": pin["isolation"]}
    if require_json:
        archived = _load(paths["json"])
        stripped = archived.get("stripped_env_keys")
        if (not isinstance(stripped, list) or stripped != sorted(set(stripped))
                or any("=" in key or not (DROP_ENV.search(key) or key in {"FORCE_COLOR", "CLICOLOR_FORCE"}) for key in stripped)):
            raise ValueError("invalid stripped environment names")
        receipt["stripped_env_keys"] = stripped
        if archived != receipt:
            differing = next((key for key in sorted(set(receipt) | set(archived))
                              if archived.get(key) != receipt.get(key)), "unknown")
            raise ValueError(f"receipt differs: {differing}")
    return receipt


def arm_receipt(folder, arm):
    """Validate and recompute an archived arm receipt without live-tree reads."""
    return _receipt(folder, arm, require_json=True)


@_legacy_archive
def _mac_receipt_legacy(folder):
    """Bind a passing hosted suite to its actual output files, not to a directory name."""
    mac_log = (folder / "mac.log").read_text()
    if (not re.search(r"Test run with \d+ tests in 2 suites passed", mac_log)
            or re.search(r"recorded an issue|failed after|skipped|AX GAP", mac_log)):
        raise ValueError("missing or incomplete hosted Mac test run")
    return {
        "log": hashlib.sha256(mac_log.encode()).hexdigest(),
        "files": {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                  for p in sorted((folder / "mac").glob("ak-paired-*"))},
    }


def mac_receipt(folder):
    """Dispatch isolated v2 receipts and reject hybrids; preserve the legacy body."""
    folder = Path(folder).resolve()
    data, isolated = _mac_archive(folder)
    if isolated:
        return arm_receipt(folder, MAC_ARM)
    return _mac_receipt_legacy(folder)


def compare(folder, *, require_isolated_mac=False):
    """Return every requested pair including missing and mismatched cases; never edit product status."""
    inventory = json.loads((ROOT / "contracts/product.json").read_text())
    ids = [item["id"] for item in inventory["pages"] + inventory["controls"]]
    if set(ids) != set(LANDMARKS):
        raise ValueError("comparison cases do not match the product inventory")
    folder = Path(folder).resolve()
    data, isolated = _mac_archive(folder)
    if require_isolated_mac and not isolated:
        raise ValueError("legacy single-process Mac receipt rejected")
    if mac_receipt(folder) != data:
        raise ValueError("Mac test log or captured content changed")
    if isolated:
        page = next(r for r in data["selectors"] if r["signature"] == "pairedPage(_:)")
        if page["cases_seen"] != [[item["id"]] for item in inventory["pages"]]:
            raise ValueError("not all AppKit page cases passed")
        if not any(a["signature"] == "rivalDetailPairedPage()" and a["passed"] for a in data["aliases"]):
            raise ValueError("alias did not pass")
    elif f"with {len(inventory['pages'])} test cases passed" not in (folder / "mac.log").read_text():
        raise ValueError("not all AppKit page cases passed")
    if isolated:
        _compare_duo_paths(folder, ids)
    results = {}
    for name in ids:
        owner = OWNERS.get(name, name)
        mac = folder / "mac" / f"ak-paired-{owner}"
        duo = folder / "duo" / owner
        record = {"capture": owner, "fixture": fixture(owner), "landmarks": LANDMARKS[name]}
        results[name] = record
        try:
            _compare_row_paths(folder, mac, duo)
            tree = verify_duo(owner, duo.parent)
            check_image(mac.with_suffix(".png"), inner=False)
            check_landmarks(name, mac.with_suffix(".ax.txt").read_text(), tree)
            paths = [mac.with_suffix(".png"), mac.with_suffix(".ax.txt"), duo.with_suffix(".png"),
                     duo.with_suffix(".ax"), duo.with_suffix(".frame"), duo.with_suffix(".log")]
            record["sha256"] = {str(p.relative_to(folder)): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
            record["status"] = "landmarks-matched"
        except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
            record.update(status="blocked", reason=str(error))
    return results


def main():
    """Run one capture arm or grade the private files, leaving visual and state review separate."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=tuple(dict.fromkeys(("duo", "mac", "compare", *ARM_COMMANDS))))
    parser.add_argument("folder", type=Path)
    parser.add_argument("--only", choices=sorted(LANDMARKS), help="Capture a single Duo state")
    parser.add_argument("--seed", type=Path)
    parser.add_argument("--isolation-profile", type=Path)
    parser.add_argument("--require-isolated-mac", action="store_true")
    args = parser.parse_args()
    folder = args.folder.resolve()
    os.environ["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
    if args.only and args.command != "duo":
        parser.error("--only is for Duo captures")
    if args.command not in ARM_COMMANDS and (args.seed is not None or args.isolation_profile is not None):
        parser.error("--seed and --isolation-profile are only for registered arms")
    if args.command in ARM_COMMANDS and (args.seed is None or args.isolation_profile is None):
        parser.error("registered arms require --seed and --isolation-profile")
    if args.require_isolated_mac and args.command != "compare":
        parser.error("--require-isolated-mac is only for compare")
    if args.command == "duo":
        target = folder / "duo"
        target.mkdir(parents=True, exist_ok=True)
        for name in ([OWNERS.get(args.only, args.only)] if args.only else LANDMARKS):
            if name not in OWNERS:
                capture_duo(target, name)
                verify_duo(name, target)
        return 0
    if args.command in ARM_COMMANDS:
        try:
            _precheck(folder, ARM_COMMANDS[args.command], args.seed, args.isolation_profile, ROOT)
            return run_arm(folder, ARM_COMMANDS[args.command], seed=args.seed, isolation_profile=args.isolation_profile)
        except ArmRefusal as error:
            parser.error(str(error))
    results = compare(folder, require_isolated_mac=args.require_isolated_mac)
    print(json.dumps(results, indent=2))
    return int(any(row["status"] == "blocked" for row in results.values()))


def fixture(name):
    """Return the identity and fixture flags corresponding to the hosted AppKit case."""
    player = PLAYER
    if name in {"home-redirect", "profile-selection"}:
        player = None
    elif name in RIVALS:
        player = "fixture-riv:Fixture Riv"
    elif name == "player-history":
        player = "fixture-history-multi:Multi History"
    options = {"songs-section-index": ["--large-catalogue"], "service-status": ["--scenario", "service-down-503"]}
    result = {"player": player, "options": options.get(name, [])}
    if name == "notifications":
        result["notification_state"] = "unread"
    return result


def check_image(path, *, inner):
    """Decode the actual PNG and reject unlit panels and blank hosted views."""
    size = png_size(path)
    if inner and size != (2853, 2007):
        raise ValueError("wrong inner panel dimensions")
    with tempfile.TemporaryDirectory() as tmp:
        preview = Path(tmp) / "thumbnail.bmp"
        subprocess.run(["sips", "-Z", "128", "-s", "format", "bmp", str(path), "--out", str(preview)],
                       check=True, stdout=subprocess.DEVNULL)
        data = preview.read_bytes()
        if ios_sim.bmp_is_dark(data):
            raise ValueError(f"unlit capture: {path.name}")
        offset = int.from_bytes(data[10:14], "little")
        stride = int.from_bytes(data[28:30], "little") // 8
        if all(len(set(data[offset+i::stride])) < 2 for i in range(3)):
            raise ValueError(f"blank capture: {path.name}")


def drive(name, origin, folder, *, reset_seen=False):
    """Build a closed fixture launch and real hinge, geometry, AX and panel capture sequence."""
    if reset_seen and name not in SEEN_RESET:
        raise ValueError(f"reset_seen is unsupported for {name}")
    if not re.fullmatch(r"http://127\.0\.0\.1:[1-9]\d{0,4}", origin) or int(origin.rsplit(":", 1)[1]) > 65535:
        raise ValueError("Expected a private numeric loopback fixture")
    tabs = {"statistics", "settings", "compete", "suggestions", "rivals", "leaderboards"}
    tab = name if name in tabs else {
        "global-search": "search", "privacy-policy": "settings", "feedback-form": "settings",
        "licenses": "settings", "quick-links": "leaderboards",
    }.get(name, "songs")
    route = {
        "player-profile": "player:fixture-player-2", "all-rivals": "allRivals:song:Solo_Guitar",
        "rivals": "rivals", "rival-detail": f"rivalDetail:{RIVAL}:song:Solo_Guitar",
        "rivalry": f"rivalry:{RIVAL}:closest_battles:song:Solo_Guitar", "leaderboards": "leaderboards",
        "quick-links": "leaderboards", "full-rankings": "fullRankings:Solo_Guitar",
        "band-rankings": "bandRankings:Band_Duets", "band-detail": "bandRankings:Band_Duets",
        "player-bands": "playerBands:fixture-player-1", "bands": "bands", "shop": "shop",
        "licenses": "licenses", "privacy-policy": "settingsTopic:privacyPolicy",
        "feedback-form": "settingsTopic:appSettings",
    }.get(name)
    action = {
        "song-detail": "tap:fst.songs.row.fixture-pulse",
        "song-leaderboard": "scrollTo:fst.song-detail.leaderboard.Solo_Guitar; tap:fst.song-detail.leaderboard.Solo_Guitar",
        "song-band-leaderboard": "scrollTo:fst.song-detail.band-leaderboard.Band_Duets; tap:fst.song-detail.band-leaderboard.Band_Duets",
        "player-history": "scrollTo:fst.song-detail.history.view-all; tap:fst.song-detail.history.view-all",
        "band-detail": "tap:fst.band-rankings.row.fixture-team-1; waitFor:fst.band.members-section",
        "songs-sort": "tap:fst.songs.sort", "songs-filter": "tap:fst.songs.filter",
        "app-navigation": "tap:fst.shell.drawer.open", "notifications": "tap:fst.shell.notifications",
        "profile-selection": "tap:fst.shell.profile; tap:fst.profile.search; type:Fixture",
        "global-search": "tap:fst.global-search.field; type:Fixture; waitFor:fst.global-search.result.song",
        "songs-section-index": "waitFor:fst.songs.section-index; hold:M",
        "quick-links": "tapRail:fst.quick-links.open|Quick Links; tap:fst.quick-links.item.instrument:Solo_Drums",
        "chopt-paths": "tapRail:fst.song-detail.paths|Paths; tapIfExists:OK; waitFor:fst.paths.image",
        "feedback-form": "tap:fst.settings.feedback.bug; waitFor:fst.settings.feedback.field.title",
    }.get(name)
    args = [sys.executable, "tools/ios_sim.py", "drive", "--device", "duo"]
    if name != "home-redirect":
        args.extend(["--tab", tab])
    if route:
        args.extend(["--route", route])
    if name == "shop":
        args.extend(["--launch-arg=-fst.shop.viewMode", "--launch-arg=list"])
    if name == "song-score-metadata":
        args.extend(["--launch-arg=-fst.settings.showInstrumentIcons", "--launch-arg=NO"])
    if name == "artwork-background":
        args.append("--animate")
    player = fixture(name)["player"]
    for value in (f"FST_API_BASE_URL={origin}", "FST_UI_TEST_RESET_VISUALS=1", "FST_UI_TEST_RESET_SONG_CARDS=1",
                  "FST_DEBUG_PROFILE=" + player if player else "FST_DEBUG_ANONYMOUS=1",
                  "FST_DEBUG_FIRST_RUN=" + ("force" if name == "first-run" else "off"),
                  "FST_DEBUG_WHATS_NEW=" + ("force" if name == "whats-new" else "off")):
        args.extend(["--env", value])
    if name in DETAIL:
        args.extend(["--env", "FST_DEBUG_SONG=fixture-pulse"])
    if reset_seen:
        args.extend(["--env", "FST_UI_TEST_CLEAR_PROFILE=1"])
    target = folder / name
    steps = ["hinge:3.14159265", "wait:2"]
    if action:
        steps.extend([action, "wait:2"])
    steps.extend([f"windowFrame:{target}.frame", f"tree:{target}.ax", f"host:capture inner {target}.png"])
    return args + ["--steps", "; ".join(steps)]


def capture_duo(folder, name):
    """Run one serialized Duo case against its own mock, keeping failures private."""
    stem = folder / name
    if any(stem.with_suffix(ext).exists() for ext in (".frame", ".ax", ".png", ".log")):
        raise ValueError(f"{name}: choose a fresh output directory")
    command = [sys.executable, "-u", "tools/mock_service.py", "--port", "0", *fixture(name)["options"]]
    with stem.with_suffix(".log").open("x") as log, subprocess.Popen(
        command, cwd=ROOT, stdout=subprocess.PIPE, stderr=log, text=True
    ) as server:
        try:
            match = re.search(r"127\.0\.0\.1:\d+", server.stdout.readline())
            if not match:
                raise ValueError(f"{name}: fixture did not start")
            args = drive(name, "http://" + match.group(), folder, reset_seen=name in SEEN_RESET)
            print(json.dumps({"command": args, "fixture": fixture(name)}), file=log, flush=True)
            subprocess.run(args, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
        finally:
            server.terminate()


def verify_duo(name, folder):
    """Reject a different fixture, failed driver, outer panel, resized Debug window or iPad."""
    stem = folder / name
    log = stem.with_suffix(".log").read_text()
    receipt = json.loads(log.split("\n", 1)[0])
    if not isinstance(receipt, dict) or not isinstance(receipt.get("command"), list):
        raise ValueError("invalid Duo receipt")
    args = receipt["command"]
    if not args or not all(isinstance(v, str) for v in args):
        raise ValueError("invalid driver arguments")
    origins = [v.split("=", 1)[1] for v in args if v.startswith("FST_API_BASE_URL=")]
    captured = re.search(r"windowFrame:(.+?)/[^/;]+\.frame;", args[-1])
    if not captured or len(origins) != 1 or receipt["fixture"] != fixture(name):
        raise ValueError("missing capture path or mismatched fixture")
    if args[1:] != drive(name, origins[0], Path(captured.group(1)), reset_seen=name in SEEN_RESET)[1:]:
        raise ValueError("wrong target, fixture, action sequence or geometry override")
    if "drive OK" not in log or "drive FAILED" in log or "host step done: ok" not in log:
        raise ValueError("unsuccessful driver or inner-panel capture")
    frame = stem.with_suffix(".frame").read_text()
    tree = stem.with_suffix(".ax").read_text()
    window = re.search(r"\bWindow, [^,]+, (\{\{[^\n]+?\}\})", tree)
    for raw in (frame, window.group(1) if window else ""):
        values = [float(v) for v in re.findall(r"-?\d+(?:\.\d+)?(?:e[-+]?\d+)?", raw)]
        if len(values) != 4 or any(abs(a-b) > 0.01 for a, b in zip(values, (0, 0, 951, 669))):
            raise ValueError("not a 951x669 unfolded landscape app window")
    check_image(stem.with_suffix(".png"), inner=True)
    return tree


def check_landmarks(name, mac, duo):
    """Require ordered fixture-specific content in each accessibility tree, not just matching filenames."""
    if "AXBusyIndicator" in mac or ".loading |" in mac:
        raise ValueError("unsettled Mac capture")
    if name == "artwork-background" and (
        mac.strip() or "fst.songs.row.fixture-pulse" not in duo or "fst.shell.artwork-background" in duo
    ):
        raise ValueError("decorative backdrop exposed or missing Songs content")
    if name == "songs-section-index" and not re.search(
        r"identifier: 'fst\.songs\.section-index\.adjustable'.*value: M\b", duo
    ):
        raise ValueError("Duo index position does not match the landed heading")
    for side, tree in enumerate((mac, duo)):
        position = 0
        for item in LANDMARKS[name]:
            token = item[side] if isinstance(item, tuple) else item
            start = tree.find(token, position)
            if start < 0:
                if name == "notifications":
                    intent = fixture(name).get("notification_state")
                    if intent not in NOTIFICATION_STATES:
                        raise ValueError("undeclared notification state")
                    raise notification_error(("Mac", "Duo")[side], intent, token, "missing or out of order")
                raise ValueError(f"{('Mac', 'Duo')[side]} missing or out of order: {token}")
            position = start + len(token)
    if name == "notifications":
        check_notification_state(mac, duo, fixture(name).get("notification_state"))


def notification_error(side, intent, node, detail=""):
    """Return a side-specific failure naming the declared state and first offending node."""
    suffix = f" {detail}" if detail else ""
    return ValueError(f"{side} notification state is not {intent}: {node}{suffix}")


def check_notification_nodes(side, intent, nodes):
    """Validate chronological headings and exact rows, optionally enforcing Mac row read values."""
    expected = LANDMARKS["notifications"]
    rows = 0
    new = 0
    older = 0
    for kind, node, detail in nodes:
        if kind == "invalid":
            raise notification_error(side, intent, node, detail)
        if kind == "new":
            if intent == "all-read":
                raise notification_error(side, intent, node)
            new += 1
            if new > 1 or rows or detail != "valid":
                raise notification_error(side, intent, node, detail if detail != "valid" else "")
        elif kind == "older":
            if intent == "unread":
                raise notification_error(side, intent, node)
            older += 1
            if older > 1 or rows or detail != "valid":
                raise notification_error(side, intent, node, detail if detail != "valid" else "")
        else:
            if rows >= len(expected) or node != expected[rows]:
                raise notification_error(side, intent, node, "unexpected or out-of-order row")
            if kind == "row-unread" and intent == "all-read":
                raise notification_error(side, intent, node, "Unread")
            if kind == "row-read" and intent == "unread":
                raise notification_error(side, intent, node, "Read")
            rows += 1
    if rows < len(expected):
        raise notification_error(side, intent, expected[rows], "missing row")
    if intent == "unread" and not new:
        raise notification_error(side, intent, "fst.notifications.new", "missing heading")


def mac_notification_nodes(tree, intent):
    """Parse notification headings and rows from the hosted accessibility table."""
    nodes = []
    for line in tree.splitlines():
        fields = line.split(" | ")
        identifier = fields[0]
        if identifier.startswith(("fst.notifications.new", "fst.notifications.older", "fst.notifications.row.")):
            if len(fields) < 5:
                nodes.append(("invalid", identifier, "malformed accessibility line"))
                continue
        if len(fields) < 5 or identifier in {
            "fst.notifications.page", "fst.notifications.list", "fst.notifications.bell",
            "fst.shell.notifications",
        }:
            continue
        role, value = fields[1], fields[-2]
        label = " | ".join(fields[2:-2])
        if identifier.startswith("fst.notifications.row."):
            if role != "AXButton":
                nodes.append(("invalid", identifier, role))
            elif value not in ("Unread", "Read"):
                nodes.append(("invalid", identifier, value or "empty value"))
            elif label.startswith("Unread. ") != (value == "Unread"):
                nodes.append(("invalid", identifier, f"{value} (label contradiction)"))
            else:
                nodes.append(("row-unread" if value == "Unread" else "row-read", identifier, ""))
        elif role == "AXHeading" and (identifier == "fst.notifications.new" or label == "New"):
            valid = identifier == "fst.notifications.new" and label == "New"
            nodes.append(("new", identifier or label, "valid" if valid else "invalid heading"))
        elif role == "AXHeading" and (identifier == "fst.notifications.older" or label == "Older"):
            valid = identifier == "fst.notifications.older" and label == "Older"
            nodes.append(("older", identifier or label, "valid" if valid else "invalid heading"))
        elif intent == "all-read" and identifier == "fst.notifications.new":
            nodes.append(("new", identifier, "invalid heading"))
    return nodes


def duo_notification_nodes(tree):
    """Parse notification nodes inside the unique Duo list, excluding unrelated AX content."""
    lines = tree.splitlines()
    matches = [(index, match) for index, line in enumerate(lines)
               if (match := DUO_NOTIFICATION_LIST.match(line))]
    if len(matches) != 1:
        return [("invalid", "fst.notifications.list", "missing" if not matches else "duplicate")]
    index, match = matches[0]
    indent = match.group("i")
    nodes = []
    for line in lines[index + 1:]:
        if not line.strip():
            continue
        if not indent:
            if DUO_NOTIFICATION_FLAT_BOUNDARY.match(line):
                break
        elif len(line) - len(line.lstrip(" \t")) <= len(indent):
            break
        if "ActivityIndicator" in line or "label: 'Loading Notifications'" in line:
            nodes.append(("invalid", "fst.notifications.list", "unsettled"))
            continue
        identifier = DUO_NOTIFICATION_ROW_ID.search(line)
        if identifier:
            row = DUO_NOTIFICATION_ROW.match(line)
            if not row:
                nodes.append(("invalid", identifier.group(1), line.strip().split(",", 1)[0]))
            else:
                nodes.append(("row", row.group(1), ""))
            continue
        heading = DUO_NOTIFICATION_HEADING.match(line)
        if heading:
            label = heading.group(1)
            nodes.append((label.lower(), label, "valid"))
    return nodes


def check_notification_state(mac, duo, intent):
    """Require declared, displayed notification state on both sides, never aggregate decoys."""
    if intent not in NOTIFICATION_STATES:
        raise ValueError("undeclared notification state")
    check_notification_nodes("Mac", intent, mac_notification_nodes(mac, intent))
    check_notification_nodes("Duo", intent, duo_notification_nodes(duo))


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Apple comparison failed: {error}")


