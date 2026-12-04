#!/usr/bin/env python3
"""Observe native page drags/flicks in installed FST; launch and setup require explicit opt-in."""

import argparse
import base64
from datetime import datetime, timezone
import gzip
import json
import math
import os
from pathlib import Path
import plistlib
import re
import signal
import shutil
import subprocess
import sys
import tempfile
import time
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET


RETAIL = "com.sfenton.festivalscoretracker.native"
MODEL = "iPhone 18 Pro"
DEVELOPER = "/Applications/Xcode.app/Contents/Developer"
RECEIPT = "live-suggestions-gestures"
FLICK_RECEIPT = "live-page-flicks"
TEST_ID = "LiveSuggestionsGestures/LiveSuggestionsGestureTests/testLiveSuggestionsThreeNativeDrags"
FLICK_TEST_ID = "LiveSuggestionsGestures/LiveSuggestionsGestureTests/testLivePageNativeFlicks"
OPEN_TAB_TEST_ID = "LiveSuggestionsGestures/LiveSuggestionsGestureTests/testOpenExistingSuggestionsTab"
OPEN_PAGE_TEST_ID = "LiveSuggestionsGestures/LiveSuggestionsGestureTests/testOpenNamedPage"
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
}
PAGE_ALIASES = {"search": "global-search"}
PAGE_NAMES = tuple(PAGE_CODES) + tuple(PAGE_ALIASES)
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
}


def canonical_page(page):
    """Resolve a public CLI alias to the shared numeric marker route."""
    return PAGE_ALIASES.get(page, page)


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


def named_perf_receipt(raw, pid, expected_image, page, plan=None):
    """Reconstruct a perf receipt, preferring exact motion start or a bounded plan fallback."""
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
                r"start_mach=(\d{1,3}(?:,\d{3})+|\d+) thermal=(\d) low_power=([01])",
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
                "condition": {"thermal": int(match[4]), "low_power": match[5] == "1"},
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


def named_page_intervals(raw, pid, expected_image, page):
    """Pair UUID-attributed drag/coast signposts and first-crossing events without persisting IDs."""
    require(re.fullmatch(r"[A-F0-9]{8}(?:-[A-F0-9]{4}){3}-[A-F0-9]{12}", expected_image),
            "Expected marker Mach-O UUID is invalid.")
    require(page in PAGE_NAMES, "Unknown native page.")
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
    require(finished["contact"], "Missing shared page contact intervals.")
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
        require(
            range_primes[0]["time_ns"] <= finished["contact"][0]["start_ns"],
            "Perf range-prime marker follows the first gesture.",
        )
    for marker in [*resets, *reset_wait_timeouts]:
        index = marker["gesture_index"]
        require(index <= len(finished["contact"]), "Perf driver marker has no matching gesture.")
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


def installed_identity(udid, *, launch_if_stopped=False, wait_seconds=0):
    """Resolve the retail PID; only the separately authorized setup may launch a stopped app."""
    app = installed_app(udid)
    container = canonical_path(app["url"])
    # CoreDevice's executable is a URL, not a string predicate field; match its JSON path in memory.
    def matching_pids():
        return [p["processIdentifier"] for p in device_info(udid, "processes")["runningProcesses"]
                if canonical_path(p.get("executable", "")) == container + "/FestivalMobile"]

    pids = matching_pids()
    if not pids and launch_if_stopped:
        checked(["xcrun", "devicectl", "device", "process", "launch", "--device", udid, "--timeout", "25",
                 "--quiet", RETAIL], "Ordinary installed FST launch", 35)
        pids = matching_pids()
    deadline = time.monotonic() + wait_seconds
    while not pids and time.monotonic() < deadline:
        time.sleep(0.35)
        pids = matching_pids()
    require(len(pids) == 1 and int(pids[0]) > 0,
            "Open the normal FST app on the requested populated page and leave it unlocked; no attachable PID.")
    return app, int(pids[0])


