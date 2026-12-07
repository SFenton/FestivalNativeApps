#!/usr/bin/env python3
"""Capture and offline-rescore perf-only in-app native page flicks."""

import argparse
import base64
from datetime import datetime, timezone
import gzip
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET


RETAIL = "com.sfenton.festivalscoretracker.native"
MODEL = "iPhone 18 Pro"
AUTHORIZED_PERF_DEVICES = {
    "00008160-00022d8230914036": MODEL,
    "00008160-000e30d934c00036": "iPhone Duo",
}
# The Duo's devicectl marketing name reads plain "iPhone" on current iOS; its UDID still pins it.
PERF_DEVICE_MARKETING_ALIASES = {"iPhone Duo": {"iPhone Duo", "iPhone"}}
DEVELOPER = "/Applications/Xcode.app/Contents/Developer"
SUBSYSTEM = "com.sfenton.fst.live-scroll"
MARKERS = {"ArtworkReceived": "artwork", "PublicationReceived": "publication",
           "PublicationNotice": "notice",
           "SuggestionsDragBegan": "began", "SuggestionsDragEnded": "ended"}
PAGE_SUBSYSTEM = "com.sfenton.fst.page-scroll"
PAGE_BATCH_MARKERS = {"PerfSuggestionsBatchAppend": "batch-append"}
PAGE_MARKERS = {"NativePageDrag": "contact", "NativePageCoast": "coast"}
PAGE_BOUNDARY_MARKERS = {"NativePageCoastBoundary": "boundary"}
PAGE_HOLD_MARKERS = {"NativeDragRateHold": "hold"}
PERF_RESET_MARKERS = {"PerfDriverReset": "reset"}
PERF_RESET_TIMEOUT_MARKERS = {"PerfDriverResetWaitTimeout": "reset-wait-timeout"}
PERF_RANGE_PRIME_MARKERS = {"PerfRangePrimed": "range-primed"}
PERF_TRANSITION_MARKERS = {"PerfTransition": "transition"}
PERF_READINESS_MARKERS = {
    "PerfDriverReadinessSatisfied": "readiness-satisfied",
    "PerfDriverReadinessTimeout": "readiness-timeout",
}
PERF_TERMINAL_MARKERS = {
    "PerfFailed": "driver-failed",
    "PerfDriverNotApplicable": "not-applicable",
}
PERF_READINESS_STAGES = {
    1: "presentation",
    2: "target",
    3: "topmost",
    4: "layout",
    5: "content",
    6: "range",
    7: "stable",
}
PERF_SUGGESTIONS_LOADING_MARKERS = {
    "PerfDeepForwardRangeWaitSatisfied": "range-wait-satisfied",
    "PerfDeepForwardRangeWaitTimeout": "range-wait-timeout",
    "PerfSuggestionsClaim": "claim",
    "PerfSuggestionsBatchAppend": "batch-append",
    "PerfSuggestionsBoundaryWithMore": "boundary-with-more",
    "PerfSuggestionsLoadMoreFooter": "load-more-footer",
}
PAGE_MARKER_FORMAT_VERSION = 4
MAX_HOLD_RELEASE_MATCH_NS = 100_000_000
PERF_MARKERS = {"PerfReady": "ready", "PerfPlanComplete": "complete"}
PERF_RECEIPT_MARKERS = {
    "PerfTouchGestureBegan": "gesture-began",
    "PerfTouchMoveStarted": "move-started",
    "PerfTouchGestureEnded": "gesture-ended",
}
PAGE_CODES = {
    "songs": 1, "full-rankings": 2, "full-combo-rankings": 3, "compete": 4,
    "song-detail": 5, "song-leaderboard": 6, "song-band-leaderboard": 7,
    "band-rankings": 8, "player-profile": 9, "statistics": 10, "rivals": 11,
    "all-rivals": 12, "rival-detail": 13, "rivalry": 14, "suggestions": 15,
    "shop": 16, "player-bands": 17, "band-detail": 18, "player-history": 19,
    "settings": 20, "global-search": 21, "privacy-policy": 22,
    "notifications": 23, "song-paths": 24, "leaderboards": 25,
    "songs-filter": 26, "songs-sort": 27, "suggestions-filter": 28,
    "songs-filter-sub": 29,
}
PAGE_ALIASES = {"search": "global-search"}
PAGE_NAMES = tuple(
    name for name in PAGE_CODES if name != "songs-filter-sub"
) + tuple(PAGE_ALIASES)
SONGS_FILTER_SUBPAGE_IDS = frozenset((
    "year", "duration", "shop", "double-bass",
    "score.global", "score.individual",
    "season", "percentile", "stars", "intensity",
))
DEFAULT_DEEP_FLICK_PAGE_PROFILE = {
    "velocity": 4_500.0,
    "start_y": 0.94,
    "end_y": 0.07,
}
DEEP_FLICK_PAGE_PROFILES = {
    "notifications": {
        **DEFAULT_DEEP_FLICK_PAGE_PROFILE,
        "velocity": 3_800.0,
    },
    "global-search": {
        **DEFAULT_DEEP_FLICK_PAGE_PROFILE,
        "velocity": 3_000.0,
    },
    "song-leaderboard": {
        "velocity": 3_000.0,
        "start_y": 0.74,
        "end_y": 0.10,
    },
    **{
        page: {
            **DEFAULT_DEEP_FLICK_PAGE_PROFILE,
            "velocity": 2_000.0,
            "start_y": 0.80,
            "end_y": 0.25,
        }
        for page in (
            "songs-filter", "songs-sort", "suggestions-filter",
            "songs-filter-sub",
        )
    },
}
SHEET_PAGE_NAMES = frozenset((
    "songs-filter", "songs-sort", "suggestions-filter", "songs-filter-sub",
))
TRANSITION_WORKLOADS = frozenset((
    "sheet-cycle", "subpage-cycle", "toggle-cycle",
))
# Must match `UKPerfTouchTrace.transitionKindCode` in the in-app driver.
TRANSITION_KIND_CODES = {"sheet-cycle": 1, "toggle-cycle": 2, "subpage-cycle": 3}
TRANSITION_WINDOWS_PER_ACTION = {
    "sheet-cycle": 2,
    "subpage-cycle": 2,
    "toggle-cycle": 1,
}


def canonical_page(page):
    """Resolve a public CLI alias to the shared numeric marker route."""
    if isinstance(page, str) and page.startswith("songs-filter-sub:"):
        identifier = page.partition(":")[2]
        require(identifier in SONGS_FILTER_SUBPAGE_IDS, "Unknown Songs Filter sub-page.")
        return "songs-filter-sub"
    return PAGE_ALIASES.get(page, page)


def transition_marker_count(workload, action_count):
    """Return the visual transition windows emitted for one action plan."""
    require(
        workload in TRANSITION_WINDOWS_PER_ACTION,
        "Unknown transition workload.",
    )
    return action_count * TRANSITION_WINDOWS_PER_ACTION[workload]


def is_registered_page(page):
    """Return whether a public page name is accepted by the in-app driver."""
    if not isinstance(page, str) or page == "songs-filter-sub":
        return False
    try:
        return canonical_page(page) in PAGE_CODES
    except CaptureError:
        return False


def page_code(page):
    """Return the marker route code for a registered page or alias."""
    native_page = canonical_page(page)
    require(native_page in PAGE_CODES, "Unknown native page.")
    return PAGE_CODES[native_page]


class CaptureError(ValueError):
    """A prerequisite or attribution check failed; there is no grade."""


# In-app deep plans can wait up to 8 s per forward flick for loaded range, so the
# recording must outlast the slowest plan; xctrace also needs time to save a large trace.
INAPP_RECORD_SECONDS = 150
INAPP_SAVE_GRACE_SECONDS = 180
ARTIFACT_XML_GZIP_THRESHOLD = 5 * 1024 * 1024
CAPTURE_METADATA = "capture-metadata.json"
INAPP_TRACE_SCHEMAS = (
    "coreanimation-lifetime-interval",
    "time-info",
    "display-surface-swap",
)
RESCORE_ARTIFACTS = (
    "coreanimation-lifetime-interval.xml",
    "time-info.xml",
    "gestures.json",
    "page-markers.json",
    "live-markers.json",
)


def require(condition, reason):
    """Stop before continuing with unverified state, including in optimized Python."""
    if not condition:
        raise CaptureError(reason)


def _write_new_bytes(path, data):
    """Write one private artifact without replacing prior capture evidence."""
    require(not path.exists(), f"Artifact already exists: {path.name}.")
    with path.open("xb") as stream:
        stream.write(data)


def write_inapp_failure_diagnostic(directory, error):
    """Persist the bounded reason an in-app capture stopped before emitting its report."""
    reason = str(error) if isinstance(error, CaptureError) else type(error).__name__
    _write_new_bytes(directory / "capture-diagnostics.json", (json.dumps({
        "stage": "inapp-record",
        "error_type": type(error).__name__,
        "reason": reason,
    }, sort_keys=True, indent=2) + "\n").encode("utf-8"))


def persist_exported_xml(source, artifact_directory, *, threshold=ARTIFACT_XML_GZIP_THRESHOLD):
    """Copy one Instruments XML export, gzip-compressing only exports over the limit."""
    require(source.is_file(), f"Missing exported trace table: {source.name}.")
    require(artifact_directory.is_dir(), "Artifact directory does not exist.")
    compressed = source.stat().st_size > threshold
    destination = artifact_directory / (source.name + ".gz" if compressed else source.name)
    require(not destination.exists(), f"Artifact already exists: {destination.name}.")
    with source.open("rb") as input_stream:
        if compressed:
            with gzip.open(destination, "xb") as output_stream:
                shutil.copyfileobj(input_stream, output_stream)
        else:
            with destination.open("xb") as output_stream:
                shutil.copyfileobj(input_stream, output_stream)
    return destination


def checked(args, label, timeout=60, env=None):
    """Run a local tool without exposing personal device names, XCUI logs or raw trace output."""
    result = subprocess.run(args, capture_output=True, timeout=timeout, env=env)
    if result.returncode:
        raise CaptureError(f"{label} failed (exit {result.returncode}).")
    return result.stdout


def canonical_path(value):
    """Normalize CoreDevice and Instruments spellings of the same installed bundle path."""
    path = unquote(urlsplit(value).path).rstrip("/")
    return path.removeprefix("/private") if path.startswith("/private/var/") else path


def check_target(toc, udid, pid, bundle_path):
    """Require one physical recording of the exact previously observed retail container and PID."""
    runs = toc.findall("./run")
    require(len(runs) == 1 and runs[0].get("number") == "1", "Expected one trace run.")
    run = runs[0]
    device, process = run.find("info/target/device"), run.find("info/target/process")
    require(device is not None and device.get("uuid", "").lower() == udid.lower()
            and device.get("platform") == "iOS", "Trace is not from the specified physical iPhone.")
    require(process is not None and process.get("pid") == str(pid), "Trace target PID changed.")
    container = canonical_path(bundle_path)
    paths = {canonical_path(node.get("path")) for node in run.findall(".//process")
             if node.get("pid") == str(pid) and node.get("path")}
    require(bool(paths) and paths <= {container, container + "/FestivalMobile"},
            "Cannot attribute all target process records to the installed FST container.")
    return run


