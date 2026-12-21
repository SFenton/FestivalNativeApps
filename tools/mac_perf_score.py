#!/usr/bin/env python3
"""Offline, fail-closed grading of native Mac frame-lifetime evidence."""

from __future__ import annotations

import gzip
import hashlib
import ipaddress
import json
import math
import re
import sys
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
from apple_perf import frame_presentations, mach_window_ns, read_trace_table  # noqa: E402

SURFACES = {
    "songs": "fst.songs.list", "suggestions": "fst.rivals.list",
    "leaderboards": "fst.leaderboards", "rivals": "fst.rivals.list",
    "compete": "fst.rivals.list", "shop": "fst.shop.list",
    "settings": "fst.settings.page.scroll", "song-detail": "fst.song-detail.scroll",
    "song-leaderboard": "fst.song-leaderboard.rows", "player-profile": "fst.player.available",
    "search": "fst.global-search.results", "global-search": "fst.global-search.results", "notifications": "fst.notifications.surface",
    "song-paths": "fst.paths.text.", "full-rankings": "fst.full-rankings.rows",
    "full-combo-rankings": "fst.full-rankings.rows", "band-rankings": "fst.band-rankings.rows",
    "song-band-leaderboard": "fst.song-band-leaderboard.rows", "statistics": "fst.player.available",
    "all-rivals": "fst.rivals.list", "rival-detail": "fst.rivals.list",
    "rivalry": "fst.rivals.list", "player-bands": "fst.player-bands.list",
    "band-detail": "fst.band.summary-section", "player-history": "fst.history.rows", "privacy-policy": "fst.privacy-policy.content",
    "songs-filter": "fst.songs.filter.form", "songs-sort": "fst.songs.sort.form",
    "suggestions-filter": "fst.suggestions.filter.form",
}
FILTER_SUFFIXES = {
    "year", "duration", "shop", "double-bass", "score.global", "score.individual",
    "season", "percentile", "stars", "intensity",
}
SURFACES.update({f"songs-filter-sub:{suffix}": "fst.songs.filter.form" for suffix in FILTER_SUFFIXES})
SUBSYSTEM = "com.sfenton.festivalscoretracker.mac.perf"
MARKERS = {
    "AKPerfContactBegan": ("contact", "begin"), "AKPerfContactEnded": ("contact", "end"),
    "AKPerfCoastBegan": ("coast", "begin"), "AKPerfCoastEnded": ("coast", "end"),
    "AKPerfComplete": ("terminal", "complete"), "AKPerfFailed": ("terminal", "failed"),
}
BUDGET_NS = 8_383_300
MIN_INTERVALS = 300
GESTURES = 6
# The two fixed wheel profiles in AKPerfMotion, in points per phase.
COMPACT_SURFACES = {"search", "song-leaderboard", "song-band-leaderboard", "full-rankings",
                    "full-combo-rankings", "band-rankings", "player-bands"}
STANDARD_TRAVEL = {"contact": 434, "coast": 470}
COMPACT_TRAVEL = {"contact": 160, "coast": 370}
MAX_CLOCK_SKEW_NS = 20_000_000
UINT64_MAX = 2**64 - 1
OPTIONAL_FRAME_FIELDS = ("render-start", "render-duration", "hitch-duration")
SURFACES_38 = (
    "songs", "suggestions", "leaderboards", "rivals", "compete", "shop", "settings", "song-detail",
    "song-leaderboard", "player-profile", "search", "notifications", "song-paths", "full-rankings",
    "full-combo-rankings", "band-rankings", "song-band-leaderboard", "statistics", "all-rivals",
    "rival-detail", "rivalry", "player-bands", "band-detail", "player-history", "privacy-policy",
    "songs-filter", "songs-sort", "suggestions-filter", "songs-filter-sub:year",
    "songs-filter-sub:duration", "songs-filter-sub:shop", "songs-filter-sub:double-bass",
    "songs-filter-sub:score.global", "songs-filter-sub:score.individual", "songs-filter-sub:season",
    "songs-filter-sub:percentile", "songs-filter-sub:stars", "songs-filter-sub:intensity",
)
VENUE_ID = "m1"
VENUE_GATES = ("identity", "build", "profiler", "display", "screen", "trace")
VENUE_REASONS = frozenset({
    "invalid-venue", "not-venue-evidence", "rehearsal-only", "mismatched-venue", "inconclusive-arm",
    "display-changed", "screen-interval-mismatch", "trace-display-missing", "trace-display-unbound",
})
VENUE_REASON_PREFIXES = (
    "identity-invalid:", "venue-incomplete:", "venue-schema:", "build-untruthful:",
    "profiler-omission:", "profiler-conflict:", "screen-proof-missing:", "screen-proof-conflict:",
)



class EvidenceError(ValueError):
    """A sanitized rejection; it never falls back to a passing score."""


def require(condition, reason):
    """Reject unverifiable evidence explicitly."""
    if not condition:
        raise EvidenceError(reason)


def integer(value):
    """Return whether a JSON number is an integer and not a boolean."""
    return type(value) is int


def numeric(value):
    """Return whether a finite, nonboolean JSON number can be used as evidence."""
    if type(value) not in (int, float):
        return False
    try:
        return math.isfinite(value)
    except OverflowError:
        return False


def unsigned_decimal(value, bits=64):
    """Parse bounded, ASCII Instruments clock digits without converting unbounded input."""
    if not isinstance(value, str) or not value.isascii() or not value.isdecimal():
        return None
    digits = value.lstrip("0") or "0"
    if len(digits) > len(str(2**bits - 1)):
        return None
    number = int(digits)
    return number if number < 2**bits else None


def clock_integer(value):
    """Return whether a JSON Mach timestamp fits the native unsigned 64-bit clock."""
    return integer(value) and 0 <= value <= UINT64_MAX