def run_test(
    manifest,
    test_id,
    udid,
    result,
    *,
    recorder_launch=None,
    sustained=False,
    flick_page=None,
    flick_pattern=None,
    flick_velocity=None,
    gesture_plan=None,
):
    """Run exactly one opted-in runner test with no retries, parallelism or diagnostics collection."""
    valid_tests = {TEST_ID, FLICK_TEST_ID, OPEN_TAB_TEST_ID, OPEN_PAGE_TEST_ID}
    env = {k: v for k, v in os.environ.items() if not k.startswith(("TEST_RUNNER_", "FST_"))}
    require(test_id in valid_tests, "Unknown observation test.")
    if test_id == OPEN_TAB_TEST_ID:
        env["TEST_RUNNER_FST_LIVE_SUGGESTIONS_OPEN_TAB"] = "1"
    elif test_id == OPEN_PAGE_TEST_ID:
        env["TEST_RUNNER_FST_LIVE_SUGGESTIONS_OPEN_PAGE"] = "1"
    elif test_id == FLICK_TEST_ID:
        env["TEST_RUNNER_FST_LIVE_PAGE_FLICKS"] = "1"
    else:
        env["TEST_RUNNER_FST_LIVE_SUGGESTIONS_GESTURES"] = "1"
    if test_id in {OPEN_PAGE_TEST_ID, FLICK_TEST_ID}:
        require(flick_page in PAGE_NAMES, "A registered native page is required.")
        env["TEST_RUNNER_FST_LIVE_PAGE"] = flick_page
    if test_id == FLICK_TEST_ID:
        pattern = validate_flick_pattern(flick_pattern)
        plan = validated_gesture_plan(
            gesture_plan,
            pattern=pattern,
            velocity=flick_velocity,
            workload="flicks",
        )
        env["TEST_RUNNER_FST_LIVE_SCROLL_PLAN"] = json.dumps(plan, separators=(",", ":"))
    if sustained:
        env["TEST_RUNNER_FST_LIVE_SUGGESTIONS_SUSTAINED"] = "1"
    if recorder_launch is not None:
        env["TEST_RUNNER_FST_LIVE_SUGGESTIONS_WAIT_FOR_TRACED_LAUNCH"] = "1"
    args = ["xcodebuild", "test-without-building", "-xctestrun", manifest, "-destination", f"id={udid}",
             "-destination-timeout", "18", "-only-testing:" + test_id, "-parallel-testing-enabled", "NO",
             "-maximum-test-execution-time-allowance", "120", "-test-timeouts-enabled", "YES",
             "-collect-test-diagnostics", "never", "-enablePerformanceTestsDiagnostics", "NO",
             "-resultBundlePath", result]
    if recorder_launch is None:
        outcome = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=150, env=env)
        code, output = outcome.returncode, outcome.stdout
    else:
        logfile = result.parent / "runner.log"
        with logfile.open("xb") as stream:
            proc = subprocess.Popen(args, stdout=stream, stderr=subprocess.STDOUT, env=env)
            try:
                deadline = time.monotonic() + 55
                while proc.poll() is None and time.monotonic() < deadline:
                    if re.search(rb"Test Case .*testLiveSuggestionsThreeNativeDrags.*started", logfile.read_bytes()):
                        break
                    time.sleep(.2)
                else:
                    raise CaptureError("Standalone runner did not reach its foreground wait; no launch.")
                recorder_launch()
                code = proc.wait(timeout=130)
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    proc.wait(timeout=15)
        output = logfile.read_bytes()
    if code:
        for token, message in (
            (b"FST_SETUP_NO_SELECTED_PROFILE", "FST has no selected profile; Suggestions cannot populate."),
            (b"FST_SETUP_FIRST_RUN", "The first-run screen is blocking the Suggestions tab."),
            (b"FST_SETUP_TAB_UNAVAILABLE", "The native Suggestions tab is not available."),
            (b"FST_SETUP_NO_RESULTS", "Suggestions opened but this profile has no results."),
            (b"FST_SETUP_SYNCING", "Suggestions opened but this profile's scores are syncing."),
            (b"FST_SETUP_ROWS_UNAVAILABLE", "Suggestions opened but no results became available."),
            (b"FST_SETUP_PAGE_UNAVAILABLE", "The runner has no registered contract for that page."),
            (b"FST_SETUP_PAGE_ROWS_UNAVAILABLE", "The requested page did not become populated."),
            (b"FST_FLICK_PATTERN_INVALID", "The requested native flick pattern is invalid."),
            (b"FST_FLICK_CONTACT_TOO_SHORT", "A gesture plan produces less than 450 ms of moving contact."),
            (b"Suggestions content movement could not be verified", "A drag did not produce verifiable row movement."),
            (b"Suggestions did not settle to a visible native list", "A flick did not settle to a visible page."),
            (b"A visible Suggestions row hit is required", "No hittable Suggestions row was found."),
            (b"A visible native Suggestions list is required", "The populated Suggestions list was not visible."),
            (b"A visible native page list and row are required", "The requested page was not ready."),
            (b"The app must already be running", "The installed app stopped before the test could observe it."),
            (b"FST_TRACE_LAUNCH_NOT_FOREGROUND", "Instruments launch did not reach the foreground."),
        ):
            if token in output:
                raise CaptureError(message)
        drags = sum(b"Press " in line and b"drag to" in line for line in output.splitlines())
        raise CaptureError(f"Native Suggestions test failed (exit {code}; "
                           f"{drags} logged drag commands); no complete receipt.")
    summary = json.loads(checked(["xcrun", "xcresulttool", "get", "test-results", "summary",
                                  "--path", result], "Test summary"))
    require(summary.get("passedTests") == 1 and summary.get("failedTests") == 0
            and summary.get("skippedTests") == 0, "One complete, unskipped Suggestions journey is required.")