def job_table(run, schema, pid):
    """Return a single target-scoped lifetime table, or an unambiguous auxiliary table."""
    tables = [t for t in run.findall("data/table") if t.get("schema") == schema
              and t.get("target-pid") in (None, "SINGLE", str(pid))]
    require(len(tables) == 1, f"Missing or ambiguous {schema} table.")
    target = tables[0].get("target-pid")
    require(target is not None or schema != "coreanimation-lifetime-interval",
            "Frame lifetimes are not target scoped.")
    scope = f' and @target-pid="{target}"' if target is not None else ""
    return f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"{scope}]'


def scoped_signposts(raw, pid, names, *, subsystem=SUBSYSTEM):
    """Yield only the requested static event names authored by the traced app in the measurement subsystem."""
    root = ET.fromstring(raw)
    nodes = root.findall("node")
    require(len(nodes) == 1, "Ambiguous signpost export.")
    node = nodes[0]
    columns = [c.text for c in node.findall("schema/col/mnemonic")]
    require({"time", "process", "event-type", "name", "subsystem", "category"} <= set(columns),
            "Unrecognized signpost schema.")
    ids = {e.get("id"): e for e in node.iter() if e.get("id")}

    def resolve(el):
        return ids[el.attrib["ref"]] if "ref" in el.attrib else el

    for row in node.findall("row"):
        fields = {k: resolve(v) for k, v in zip(columns, row)}
        if (fields["subsystem"].text != subsystem or fields["category"].text != "DynamicTracing"
                or fields["name"].text not in names):
            continue
        process_pid = fields["process"].find("pid")
        if process_pid is None or resolve(process_pid).text != str(pid):
            continue
        stamp = int(fields["time"].text)
        require(stamp >= 0, "Invalid signpost time.")
        image_uuid = None
        if "emit-location" in fields:
            uuid_node = fields["emit-location"].find("uuid")
            if uuid_node is not None:
                uuid = resolve(uuid_node)
                value = uuid.text or uuid.get("fmt", "")
                if re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", value):
                    image_uuid = value.upper()
        yield stamp, fields, image_uuid


def named_events(raw, pid, image_uuids=None):
    """Reduce only target-authored events to a timestamp and fixed kind before discarding the XML."""
    events = []
    for markers, subsystem in (
        (MARKERS, SUBSYSTEM),
        (PAGE_BATCH_MARKERS, PAGE_SUBSYSTEM),
    ):
        for stamp, fields, image_uuid in scoped_signposts(
            raw, pid, markers, subsystem=subsystem
        ):
            if fields["event-type"].text != "Event":
                continue
            if image_uuids is not None and image_uuid is not None:
                image_uuids.add(image_uuid)
            events.append({"time_ns": stamp, "kind": markers[fields["name"].text]})
    return sorted(events, key=lambda e: e["time_ns"])


def named_perf_events(raw, pid, expected_image):
    """Require the exact target to report in-app readiness and plan completion."""
    values = []
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(fields["event-type"].text == "Event", "Invalid in-app perf driver marker.")
        require(image == expected_image.upper(), "In-app perf marker image mismatch.")
        value = {"time_ns": stamp, "kind": PERF_MARKERS[fields["name"].text]}
        if value not in values:
            values.append(value)
    values.sort(key=lambda value: value["time_ns"])
    require(values and [item["kind"] for item in values] == ["ready", "complete"],
            "In-app perf driver did not emit one ordered ready/complete pair.")
    return values


