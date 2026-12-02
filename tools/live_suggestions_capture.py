#!/usr/bin/env python3
"""Observe three native drags in installed retail FST; launching and opening its tab require opt-in."""

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import plistlib
import re
import signal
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
TEST_ID = "LiveSuggestionsGestures/LiveSuggestionsGestureTests/testLiveSuggestionsThreeNativeDrags"
OPEN_TAB_TEST_ID = "LiveSuggestionsGestures/LiveSuggestionsGestureTests/testOpenExistingSuggestionsTab"
SUBSYSTEM = "com.sfenton.fst.live-scroll"
MARKERS = {"ArtworkReceived": "artwork", "PublicationReceived": "publication",
           "PublicationNotice": "notice", "SuggestionsDragBegan": "began", "SuggestionsDragEnded": "ended"}


class CaptureError(ValueError):
    """A prerequisite or attribution check failed; there is no grade."""


def require(condition, reason):
    """Stop before continuing with unverified state, including in optimized Python."""
    if not condition:
        raise CaptureError(reason)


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


def named_events(raw, pid, image_uuids=None):
    """Reduce only target-authored events to a timestamp and fixed kind before discarding the XML."""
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

    events = []
    for row in node.findall("row"):
        fields = {k: resolve(v) for k, v in zip(columns, row)}
        if (fields["subsystem"].text != SUBSYSTEM or fields["category"].text != "DynamicTracing"
                or fields["name"].text not in MARKERS or fields["event-type"].text != "Event"):
            continue
        process_pid = fields["process"].find("pid")
        if process_pid is None or resolve(process_pid).text != str(pid):
            continue
        stamp = int(fields["time"].text)
        require(stamp >= 0, "Invalid signpost time.")
        if image_uuids is not None and "emit-location" in fields:
            uuid_node = fields["emit-location"].find("uuid")
            if uuid_node is not None:
                uuid = resolve(uuid_node)
                value = uuid.text or uuid.get("fmt", "")
                if re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", value):
                    image_uuids.add(value.upper())
        events.append({"time_ns": stamp, "kind": MARKERS[fields["name"].text]})
    return sorted(events, key=lambda e: e["time_ns"])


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
            "Open the normal FST app on populated Suggestions and leave it unlocked; no attachable PID.")
    return app, int(pids[0])


def run_test(manifest, test_id, udid, result):
    """Run exactly one opted-in runner test with no retries, parallelism or diagnostics collection."""
    env = {k: v for k, v in os.environ.items() if not k.startswith(("TEST_RUNNER_", "FST_"))}
    require(test_id in {TEST_ID, OPEN_TAB_TEST_ID}, "Unknown observation test.")
    env["TEST_RUNNER_FST_LIVE_SUGGESTIONS_" + ("OPEN_TAB" if test_id == OPEN_TAB_TEST_ID else "GESTURES")] = "1"
    args = ["xcodebuild", "test-without-building", "-xctestrun", manifest, "-destination", f"id={udid}",
             "-destination-timeout", "18", "-only-testing:" + test_id, "-parallel-testing-enabled", "NO",
             "-maximum-test-execution-time-allowance", "120", "-test-timeouts-enabled", "YES",
             "-collect-test-diagnostics", "never", "-enablePerformanceTestsDiagnostics", "NO",
             "-resultBundlePath", result]
    outcome = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=150, env=env)
    if outcome.returncode:
        for token, message in (
            (b"FST_SETUP_NO_SELECTED_PROFILE", "FST has no selected profile; Suggestions cannot populate."),
            (b"FST_SETUP_FIRST_RUN", "The first-run screen is blocking the Suggestions tab."),
            (b"FST_SETUP_TAB_UNAVAILABLE", "The native Suggestions tab is not available."),
            (b"FST_SETUP_NO_RESULTS", "Suggestions opened but this profile has no results."),
            (b"FST_SETUP_SYNCING", "Suggestions opened but this profile's scores are syncing."),
            (b"FST_SETUP_ROWS_UNAVAILABLE", "Suggestions opened but no results became available."),
            (b"Suggestions content movement could not be verified", "A drag did not produce verifiable row movement."),
            (b"A visible Suggestions row hit is required", "No hittable Suggestions row was found."),
            (b"A visible native Suggestions list is required", "The populated Suggestions list was not visible."),
            (b"The app must already be running", "The installed app stopped before the test could observe it."),
        ):
            if token in outcome.stdout:
                raise CaptureError(message)
        drags = sum(b"Press " in line and b"drag to" in line for line in outcome.stdout.splitlines())
        raise CaptureError(f"Native Suggestions test failed (exit {outcome.returncode}; "
                           f"{drags} logged drag commands); no complete receipt.")
    summary = json.loads(checked(["xcrun", "xcresulttool", "get", "test-results", "summary",
                                  "--path", result], "Test summary"))
    require(summary.get("passedTests") == 1 and summary.get("failedTests") == 0
            and summary.get("skippedTests") == 0, "One complete, unskipped Suggestions journey is required.")