def validate_flick_pattern(value):
    """Normalize one bounded forward/reverse sequence for N native flicks."""
    pattern = value or "forward,forward,forward,reverse"
    tokens = [token.strip().lower() for token in pattern.split(",")]
    require(1 <= len(tokens) <= 20 and all(token in {"forward", "reverse"} for token in tokens),
            "Choose 1-20 comma-separated forward/reverse flicks.")
    return ",".join(tokens)


def validated_gesture_plan(
    value, *, pattern=None, velocity=None, workload="flicks", dwell_ms=None, page=None
):
    """Load a strict JSON/XCTest scroll plan or build the legacy direction/velocity plan."""
    if dwell_ms is not None:
        require(
            isinstance(dwell_ms, (int, float))
            and not isinstance(dwell_ms, bool)
            and math.isfinite(dwell_ms)
            and 0 <= dwell_ms <= 300,
            "Dwell must be 0-300 milliseconds.",
        )
    if value is None:
        deep = workload in {"deep-flicks", "deep-drags"}
        deep_flick_profile = DEEP_FLICK_PAGE_PROFILES.get(
            canonical_page(page), DEFAULT_DEEP_FLICK_PAGE_PROFILE
        )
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
        if workload == "deep-flicks":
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
    require(
        isinstance(value, dict)
        and set(value) >= {"workload", "gestures"}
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
    optional = {"gap_after", "duration", "velocity_profile"}
    clean = []
    for gesture in gestures:
        require(isinstance(gesture, dict) and set(required) <= set(gesture) <= set(required) | optional,
                "Unexpected gesture plan fields.")
        require(gesture["direction"] in {"forward", "reverse"},
                "Gesture direction must be forward or reverse.")
        numeric = {
            key: gesture[key]
            for key in ("start_y", "end_y", "velocity", "press_duration", "hold_duration",
                        "gap_after", "duration")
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


def export_receipt(result, directory, *, flick_page=None):
    """Export the single explicitly named timing attachment, never screenshots or the activity tree."""
    out = directory / "receipt"
    receipt_name = RECEIPT if flick_page is None else FLICK_RECEIPT
    checked(["xcrun", "xcresulttool", "export", "attachments", "--path", result, "--filter", receipt_name + "*",
             "--output-path", out], "Timing attachment export")
    manifest = json.loads((out / "manifest.json").read_bytes())
    entries = [a for target in manifest for a in target["attachments"]]
    require(len(entries) == 1 and not entries[0]["isAssociatedWithFailure"], "Missing unique gesture receipt.")
    name = entries[0]["exportedFileName"]
    require(Path(name).name == name, "Invalid attachment path.")
    data = json.loads((out / name).read_bytes())
    if flick_page is None:
        require(data.get("version") == 1 and isinstance(data.get("gestures"), list)
                and len(data["gestures"]) == 3, "Incomplete live gestures.")
    else:
        require(data.get("version") == 2 and data.get("page") == flick_page
                and isinstance(data.get("gestures"), list) and 1 <= len(data["gestures"]) <= 8,
                "Incomplete native page flicks.")
    clean = []
    for i, g in enumerate(data["gestures"], 1):
        require(g.get("index") == i and g.get("moved") is True
                and all(type(g.get(k)) is int for k in ("start_mach", "end_mach"))
                and 0 < g["start_mach"] < g["end_mach"]
                and (not clean or clean[-1]["end_mach"] < g["start_mach"]),
                "Missing ordered gesture markers or movement.")
        expected = {"index", "direction", "start_mach", "end_mach", "moved"} if flick_page else {
            "index", "start_mach", "end_mach", "moved"
        }
        require(set(g) == expected, "Unexpected gesture receipt fields.")
        if flick_page:
            require(g.get("direction") in {"forward", "reverse"}, "Invalid native flick direction.")
        clean.append({k: g[k] for k in expected})
    receipt = {"version": 2 if flick_page else 1, "gestures": clean}
    if flick_page:
        receipt["page"] = flick_page
    (directory / "gestures.json").write_text(json.dumps(receipt))
    conditions = data.get("conditions", [])
    require(len(conditions) == len(clean)
            and all(isinstance(c, dict) and set(c) == {"thermal", "low_power"}
                    and type(c["thermal"]) is int and c["thermal"] in range(4)
                    and type(c["low_power"]) is bool for c in conditions),
            "Missing device conditions.")
    return conditions


def finish_recording(proc):
    """Finalize our own bounded Instruments session, even when the runner refuses the page."""
    if proc.poll() is None:
        proc.send_signal(signal.SIGINT)
    try:
        proc.wait(timeout=45)
    except subprocess.TimeoutExpired:
        proc.terminate()
        proc.wait(timeout=15)
        raise CaptureError("Instruments failed to finalize the capture.")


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
    require(
        isinstance(conditions, list)
        and len(conditions) == len(clean)
        and all(
            isinstance(value, dict)
            and set(value) == {"thermal", "low_power"}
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
    return conditions


def require_usb_pro(udid):
    """Reject simulator, wireless or wrong-device targets before launch or input."""
    info = device_info(udid, "details")
    hw = info.get("hardwareProperties", {})
    require(hw.get("marketingName") == MODEL and hw.get("udid", "").lower() == udid.lower(),
            "Expected the explicitly named physical iPhone 18 Pro, not a simulator or another phone.")
    require(info.get("connectionProperties", {}).get("transportType", "").lower() in {"wired", "usb"},
            "The live run requires the requested USB connection.")


def record(
    udid,
    manifest,
    test_id,
    tmp,
    *,
    marked_uuid=None,
    sustained=False,
    observe_pages=False,
    flick_page=None,
    flick_pattern=None,
    flick_velocity=None,
    expected_marker_uuid=None,
    gesture_plan=None,
    gesture_workload="flicks",
):
    """Observe exactly one signed app, by PID or an explicitly authorized Instruments launch."""
    require_usb_pro(udid)
    flicks = flick_page is not None
    require(not (sustained and flicks), "Native flicks and sustained drags are separate workloads.")
    if flicks:
        require(marked_uuid is None, "Native flicks attach to the already-open installed app.")
        require(not observe_pages, "Native flicks already use the shared page witness.")
        require(expected_marker_uuid, "Supply the exact marker Mach-O UUID for native flicks.")
        require(re.fullmatch(r"[A-F0-9]{8}(?:-[A-F0-9]{4}){3}-[A-F0-9]{12}",
                             expected_marker_uuid), "Expected marker Mach-O UUID is invalid.")
        test_id = FLICK_TEST_ID
    if marked_uuid is None:
        app, pid = installed_identity(udid)
    else:
        require(re.fullmatch(r"[A-F0-9]{8}(?:-[A-F0-9]{4}){3}-[A-F0-9]{12}", marked_uuid),
                "Provide the exact marker Mach-O UUID of the signed Release.")
        app, pid = installed_app(udid), None
        path = canonical_path(app["url"]) + "/FestivalMobile"
        if any(canonical_path(p.get("executable", "")) == path
               for p in device_info(udid, "processes")["runningProcesses"]):
            current, previous_pid = installed_identity(udid)
            require(current["url"] == app["url"], "FST installation changed before the capture.")
            checked(["xcrun", "devicectl", "device", "process", "terminate", "--device", udid, "--pid",
                     str(previous_pid), "--quiet", "--timeout", "15"], "Stop only the verified prior FST process", 25)
    trace, result = tmp / "frames.trace", tmp / "gesture.xcresult"
    options = tmp / "options.json"
    subsystems = [SUBSYSTEM]
    if flicks:
        subsystems.append(PAGE_SUBSYSTEM)
    if observe_pages:
        require(marked_uuid is not None, "Passive page attribution requires a verified marked binary.")
        from live_scroll_observation import SUBSYSTEM as page_subsystem
        subsystems.append(page_subsystem)
    options.write_text(json.dumps({"os_signpost": {"dynamicTracingEnabledSubsystems": subsystems,
                                                   "recordAllProcessesInSingleProcessMode": False}}))
    log = tmp / "attach.log"
    with log.open("xb") as output:
        proc = None

        def start_recording():
            nonlocal proc
            target = ["--attach", str(pid)] if marked_uuid is None else ["--launch", "--", RETAIL]
            proc = subprocess.Popen(["xcrun", "xctrace", "record", "--device", udid, "--no-prompt",
                                     "--time-limit", "140s" if sustained else "95s", "--output", trace, "--instrument", "Core Animation FPS",
                                     "--instrument", "Frame Lifetimes", "--instrument", "os_signpost",
                                     "--recording-options", options, *target], stdout=output, stderr=subprocess.STDOUT)
            deadline = time.monotonic() + 35
            while proc.poll() is None and time.monotonic() < deadline:
                if "ctrl-c to stop" in log.read_text(errors="replace").lower():
                    break
                time.sleep(0.2)
            else:
                raise CaptureError("Instruments did not confirm the requested recording.")

        try:
            if marked_uuid is None:
                start_recording()
            run_test(manifest, test_id, udid, result, sustained=sustained,
                     flick_page=flick_page, flick_pattern=flick_pattern,
                     flick_velocity=flick_velocity,
                     gesture_plan=gesture_plan,
                     recorder_launch=start_recording if marked_uuid is not None else None)
            if marked_uuid is None:
                require(proc.poll() is None, "Recording ended before the journey completed.")
            else:
                require(proc.wait(timeout=155) == 0, "Instruments did not finalize the launched trace.")
        finally:
            if proc is not None:
                finish_recording(proc)
    after = installed_app(udid)
    require((after["url"], after["version"], after["bundleVersion"]) ==
            (app["url"], app["version"], app["bundleVersion"]), "Retail installation changed.")
    if marked_uuid is None:
        require(installed_identity(udid)[1] == pid, "Retail PID changed.")
    conditions = export_receipt(result, tmp, flick_page=flick_page)
    export = ["xcrun", "xctrace", "export", "--input", trace]
    toc = ET.fromstring(checked(export + ["--toc"], "Target attribution", 90))
    if marked_uuid is not None:
        process = toc.find("./run/info/target/process")
        require(process is not None and (process.get("pid") or "").isdecimal() and process.get("type") == "launched",
                "Missing recorder-launched target.")
        pid = int(process.get("pid"))
    run = check_target(toc, udid, pid, app["url"])
    for schema in ("coreanimation-lifetime-interval", "time-info", "display-surface-swap"):
        checked(export + ["--xpath", job_table(run, schema, pid), "--output", tmp / (schema + ".xml")],
                f"Export {schema}", 120)
    instrumented = [t for t in run.findall("data/table") if t.get("schema") == "os-signpost"
                    and t.get("target-pid") == "SINGLE" and t.get("dynamic-tracing-enabled-subsystems")]
    image_uuids = set()
    page_evidence = None
    if len(instrumented) == 1:
        selector = ('/trace-toc/run[@number="1"]/data/table[@schema="os-signpost" and '
                    '@target-pid="SINGLE" and @dynamic-tracing-enabled-subsystems]')
        raw = checked(export + ["--xpath", selector], "Export target markers", 150)
        (tmp / "os-signpost.xml").write_bytes(raw)
        events = named_events(raw, pid, image_uuids)
        (tmp / "live-markers.json").write_text(json.dumps(events))
        if flicks:
            page_markers = named_page_intervals(
                raw, pid, expected_marker_uuid, flick_page
            )
            (tmp / "page-markers.json").write_text(json.dumps(page_markers))
            image_uuids.add(expected_marker_uuid.upper())
        if observe_pages:
            from live_scroll_observation import decode_drags, grade, coverage, recording_id, ROUTES
            from apple_perf import frame_presentations, read_trace_table
            pages = grade(decode_drags(raw, pid, marked_uuid),
                          frame_presentations(read_trace_table((tmp / "coreanimation-lifetime-interval.xml").read_text())),
                          read_trace_table((tmp / "display-surface-swap.xml").read_text()))
            page_evidence = {"recording_id": recording_id(run, marked_uuid, pid),
                             "inventory": coverage(pages), "pages": {ROUTES[k - 1]: v for k, v in pages.items()},
                             "input": "Suggestions has three scripted drags; no other page receives generated input"}
    expected_uuid = marked_uuid or expected_marker_uuid
    if flicks:
        require((tmp / "page-markers.json").is_file() and (tmp / "live-markers.json").is_file(),
                "Missing target-attributed native flick markers.")
    if expected_uuid is not None:
        require(image_uuids == {expected_uuid.upper()}, "Marker image does not match the authorized Release.")
    if flicks:
        from live_flick_score import score
    else:
        from live_suggestions_score import score
    scored = score(tmp)
    plan = validated_gesture_plan(
        gesture_plan,
        pattern=flick_pattern,
        velocity=flick_velocity,
        workload=gesture_workload,
        page=flick_page,
    ) if flicks else None
    return {"device": MODEL, "os": run.find("info/target/device").get("os-version"),
            "bundle": RETAIL, "version": app["version"], "build": app["bundleVersion"],
            "marker_image_uuids": sorted(image_uuids),
            "gesture_workload": plan["workload"] if flicks else ("sustained" if sustained else "standard"),
            "gesture_pattern": (
                ",".join(step["direction"] for step in plan["gestures"])
                if flicks else None
            ),
            "gesture_plan": plan,
            "passive_page_evidence": page_evidence,
            "surface": flick_page or "suggestions",
            "mode": "installed Release, existing profile, ordinary networking",
            "conditions_at_drag_start": conditions, "utc": datetime.now(timezone.utc).isoformat(), "cadence": scored}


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
    require_usb_pro(udid)
    require(page in PAGE_NAMES, "Unknown in-app native page.")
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
    page_markers = named_page_intervals(raw, pid, expected_marker_uuid, page)
    perf_markers = named_perf_events(raw, pid, expected_marker_uuid)
    receipt = named_perf_receipt(raw, pid, expected_marker_uuid, page, plan)
    conditions = write_inapp_receipt(receipt, tmp, page=page, plan=plan)
    (tmp / "live-markers.json").write_text(json.dumps(events))
    (tmp / "page-markers.json").write_text(json.dumps(page_markers))
    (tmp / "perf-markers.json").write_text(json.dumps(perf_markers))
    if artifact_directory is not None:
        for name in ("gestures.json", "live-markers.json",
                     "page-markers.json", "perf-markers.json"):
            contents = (tmp / name).read_bytes()
            _write_new_bytes(artifact_directory / name, contents)
    image_uuids.add(expected_marker_uuid.upper())
    require(image_uuids == {expected_marker_uuid.upper()},
            "In-app marker image does not match the signed executable.")

    after = installed_app(udid)
    require((after["url"], after["version"], after["bundleVersion"])
            == (app["url"], app["version"], app["bundleVersion"]),
            "FST installation changed during the in-app capture.")
    from live_flick_score import score
    scored = score(tmp)
    require(
        scored["slow_interval_evidence"]["commit_signposts"] == "available",
        "In-app commit signposts were not available to the scorer.",
    )
    report = {
        "device": MODEL,
        "os": run.find("info/target/device").get("os-version"),
        "bundle": RETAIL,
        "version": app["version"],
        "build": app["bundleVersion"],
        "marker_image_uuids": sorted(image_uuids),
        "gesture_workload": plan["workload"],
        "gesture_pattern": ",".join(step["direction"] for step in plan["gestures"]),
        "gesture_plan": plan,
        "release_velocities_pt_s": [
            coast["release_velocity_pt_s"] for coast in page_markers["coasts"]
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


def preflight(manifest, udid):
    """Validate a runner-only test manifest and its signed host without contacting any device."""
    require(manifest.is_file() and manifest.suffix == ".xctestrun", "Expected a built iOS runner manifest.")
    checked([sys.executable, Path(__file__).parent / "live_suggestions_driver/verify_xctestrun.py", manifest],
            "Standalone runner manifest preflight")
    target, = plistlib.loads(manifest.read_bytes())["TestConfigurations"][0]["TestTargets"]
    relative = target["TestHostPath"].removeprefix("__TESTROOT__/")
    require(relative in {f"{config}-iphoneos/LiveSuggestionsGestures-Runner.app"
                         for config in ("Debug", "Release")}, "Unexpected device runner host path.")
    host = manifest.parent / relative
    info = plistlib.loads((host / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == "com.sfenton.live-suggestions-gestures.xctrunner"
            and info["DTPlatformName"] == "iphoneos", "Unexpected runner package.")
    checked(["codesign", "--verify", "--deep", "--strict", host], "Runner signature")
    profile = plistlib.loads(checked(["security", "cms", "-D", "-i", host / "embedded.mobileprovision"],
                                     "Runner development provisioning"))
    require(profile["ExpirationDate"].replace(tzinfo=timezone.utc) > datetime.now(timezone.utc),
            "Expired runner provisioning.")
    if udid:
        require(re.fullmatch(r"[a-fA-F0-9]{8}-[a-fA-F0-9]{16}", udid), "Specify a physical device UDID.")
        require(udid.lower() in {v.lower() for v in profile.get("ProvisionedDevices", [])},
                "The installed local runner profile does not cover this iPhone.")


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

    for name in ("contact_raw", "contact", "fast-coast", "post-boundary", "tail"):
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


def _read_capture_json(path):
    """Read one capture JSON object with a sanitized error."""
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as error:
        raise CaptureError(f"Missing capture metadata: {path.name}.") from error
    except json.JSONDecodeError as error:
        raise CaptureError(f"Invalid capture metadata: {path.name}.") from error
    require(isinstance(value, dict), f"Invalid capture metadata: {path.name}.")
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
    for name in RESCORE_ARTIFACTS:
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
    """Offline preflight by default; recording requires a held phone and explicit opt-in."""
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="command", required=True)
    for name in ("preflight", "open-tab", "open-page", "record", "inapp-record", "rescore"):
        cmd = subs.add_parser(name)
        if name == "rescore":
            cmd.add_argument("capture_dir", type=Path)
            cmd.add_argument(
                "--in-place",
                action="store_true",
                help="Replace report.json and report.md instead of writing report.rescore files",
            )
            continue
        if name != "inapp-record":
            cmd.add_argument("--manifest", type=Path, required=True)
        cmd.add_argument("--device", required=name != "preflight")
        if name in {"open-tab", "open-page"}:
            cmd.add_argument("--open-existing-profile", action="store_true", required=True)
        if name == "open-page":
            cmd.add_argument("--page", default="suggestions")
        if name == "record":
            mode = cmd.add_mutually_exclusive_group(required=True)
            mode.add_argument(
                "--observe-loaded-suggestions",
                "--observe-loaded-page",
                dest="observe_loaded_suggestions",
                action="store_true",
            )
            mode.add_argument("--launch-marked-suggestions", metavar="MACH_O_UUID",
                              help="Launch the identified Release once, open the existing tab and verify marker identity")
            cmd.add_argument("--sustained", action="store_true", help="Select sustained native drags on the test runner")
            cmd.add_argument("--flicks", action="store_true", help="Run the variable-length native coast workload")
            cmd.add_argument("--page", default="suggestions", help="Registered native page name")
            cmd.add_argument("--flick-pattern", help="Comma-separated forward/reverse sequence (default: 3/1)")
            cmd.add_argument("--flick-velocity", type=float, help="High native gesture velocity in points/second")
            cmd.add_argument("--gesture-plan", help="JSON object or path describing sustained-drags/flicks")
            cmd.add_argument(
                "--workload",
                choices=("flicks", "sustained-drags"),
                default="flicks",
            )
            cmd.add_argument("--expected-marker-image-uuid", help="Exact installed Mach-O UUID for an attached flick run")
            cmd.add_argument("--include-passive-pages", action="store_true",
                             help="Also attribute any natural page drags; does not automate additional pages")
            cmd.add_argument("--output", type=Path, required=True, help="New private aggregate JSON file")
            cmd.add_argument("--markdown", type=Path, help="New markdown summary (native flicks only)")
        if name == "inapp-record":
            cmd.add_argument("--page", required=True, choices=PAGE_NAMES)
            cmd.add_argument("--gesture-plan", help="JSON object or path describing flicks/sustained-drags")
            cmd.add_argument("--flick-pattern")
            cmd.add_argument("--flick-velocity", type=float)
            cmd.add_argument(
                "--dwell-ms",
                type=float,
                help="Stationary synthetic-touch dwell after began (0-300 ms)",
            )
            cmd.add_argument(
                "--workload",
                choices=("flicks", "sustained-drags", "deep-flicks", "deep-drags"),
                default="flicks",
            )
            cmd.add_argument("--expected-marker-image-uuid", required=True)
            cmd.add_argument("--output", type=Path, required=True)
            cmd.add_argument("--markdown", type=Path, required=True)
            cmd.add_argument("--screenshot-before", type=Path)
            cmd.add_argument("--screenshot-after", type=Path)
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
            return {"pass": 0, "miss": 1, "descriptive": 2, "inconclusive": 2}[status]
        if args.command == "inapp-record":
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
            return {"pass": 0, "miss": 1, "descriptive": 2, "inconclusive": 2}[status]
        manifest = args.manifest.resolve(strict=True)
        preflight(manifest, args.device)
        if args.command == "preflight":
            print("Signed runner-only preflight passed. No device or production access.")
            return 0
        if args.command == "open-tab":
            require_usb_pro(args.device)
            app, pid = installed_identity(args.device, launch_if_stopped=True, wait_seconds=10)
            with tempfile.TemporaryDirectory(prefix="fst-suggestions-tab-") as private:
                run_test(manifest, OPEN_TAB_TEST_ID, args.device, Path(private) / "setup.xcresult")
            after, after_pid = installed_identity(args.device)
            require((pid, app["url"]) == (after_pid, after["url"]), "FST changed during tab navigation.")
            print("Populated Suggestions verified in the installed app; no measurement gestures issued.")
            return 0
        if args.command == "open-page":
            require_usb_pro(args.device)
            app, pid = installed_identity(args.device, launch_if_stopped=True, wait_seconds=10)
            page = args.page.lower()
            require(page in PAGE_NAMES, "Unknown native page.")
            with tempfile.TemporaryDirectory(prefix="fst-native-page-") as private:
                run_test(
                    manifest,
                    OPEN_PAGE_TEST_ID,
                    args.device,
                    Path(private) / "setup.xcresult",
                    flick_page=page,
                )
            after, after_pid = installed_identity(args.device)
            require((pid, app["url"]) == (after_pid, after["url"]), "FST changed during page setup.")
            print(f"Populated {page} verified in the installed app; no measurement gestures issued.")
            return 0
        require(not args.output.exists() and args.output.parent.is_dir(), "Output must be a new file.")
        if args.flicks:
            require(args.observe_loaded_suggestions, "Native flicks require an already-open populated page.")
            require(args.expected_marker_image_uuid, "Native flicks require the expected Mach-O UUID.")
            require(not args.sustained and not args.include_passive_pages,
                    "Native flicks cannot be combined with another workload.")
            require(args.markdown is None or (not args.markdown.exists() and args.markdown.parent.is_dir()),
                    "Markdown output must be a new file.")
            plan = validated_gesture_plan(
                args.gesture_plan,
                pattern=args.flick_pattern,
                velocity=args.flick_velocity,
                workload=args.workload,
                page=args.page.lower(),
            )
            require(args.gesture_plan is None or (
                args.flick_pattern is None and args.flick_velocity is None
            ), "Use either --gesture-plan or legacy pattern/velocity options.")
        else:
            require(args.expected_marker_image_uuid is None and args.markdown is None
                    and args.flick_pattern is None and args.flick_velocity is None
                    and args.gesture_plan is None,
                    "Flick-only options require --flicks.")
        with tempfile.TemporaryDirectory(prefix="fst-suggestions-live-") as private:
            report = record(args.device, manifest, TEST_ID, Path(private),
                            marked_uuid=args.launch_marked_suggestions, sustained=args.sustained,
                            observe_pages=args.include_passive_pages,
                            flick_page=args.page.lower() if args.flicks else None,
                            flick_pattern=validate_flick_pattern(args.flick_pattern) if args.flicks else None,
                            flick_velocity=args.flick_velocity,
                            expected_marker_uuid=args.expected_marker_image_uuid,
                            gesture_plan=plan if args.flicks else None,
                            gesture_workload=args.workload)
            save_report(args.output, report)
            if args.markdown:
                save_flick_markdown(args.markdown, report)
        status = report["cadence"]["status"]
        print(f"Live native page: {status}. Aggregate report: {args.output}")
        return {"pass": 0, "miss": 1, "descriptive": 2, "inconclusive": 2}[status]
    except (OSError, ValueError, KeyError, ET.ParseError, subprocess.TimeoutExpired) as exc:
        print(f"Unscored: {exc if isinstance(exc, CaptureError) else type(exc).__name__}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