def validate_clock(clock):
    """Validate and normalize run-start calibration before shared Mach conversion."""
    require(clock.get("update-time") == "0", "invalid-motion-clock")
    epoch = unsigned_decimal(clock.get("mabs-epoch"))
    require(epoch is not None, "invalid-motion-clock")
    if "mct-epoch" in clock:
        require(unsigned_decimal(clock["mct-epoch"]) is not None, "invalid-motion-clock")
    ratio = (clock.get("timebase-info") or "").split("/")
    require(len(ratio) == 2, "invalid-motion-clock")
    numerator, denominator = (unsigned_decimal(value, 32) for value in ratio)
    require(numerator is not None and numerator > 0 and denominator is not None and denominator > 0,
            "invalid-motion-clock")
    return dict(clock, **{"mabs-epoch": str(epoch), "timebase-info": f"{numerator}/{denominator}"})


def canonical(page):
    """Resolve aliases without pooling distinct instrument and score filter surfaces."""
    if not isinstance(page, str):
        raise EvidenceError("invalid-surface")
    if page == "global-search":
        return "search"
    return page


def valid_origin(value):
    """Require an explicit numeric loopback HTTP origin and port."""
    if not isinstance(value, str):
        return False
    try:
        parsed = urlsplit(value)
        address = ipaddress.ip_address(parsed.hostname or "")
        return (address.is_loopback and parsed.scheme == "http" and parsed.port is not None
                and 1 <= parsed.port <= 65535 and parsed.username is None and parsed.password is None
                and parsed.path in ("", "/") and not parsed.query and not parsed.fragment)
    except ValueError:
        return False


def read_json(path):
    """Read one exact JSON evidence file, rejecting ambiguous and malformed input."""
    def parse_integer(value):
        try:
            return int(value)
        except ValueError as error:
            raise EvidenceError("invalid-" + path.name) from error

    try:
        return json.loads(path.read_text(encoding="utf-8"), parse_int=parse_integer)
    except (OSError, UnicodeError, json.JSONDecodeError, RecursionError) as error:
        raise EvidenceError("invalid-" + path.name) from error
    except ValueError as error:
        if isinstance(error, EvidenceError):
            raise
        message = str(error).lower()
        if "integer digit limit" in message or ("integer string conversion" in message and "limit" in message):
            raise EvidenceError("invalid-" + path.name) from error
        raise


def _venue_json(path, raw=False):
    """Read venue JSON without changing the legacy reader's exception surface."""
    try:
        if raw:
            data = path.read_bytes()
            return data, json.loads(data.decode("utf-8"))
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, RecursionError) as error:
        raise EvidenceError("invalid-" + path.name) from error


def _venue_num(value):
    """Accept finite floats and safely bounded, nonboolean integer evidence."""
    return ((type(value) is float and math.isfinite(value))
            or (type(value) is int and -2**53 <= value <= 2**53))


def _same(left, right):
    """Compare parsed JSON structurally, bool-strictly, without recursive equality."""
    pending = [(left, right)]
    while pending:
        a, b = pending.pop()
        if type(a) is bool or type(b) is bool:
            if type(a) is not bool or type(b) is not bool or a != b:
                return False
        elif type(a) in (int, float) and type(b) in (int, float):
            if a != b:
                return False
        elif type(a) is str or a is None:
            if type(a) is not type(b) or a != b:
                return False
        elif isinstance(a, dict) and isinstance(b, dict):
            if a.keys() != b.keys():
                return False
            pending.extend((a[key], b[key]) for key in a)
        elif isinstance(a, list) and isinstance(b, list):
            if len(a) != len(b):
                return False
            pending.extend(zip(a, b))
        else:
            return False
    return True


def _hex(value):
    """Match a complete lowercase SHA-256."""
    return type(value) is str and re.fullmatch(r"[0-9a-f]{64}", value) is not None


def _uuid(value):
    """Match a complete lowercase UUID4 hex string."""
    return type(value) is str and re.fullmatch(r"[0-9a-f]{12}4[0-9a-f]{3}[89ab][0-9a-f]{15}", value) is not None


def _display_id(value):
    """Accept physical display IDs, excluding the virtual sentinel."""
    return integer(value) and 1 <= value <= 4294967294


def read_xml(directory, name):
    """Read one XML export, rejecting simultaneous compressed/plain copies."""
    plain, compressed = directory / name, directory / (name + ".gz")
    require(plain.is_file() != compressed.is_file(), "missing-or-ambiguous-" + name)
    try:
        if compressed.is_file():
            with gzip.open(compressed, "rt", encoding="utf-8") as stream:
                return stream.read()
    except (OSError, EOFError, UnicodeError, zlib.error) as error:
        raise EvidenceError("invalid-" + name) from error
    try:
        return plain.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as error:
        raise EvidenceError("invalid-" + name) from error


def trace_rows(directory, name):
    """Read an Instruments table and retain a sanitized failure."""
    xml = read_xml(directory, name)
    try:
        rows = read_trace_table(xml)
        if name == "coreanimation-lifetime-interval.xml":
            validate_frame_shape(xml)
        return rows
    except (ET.ParseError, ValueError) as error:
        if isinstance(error, EvidenceError):
            raise
        raise EvidenceError("invalid-" + name) from error


def validate_frame_shape(xml):
    """Distinguish absent Instruments sentinels from explicitly empty optional fields."""
    root = ET.fromstring(xml)
    columns = [node.text for node in root.findall(".//schema/col/mnemonic")]
    ids = {node.get("id"): node for node in root.iter() if node.get("id")}
    for row in root.iter("row"):
        require(len(row) == len(columns), "invalid-frame-fields")
        for key, value in zip(columns, row):
            if key not in OPTIONAL_FRAME_FIELDS:
                continue
            if value.get("ref") is not None:
                value = ids[value.get("ref")]
            if value.tag == "sentinel":
                continue
            require(bool((value.text or "").strip() or (value.get("fmt") or "").strip()),
                    "invalid-frame-fields")