def named_perf_readiness_events(raw, pid, expected_image):
    """Parse bounded readiness progress and timeout evidence from the target."""
    values = []
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_READINESS_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(fields["event-type"].text == "Event",
                "Invalid in-app perf readiness marker.")
        require(image == expected_image.upper(),
                "In-app perf readiness marker image mismatch.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        kind = PERF_READINESS_MARKERS[fields["name"].text]
        if kind == "readiness-satisfied":
            match = re.fullmatch(
                r"page=(\d+) waited_ms=(\d+(?:,\d{3})*) scrollable=([01])",
                message,
            )
            require(match, "Invalid in-app perf readiness-satisfied marker.")
            values.append({
                "time_ns": stamp,
                "kind": kind,
                "page": int(match[1]),
                "waited_ms": int(match[2].replace(",", "")),
                "scrollable": match[3] == "1",
            })
        else:
            match = re.fullmatch(
                r"page=(\d+) stage=([1-7]) waited_ms=(\d+(?:,\d{3})*)",
                message,
            )
            require(match, "Invalid in-app perf readiness-timeout marker.")
            values.append({
                "time_ns": stamp,
                "kind": kind,
                "page": int(match[1]),
                "stage": PERF_READINESS_STAGES[int(match[2])],
                "waited_ms": int(match[3].replace(",", "")),
            })
    values.sort(key=lambda value: value["time_ns"])
    timeouts = [
        value for value in values if value["kind"] == "readiness-timeout"
    ]
    require(len(timeouts) <= 1, "In-app perf readiness timed out more than once.")
    require(
        not timeouts or timeouts[-1] is values[-1],
        "In-app perf readiness continued after timeout.",
    )
    return values


def named_perf_terminal_events(raw, pid, expected_image):
    """Parse terminal driver failures and explicit not-applicable outcomes."""
    values = []
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_TERMINAL_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(fields["event-type"].text == "Event",
                "Invalid in-app perf terminal marker.")
        require(image == expected_image.upper(),
                "In-app perf terminal marker image mismatch.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        kind = PERF_TERMINAL_MARKERS[fields["name"].text]
        if kind == "driver-failed":
            match = re.fullmatch(r"message=(.*)", message)
            require(not message or match, "Invalid in-app perf failure marker.")
            detail = match[1].strip() if match else ""
            require(len(detail) <= 512 and "\n" not in detail,
                    "Invalid in-app perf failure message.")
            values.append({
                "time_ns": stamp,
                "kind": kind,
                **({"message": detail} if detail else {}),
            })
            continue
        match = re.fullmatch(
            r"page=(\d+) reason=([12]) guidance=([12])", message
        )
        require(match, "Invalid in-app perf not-applicable marker.")
        reason = int(match[2])
        guidance = int(match[3])
        require(reason == guidance, "In-app perf not-applicable guidance mismatch.")
        outcome = {
            1: (
                "sheet-fits-no-scroll-range",
                "measure-at-ax3-and-gate-transitions-at-default-size",
            ),
            2: (
                "deep-flicks-range-insufficient",
                "use-sized-scroll-plan-or-transition-workload",
            ),
        }[reason]
        values.append({
            "time_ns": stamp,
            "kind": kind,
            "page": int(match[1]),
            "reason": outcome[0],
            "guidance": outcome[1],
        })
    values.sort(key=lambda value: value["time_ns"])
    require(len(values) <= 1, "In-app perf driver emitted more than one terminal outcome.")
    return values


def _signed_signpost_integer(text):
    """Return a signpost `%d` value, undoing xctrace's unsigned 64-bit rendering of negatives."""
    value = int(text.replace(",", ""))
    if value >= 1 << 63:
        value -= 1 << 64
    return value


def named_perf_resets(raw, pid, expected_image):
    """Reduce target-authored scroll resets to anonymous numeric geometry and timing."""
    values = []
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_RESET_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(fields["event-type"].text == "Event", "Invalid in-app perf reset marker.")
        require(image == expected_image.upper(), "In-app perf reset image mismatch.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        match = re.fullmatch(
            r"index=(\d+) "
            r"from_offset=(-?(?:\d{1,3}(?:,\d{3})+|\d+)) "
            r"to_offset=(-?(?:\d{1,3}(?:,\d{3})+|\d+)) "
            r"waited_ms=(\d{1,3}(?:,\d{3})+|\d+) "
            r"timed_out=([01])",
            message,
        )
        require(match, "Invalid in-app perf reset format.")
        index = int(match[1])
        require(index > 0, "Invalid in-app perf reset gesture index.")
        values.append({
            "gesture_index": index,
            "time_ns": stamp,
            "from_offset_pt": _signed_signpost_integer(match[2]),
            "to_offset_pt": _signed_signpost_integer(match[3]),
            "waited_ms": int(match[4].replace(",", "")),
            "timed_out": int(match[5]),
        })
    values.sort(key=lambda value: value["time_ns"])
    indices = [value["gesture_index"] for value in values]
    require(len(indices) == len(set(indices)), "Duplicate in-app perf reset gesture index.")
    return values


def named_perf_reset_wait_timeouts(raw, pid, expected_image):
    """Reduce driver settle timeouts to gesture identity and numeric wait duration."""
    values = []
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_RESET_TIMEOUT_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(fields["event-type"].text == "Event", "Invalid in-app perf reset timeout marker.")
        require(image == expected_image.upper(), "In-app perf reset timeout image mismatch.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        match = re.fullmatch(
            r"index=(\d+) waited_ms=(\d{1,3}(?:,\d{3})+|\d+)",
            message,
        )
        require(match, "Invalid in-app perf reset timeout format.")
        index = int(match[1])
        require(index > 0, "Invalid in-app perf reset timeout gesture index.")
        values.append({
            "gesture_index": index,
            "time_ns": stamp,
            "waited_ms": int(match[2].replace(",", "")),
        })
    return sorted(values, key=lambda value: value["time_ns"])


def named_perf_range_primes(raw, pid, expected_image):
    """Reduce pre-plan range stabilization to one anonymous maximum-offset measurement."""
    values = []
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_RANGE_PRIME_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(fields["event-type"].text == "Event", "Invalid in-app perf range-prime marker.")
        require(image == expected_image.upper(), "In-app perf range-prime image mismatch.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        match = re.fullmatch(
            r"index=(\d+) "
            r"before=(-?(?:\d{1,3}(?:,\d{3})+|\d+)) "
            r"after=(-?(?:\d{1,3}(?:,\d{3})+|\d+))",
            message,
        )
        require(match and match[1] == "0", "Invalid in-app perf range-prime format.")
        value = {
            "gesture_index": 0,
            "time_ns": stamp,
            "before_maximum_pt": _signed_signpost_integer(match[2]),
            "after_maximum_pt": _signed_signpost_integer(match[3]),
        }
        if value not in values:
            values.append(value)
    values.sort(key=lambda value: value["time_ns"])
    require(len(values) <= 1, "Duplicate in-app perf range-prime marker.")
    return values


def named_perf_receipt(
    raw, pid, expected_image, page, plan=None, gesture_windows=None
):
    """Reconstruct a perf receipt, preferring exact motion start or a bounded plan fallback."""
    if plan is not None and plan.get("workload") in TRANSITION_WORKLOADS:
        expected_count = transition_marker_count(
            plan["workload"], plan["action_count"]
        )
        transitions, conditions = named_perf_transitions(
            raw, pid, expected_image, expected_count=expected_count,
            workload=plan["workload"],
        )
        require(len(transitions) == expected_count,
                "In-app transition receipt count mismatch.")
        return {
            "version": 2,
            "page": page,
            "gestures": [],
            "conditions": conditions,
        }
    beginnings = {}
    endings = {}
    move_starts = {}
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_RECEIPT_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(fields["event-type"].text == "Event", "Invalid in-app gesture receipt marker.")
        require(image == expected_image.upper(), "In-app gesture receipt marker image mismatch.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        name = fields["name"].text
        if name == "PerfTouchGestureBegan":
            match = re.fullmatch(
                r"index=(\d+) direction=(-?(?:\d{1,3}(?:,\d{3})+|\d+)) "
                r"start_mach=(\d{1,3}(?:,\d{3})+|\d+) thermal=(\d) low_power=([01])"
                r"(?: maximum_fps=(\d+) pose=([0-3]))?",
                message,
            )
            require(match, "Invalid in-app gesture begin marker.")
            index = int(match[1])
            direction_value = _signed_signpost_integer(match[2])
            require(direction_value in {-1, 1}, "Invalid in-app gesture direction marker.")
            require(index > 0 and index not in beginnings, "Duplicate in-app gesture begin marker.")
            beginnings[index] = {
                "index": index,
                "direction": "forward" if direction_value == 1 else "reverse",
                "start_mach": int(match[3].replace(",", "")),
                "moved": True,
                "condition": {
                    "thermal": int(match[4]),
                    "low_power": match[5] == "1",
                    **(
                        {
                            "maximum_frames_per_second": int(match[6]),
                            "duo_pose": {
                                "0": "standard",
                                "1": "folded",
                                "2": "unfolded",
                                "3": "partiallyFolded",
                            }[match[7]],
                        }
                        if match[6] is not None
                        else {}
                    ),
                },
                "began_ns": stamp,
            }
        elif name == "PerfTouchMoveStarted":
            match = re.fullmatch(r"index=(\d+)", message)
            require(match, "Invalid in-app gesture move-start marker.")
            index = int(match[1])
            require(index > 0 and index not in move_starts,
                    "Duplicate in-app gesture move-start marker.")
            move_starts[index] = stamp
        else:
            match = re.fullmatch(
                r"index=(\d+) end_mach=(\d{1,3}(?:,\d{3})+|\d+)", message
            )
            require(match, "Invalid in-app gesture end marker.")
            index = int(match[1])
            require(index > 0 and index not in endings, "Duplicate in-app gesture end marker.")
            endings[index] = int(match[2].replace(",", ""))
            if gesture_windows is not None:
                require(index in beginnings, "In-app gesture end precedes its begin.")
                gesture_windows[index] = {
                    "start_ns": beginnings[index]["began_ns"],
                    "end_ns": stamp,
                }
    require(beginnings and set(beginnings) == set(endings), "Unpaired in-app gesture markers.")
    require(
        not move_starts or set(move_starts) == set(beginnings),
        "Partial in-app gesture move-start markers.",
    )
    indices = sorted(beginnings)
    require(indices == list(range(1, len(indices) + 1)), "In-app gesture indices are not ordered.")
    if plan is not None:
        require(
            isinstance(plan, dict)
            and isinstance(plan.get("gestures"), list)
            and len(plan["gestures"]) == len(indices)
            and isinstance(plan.get("dwell_duration", 0), (int, float))
            and not isinstance(plan.get("dwell_duration", 0), bool)
            and 0 <= plan.get("dwell_duration", 0) <= 0.3,
            "In-app move-start fallback plan mismatch.",
        )
    gestures = []
    conditions = []
    for index in indices:
        value = beginnings[index]
        conditions.append(value["condition"])
        value["end_mach"] = endings[index]
        require(value["start_mach"] < value["end_mach"], "Invalid in-app gesture marker times.")
        began_ns = value["began_ns"]
        if move_starts:
            move_started_ns = move_starts[index]
            move_start_source = "signpost"
        elif plan is not None:
            expected = plan["gestures"][index - 1]
            press_duration = expected.get("press_duration")
            require(
                isinstance(press_duration, (int, float))
                and not isinstance(press_duration, bool)
                and 0 <= press_duration <= 1,
                "Invalid in-app move-start press duration.",
            )
            move_started_ns = began_ns + round(
                (press_duration + plan.get("dwell_duration", 0)) * 1_000_000_000
            )
            move_start_source = "fallback"
        else:
            move_started_ns = None
            move_start_source = None
        gesture = {
            key: value[key]
            for key in ("index", "direction", "start_mach", "end_mach", "moved")
        }
        if move_started_ns is not None:
            require(began_ns <= move_started_ns, "Move-start marker precedes gesture begin.")
            gesture.update({
                "move_started_ns": move_started_ns,
                "move_start_source": move_start_source,
            })
        gestures.append(gesture)
    return {
        "version": 3 if gestures and "move_started_ns" in gestures[0] else 2,
        "page": page,
        "gestures": gestures,
        "conditions": conditions,
    }


def named_perf_transitions(raw, pid, expected_image, *, expected_count, workload=None):
    """Pair action windows and expose the display-condition receipt for each action."""
    expected_kind = TRANSITION_KIND_CODES.get(workload)
    require(workload is None or expected_kind is not None, "Unknown transition workload.")
    active = {}
    finished = []
    conditions = {}
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_TRANSITION_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(image == expected_image.upper(), "In-app transition marker image mismatch.")
        event_type = fields["event-type"].text
        require(event_type in {"Begin", "End"}, "Invalid in-app transition interval.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        if event_type == "Begin":
            match = re.fullmatch(
                r"kind=([123]) index=(\d+) thermal=(\d) low_power=([01]) "
                r"maximum_fps=(\d+) pose=([0-3])",
                message,
            )
            require(match, "Invalid in-app transition begin marker.")
            require(expected_kind is None or int(match[1]) == expected_kind,
                    "In-app transition kind does not match the plan workload.")
            index = int(match[2])
            require(index > 0 and index not in active, "Duplicate transition begin marker.")
            active[index] = (stamp, int(match[1]))
            conditions[index] = {
                "thermal": int(match[3]),
                "low_power": match[4] == "1",
                "maximum_frames_per_second": int(match[5]),
                "duo_pose": {
                    "0": "standard",
                    "1": "folded",
                    "2": "unfolded",
                    "3": "partiallyFolded",
                }[match[6]],
            }
            continue
        match = re.fullmatch(r"kind=([123]) index=(\d+)", message)
        require(match, "Invalid in-app transition end marker.")
        index = int(match[2])
        started = active.pop(index, None)
        require(
            started is not None
            and started[0] < stamp
            and started[1] == int(match[1]),
            "Unpaired in-app transition end marker.",
        )
        finished.append({"index": index, "start_ns": started[0], "end_ns": stamp})
    require(not active, "Missing in-app transition interval end.")
    finished.sort(key=lambda value: value["start_ns"])
    require([item["index"] for item in finished] == list(range(1, expected_count + 1)),
            "In-app transition indices are incomplete.")
    return finished, [conditions[index] for index in range(1, expected_count + 1)]


def named_suggestions_loading_metrics(raw, pid, expected_image):
    """Reduce Suggestions continuation diagnostics to bounded anonymous loading evidence."""
    range_waits = []
    range_wait_timeouts = []
    claims = {}
    appends = []
    boundary_hits = 0
    load_more_footer_shown = 0
    reasons = {
        1: "scroll",
        2: "prefetch",
        3: "settle",
        4: "fling",
        5: "chain",
        6: "fill",
        7: "boundary",
    }
    for stamp, fields, image in scoped_signposts(
        raw, pid, PERF_SUGGESTIONS_LOADING_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(image == expected_image.upper(), "Suggestions loading marker image mismatch.")
        require(fields["event-type"].text == "Event", "Invalid Suggestions loading marker.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        kind = PERF_SUGGESTIONS_LOADING_MARKERS[fields["name"].text]
        if kind == "range-wait-satisfied":
            match = re.fullmatch(
                r"index=(\d+) waited_ms=(\d+(?:,\d{3})*) required=(\d+(?:,\d{3})*)",
                message,
            )
            require(match, "Invalid Suggestions range-wait marker.")
            range_waits.append(int(match[2].replace(",", "")))
        elif kind == "range-wait-timeout":
            match = re.fullmatch(
                r"index=(\d+) required=(\d+(?:,\d{3})*) available=(\d+(?:,\d{3})*)",
                message,
            )
            require(match, "Invalid Suggestions range-timeout marker.")
            range_wait_timeouts.append({
                "index": int(match[1]),
                "required": int(match[2].replace(",", "")),
                "available": int(match[3].replace(",", "")),
            })
        elif kind == "claim":
            match = re.fullmatch(
                r"reason=([1-7]) remaining=(-?\d+(?:,\d{3})*) "
                r"runway=(\d+(?:,\d{3})*)",
                message,
            )
            require(match, "Invalid Suggestions claim marker.")
            reason = reasons[int(match[1])]
            claims[reason] = claims.get(reason, 0) + 1
        elif kind == "batch-append":
            if not message:
                continue
            match = re.fullmatch(
                r"added_height=(\d+(?:,\d{3})*) remaining=(\d+(?:,\d{3})*) "
                r"velocity=(\d+(?:,\d{3})*)",
                message,
            )
            require(match, "Invalid Suggestions batch append marker.")
            remaining = int(match[2].replace(",", ""))
            velocity = int(match[3].replace(",", ""))
            if velocity > 0:
                appends.append(remaining * 1_000 / velocity)
        elif kind == "boundary-with-more":
            match = re.fullmatch(r"index=(\d+)", message)
            require(match, "Invalid Suggestions boundary marker.")
            boundary_hits += 1
        elif kind == "load-more-footer":
            load_more_footer_shown += 1
    return {
        "range_waits": {
            "count": len(range_waits),
            "p50_ms": (
                sorted(range_waits)[(len(range_waits) - 1) // 2]
                if range_waits else None
            ),
            "max_ms": max(range_waits, default=None),
        },
        "range_wait_timeouts": len(range_wait_timeouts),
        "coast_boundary_hits_with_more": boundary_hits,
        "load_more_footer_shown": load_more_footer_shown,
        "claims_by_reason": claims,
        "append_to_boundary_ms": {
            "count": len(appends),
            "p50": (
                round(sorted(appends)[(len(appends) - 1) // 2], 3)
                if appends else None
            ),
            "max": round(max(appends), 3) if appends else None,
        },
    }


def named_drag_rate_holds(raw, pid, expected_image):
    """Parse report-only fast-coast hold intervals and numeric end metadata."""
    active = {}
    holds = []
    for stamp, fields, image in scoped_signposts(
        raw, pid, PAGE_HOLD_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(image == expected_image, "Drag-rate hold image does not match the signed executable.")
        event_type = fields["event-type"].text
        require(event_type in {"Begin", "End"}, "Invalid drag-rate hold interval event.")
        identifier = fields["identifier"].text
        require(identifier and identifier.isdecimal() and int(identifier) > 0,
                "Invalid drag-rate hold identity.")
        if event_type == "Begin":
            require(identifier not in active, "Duplicate drag-rate hold interval begin.")
            active[identifier] = stamp
            continue
        started = active.pop(identifier, None)
        require(started is not None and stamp >= started, "Unpaired drag-rate hold interval end.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        match = re.fullmatch(
            r"reason=([1-7]) heldMs=(\d{1,3}(?:,\d{3})+|\d+)",
            message,
        )
        require(match, "Invalid drag-rate hold end metadata.")
        holds.append({
            "start_ns": started,
            "end_ns": stamp,
            "reason": int(match[1]),
            "held_ms": int(match[2].replace(",", "")),
        })
    require(not active, "Missing drag-rate hold interval end.")
    return sorted(holds, key=lambda value: value["start_ns"])


def named_page_intervals(
    raw, pid, expected_image, page, gesture_windows=None
):
    """Pair UUID-attributed drag/coast signposts and first-crossing events without persisting IDs."""
    require(re.fullmatch(r"[A-F0-9]{8}(?:-[A-F0-9]{4}){3}-[A-F0-9]{12}", expected_image),
            "Expected marker Mach-O UUID is invalid.")
    require(is_registered_page(page), "Unknown native page.")
    expected_image = expected_image.upper()
    active = {}
    finished = {"contact": [], "coast": []}
    for stamp, fields, image in scoped_signposts(
        raw, pid, PAGE_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(image == expected_image, "Page marker image does not match the signed executable.")
        kind = PAGE_MARKERS[fields["name"].text]
        event_type = fields["event-type"].text
        require(event_type in {"Begin", "End"}, f"Invalid {kind} interval event.")
        identifier = fields["identifier"].text
        require(identifier and identifier.isdecimal() and int(identifier) > 0,
                "Invalid page marker identity.")
        key = (kind, identifier)
        if event_type == "Begin":
            require(key not in active, f"Duplicate {kind} interval begin.")
            message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
            if kind == "contact":
                match = re.fullmatch(r"route=(\d+)", message)
            else:
                match = re.fullmatch(
                    r"route=(\d+) velocity=(-?(?:\d{1,3}(?:,\d{3})+|\d+)) "
                    r"rate=(\d{1,3}(?:,\d{3})+|\d+)",
                    message,
                )
            require(match, f"Unknown {kind} begin format.")
            route = int(match[1])
            require(route == page_code(page), "Unexpected page route marker.")
            active[key] = {"route": route, "start_ns": stamp}
            if kind == "coast":
                velocity = int(match[2].replace(",", ""))
                if (1 << 64) - (1 << 31) <= velocity < 1 << 64:
                    velocity -= 1 << 64
                rate = int(match[3].replace(",", ""))
                require(-(1 << 31) <= velocity < 1 << 31 and 0 < rate < 1_000_000,
                        "Invalid coast release evidence.")
                active[key].update({
                    "release_velocity_pt_s": velocity,
                    "deceleration_rate_ppm": rate,
                })
            continue

        prior = active.pop(key, None)
        require(prior is not None and stamp > prior["start_ns"], f"Unpaired {kind} interval end.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        if kind == "contact":
            match = re.fullmatch(
                r"route=(\d+) completed=([01]) travel=(-?(?:\d{1,3}(?:,\d{3})+|\d+))",
                message,
            )
            require(match, "Unknown shared contact measurement format.")
            travel = int(match[3].replace(",", ""))
            direction = None
        else:
            match = re.fullmatch(
                r"route=(\d+) completed=([01]) "
                r"direction=(-?(?:\d{1,3}(?:,\d{3})+|\d+)) "
                r"travel=(-?(?:\d{1,3}(?:,\d{3})+|\d+))",
                message,
            )
            require(match, "Unknown shared coast measurement format.")
            travel = int(match[4].replace(",", ""))
            direction = int(match[3].replace(",", ""))
            if (1 << 64) - (1 << 31) <= direction < 1 << 64:
                direction -= 1 << 64
            require(direction in {-1, 0, 1}, "Invalid shared coast direction.")
        if (1 << 64) - (1 << 31) <= travel < 1 << 64:
            travel -= 1 << 64
        require(-(1 << 31) <= travel < 1 << 31, "Page travel is out of range.")
        require(int(match[1]) == prior["route"] == page_code(page), "Page route changed mid-interval.")
        prior.update({"end_ns": stamp, "completed": match[2] == "1", "travel": travel})
        if direction is not None:
            prior["direction"] = direction
        if kind == "coast":
            prior["_identifier"] = identifier
        finished[kind].append(prior)
    require(not active, "Missing shared page interval end.")
    for values in finished.values():
        values.sort(key=lambda item: item["start_ns"])
        for index, value in enumerate(values, 1):
            value["index"] = index
    require(
        finished["contact"] or gesture_windows,
        "Missing shared page contact intervals.",
    )
    missing_contact_gestures = []
    if gesture_windows is not None:
        require(
            gesture_windows
            and sorted(gesture_windows) == list(range(1, len(gesture_windows) + 1)),
            "In-app gesture windows are incomplete.",
        )
        matched_contacts = set()
        for contact in finished["contact"]:
            candidates = [
                index
                for index, window in gesture_windows.items()
                if window["start_ns"] <= contact["start_ns"] <= window["end_ns"]
            ]
            require(len(candidates) == 1, "Shared page contact has no gesture.")
            gesture_index = candidates[0]
            require(
                gesture_index not in matched_contacts,
                "Gesture produced more than one shared page contact.",
            )
            matched_contacts.add(gesture_index)
            contact["index"] = gesture_index
        missing_contact_gestures = sorted(set(gesture_windows) - matched_contacts)
    if not missing_contact_gestures:
        from live_flick_score import paired_page_intervals
        try:
            paired_page_intervals(finished["contact"], finished["coast"])
        except ValueError as error:
            raise CaptureError(str(error)) from error
    coasts_by_identifier = {
        value["_identifier"]: value for value in finished["coast"]
    }
    require(len(coasts_by_identifier) == len(finished["coast"]),
            "Coast interval identities were reused.")
    boundaries = {}
    for stamp, fields, image in scoped_signposts(
        raw, pid, PAGE_BOUNDARY_MARKERS, subsystem=PAGE_SUBSYSTEM
    ):
        require(image == expected_image, "Coast boundary image does not match the signed executable.")
        require(fields["event-type"].text == "Event", "Invalid coast boundary event.")
        identifier = fields["identifier"].text
        require(identifier and identifier.isdecimal() and int(identifier) > 0,
                "Invalid coast boundary identity.")
        coast = coasts_by_identifier.get(identifier)
        require(coast is not None, "Coast boundary has no matching interval.")
        require(identifier not in boundaries, "Duplicate coast boundary event.")
        message = (fields["message"].text or fields["message"].get("fmt", "")).strip()
        match = re.fullmatch(r"route=(\d+)", message)
        require(match and int(match[1]) == coast["route"] == page_code(page),
                "Unknown coast boundary format or route.")
        require(coast["start_ns"] <= stamp <= coast["end_ns"],
                "Coast boundary falls outside its interval.")
        boundaries[identifier] = {
            "coast_index": coast["index"],
            "time_ns": stamp,
        }
    for coast in finished["coast"]:
        coast.pop("_identifier")
    hold_values = named_drag_rate_holds(raw, pid, expected_image)
    matched_holds = []
    matched_coasts = set()
    for hold in hold_values:
        candidates = [
            coast for coast in finished["coast"]
            if abs(hold["start_ns"] - coast["start_ns"]) <= MAX_HOLD_RELEASE_MATCH_NS
        ]
        # A release clamped at a finite-list boundary may arm and disarm a hold
        # without a native coast; holds are report-only, so drop it.
        if not candidates:
            continue
        require(len(candidates) == 1, "Drag-rate hold has no unique release.")
        coast = candidates[0]
        require(coast["index"] not in matched_coasts, "Duplicate drag-rate hold for one coast.")
        matched_coasts.add(coast["index"])
        matched_holds.append({"coast_index": coast["index"], **hold})
    resets = named_perf_resets(raw, pid, expected_image)
    reset_wait_timeouts = named_perf_reset_wait_timeouts(raw, pid, expected_image)
    range_primes = named_perf_range_primes(raw, pid, expected_image)
    if range_primes:
        first_start_ns = (
            finished["contact"][0]["start_ns"]
            if finished["contact"]
            else gesture_windows[1]["start_ns"]
        )
        require(
            range_primes[0]["time_ns"] <= first_start_ns,
            "Perf range-prime marker follows the first gesture.",
        )
    for marker in [*resets, *reset_wait_timeouts]:
        index = marker["gesture_index"]
        if gesture_windows is not None:
            require(index in gesture_windows, "Perf driver marker has no matching gesture.")
            require(
                marker["time_ns"] <= gesture_windows[index]["start_ns"],
                "Perf driver marker follows its gesture contact.",
            )
            if index > 1:
                require(
                    marker["time_ns"] >= gesture_windows[index - 1]["end_ns"],
                    "Perf driver marker overlaps an earlier gesture contact.",
                )
        else:
            require(
                index <= len(finished["contact"]),
                "Perf driver marker has no matching gesture.",
            )
            require(
                marker["time_ns"] <= finished["contact"][index - 1]["start_ns"],
                "Perf driver marker follows its gesture contact.",
            )
            if index > 1:
                require(
                    marker["time_ns"] >= finished["contact"][index - 2]["end_ns"],
                    "Perf driver marker overlaps an earlier gesture contact.",
                )
    for reset in resets:
        if reset["timed_out"]:
            require(
                any(
                    timeout["gesture_index"] == reset["gesture_index"]
                    and timeout["time_ns"] <= reset["time_ns"]
                    for timeout in reset_wait_timeouts
                ),
                "Timed-out perf reset has no matching timeout marker.",
            )
    result = {
        "version": PAGE_MARKER_FORMAT_VERSION,
        **{kind + "s": values for kind, values in finished.items()},
        "boundaries": sorted(boundaries.values(), key=lambda value: value["coast_index"]),
        "resets": resets,
        "reset_wait_timeouts": reset_wait_timeouts,
    }
    if range_primes:
        result["range_primes"] = range_primes
    if matched_holds:
        result["holds"] = matched_holds
    if missing_contact_gestures:
        result["missing_contact_gestures"] = missing_contact_gestures
    return result


def device_info(device, noun, *extra):
    """Read metadata from exactly the device under our devcap lease."""
    require("device-" + device in os.environ.get("DEVCAP_HELD", "").split(","),
            "The named physical device must be held with devcap.")
    raw = checked(["xcrun", "devicectl", "device", "info", noun, "--device", device, "--quiet",
                   "--timeout", "25", "--json-output", "-", *extra], f"CoreDevice {noun}", 35)
    return json.loads(raw)["result"]


def installed_app(udid):
    """Resolve the exact installed retail bundle independently of its launch state."""
    apps = device_info(udid, "apps", "--filter", f'bundleIdentifier == "{RETAIL}"')["apps"]
    require(len(apps) == 1 and apps[0]["bundleIdentifier"] == RETAIL, "Normal FST is not installed.")
    app = apps[0]
    container = canonical_path(app["url"])
    require(container.startswith("/var/") and container.endswith("/FestivalMobile.app"),
            "Unexpected retail application container.")
    return app


def validate_flick_pattern(value):
    """Normalize one bounded forward/reverse sequence for N native flicks."""
    pattern = value or "forward,forward,forward,reverse"
    tokens = [token.strip().lower() for token in pattern.split(",")]
    require(1 <= len(tokens) <= 20 and all(token in {"forward", "reverse"} for token in tokens),
            "Choose 1-20 comma-separated forward/reverse flicks.")
    return ",".join(tokens)


def validated_gesture_plan(
    value, *, pattern=None, velocity=None, workload="flicks", dwell_ms=None, page=None,
    control=None,
):
    """Load a strict JSON/XCTest scroll plan or build the legacy direction/velocity plan."""
    require(
        workload in {
            "flicks", "sustained-drags", "deep-flicks", "deep-drags",
            *TRANSITION_WORKLOADS,
        },
        "Unknown perf workload.",
    )
    if page is not None:
        require(is_registered_page(page), "Unknown native page.")
    if workload == "subpage-cycle":
        require(
            isinstance(page, str) and page.startswith("songs-filter-sub:"),
            "subpage-cycle requires songs-filter-sub:<id>.",
        )
    elif workload in TRANSITION_WORKLOADS:
        require(
            canonical_page(page) != "songs-filter-sub"
            or workload == "toggle-cycle",
            "Songs Filter sub-pages require subpage-cycle or toggle-cycle.",
        )
    if dwell_ms is not None:
        require(
            isinstance(dwell_ms, (int, float))
            and not isinstance(dwell_ms, bool)
            and math.isfinite(dwell_ms)
            and 0 <= dwell_ms <= 300,
            "Dwell must be 0-300 milliseconds.",
        )
    if value is None and workload in TRANSITION_WORKLOADS:
        value = {
            "workload": workload,
            "action_count": 64 if workload == "toggle-cycle" else 10,
            "settle_duration": 0.35,
            **({"control": control} if control else {}),
        }
    if value is None:
        deep = workload in {"deep-flicks", "deep-drags"}
        deep_flick_profile = DEEP_FLICK_PAGE_PROFILES.get(
            canonical_page(page), DEFAULT_DEEP_FLICK_PAGE_PROFILE
        )
        if deep and pattern is None and canonical_page(page) in SHEET_PAGE_NAMES:
            directions = ["forward", "reverse"] * 10
        else:
            directions = (
                ["forward"] * (14 if workload == "deep-flicks" else 12) + ["reverse"] * 4
                if deep and pattern is None
                else validate_flick_pattern(pattern).split(",")
            )
        if velocity is None:
            speed = {
                "flicks": 700.0,
                "sustained-drags": 400.0,
                "deep-flicks": deep_flick_profile["velocity"],
                "deep-drags": 2_000.0,
            }[workload]
        else:
            speed = velocity
        require(math.isfinite(speed) and 250 <= speed <= 10_000,
                "Native gesture velocity must be 250-10000 points/second.")
        if workload == "deep-flicks" or canonical_page(page) in SHEET_PAGE_NAMES:
            forward_start_y = deep_flick_profile["start_y"]
            forward_end_y = deep_flick_profile["end_y"]
        elif deep:
            forward_start_y, forward_end_y = 0.94, 0.07
        else:
            forward_start_y, forward_end_y = 0.92, 0.12
        value = {
            "workload": workload,
            "dwell_duration": (dwell_ms or 0) / 1_000,
            "gestures": [
                {
                    "direction": direction,
                    "start_y": (
                        forward_start_y
                        if direction == "forward"
                        else forward_end_y
                    ),
                    "end_y": (
                        forward_end_y
                        if direction == "forward"
                        else forward_start_y
                    ),
                    "velocity": speed,
                    "press_duration": 0.01 if deep else 0.05,
                    "hold_duration": 0,
                    **({"gap_after": 0.3 if workload == "deep-flicks" else 0.1} if deep else {}),
                    **(
                        {"horizontal_fraction": 0.02}
                        if canonical_page(page) in SHEET_PAGE_NAMES
                        else {}
                    ),
                }
                for direction in directions
            ],
        }
    elif isinstance(value, str):
        path = Path(value).expanduser()
        if path.is_file():
            value = json.loads(path.read_text(encoding="utf-8"))
        else:
            value = json.loads(value)
    require(isinstance(value, dict) and "workload" in value,
            "Plan must contain a workload.")
    if value["workload"] in TRANSITION_WORKLOADS:
        allowed = {"workload", "action_count", "settle_duration", "control"}
        require(
            set(value) <= allowed and set(value) >= {"workload", "action_count"},
            "Transition plan must contain an action count and optional settle/control values.",
        )
        count = value["action_count"]
        settle = value.get("settle_duration", 0.35)
        selected_control = value.get("control")
        require(type(count) is int and 1 <= count <= 100,
                "Transition action count must be 1-100.")
        require(
            isinstance(settle, (int, float))
            and not isinstance(settle, bool)
            and math.isfinite(settle)
            and 0 <= settle <= 1.5,
            "Transition settle duration must be 0-1.5 seconds.",
        )
        require(
            value["workload"] != "toggle-cycle"
            or (isinstance(selected_control, str) and selected_control.strip()),
            "toggle-cycle needs a control identifier.",
        )
        return {
            "workload": value["workload"],
            "action_count": count,
            "settle_duration": settle,
            **({"control": selected_control} if selected_control is not None else {}),
            "gestures": [],
        }
    require(
        set(value) >= {"workload", "gestures"}
        and set(value) <= {"workload", "dwell_duration", "gestures"},
        "Gesture plan must contain workload and gestures, with optional dwell_duration.",
    )
    if dwell_ms is not None:
        value = {**value, "dwell_duration": dwell_ms / 1_000}
    require(value["workload"] in {"flicks", "sustained-drags", "deep-flicks", "deep-drags"},
            "Gesture plan workload must be flicks, sustained-drags, deep-flicks or deep-drags.")
    dwell_duration = value.get("dwell_duration", 0)
    require(
        isinstance(dwell_duration, (int, float))
        and not isinstance(dwell_duration, bool)
        and math.isfinite(dwell_duration)
        and 0 <= dwell_duration <= 0.3,
        "Dwell duration must be 0-300 milliseconds.",
    )
    gestures = value["gestures"]
    require(isinstance(gestures, list) and 1 <= len(gestures) <= 20,
            "Gesture plan must contain 1-20 gestures.")
    required = (
        "direction", "start_y", "end_y", "velocity",
        "press_duration", "hold_duration",
    )
    optional = {"gap_after", "horizontal_fraction", "duration", "velocity_profile"}
    clean = []
    for gesture in gestures:
        require(isinstance(gesture, dict) and set(required) <= set(gesture) <= set(required) | optional,
                "Unexpected gesture plan fields.")
        require(gesture["direction"] in {"forward", "reverse"},
                "Gesture direction must be forward or reverse.")
        numeric = {
            key: gesture[key]
            for key in ("start_y", "end_y", "velocity", "press_duration", "hold_duration",
                        "gap_after", "horizontal_fraction", "duration")
            if key in gesture
        }
        require(all(isinstance(item, (int, float)) and not isinstance(item, bool)
                    and math.isfinite(item) for item in numeric.values()),
                "Gesture plan values must be finite numbers.")
        require(
            0.05 <= gesture["start_y"] <= 0.95
            and 0.05 <= gesture["end_y"] <= 0.95
            and abs(gesture["start_y"] - gesture["end_y"]) >= 0.25
            and 250 <= gesture["velocity"] <= 10_000
            and 0 <= gesture["press_duration"] <= 1
            and 0 <= gesture["hold_duration"] <= 0.25
            and 0 <= gesture.get("gap_after", 0) <= 0.75
            and 0.01 <= gesture.get("horizontal_fraction", 0.72) <= 0.99
            and 0.1 <= gesture.get("duration", 1) <= 10
            and gesture.get("velocity_profile", "constant")
            in {"constant", "accelerating-release"},
            "Gesture plan values are out of bounds.",
        )
        clean.append({key: gesture[key] for key in (*required, *optional) if key in gesture})
    return {
        "workload": value["workload"],
        "dwell_duration": dwell_duration,
        "gestures": clean,
    }


def write_inapp_receipt(data, directory, *, page, plan):
    """Validate the in-process receipt and expose the scorer's unchanged sidecar schema."""
    require(isinstance(data, dict)
            and set(data) == {"version", "page", "gestures", "conditions"},
            "Unexpected in-app perf receipt fields.")
    require(data["version"] in {2, 3} and data["page"] == page,
            "In-app perf receipt page/version mismatch.")
    gestures = data["gestures"]
    conditions = data["conditions"]
    require(isinstance(gestures, list) and len(gestures) == len(plan["gestures"]),
            "In-app perf receipt gesture count mismatch.")
    clean = []
    for index, (gesture, expected) in enumerate(zip(gestures, plan["gestures"]), 1):
        expected_keys = {
            "index", "direction", "start_mach", "end_mach", "moved",
        }
        if data["version"] == 3:
            expected_keys.update({"move_started_ns", "move_start_source"})
        require(isinstance(gesture, dict)
                and set(gesture) == expected_keys
                and gesture["index"] == index
                and gesture["direction"] == expected["direction"]
                and gesture["moved"] is True
                and type(gesture["start_mach"]) is int
                and type(gesture["end_mach"]) is int
                and 0 <= gesture["start_mach"] < gesture["end_mach"],
                "Invalid in-app perf gesture receipt.")
        if data["version"] == 3:
            require(
                type(gesture["move_started_ns"]) is int
                and gesture["move_started_ns"] >= 0
                and gesture["move_start_source"] in {"signpost", "fallback"},
                "Invalid in-app perf move-start evidence.",
            )
        clean.append({key: gesture[key] for key in expected_keys})
        require(not clean[:-1] or clean[-2]["end_mach"] < clean[-1]["start_mach"],
                "In-app perf gestures are not ordered.")
    expected_condition_count = (
        transition_marker_count(plan["workload"], plan["action_count"])
        if plan["workload"] in TRANSITION_WORKLOADS
        else len(clean)
    )
    require(
        isinstance(conditions, list)
        and len(conditions) == expected_condition_count
        and all(
            isinstance(value, dict)
            and (
                set(value) == {"thermal", "low_power"}
                or (
                    set(value) == {
                        "thermal", "low_power",
                        "maximum_frames_per_second", "duo_pose",
                    }
                    and type(value["maximum_frames_per_second"]) is int
                    and value["maximum_frames_per_second"] >= 0
                    and value["duo_pose"] in {
                        "standard", "folded", "unfolded", "partiallyFolded"
                    }
                )
            )
            and type(value["thermal"]) is int
            and value["thermal"] in range(4)
            and type(value["low_power"]) is bool
            for value in conditions
        ),
        "Missing in-app perf device conditions.",
    )
    (directory / "gestures.json").write_text(json.dumps({
        "version": data["version"],
        "page": canonical_page(page),
        "gestures": clean,
    }), encoding="utf-8")
    (directory / "perf-conditions.json").write_text(
        json.dumps(conditions), encoding="utf-8"
    )
    return conditions


def require_usb_pro(udid):
    """Reject unauthorized, simulator or wireless targets before launch or input."""
    expected_model = AUTHORIZED_PERF_DEVICES.get(udid.lower())
    require(expected_model is not None, "The perf run requires an authorized physical Apple device.")
    info = device_info(udid, "details")
    hw = info.get("hardwareProperties", {})
    accepted = PERF_DEVICE_MARKETING_ALIASES.get(expected_model, {expected_model})
    require(hw.get("marketingName") in accepted and hw.get("udid", "").lower() == udid.lower(),
            "Device identity does not match the authorized perf target.")
    require(info.get("connectionProperties", {}).get("transportType", "").lower() in {"wired", "usb"},
            "The live run requires the requested USB connection.")
    return expected_model


def inapp_record(
    udid,
    tmp,
    *,
    page,
    plan,
    expected_marker_uuid,
    screenshot_before=None,
    screenshot_after=None,
    artifact_directory=None,
):
    """Launch and grade one xctrace-owned app using the perf-only in-process touch stream."""
    device_model = require_usb_pro(udid)
    require(is_registered_page(page), "Unknown in-app native page.")
    require(re.fullmatch(
        r"[A-F0-9]{8}(?:-[A-F0-9]{4}){3}-[A-F0-9]{12}", expected_marker_uuid
    ), "Expected marker Mach-O UUID is invalid.")
    app = installed_app(udid)
    executable = canonical_path(app["url"]) + "/FestivalMobile"
    existing = [
        process["processIdentifier"]
        for process in device_info(udid, "processes")["runningProcesses"]
        if canonical_path(process.get("executable", "")) == executable
    ]
    if existing:
        require(len(existing) == 1, "More than one installed FST process is running.")
        checked([
            "xcrun", "devicectl", "device", "process", "terminate",
            "--device", udid, "--pid", str(existing[0]), "--quiet", "--timeout", "15",
        ], "Stop only the verified prior FST process", 25)

    trace = tmp / "frames.trace"
    options = tmp / "options.json"
    options.write_text(json.dumps({
        "os_signpost": {
            "dynamicTracingEnabledSubsystems": [SUBSYSTEM, PAGE_SUBSYSTEM],
            "recordAllProcessesInSingleProcessMode": False,
        }
    }))
    encoded_plan = base64.b64encode(
        json.dumps(plan, separators=(",", ":")).encode("utf-8")
    ).decode("ascii")
    log_root = artifact_directory or tmp
    attach_log = log_root / "inapp-launch.log"
    launch_command = [
        "xcrun", "xctrace", "record", "--device", udid, "--no-prompt",
        "--time-limit", f"{INAPP_RECORD_SECONDS}s", "--output", trace,
        "--instrument", "Frame Lifetimes",
        "--instrument", "os_signpost",
        "--recording-options", options,
        "--launch", "--", RETAIL,
        "-FSTPerfTouchPage", page,
        "-FSTPerfTouchPlan", encoded_plan,
    ]
    with attach_log.open("wb") as output:
        recorder = subprocess.Popen(
            launch_command, stdout=output, stderr=subprocess.STDOUT
        )
        recorder_deadline = time.monotonic() + 6
        while recorder.poll() is None and time.monotonic() < recorder_deadline:
            if "ctrl-c to stop" in attach_log.read_text(errors="replace").lower():
                break
            time.sleep(0.2)
        require(recorder.poll() is None, "Instruments did not attach to the in-app launch.")
        if screenshot_before is not None:
            require(not screenshot_before.exists(), "Before screenshot already exists.")
            checked([
                "xcrun", "devicectl", "device", "capture", "screenshot",
                "--device", udid, "--destination", screenshot_before,
            ], "Launch screenshot", 45)
        capture_started = time.monotonic()
        while (recorder.poll() is None
               and time.monotonic() - capture_started < INAPP_RECORD_SECONDS + INAPP_SAVE_GRACE_SECONDS):
            if (screenshot_after is not None
                    and not screenshot_after.exists()
                    and time.monotonic() - capture_started >= INAPP_RECORD_SECONDS - 15):
                checked([
                    "xcrun", "devicectl", "device", "capture", "screenshot",
                    "--device", udid, "--destination", screenshot_after,
                ], "Completed screenshot", 45)
            time.sleep(0.25)
        require(recorder.returncode == 0, "In-app Instruments launch did not finalize.")
    if screenshot_before is not None:
        require(screenshot_before.is_file(), "Missing before screenshot.")
    if screenshot_after is not None:
        require(screenshot_after.is_file(), "Missing after screenshot.")
    export = ["xcrun", "xctrace", "export", "--input", trace]
    toc = ET.fromstring(checked(export + ["--toc"], "Target attribution", 90))
    process = toc.find("./run/info/target/process")
    require(process is not None
            and (process.get("pid") or "").isdecimal()
            and process.get("type") == "launched",
            "Missing recorder-launched target.")
    pid = int(process.get("pid"))
    run = check_target(toc, udid, pid, app["url"])
    for schema in INAPP_TRACE_SCHEMAS:
        checked(export + ["--xpath", job_table(run, schema, pid),
                          "--output", tmp / (schema + ".xml")],
                f"Export {schema}", 120)
        if artifact_directory is not None:
            persist_exported_xml(tmp / (schema + ".xml"), artifact_directory)
    instrumented = [
        table for table in run.findall("data/table")
        if table.get("schema") == "os-signpost"
        and table.get("target-pid") == "SINGLE"
        and table.get("dynamic-tracing-enabled-subsystems")
    ]
    require(len(instrumented) == 1, "Missing target-scoped in-app signposts.")
    selector = (
        '/trace-toc/run[@number="1"]/data/table[@schema="os-signpost" and '
        '@target-pid="SINGLE" and @dynamic-tracing-enabled-subsystems]'
    )
    raw = checked(export + ["--xpath", selector], "Export in-app markers", 150)
    (tmp / "os-signpost.xml").write_bytes(raw)
    if artifact_directory is not None:
        _write_new_bytes(artifact_directory / "os-signpost.xml", raw)
    image_uuids = set()
    events = named_events(raw, pid, image_uuids)
    readiness = named_perf_readiness_events(raw, pid, expected_marker_uuid)
    terminal = named_perf_terminal_events(raw, pid, expected_marker_uuid)
    readiness.extend(terminal)
    readiness.sort(key=lambda value: value["time_ns"])
    failure = next(
        (value for value in readiness if value["kind"] == "driver-failed"),
        None,
    )
    not_applicable = next(
        (value for value in readiness if value["kind"] == "not-applicable"),
        None,
    )
    timeout = next(
        (value for value in readiness
         if value["kind"] == "readiness-timeout"),
        None,
    )
    if failure is not None or not_applicable is not None or timeout is not None:
        perf_markers = []
        page_markers = {
            "version": 5,
            "contacts": [],
            "coasts": [],
            "transitions": [],
        } if plan["workload"] in TRANSITION_WORKLOADS else {
            "version": 4,
            "contacts": [],
            "coasts": [],
            "boundaries": [],
            "resets": [],
            "reset_wait_timeouts": [],
            "range_primes": [],
        }
        conditions = []
        loading = None
    else:
        gesture_windows = {}
        receipt = named_perf_receipt(
            raw, pid, expected_marker_uuid, page, plan,
            gesture_windows=gesture_windows,
        )
        if plan["workload"] in TRANSITION_WORKLOADS:
            transitions, _ = named_perf_transitions(
                raw, pid, expected_marker_uuid,
                expected_count=transition_marker_count(
                    plan["workload"], plan["action_count"]
                ),
                workload=plan["workload"],
            )
            page_markers = {
                "version": 5,
                "contacts": [],
                "coasts": [],
                "transitions": transitions,
            }
        else:
            page_markers = named_page_intervals(
                raw, pid, expected_marker_uuid, page,
                gesture_windows=gesture_windows,
            )
        perf_markers = named_perf_events(raw, pid, expected_marker_uuid)
        conditions = write_inapp_receipt(receipt, tmp, page=page, plan=plan)
        loading = (
            named_suggestions_loading_metrics(
                raw, pid, expected_marker_uuid
            )
            if page == "suggestions"
            else None
        )
    (tmp / "live-markers.json").write_text(json.dumps(events))
    (tmp / "page-markers.json").write_text(json.dumps(page_markers))
    (tmp / "perf-markers.json").write_text(json.dumps(perf_markers))
    (tmp / "perf-readiness.json").write_text(json.dumps(readiness))
    if artifact_directory is not None:
        for name in (
            "live-markers.json",
            "page-markers.json",
            "perf-markers.json",
            "perf-readiness.json",
        ) + (() if terminal or timeout else (
            "gestures.json",
            "perf-conditions.json",
        )):
            contents = (tmp / name).read_bytes()
            _write_new_bytes(artifact_directory / name, contents)
    image_uuids.add(expected_marker_uuid.upper())
    require(image_uuids == {expected_marker_uuid.upper()},
            "In-app marker image does not match the signed executable.")

    after = installed_app(udid)
    require((after["url"], after["version"], after["bundleVersion"])
            == (app["url"], app["version"], app["bundleVersion"]),
            "FST installation changed during the in-app capture.")
    if failure is not None:
        from live_flick_score import driver_terminal_score
        scored = driver_terminal_score(page, failure)
    elif not_applicable is not None:
        from live_flick_score import driver_terminal_score
        scored = driver_terminal_score(page, not_applicable)
    elif timeout is not None:
        from live_flick_score import readiness_timeout_score
        scored = readiness_timeout_score(page, timeout)
    else:
        from live_flick_score import score
        scored = score(tmp)
        require(
            scored["slow_interval_evidence"]["commit_signposts"] == "available",
            "In-app commit signposts were not available to the scorer.",
        )
    report = {
        "device": device_model,
        "device_udid": udid,
        "os": run.find("info/target/device").get("os-version"),
        "bundle": RETAIL,
        "version": app["version"],
        "build": app["bundleVersion"],
        "marker_image_uuids": sorted(image_uuids),
        "gesture_workload": plan["workload"],
        "gesture_pattern": ",".join(step["direction"] for step in plan["gestures"]),
        "gesture_plan": plan,
        "release_velocities_pt_s": [
            coast["release_velocity_pt_s"]
            for coast in page_markers.get("coasts", [])
        ],
        "passive_page_evidence": None,
        "surface": page,
        "mode": "in-app driver, installed Release, ordinary keyless networking",
        "driver": "inapp",
        "driver_caveat": (
            "In-process touches bypass backboardd's HID touch-rate boost; the driver "
            "pre-arms its 120 Hz UI update link for three updates before touch-began; "
            "compare only with in-app-driver captures, not XCTest numbers."
        ),
        "conditions_at_drag_start": conditions,
        "driver_readiness": readiness,
        **(
            {
                "cadence_target_hz": min(
                    value["maximum_frames_per_second"] for value in conditions
                )
            }
            if conditions and all(
                "maximum_frames_per_second" in value for value in conditions
            )
            else {}
        ),
        **({"loading": loading} if loading is not None else {}),
        "utc": datetime.now(timezone.utc).isoformat(),
        "cadence": scored,
    }
    if artifact_directory is not None:
        _write_new_bytes(
            artifact_directory / CAPTURE_METADATA,
            (json.dumps(
                {key: value for key, value in report.items() if key != "cadence"},
                indent=2,
                allow_nan=False,
            ) + "\n").encode(),
        )
    return report


def save_report(path, report, *, replace=False):
    """Write one complete aggregate, replacing only when an explicit in-place option requests it."""
    data = json.dumps(report, indent=2, allow_nan=False) + "\n"
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as staged:
        try:
            staged.write(data)
            staged.flush()
            os.fsync(staged.fileno())
            if replace:
                os.replace(staged.name, path)
            else:
                os.link(staged.name, path)
        finally:
            if os.path.exists(staged.name):
                os.unlink(staged.name)


def save_flick_markdown(path, report, *, replace=False):
    """Render one row per gesture/window without retaining labels, profiles or routes."""
    cadence = report.get("cadence", {})
    lines = [
        f"# Native scroll report: {report.get('surface', 'unknown')}",
        "",
        f"- Status: `{cadence.get('status', 'inconclusive')}`",
        f"- Device: `{report.get('device', 'unknown')}` / `{report.get('device_udid', 'unknown')}`",
        f"- Driver: `{report.get('driver', 'xctest')}`",
        f"- Pattern: `{report.get('gesture_pattern', '')}`",
        f"- Marker image UUID: `{','.join(report.get('marker_image_uuids', []))}`",
        f"- Version: `{report.get('version', '')}` / build `{report.get('build', '')}`",
        f"- Input caveat: {report.get('driver_caveat', 'XCUITest native input')}",
        f"- Release velocities: `{','.join(map(str, report.get('release_velocities_pt_s', [])))}` pt/s",
        f"- Maximum witnessed scroll depth: `{cadence.get('max_scroll_depth_pt', 0)}` pt",
        f"- Continuation batches loaded: `{cadence.get('continuation_batches_loaded', 0)}`",
        "- Slow-interval evidence: "
        f"`display-swap={cadence.get('slow_interval_evidence', {}).get('display_swap', 'missing')}` "
        f"`commit-signposts={cadence.get('slow_interval_evidence', {}).get('commit_signposts', 'missing')}` "
        f"`scroll-offsets={cadence.get('slow_interval_evidence', {}).get('scroll_dragging_offsets', 'unavailable')}`",
        "- Touch-down-ramp: "
        f"`{cadence.get('slow_interval_evidence', {}).get('touch_down_ramp', 'unavailable')}` "
        f"({cadence.get('pooled', {}).get('touch_down_ramp', {}).get('count', 0)} excluded)",
        "- Static-press: "
        f"`{cadence.get('slow_interval_evidence', {}).get('static_press', 'unavailable')}` "
        f"(move-start={cadence.get('slow_interval_evidence', {}).get('move_start', 'unavailable')}, "
        f"{cadence.get('pooled', {}).get('static_press', {}).get('count', 0)} excluded)",
        "- Stationary-hold: "
        f"`{cadence.get('slow_interval_evidence', {}).get('stationary_hold', 'unavailable')}` "
        f"({cadence.get('pooled', {}).get('stationary_hold', {}).get('count', 0)} excluded, "
        f"{cadence.get('pooled', {}).get('stationary_hold', {}).get('slow', 0)} slow)",
        "- Masked late app frames: "
        f"`{cadence.get('pooled', {}).get('masked_late_app_frames', {}).get('count', 0)}`",
        "- Excluded pre-readiness warm-up: "
        f"`{cadence.get('excluded_warmup_count', 0)}` "
        f"(gestures={cadence.get('excluded_warmup_gestures', [])})",
        "- Driver failure: "
        f"`{cadence.get('driver_failure', 'none')}` "
        f"{cadence.get('readiness', {})}",
        f"- Driver detail: `{cadence.get('driver_error', 'none')}`",
        f"- Issues: `{', '.join(cadence.get('issues', [])) or 'none'}`",
        f"- Guidance: `{cadence.get('guidance', 'none')}`",
        "- Coast-boundary evidence: "
        f"`{'signposts' if cadence.get('boundary_evidence', {}).get('signposts_supported') else 'legacy proxy/missing'}`",
        "",
        "## Pooled",
        "",
        "| Window | Role | Status | Intervals | p95 | p99 | Max | >8.3833 ms | Hole | Rate | App late | Stationary hold | Static press | Ramp motion lost | Unknown | Batches | Artwork | Publication | Notice |",
        "|:---|:---|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]

    def milliseconds(value):
        return "-" if value is None else f"{value / 1_000_000:.4f} ms"

    for name in (
        "contact_raw", "contact", "fast-coast", "post-boundary", "tail",
        "transition",
    ):
        window = cadence.get("pooled", {}).get(name)
        if window is None:
            continue
        markers = window["marker_counts"]
        classifications = window["slow_interval_classification_counts"]
        lines.append(
            f"| {name} | {window['gate_role']} | {window['measurement_status']} | "
            f"{window['interval_count']} | {milliseconds(window['p95_ns'])} | "
            f"{milliseconds(window['p99_ns'])} | {milliseconds(window['max_ns'])} | "
            f"{window['over_budget_count']} | {classifications['hole']} | "
            f"{classifications['rate-transition']} | {classifications['app-late']} | "
            f"{classifications['stationary-hold']} | "
            f"{classifications['static-press']} | "
            f"{classifications['ramp-motion-lost']} | "
            f"{classifications['unknown']} | {markers['batch-append']} | "
            f"{markers['artwork']} | {markers['publication']} | {markers['notice']} |"
        )

    action_latency = cadence.get("action_latency", [])
    if action_latency:
        lines.extend([
            "",
            "## Transition action latency (report-only)",
            "",
            "| Action | First frame (ms) | Within two frames |",
            "|---:|---:|:---|",
        ])
        for action in action_latency:
            latency = action.get("latency_ns")
            lines.append(
                f"| {action['index']} | "
                f"{'-' if latency is None else f'{latency / 1_000_000:.3f} ms'} | "
                f"{'yes' if action['within_two_frames'] else 'no'} |"
            )

    loading = report.get("loading")
    if loading:
        waits = loading.get("range_waits", {})
        boundary = loading.get("append_to_boundary_ms", {})
        lines.extend([
            "",
            "## Suggestions loading (report-only)",
            "",
            f"- Range waits: `{waits.get('count', 0)}`; "
            f"p50 `{waits.get('p50_ms')}` ms; max `{waits.get('max_ms')}` ms",
            f"- Range wait timeouts: `{loading.get('range_wait_timeouts', 0)}`",
            "- Coast boundary hits with more content: "
            f"`{loading.get('coast_boundary_hits_with_more', 0)}`",
            f"- Load-more footer shows: `{loading.get('load_more_footer_shown', 0)}`",
            f"- Claims by reason: `{loading.get('claims_by_reason', {})}`",
            f"- Append-to-boundary: `{boundary.get('count', 0)}` samples; "
            f"p50 `{boundary.get('p50')}` ms; max `{boundary.get('max')}` ms",
        ])

    ramp = cadence.get("pooled", {}).get("touch_down_ramp", {})
    if ramp:
        lines.extend([
            "",
            "## Touch-down-ramp (strict exclusion)",
            "",
            f"- Availability: `{ramp.get('availability', 'unavailable')}`",
            f"- Count: `{ramp.get('count', 0)}`",
            f"- Interval ms: `{ramp.get('interval_ms', [])}`",
            f"- Gestures: `{ramp.get('gestures', [])}`",
        ])

    static_press = cadence.get("pooled", {}).get("static_press", {})
    if static_press:
        lines.extend([
            "",
            "## Static-press (strict exclusion)",
            "",
            f"- Availability: `{static_press.get('availability', 'unavailable')}`",
            f"- Move-start evidence: `{cadence.get('slow_interval_evidence', {}).get('move_start', 'unavailable')}`",
            (
                "- Fallback rule: "
                f"`{cadence.get('slow_interval_evidence', {}).get('move_start_fallback_rule')}`"
                if cadence.get("slow_interval_evidence", {}).get("move_start_fallback_rule")
                else "- Fallback rule: `not used`"
            ),
            f"- Count: `{static_press.get('count', 0)}`",
            f"- Interval ms: `{static_press.get('interval_ms', [])}`",
            f"- Gestures: `{static_press.get('gestures', [])}`",
        ])

    stationary_hold = cadence.get("pooled", {}).get("stationary_hold", {})
    if stationary_hold:
        lines.extend([
            "",
            "## Stationary-hold (strict exclusion)",
            "",
            f"- Availability: `{cadence.get('slow_interval_evidence', {}).get('stationary_hold', 'unavailable')}`",
            f"- Count: `{stationary_hold.get('count', 0)}`",
            f"- Slow: `{stationary_hold.get('slow', 0)}`",
            f"- Gestures: `{stationary_hold.get('gestures', [])}`",
        ])

    masked_late = cadence.get("pooled", {}).get("masked_late_app_frames", {})
    if masked_late:
        lines.extend([
            "",
            "## Masked late app frames (report-only)",
            "",
            f"- Count: `{masked_late.get('count', 0)}`",
            "",
            "| Gesture | Offsets from gesture (ms) |",
            "|---:|:---|",
        ])
        if masked_late.get("gestures"):
            for row in masked_late["gestures"]:
                lines.append(
                    f"| {row['gesture']} | `{row.get('offsets_ms', [])}` |"
                )
        else:
            lines.append("| - | `[]` |")

    hitches = [
        (window_name, hitch)
        for window_name in ("contact", "fast-coast", "post-boundary", "tail")
        for hitch in cadence.get("pooled", {}).get(window_name, {}).get("hitches", [])
    ]
    if hitches:
        lines.extend([
            "",
            "## Hitch attribution",
            "",
            "| Window | Gesture | Start from gesture (ms) | End from gesture (ms) | Interval | Classification |",
            "|:---|---:|---:|---:|---:|:---|",
        ])
        for window_name, hitch in hitches:
            lines.append(
                f"| {window_name} | {hitch['gesture']} | "
                f"{hitch['gesture_offset_start_ms']:.3f} | "
                f"{hitch['gesture_offset_end_ms']:.3f} | "
                f"{hitch['interval_ms']:.3f} ms | `{hitch['classification']}` |"
            )

    marker_events = [
        (window_name, event)
        for window_name in ("contact", "fast-coast", "post-boundary", "tail")
        for event in cadence.get("pooled", {}).get(window_name, {}).get("marker_events", [])
    ]
    if marker_events:
        lines.extend([
            "",
            "## Page marker attribution",
            "",
            "| Window | Gesture | Marker | Time from gesture (ms) |",
            "|:---|---:|:---|---:|",
        ])
        for window_name, event in marker_events:
            lines.append(
                f"| {window_name} | {event['gesture']} | {event['kind']} | "
                f"{event['gesture_offset_ms']:.3f} |"
            )

    gestures = cadence.get("gestures", [])
    if any("drag_rate_hold" in gesture for gesture in gestures):
        lines.extend([
            "",
            "## Native drag-rate hold (report-only)",
            "",
            "| Gesture | Held (ms) | Reason |",
            "|---:|---:|:---|",
        ])
        for gesture in gestures:
            hold = gesture.get("drag_rate_hold")
            if hold is None:
                lines.append(f"| {gesture['index']} | - | not recorded |")
                continue
            lines.append(
                f"| {gesture['index']} | {hold['held_ms']} | "
                f"`{hold['reason']}` {hold['reason_label']} |"
            )

    if any("driver_markers" in gesture for gesture in gestures):
        lines.extend([
            "",
            "## Driver marker attribution",
            "",
            "| Gesture | Marker | From contact (ms) | Waited (ms) | "
            "From offset (pt) | To offset (pt) | Timed out |",
            "|---:|:---|---:|---:|---:|---:|:---:|",
        ])
        for gesture in gestures:
            markers = gesture.get("driver_markers", [])
            if not markers:
                lines.append(f"| {gesture['index']} | - | - | - | - | - | - |")
                continue
            for marker in markers:
                timed_out = marker.get(
                    "timed_out",
                    1 if marker["kind"] == "PerfDriverResetWaitTimeout" else "-",
                )
                lines.append(
                    f"| {gesture['index']} | `{marker['kind']}` | "
                    f"{marker['contact_offset_ms']:.3f} | "
                    f"{marker.get('waited_ms', '-')} | "
                    f"{marker.get('from_offset_pt', marker.get('before_maximum_pt', '-'))} | "
                    f"{marker.get('to_offset_pt', marker.get('after_maximum_pt', '-'))} | "
                    f"{timed_out} |"
                )

    lines.extend([
        "",
        "## Per-gesture detail (descriptive)",
        "",
        "| Gesture | Coast | Window | Status | Intervals | p95 | p99 | Max | >8.3833 ms | Hole | Rate | App late | Stationary hold | Ramp motion lost | Unknown | Travel pt | Batches | Artwork | Publication | Notice |",
        "|---:|:---|:---|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ])
    for gesture in cadence.get("gestures", []):
        for name in (
            "contact_raw", "contact", "fast-coast", "post-boundary", "tail",
            "fixed-400ms", "moving"
        ):
            if name not in gesture["windows"]:
                continue
            window = gesture["windows"][name]
            markers = window["marker_counts"]
            classifications = window["slow_interval_classification_counts"]
            travel = "-" if window["travel_pt"] is None else str(window["travel_pt"])
            lines.append(
                f"| {gesture['index']} | {gesture.get('coast_status', 'observed')} | "
                f"{name} | {window['measurement_status']} | "
                f"{window['interval_count']} | "
                f"{milliseconds(window['p95_ns'])} | {milliseconds(window['p99_ns'])} | "
                f"{milliseconds(window['max_ns'])} | {window['over_budget_count']} | "
                f"{classifications['hole']} | {classifications['rate-transition']} | "
                f"{classifications['app-late']} | "
                f"{classifications['stationary-hold']} | "
                f"{classifications['ramp-motion-lost']} | "
                f"{classifications['unknown']} | "
                f"{travel} | "
                f"{markers['batch-append']} | {markers['artwork']} | "
                f"{markers['publication']} | {markers['notice']} |"
            )
    data = "\n".join(lines) + "\n"
    if replace:
        with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as staged:
            try:
                staged.write(data)
                staged.flush()
                os.fsync(staged.fileno())
                os.replace(staged.name, path)
            finally:
                if os.path.exists(staged.name):
                    os.unlink(staged.name)
    else:
        with path.open("x", encoding="utf-8") as stream:
            stream.write(data)


def _read_capture_json(path, expected_type=dict):
    """Read one capture JSON value with a sanitized error."""
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as error:
        raise CaptureError(f"Missing capture metadata: {path.name}.") from error
    except json.JSONDecodeError as error:
        raise CaptureError(f"Invalid capture metadata: {path.name}.") from error
    require(
        isinstance(value, expected_type),
        f"Invalid capture metadata: {path.name}.",
    )
    return value


def _rescore_metadata(directory):
    """Prefer self-contained capture metadata while retaining compatibility with older artifacts."""
    metadata_path = directory / CAPTURE_METADATA
    if metadata_path.is_file():
        return _read_capture_json(metadata_path)
    report_path = directory / "report.json"
    if report_path.is_file():
        metadata = _read_capture_json(report_path)
        metadata.pop("cadence", None)
        return metadata
    identity = _read_capture_json(directory / "identity.json")
    return {
        "marker_image_uuids": [identity.get("macho_uuid")],
        "gesture_workload": identity.get("workload"),
        "gesture_pattern": identity.get("flick_pattern"),
        "gesture_plan": identity.get("gesture_plan"),
        "surface": identity.get("page"),
        "mode": "rescored capture",
        "driver": identity.get("driver"),
        "driver_caveat": identity.get("driver_caveat"),
    }


def rescore_capture(directory):
    """Rebuild one aggregate report from the scoring artifacts in a capture directory."""
    directory = Path(directory)
    require(directory.is_dir(), "Capture directory does not exist.")
    readiness_path = directory / "perf-readiness.json"
    readiness_timeout = False
    if readiness_path.is_file():
        readiness = _read_capture_json(readiness_path, list)
        readiness_timeout = (
            isinstance(readiness, list)
            and any(
                isinstance(value, dict)
                and value.get("kind") in {
                    "driver-failed", "not-applicable", "readiness-timeout",
                }
                for value in readiness
            )
        )
    required = (
        ("capture-metadata.json", "perf-readiness.json")
        if readiness_timeout
        else RESCORE_ARTIFACTS
    )
    for name in required:
        plain = directory / name
        compressed = directory / (name + ".gz")
        require(
            plain.is_file() or compressed.is_file(),
            f"Cannot rescore: missing {name}"
            + (" (or .gz)." if name.endswith(".xml") else "."),
        )
        require(not (plain.is_file() and compressed.is_file()),
                f"Cannot rescore: ambiguous {name}.")
    from live_flick_score import score
    cadence = score(directory)
    report = _rescore_metadata(directory)
    report["cadence"] = cadence
    return report


def main(argv=None):
    """Capture one in-app device run or rescore retained artifacts offline."""
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="command", required=True)

    inapp = subs.add_parser("inapp-record")
    inapp.add_argument("--device", required=True)
    inapp.add_argument("--page", required=True)
    inapp.add_argument("--gesture-plan", help="JSON object or path describing flicks/sustained-drags")
    inapp.add_argument("--flick-pattern")
    inapp.add_argument("--flick-velocity", type=float)
    inapp.add_argument(
        "--dwell-ms",
        type=float,
        help="Stationary synthetic-touch dwell after began (0-300 ms)",
    )
    inapp.add_argument(
        "--workload",
        choices=(
            "flicks", "sustained-drags", "deep-flicks", "deep-drags",
            "sheet-cycle", "subpage-cycle", "toggle-cycle",
        ),
        default="flicks",
    )
    inapp.add_argument("--control", help="Accessibility identifier for toggle-cycle")
    inapp.add_argument("--expected-marker-image-uuid", required=True)
    inapp.add_argument("--output", type=Path, required=True)
    inapp.add_argument("--markdown", type=Path, required=True)
    inapp.add_argument("--screenshot-before", type=Path)
    inapp.add_argument("--screenshot-after", type=Path)

    rescore = subs.add_parser("rescore")
    rescore.add_argument("capture_dir", type=Path)
    rescore.add_argument(
        "--in-place",
        action="store_true",
        help="Replace report.json and report.md instead of writing report.rescore files",
    )

    args = parser.parse_args(argv)
    os.environ["DEVELOPER_DIR"] = DEVELOPER
    try:
        if args.command == "rescore":
            directory = args.capture_dir.resolve()
            report_path = directory / (
                "report.json" if args.in_place else "report.rescore.json"
            )
            markdown_path = directory / (
                "report.md" if args.in_place else "report.rescore.md"
            )
            if not args.in_place:
                require(not report_path.exists() and not markdown_path.exists(),
                        "Rescore output already exists.")
            report = rescore_capture(directory)
            save_report(report_path, report, replace=args.in_place)
            save_flick_markdown(markdown_path, report, replace=args.in_place)
            status = report["cadence"]["status"]
            print(f"Rescored capture: {status}. Aggregate report: {report_path}")
            return {
                "pass": 0,
                "miss": 1,
                "descriptive": 2,
                "inconclusive": 2,
                "not-applicable": 2,
            }[status]

        require(not args.output.exists() and args.output.parent.is_dir(),
                "Output must be a new file.")
        require(not args.markdown.exists() and args.markdown.parent.is_dir(),
                "Markdown output must be a new file.")
        require(args.gesture_plan is None or (
            args.flick_pattern is None and args.flick_velocity is None
        ), "Use either --gesture-plan or legacy pattern/velocity options.")
        plan = validated_gesture_plan(
            args.gesture_plan,
            pattern=args.flick_pattern,
            velocity=args.flick_velocity,
            workload=args.workload,
            dwell_ms=args.dwell_ms,
            page=args.page,
            control=args.control,
        )
        with tempfile.TemporaryDirectory(prefix="fst-inapp-scroll-") as private:
            try:
                report = inapp_record(
                    args.device,
                    Path(private),
                    page=args.page,
                    plan=plan,
                    expected_marker_uuid=args.expected_marker_image_uuid,
                    screenshot_before=args.screenshot_before,
                    screenshot_after=args.screenshot_after,
                    artifact_directory=args.output.parent,
                )
                save_report(args.output, report)
                save_flick_markdown(args.markdown, report)
            except (
                OSError,
                ValueError,
                KeyError,
                ET.ParseError,
                subprocess.TimeoutExpired,
            ) as error:
                write_inapp_failure_diagnostic(args.output.parent, error)
                raise
        status = report["cadence"]["status"]
        print(f"Live in-app page driver: {status}. Aggregate report: {args.output}")
        return {
            "pass": 0,
            "miss": 1,
            "descriptive": 2,
            "inconclusive": 2,
            "not-applicable": 2,
        }[status]
    except (OSError, ValueError, KeyError, ET.ParseError, subprocess.TimeoutExpired) as exc:
        print(f"Unscored: {exc if isinstance(exc, CaptureError) else type(exc).__name__}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