def export_receipt(result, directory):
    """Export the single explicitly named timing attachment, never screenshots or the activity tree."""
    out = directory / "receipt"
    checked(["xcrun", "xcresulttool", "export", "attachments", "--path", result, "--filter", RECEIPT + "*",
             "--output-path", out], "Timing attachment export")
    manifest = json.loads((out / "manifest.json").read_bytes())
    entries = [a for target in manifest for a in target["attachments"]]
    require(len(entries) == 1 and not entries[0]["isAssociatedWithFailure"], "Missing unique gesture receipt.")
    name = entries[0]["exportedFileName"]
    require(Path(name).name == name, "Invalid attachment path.")
    data = json.loads((out / name).read_bytes())
    require(data.get("version") == 1 and isinstance(data.get("gestures"), list)
            and len(data["gestures"]) == 3, "Incomplete live gestures.")
    clean = []
    for i, g in enumerate(data["gestures"], 1):
        require(g.get("index") == i and g.get("moved") is True
                and all(type(g.get(k)) is int for k in ("start_mach", "end_mach"))
                and 0 < g["start_mach"] < g["end_mach"]
                and (not clean or clean[-1]["end_mach"] < g["start_mach"]),
                "Missing ordered gesture markers or movement.")
        clean.append({k: g[k] for k in ("index", "start_mach", "end_mach", "moved")})
    (directory / "gestures.json").write_text(json.dumps({"version": 1, "gestures": clean}))
    conditions = data.get("conditions", [])
    require(len(conditions) == 3 and all(isinstance(c, dict) and set(c) == {"thermal", "low_power"}
            and type(c["thermal"]) is int and c["thermal"] in range(4)
            and type(c["low_power"]) is bool for c in conditions), "Missing device conditions.")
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


def require_usb_pro(udid):
    """Reject simulator, wireless or wrong-device targets before launch or input."""
    info = device_info(udid, "details")
    hw = info.get("hardwareProperties", {})
    require(hw.get("marketingName") == MODEL and hw.get("udid", "").lower() == udid.lower(),
            "Expected the explicitly named physical iPhone 18 Pro, not a simulator or another phone.")
    require(info.get("connectionProperties", {}).get("transportType", "").lower() in {"wired", "usb"},
            "The live run requires the requested USB connection.")