def markers(xml, pid):
    """Read only named, target-PID events from one unambiguous Instruments export."""
    try:
        root = ET.fromstring(xml)
    except ET.ParseError as error:
        raise EvidenceError("invalid-os-signpost.xml") from error
    nodes = root.findall("node")
    require(len(nodes) == 1, "ambiguous-signposts")
    node = nodes[0]
    columns = [value.text for value in node.findall("schema/col/mnemonic")]
    require({"time", "process", "event-type", "name", "subsystem", "message"} <= set(columns),
            "invalid-signpost-schema")
    ids = {value.get("id"): value for value in node.iter() if value.get("id")}

    def resolve(value):
        if value is None:
            return None
        if value.get("ref") is not None:
            require(value.get("ref") in ids, "invalid-signpost-reference")
            return ids[value.get("ref")]
        return value

    def text(value):
        value = resolve(value)
        return None if value is None else value.text or value.get("fmt")

    result = []
    for row in node.findall("row"):
        require(len(row) == len(columns), "invalid-signpost-row")
        fields = dict(zip(columns, row))
        if text(fields["subsystem"]) != SUBSYSTEM or text(fields["name"]) not in MARKERS:
            continue
        process = resolve(fields["process"])
        pid_node = None if process is None else process.find("pid")
        if text(pid_node) != str(pid):
            continue
        require(text(fields["event-type"]) == "Event", "invalid-marker-event")
        timestamp = text(fields["time"])
        timestamp = unsigned_decimal(timestamp)
        require(timestamp is not None, "invalid-marker-time")
        message = text(fields["message"]) or ""
        match = re.fullmatch(r"index=(\d{1,3}(?:,\d{3})*|\d+)", message)
        require(match is not None, "invalid-marker-message")
        phase, edge = MARKERS[text(fields["name"])]
        index = unsigned_decimal(match.group(1).replace(",", ""))
        require(index is not None, "invalid-marker-index")
        result.append((timestamp, phase, edge, index))
    return sorted(result)


def signpost_windows(events):
    """Pair every signpost by phase/index and reject duplicate, unmatched or reordered events."""
    pairs = {}
    terminal = []
    for stamp, phase, edge, index in events:
        if phase == "terminal":
            require(index == 0, "invalid-terminal-marker")
            terminal.append((stamp, edge))
            continue
        require(index > 0, "invalid-motion-index")
        key = (index, phase)
        value = pairs.setdefault(key, {})
        require(edge not in value, "duplicate-motion-marker")
        value[edge] = stamp
    require(len(terminal) == 1 and terminal[0][1] == "complete", "missing-or-failed-terminal")
    require(pairs, "missing-motion-markers")
    for (index, phase), pair in pairs.items():
        require(set(pair) == {"begin", "end"} and pair["begin"] < pair["end"], "unpaired-motion-marker")
        require(pair["end"] <= terminal[0][0], "motion-after-terminal")
    values = []
    for (index, phase), pair in sorted(pairs.items(), key=lambda item: item[1]["begin"]):
        values.append((index, phase, pair["begin"], pair["end"]))
    for previous, current in zip(values, values[1:]):
        require(previous[3] <= current[2], "overlapping-motion-markers")
    return values


def nearest_rank(values):
    """Return exact nearest-rank p99, without floating-point rounding."""
    require(bool(values), "no-frame-intervals")
    ordered = sorted(values)
    return ordered[(99 * len(ordered) + 99) // 100 - 1]


def frame_integer(value):
    """Parse an unsigned Instruments value without allowing conversion overflow."""
    return unsigned_decimal(value)


def frames(directory, pid):
    """Resolve target frame presentations from lifetime start plus duration, never swap IDs."""
    return _frames(directory, pid)[0]


def _frames(directory, pid):
    """Return legacy frame presentations and their normalized physical rows."""
    rows = trace_rows(directory, "coreanimation-lifetime-interval.xml")
    require(bool(rows), "no-target-frames")
    if (directory / "trace-toc.xml").is_file():
        try:
            toc = ET.fromstring((directory / "trace-toc.xml").read_text())
            runs = toc.findall("./run")
            require(len(runs) == 1 and runs[0].get("number") == "1", "ambiguous-trace-run")
            targets = runs[0].findall("info/target/process")
            require(len(targets) == 1 and targets[0].get("pid") == str(pid), "wrong-target-pid")
            tables = [table for table in runs[0].findall("data/table")
                      if table.get("schema") == "coreanimation-lifetime-interval"
                      and table.get("target-pid") in (str(pid), "SINGLE")]
            require(len(tables) == 1, "frame-lifetimes-not-target-scoped")
        except (OSError, UnicodeError, ET.ParseError) as error:
            raise EvidenceError("invalid-trace-toc") from error
    else:
        raise EvidenceError("frame-lifetimes-not-target-scoped")
    if "target-pid" in rows[0]:
        require(all(row.get("target-pid") in (str(pid), "SINGLE") for row in rows), "wrong-target-pid")
    if "pid" in rows[0]:
        require(all(row.get("pid") == str(pid) for row in rows), "wrong-target-pid")
    require(all(row.get("swap-id") is not None and row.get("start") is not None
                and row.get("duration") is not None for row in rows), "missing-frame-fields")
    for row in rows:
        for key in ("start", "duration", *OPTIONAL_FRAME_FIELDS):
            value = row.get(key)
            if key in ("start", "duration") or value is not None:
                number = frame_integer(value)
                require(number is not None, "invalid-frame-fields")
                row[key] = str(number)
        swap = frame_integer(row.get("swap-id"))
        require(swap is not None, "invalid-frame-id")
        row["swap-id"] = str(swap)
    if any("display-id" in row for row in rows):
        # macOS reports a virtual (UINT32_MAX) lifetime alongside the actual display.
        # A swap can repeat, and the physical start can be encoded before epoch zero.
        for row in rows:
            if "display-id" in row:
                display = frame_integer(row["display-id"])
                require(display is not None and display < 2**32, "ambiguous-display")
                row["display-id"] = str(display)
        displays = {row.get("display-id") for row in rows} - {"4294967295"}
        require(len(displays) == 1 and all(value and 0 < int(value) < 2**32 - 1 for value in displays),
                "ambiguous-display")
        physical = [row for row in rows if row["display-id"] in displays]
        for row in physical:
            lifetime = frame_integer(row.get("lifetime-id"))
            require(lifetime is not None, "missing-lifetime-id")
            row["lifetime-id"] = str(lifetime)
        rows = []
        for row in physical:
            start, duration = int(row["start"]), int(row["duration"])
            require(duration < 2**63, "invalid-frame-fields")
            if start >= 2**63:
                start -= 2**64
            require(start + duration >= 0, "invalid-frame-fields")
            rows.append(dict(row, start=str(start)))
        ids = [row["lifetime-id"] for row in rows]
    else:
        ids = [row["swap-id"] for row in rows]
    require(len(ids) == len(set(ids)), "duplicate-frame-id")
    values = frame_presentations(rows)
    require(len(values) == len(rows), "ambiguous-frame-presentations")
    return values, rows


def validate_capture(metadata):
    """Validate the target and fixture even for non-certifying diagnostics."""
    require(isinstance(metadata, dict) and metadata.get("version") == 1, "invalid-metadata")
    require(metadata.get("driver") == "appkit-trackpad-v1"
            or (metadata.get("mode") == "smoke" and metadata.get("driver") in ("appkit-wheel-v1", "appkit-clip-v1")),
            "wrong-driver")
    require(metadata.get("occluded") is False, "occluded")
    require(metadata.get("fixture") is True and metadata.get("nonfixture_network") is False, "nonfixture-network")
    require(valid_origin(metadata.get("origin")), "invalid-fixture-origin")
    require(integer(metadata.get("pid")) and metadata["pid"] > 0, "invalid-target-pid")
    require(canonical(metadata.get("page")) in SURFACES
            and metadata.get("identifier") == SURFACES[canonical(metadata.get("page"))], "wrong-target-identifier")
    if "requested_page" in metadata:
        require(canonical(metadata["requested_page"]) == metadata["page"], "wrong-requested-surface")
    require(isinstance(metadata.get("executable"), str) and metadata["executable"].endswith("/FestivalDesktop"),
            "invalid-target-executable")
    require(isinstance(metadata.get("build"), dict) and metadata["build"].get("configuration") == "Release"
            and metadata["build"].get("optimized") is True and metadata["build"].get("probe") is True,
            "wrong-build")


def preflight(metadata):
    """Certify only a physical M1 8 GiB Mac mini with proven fixed 120 Hz DisplayPort."""
    validate_capture(metadata)
    host = metadata.get("host")
    require(isinstance(host, dict) and host.get("model") == "Macmini9,1"
            and host.get("memory_bytes") == 8 * 1024 ** 3
            and host.get("cpu") == "Apple M1", "wrong-host")
    require(metadata.get("mode") == "probe", "wrong-mode")
    viewport = metadata.get("viewport")
    require(isinstance(viewport, list) and len(viewport) == 2 and all(numeric(v) and v > 0 for v in viewport),
            "invalid-viewport")
    display = metadata.get("display")
    require(isinstance(display, dict) and display.get("external") is True
            and display.get("connection") == "DisplayPort" and display.get("fixed") is True
            and display.get("refresh_hz") == 120 and display.get("vrr") is False, "wrong-display-mode")
    require(metadata.get("thermal") == "nominal" and metadata.get("low_power") is False
            and all(integer(metadata.get(key)) and metadata[key] == 1 for key in ("pressure", "pressure_after"))
            and numeric(metadata.get("swap_before")) and numeric(metadata.get("swap_after"))
            and 0 <= metadata["swap_after"] <= metadata["swap_before"], "host-pressure-or-thermal")


def validate_trackpad(window, start, end):
    """Check observed NSEvent phase bits, unbounded travel and clock-derived velocity."""
    samples = window["native_phases"]
    shift = 8 if window["phase"] == "coast" else 0
    require(isinstance(samples, list) and 3 <= len(samples) <= 4096 and all(integer(x) for x in samples)
            and samples[0] == 1 << shift and samples[-1] == 8 << shift
            and all(x == 4 << shift for x in samples[1:-1]), "invalid-native-phases")
    left, right, limit = (window[key] for key in ("start_offset", "end_offset", "scroll_limit"))
    require(all(numeric(x) for x in (left, right, limit)) and 0 <= left <= limit and 0 < right < limit
            and abs((right - left) * window["direction"] - window["travel"]) < 0.01, "invalid-native-travel")
    require(end > start and math.isclose(window["velocity"], window["travel"] * 1e9 / (end - start),
                                         rel_tol=0.001), "invalid-native-velocity")


def _venue_argument(venue):
    """Reject unsupported API arguments before any evidence read."""
    if venue not in (None, VENUE_ID):
        raise ValueError("unsupported-venue")


def _venue_metadata(directory, venue):
    """Read metadata, retaining legacy exceptions when no venue is requested."""
    reader = _venue_json if venue == VENUE_ID else read_json
    return reader(directory / "capture-metadata.json")


def _venue_schema(metadata):
    """Validate sample schemas before any venue gate dereferences them."""
    for key in ("display_before", "display_after", "profiler_before", "profiler_after"):
        sample = metadata.get(key)
        if key.startswith("display"):
            ok = (isinstance(sample, dict) and _display_id(sample.get("id"))
                  and "refresh_hz" in sample
                  and (sample["refresh_hz"] is None or _venue_num(sample["refresh_hz"]))
                  and type(sample.get("external")) is bool)
        else:
            ok = isinstance(sample, dict) and isinstance(sample.get("external"), list)
            if ok:
                for entry in sample["external"]:
                    if not (isinstance(entry, dict) and "connection" in entry and "refresh_hz" in entry
                            and "vrr" in entry
                            and (entry["connection"] is None or type(entry["connection"]) is str)
                            and (entry["refresh_hz"] is None or _venue_num(entry["refresh_hz"]))
                            and (entry["vrr"] is None or type(entry["vrr"]) is bool)):
                        ok = False
                        break
        require(ok, "venue-schema:" + key)


def _venue_stage_a(directory, metadata):
    """Read complete venue evidence in retryable order, then validate sample shapes."""
    for key in ("pressure_after", "swap_after", "display_after", "profiler_after"):
        require(key in metadata, "venue-incomplete:" + key)
    ready = _venue_json(directory / "ready.json")
    data, manifest = _venue_json(directory / "build-manifest.json", raw=True)
    receipt = _venue_json(directory / "receipt.json")
    require(isinstance(receipt, dict) and integer(receipt.get("version")) and receipt["version"] == 1
            and integer(receipt.get("pid")) and receipt.get("error") is None
            and (not integer(metadata.get("pid")) or receipt["pid"] == metadata["pid"]), "invalid-receipt")
    toc = directory / "trace-toc.xml"
    require(toc.is_file(), "frame-lifetimes-not-target-scoped")
    try:
        ET.fromstring(read_xml(directory, "trace-toc.xml"))
    except (EvidenceError, ET.ParseError) as error:
        raise EvidenceError("invalid-trace-toc") from error
    rows = trace_rows(directory, "coreanimation-lifetime-interval.xml")
    require(bool(rows), "no-target-frames")
    trace_rows(directory, "time-info.xml")
    read_xml(directory, "os-signpost.xml")
    _venue_schema(metadata)
    return ready, data, manifest, receipt, rows


def _venue_identity(metadata):
    """Validate the canonical surface and probe or rehearsal identity."""
    page = metadata.get("page")
    require(type(page) is str and page in SURFACES_38, "identity-invalid:page")
    requested = metadata.get("requested_page")
    require(type(requested) is str and requested == page, "identity-invalid:requested_page")
    ordinal = metadata.get("ordinal")
    require(integer(ordinal) and 1 <= ordinal <= 38 and SURFACES_38[ordinal - 1] == page,
            "identity-invalid:ordinal")
    if metadata["mode"] == "probe":
        require(_uuid(metadata.get("campaign_id")), "identity-invalid:campaign_id")
        require(integer(metadata.get("attempt")) and metadata["attempt"] >= 1, "identity-invalid:attempt")
    else:
        require("campaign_id" not in metadata, "identity-invalid:campaign_id")
        require("attempt" not in metadata, "identity-invalid:attempt")


def _venue_build(metadata, ready, data, manifest):
    """Bind ready, build and manifest evidence to the target process and executable."""
    build = metadata.get("build")
    keys = {"configuration", "optimized", "probe", "kind", "debug", "manifest_sha256"}
    require(isinstance(build, dict) and set(build) <= keys, "build-untruthful:build")
    require(type(build.get("configuration")) is str and build["configuration"] == "Release",
            "build-untruthful:configuration")
    require(build.get("optimized") is True, "build-untruthful:optimized")
    require(build.get("probe") is True, "build-untruthful:probe")
    require(type(build.get("kind")) is str and build["kind"] == "release-equivalent", "build-untruthful:kind")
    require(build.get("debug") is False, "build-untruthful:debug")
    require(_hex(build.get("manifest_sha256")), "build-untruthful:manifest_sha256")
    require(_hex(metadata.get("executable_sha256")), "build-untruthful:executable_sha256")
    require(isinstance(ready, dict) and integer(ready.get("pid")) and integer(metadata.get("pid"))
            and ready["pid"] == metadata["pid"], "build-untruthful:ready-pid")
    for key in ("page", "driver"):
        require(type(ready.get(key)) is str and ready[key] == metadata.get(key), "build-untruthful:ready-" + key)
    ready_build = ready.get("build")
    require(isinstance(ready_build, dict) and set(ready_build) == {"debug", "driver"}
            and ready_build.get("driver") is True and type(ready_build.get("debug")) is bool,
            "build-untruthful:ready-build")
    require(ready_build["debug"] is not True, "build-untruthful:ready-debug")
    require(hashlib.sha256(data).hexdigest() == build["manifest_sha256"], "build-untruthful:manifest")
    bundle = manifest.get("bundle") if isinstance(manifest, dict) else None
    require(isinstance(bundle, dict) and _hex(bundle.get("executable_sha256")), "build-untruthful:manifest-bundle")
    require(bundle["executable_sha256"] == metadata["executable_sha256"], "build-untruthful:manifest-executable")


def _venue_profiler(metadata):
    """Require fixed external 120 Hz DisplayPort in both profiler/CG observations."""
    for suffix in ("before", "after"):
        external = metadata["profiler_" + suffix]["external"]
        cg = metadata["display_" + suffix]
        require(len(external) == 1, "profiler-omission:display")
        entry = external[0]
        for key in ("connection", "refresh", "vrr"):
            field = "refresh_hz" if key == "refresh" else key
            require(entry[field] is not None, "profiler-omission:" + key)
        require(cg["external"] is True, "profiler-conflict:external")
        require(entry["connection"] == "DisplayPort", "profiler-conflict:connection")
        require(cg["refresh_hz"] is not None and entry["refresh_hz"] == 120 and cg["refresh_hz"] == 120,
                "profiler-conflict:refresh")
        require(entry["vrr"] is False, "profiler-conflict:vrr")


def _venue_display(metadata):
    """Require whole before/after samples to agree, including extra keys."""
    require(_same(metadata["display_before"], metadata["display_after"])
            and _same(metadata["profiler_before"], metadata["profiler_after"]), "display-changed")


def _venue_screen(metadata, receipt):
    """Validate the ready/end NSScreen proof and its link to CG."""
    proof = receipt.get("screen_proof")
    require(isinstance(proof, dict), "screen-proof-missing:screen_proof")
    samples = proof.get("samples")
    require(isinstance(samples, list) and len(samples) == 2 and all(isinstance(s, dict) for s in samples),
            "screen-proof-missing:samples")
    require(type(proof.get("changed")) is bool, "screen-proof-missing:changed")
    require(integer(proof.get("parameter_changes")) and proof["parameter_changes"] >= 0,
            "screen-proof-missing:parameter_changes")
    validators = {
        "at": lambda v: type(v) is str, "window_screen_id": _display_id, "scroll_screen_id": _display_id,
        "maximum_fps": integer, "minimum_refresh_interval": lambda v: _venue_num(v) and v > 0,
        "maximum_refresh_interval": lambda v: _venue_num(v) and v > 0, "cg_refresh_hz": _venue_num,
        "active_displays": integer, "mirrored": lambda v: type(v) is bool,
    }
    for sample in samples:
        for key, validator in validators.items():
            require(key in sample and validator(sample[key]), "screen-proof-missing:" + key)
    for index, sample in enumerate(samples):
        require(sample["at"] == ("ready", "end")[index], "screen-proof-conflict:at")
        require(sample["maximum_fps"] == 120, "screen-proof-conflict:maximum_fps")
        lo, hi = sample["minimum_refresh_interval"], sample["maximum_refresh_interval"]
        ns = 1e9 * lo
        require(lo == hi and math.isfinite(ns) and round(ns) in (8333333, 8333334), "screen-interval-mismatch")
        require(sample["cg_refresh_hz"] == 120.0, "screen-proof-conflict:cg_refresh_hz")
        require(sample["active_displays"] == 1, "screen-proof-conflict:active_displays")
        require(sample["mirrored"] is False, "screen-proof-conflict:mirrored")
        require(sample["scroll_screen_id"] == sample["window_screen_id"], "screen-proof-conflict:scroll_screen_id")
    require(_same({k: v for k, v in samples[0].items() if k != "at"},
                  {k: v for k, v in samples[1].items() if k != "at"}), "screen-proof-conflict:samples")
    require(proof["changed"] is False, "screen-proof-conflict:changed")
    require(proof["parameter_changes"] == 0, "screen-proof-conflict:parameter_changes")
    require(samples[0]["window_screen_id"] == metadata["display_before"]["id"], "screen-proof-conflict:display_id")


def _venue_trace(metadata, rows):
    """Bind physical lifetime display IDs to the CG sample."""
    require(all("display-id" in row and row["display-id"] is not None for row in rows), "trace-display-missing")
    values = [frame_integer(row["display-id"]) for row in rows]
    require(all(value is not None and value < 2**32 for value in values), "ambiguous-display")
    physical = set(values) - {4294967295}
    require(bool(physical), "trace-display-unbound")
    require(len(physical) == 1, "ambiguous-display")
    require(next(iter(physical)) == metadata["display_before"]["id"], "trace-display-unbound")


def _venue_checks(metadata, ready, data, manifest, receipt, rows):
    """Evaluate every gate in fixed order and retain each gate's first failure."""
    checks = []
    for name, function, args in (
        ("identity", _venue_identity, (metadata,)),
        ("build", _venue_build, (metadata, ready, data, manifest)),
        ("profiler", _venue_profiler, (metadata,)),
        ("display", _venue_display, (metadata,)),
        ("screen", _venue_screen, (metadata, receipt)),
        ("trace", _venue_trace, (metadata, rows)),
    ):
        try:
            function(*args)
            reason = None
        except EvidenceError as error:
            reason = str(error)
        checks.append({"gate": name, "reason": reason})
    return checks


def _venue_rehearsal_preflight(metadata):
    """Run only the nonqualifying legacy capture, viewport and pressure checks."""
    validate_capture(metadata)
    viewport = metadata.get("viewport")
    require(isinstance(viewport, list) and len(viewport) == 2 and all(numeric(v) and v > 0 for v in viewport),
            "invalid-viewport")
    require(metadata.get("thermal") == "nominal" and metadata.get("low_power") is False
            and all(integer(metadata.get(key)) and metadata[key] == 1 for key in ("pressure", "pressure_after"))
            and numeric(metadata.get("swap_before")) and numeric(metadata.get("swap_after"))
            and 0 <= metadata["swap_after"] <= metadata["swap_before"], "host-pressure-or-thermal")


def grade(directory, *, venue=None):
    """Grade legacy or venue evidence; return 0 pass, 1 miss, 2 inconclusive."""
    _venue_argument(venue)
    directory = Path(directory)
    marked = False
    venue_report = None
    try:
        metadata = _venue_metadata(directory, venue)
        marked = isinstance(metadata, dict) and "venue" in metadata
        if venue == VENUE_ID and not marked:
            return 2, {"status": "inconclusive", "reason": "not-venue-evidence"}
        if marked:
            if type(metadata["venue"]) is not str or metadata["venue"] != VENUE_ID:
                raise EvidenceError("invalid-venue")
            if type(metadata.get("mode")) is not str or metadata["mode"] not in ("probe", "rehearsal"):
                raise EvidenceError("invalid-venue")
            venue_report = {"id": VENUE_ID, "mode": metadata["mode"]}
            ready, data, manifest, receipt, rows = _venue_stage_a(directory, metadata)
            checks = _venue_checks(metadata, ready, data, manifest, receipt, rows)
            venue_report["checks"] = checks
            if metadata["mode"] == "probe":
                primary = next((check["reason"] for check in checks if check["reason"] is not None), None)
                if primary is not None:
                    raise EvidenceError(primary)
    except EvidenceError as error:
        report = {"status": "inconclusive", "reason": str(error)}
        if venue_report is not None:
            return _venue_result(report, True, None, None, venue_report, 2)
        return 2, report
    return _grade(directory, metadata, venue_report)


def _grade(directory, metadata, venue_report):
    """Run frozen grading statements, optionally enriching venue diagnostics."""
    venue = venue_report is not None
    rehearsal = venue and venue_report["mode"] == "rehearsal"
    raw = hitches = None
    try:
        diagnostic = isinstance(metadata, dict) and metadata.get("mode") == "smoke"
        if diagnostic:
            validate_capture(metadata)
        elif rehearsal:
            _venue_rehearsal_preflight(metadata)
        else:
            preflight(metadata)
        receipt = _venue_json(directory / "receipt.json") if venue else read_json(directory / "receipt.json")
        require(isinstance(receipt, dict) and receipt.get("version") == 1
                and receipt.get("pid") == metadata["pid"] and receipt.get("error") is None, "invalid-receipt")
        if not diagnostic:
            conditions = receipt.get("conditions")
            require(isinstance(conditions, dict) and conditions.get("thermal") == "nominal"
                    and conditions.get("low_power") is False, "host-pressure-or-thermal")
        page = receipt.get("page")
        require(canonical(page) in SURFACES and metadata.get("page") == page, "invalid-surface")
        travel = COMPACT_TRAVEL if canonical(page) in COMPACT_SURFACES else STANDARD_TRAVEL
        events = markers(read_xml(directory, "os-signpost.xml"), metadata["pid"])
        paired = signpost_windows(events)
        motion = receipt.get("windows")
        require(isinstance(motion, list) and len(motion) == len(paired) == GESTURES * 2, "invalid-motion-count")
        clock = trace_rows(directory, "time-info.xml")
        require(len(clock) == 1 and clock[0].get("target-pid") in (None, "SINGLE", str(metadata["pid"])), "wrong-clock-pid")
        frames_data, frame_rows = _frames(directory, metadata["pid"])
        trackpad = metadata["driver"] == "appkit-trackpad-v1"
        fields = {"index", "phase", "start_mach", "end_mach", "travel", "velocity", "direction", "occluded"}
        if trackpad:
            fields.update(("native_phases", "start_offset", "end_offset", "scroll_limit"))
        seen = set()
        windows = []
        for position, window in enumerate(motion):
            require(isinstance(window, dict) and set(window) == fields, "invalid-motion-window")
            index, phase = window["index"], window["phase"]
            require(integer(index) and index == position // 2 + 1 and phase == ("contact", "coast")[position % 2]
                    and paired[position][:2] == (index, phase)
                    and (index, phase) not in seen, "invalid-motion-identity")
            seen.add((index, phase))
            require(clock_integer(window["start_mach"]) and clock_integer(window["end_mach"])
                    and window["start_mach"] < window["end_mach"], "invalid-motion-clock")
            require(numeric(window["travel"]) and (window["travel"] >= travel[phase] if trackpad
                                                     else abs(window["travel"] - travel[phase]) < 1)
                    and numeric(window["velocity"]) and window["velocity"] >= 0
                    and integer(window["direction"]) and window["direction"] == (1 if index % 2 else -1)
                    and window["occluded"] is False, "incomplete-motion")
            if phase == "coast":
                require(window["velocity"] >= 300, "incomplete-fast-coast")
            try:
                start, end = mach_window_ns([validate_clock(clock[0])], window["start_mach"], window["end_mach"])
            except (ValueError, TypeError) as error:
                if isinstance(error, EvidenceError):
                    raise
                raise EvidenceError("invalid-motion-clock") from error
            require(integer(start) and integer(end) and 0 <= start < end and numeric(end - start),
                    "invalid-motion-clock")
            if trackpad:
                validate_trackpad(window, start, end)
                if phase == "coast":
                    contact = motion[position - 1]
                    require(window["scroll_limit"] == contact["scroll_limit"]
                            and abs(window["start_offset"] - contact["end_offset"]) < 1, "discontinuous-native-motion")
            windows.append((index, phase, start, end))
        for (_, _, start, end), (_, _, left, right) in zip(windows, paired):
            require(abs(start - left) <= MAX_CLOCK_SKEW_NS and abs(end - right) <= MAX_CLOCK_SKEW_NS,
                    "signpost-clock-mismatch")
        pools = {"contact": [], "coast": []}
        if venue:
            raw = {}
            hitches = []
            hitch_values = {int(row["start"]) + int(row["duration"]): row.get("hitch-duration")
                            for row in frame_rows}
        failure = None
        for index, phase, start, end in paired:
            contained = [frame["presented_ns"] for frame in frames_data if start <= frame["presented_ns"] < end]
            gaps = [right - left for left, right in zip(contained, contained[1:])]
            if venue:
                for ordinal, (gap, presented) in enumerate(zip(gaps, contained[1:])):
                    if gap > BUDGET_NS:
                        item = {"gesture": index, "phase": phase, "ordinal": ordinal,
                                "gap_ns": gap, "end_presented_ns": presented}
                        if hitch_values.get(presented) is not None:
                            item["trace_hitch_ns"] = int(hitch_values[presented])
                        hitches.append(item)
            if len(gaps) < 1 or min(gaps) <= 0:
                if not venue:
                    raise EvidenceError("missing-window-frames")
                if failure is None:
                    failure = "missing-window-frames"
            if not diagnostic:
                if any(gap > 25_000_000 for gap in gaps):
                    if not venue:
                        raise EvidenceError("ambiguous-frame-gap")
                    if failure is None:
                        failure = "ambiguous-frame-gap"
            pools[phase].extend(gaps)
        if venue:
            for phase, gaps in pools.items():
                raw[phase] = {"intervals": len(gaps), "p99_ns": nearest_rank(gaps) if gaps else None,
                              "worst_ns": max(gaps) if gaps else None,
                              "over_budget": sum(gap > BUDGET_NS for gap in gaps),
                              "gaps_over_25ms": sum(gap > 25_000_000 for gap in gaps),
                              "meets_min_intervals": len(gaps) >= MIN_INTERVALS}
        if failure is not None:
            raise EvidenceError(failure)
        result = {"page": page, "status": "pass", "phases": {}}
        for phase, gaps in pools.items():
            require(len(gaps) >= MIN_INTERVALS, "insufficient-" + phase + "-intervals")
            value = nearest_rank(gaps)
            result["phases"][phase] = {"intervals": len(gaps), "p99_ns": value, "budget_ns": BUDGET_NS,
                                       "worst_ns": max(gaps), "over_budget": sum(gap > BUDGET_NS for gap in gaps)}
            if value > BUDGET_NS:
                result["status"] = "miss"
        if diagnostic:
            return _venue_result(result, venue, raw, hitches, venue_report, 2, "diagnostic-only")
        return _venue_result(result, venue, raw, hitches, venue_report, 0 if result["status"] == "pass" else 1)
    except EvidenceError as error:
        return _venue_result({"status": "inconclusive", "reason": str(error)},
                             venue, raw, hitches, venue_report, 2)


def _venue_result(report, venue, raw, hitches, venue_report, code, reason=None):
    """Attach venue diagnostics without changing legacy report shapes."""
    if not venue:
        if reason is not None:
            report = dict(report, status="inconclusive", reason=reason)
        return code, report
    if reason is not None:
        report = dict(report, status="inconclusive", reason=reason)
    if venue_report["mode"] == "rehearsal":
        report = {"status": "inconclusive", "reason": "rehearsal-only",
                  "would_be": {"exit": code, "reason": report["reason"] if code == 2 else None}}
        code = 2
    if raw is not None:
        report.update(raw=raw, hitches=hitches)
    report["venue"] = venue_report
    if code == 2:
        report.pop("page", None)
        report.pop("phases", None)
    return code, report


def compare(baseline, candidate, *, venue=None):
    """Grade matched independent arms; a single missing arm never certifies an A/B."""
    _venue_argument(venue)
    def marker(path):
        try:
            data = _venue_metadata(Path(path), VENUE_ID)
            return "T" if isinstance(data, dict) and "venue" in data else "F" if isinstance(data, dict) else "U"
        except EvidenceError:
            return "U"
    left_state, right_state = marker(baseline), marker(candidate)
    if venue == VENUE_ID and "F" in (left_state, right_state):
        return 2, {"status": "inconclusive", "reason": "not-venue-evidence"}
    if (left_state, right_state) in (("T", "F"), ("F", "T")):
        return 2, {"status": "inconclusive", "reason": "mismatched-venue"}
    if venue is None and "T" not in (left_state, right_state):
        # Classification must not expose a candidate read error before legacy grading.
        return _compare(baseline, candidate, None)
    left, right = grade(baseline, venue=VENUE_ID), grade(candidate, venue=VENUE_ID)
    if left[0] == 2 or right[0] == 2:
        return 2, {"status": "inconclusive", "reason": "inconclusive-arm",
                   "baseline": left[1], "candidate": right[1]}
    return _compare(baseline, candidate, (left, right))


def _compare(baseline, candidate, graded):
    """Run the unchanged legacy compare remainder on existing grade payloads."""
    if graded is None:
        left, right = grade(baseline), grade(candidate)
    else:
        left, right = graded
    if left[1].get("page") is None or left[1].get("page") != right[1].get("page"):
        return 2, {"status": "inconclusive", "reason": "mismatched-ab-surfaces", "baseline": left[1], "candidate": right[1]}
    if left[0] == 2 or right[0] == 2:
        return 2, {"status": "inconclusive", "baseline": left[1], "candidate": right[1]}
    first = read_json(Path(baseline) / "capture-metadata.json")
    second = read_json(Path(candidate) / "capture-metadata.json")
    if any(first.get(key) != second.get(key) for key in ("host", "display", "viewport", "origin", "requested_page")):
        return 2, {"status": "inconclusive", "reason": "mismatched-ab-conditions", "baseline": left[1], "candidate": right[1]}
    if first["pid"] == second["pid"]:
        start = read_json(Path(baseline) / "receipt.json")["windows"][0]["start_mach"]
        if start == read_json(Path(candidate) / "receipt.json")["windows"][0]["start_mach"]:
            return 2, {"status": "inconclusive", "reason": "duplicate-ab-capture"}
    status = "pass" if right[0] == 0 else "miss"
    return ({"pass": 0, "miss": 1, "inconclusive": 2}[status],
            {"status": status, "baseline": left[1], "candidate": right[1]})