def record(udid, manifest, test_id, tmp):
    """Attach before running the native gestures; do not score if either app identity check changes."""
    require_usb_pro(udid)
    app, pid = installed_identity(udid)
    trace, result = tmp / "frames.trace", tmp / "gesture.xcresult"
    options = tmp / "options.json"
    options.write_text(json.dumps({"os_signpost": {"dynamicTracingEnabledSubsystems": [SUBSYSTEM],
                                                   "recordAllProcessesInSingleProcessMode": False}}))
    log = tmp / "attach.log"
    with log.open("xb") as output:
        proc = subprocess.Popen(["xcrun", "xctrace", "record", "--device", udid, "--attach", str(pid),
                                 "--no-prompt", "--time-limit", "160s", "--output", trace,
                                 "--instrument", "Core Animation FPS", "--instrument", "Frame Lifetimes",
                                 "--instrument", "os_signpost", "--recording-options", options],
                                stdout=output, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 35
            while proc.poll() is None and time.monotonic() < deadline:
                if "ctrl-c to stop" in log.read_text(errors="replace").lower():
                    break
                time.sleep(0.2)
            else:
                raise CaptureError("Instruments did not confirm attachment to the current PID. No swipes issued.")
            run_test(manifest, test_id, udid, result)
            require(proc.poll() is None, "Recording ended before the journey completed.")
        finally:
            finish_recording(proc)
    after, after_pid = installed_identity(udid)
    require((after["url"], after["version"], after["bundleVersion"], after_pid) ==
            (app["url"], app["version"], app["bundleVersion"], pid), "Retail process or installation changed.")
    conditions = export_receipt(result, tmp)
    export = ["xcrun", "xctrace", "export", "--input", trace]
    toc = ET.fromstring(checked(export + ["--toc"], "Target attribution", 90))
    run = check_target(toc, udid, pid, app["url"])
    for schema in ("coreanimation-lifetime-interval", "time-info", "display-surface-swap"):
        checked(export + ["--xpath", job_table(run, schema, pid), "--output", tmp / (schema + ".xml")],
                f"Export {schema}", 120)
    instrumented = [t for t in run.findall("data/table") if t.get("schema") == "os-signpost"
                    and t.get("target-pid") == "SINGLE"
                    and t.get("dynamic-tracing-enabled-subsystems") == f'"{SUBSYSTEM}"']
    image_uuids = set()
    if len(instrumented) == 1:
        selector = ('/trace-toc/run[@number="1"]/data/table[@schema="os-signpost" and '
                    f'@target-pid="SINGLE" and @dynamic-tracing-enabled-subsystems=\'"{SUBSYSTEM}"\']')
        events = named_events(checked(export + ["--xpath", selector], "Export target markers", 120), pid, image_uuids)
        (tmp / "live-markers.json").write_text(json.dumps(events))
    from live_suggestions_score import score
    scored = score(tmp)
    return {"device": MODEL, "os": run.find("info/target/device").get("os-version"),
            "bundle": RETAIL, "version": app["version"], "build": app["bundleVersion"],
            "marker_image_uuids": sorted(image_uuids),
            "surface": "Suggestions", "mode": "installed Release, existing profile, ordinary networking",
            "conditions_at_drag_start": conditions, "utc": datetime.now(timezone.utc).isoformat(), "cadence": scored}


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


def main(argv=None):
    """Offline preflight by default; recording requires a held phone and explicit opt-in."""
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="command", required=True)
    for name in ("preflight", "open-tab", "record"):
        cmd = subs.add_parser(name)
        cmd.add_argument("--manifest", type=Path, required=True)
        cmd.add_argument("--device", required=name != "preflight")
        if name == "open-tab":
            cmd.add_argument("--open-existing-profile", action="store_true", required=True)
        if name == "record":
            cmd.add_argument("--observe-loaded-suggestions", action="store_true", required=True)
            cmd.add_argument("--output", type=Path, required=True, help="New private aggregate JSON file")
    args = parser.parse_args(argv)
    os.environ["DEVELOPER_DIR"] = DEVELOPER
    try:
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
        require(not args.output.exists() and args.output.parent.is_dir(), "Output must be a new file.")
        with tempfile.TemporaryDirectory(prefix="fst-suggestions-live-") as private:
            report = record(args.device, manifest, TEST_ID, Path(private))
        with args.output.open("x", opener=lambda path, flags: os.open(path, flags, 0o600)) as out:
            out.write(json.dumps(report, indent=2, allow_nan=False) + "\n")
        status = report["cadence"]["status"]
        print(f"Live Suggestions: {status}. Aggregate report: {args.output}")
        return {"pass": 0, "miss": 1, "inconclusive": 2}[status]
    except (OSError, ValueError, KeyError, ET.ParseError, subprocess.TimeoutExpired) as exc:
        print(f"Unscored: {exc if isinstance(exc, CaptureError) else type(exc).__name__}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
