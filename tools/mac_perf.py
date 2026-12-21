#!/usr/bin/env python3
"""Build, preflight and capture the isolated optimized native Mac scroll probe."""

from __future__ import annotations

import argparse
import ctypes
import ctypes.util
import ipaddress
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
import devcap  # noqa: E402
if __package__:
    from .mac_perf_score import EvidenceError, SURFACES, canonical, compare, grade, read_json, require  # noqa: E402
else:
    from mac_perf_score import EvidenceError, SURFACES, canonical, compare, grade, read_json, require  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
APPLE = ROOT / "apple"
DEVELOPER = "/Applications/Xcode.app/Contents/Developer"
DERIVED = APPLE / "DerivedData" / "mac-perf"
APP = DERIVED / "Build" / "Products" / "Release" / "FestivalDesktop.app"
SIGNPOST = "com.sfenton.festivalscoretracker.mac.perf"
FLAGS = [
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG FST_PERF_MAC_DRIVER",
    "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_IDENTITY=-", "CODE_SIGN_ENTITLEMENTS=",
    "CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO", "ENABLE_HARDENED_RUNTIME=NO",
]


def environment():
    """Pin Xcode for every child, without changing the global developer directory."""
    return dict(os.environ, DEVELOPER_DIR=DEVELOPER)


def run(argv, **kwargs):
    """Run a bounded local command and preserve its failure explicitly."""
    return subprocess.run(argv, env=environment(), check=True, **kwargs)


def fixture_origin(value):
    """Resolve an explicit numeric loopback HTTP origin with a port; never use a fallback."""
    try:
        parsed = urlsplit(value)
        address = ipaddress.ip_address(parsed.hostname or "")
        require(address.is_loopback and parsed.scheme == "http" and parsed.port is not None
                and 1 <= parsed.port <= 65535 and parsed.username is None and parsed.password is None
                and parsed.path in ("", "/") and parsed.query == "" and parsed.fragment == "", "invalid-fixture-origin")
    except ValueError as error:
        raise EvidenceError("invalid-fixture-origin") from error
    return value


def probe_environment(base, origin, root, page):
    """Isolate defaults/disk and retain only the exact explicit fixture origin."""
    env = dict(base)
    # A 25-row page in the default-height window hits the end before momentum finishes.
    paged = page in {"song-leaderboard", "song-band-leaderboard", "full-rankings",
                     "full-combo-rankings", "band-rankings", "player-bands"}
    for key in list(env):
        if key.startswith(("FST_", "SIMCTL_CHILD_FST_")):
            env.pop(key)
    env.update({
        "HOME": str(root), "CFFIXED_USER_HOME": str(root), "FST_MAC_PERF_ROOT": str(root),
        "FST_API_BASE_URL": fixture_origin(origin), "FST_MAC_PERF_PAGE": page,
        "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
        "FST_DEBUG_WINDOW_SIZE": "800x540" if paged else "1280x820",
        "FST_DEBUG_ANONYMOUS": "1", "FST_DEBUG_TAB": "songs" if page == "songs" else "",
    })
    if page in {"leaderboards", "suggestions", "rivals", "compete", "statistics", "shop", "settings"}:
        env["FST_DEBUG_TAB"] = page
    if page == "suggestions-filter":
        env["FST_DEBUG_TAB"] = "suggestions"
    if page in {"song-detail", "song-leaderboard", "song-band-leaderboard", "player-history", "song-paths"}:
        env["FST_DEBUG_SONG"] = "fixture-pulse"
    if page in {"full-rankings", "full-combo-rankings", "band-rankings"}:
        env["FST_DEBUG_ROUTE"] = {"full-rankings": "fullRankings:Solo_Guitar",
                                  "full-combo-rankings": "fullComboRankings:Solo_Guitar+Solo_Bass",
                                  "band-rankings": "bandRankings:Band_Duets",
                                  }[page]
    if page in {"all-rivals", "rival-detail", "rivalry"}:
        env["FST_DEBUG_ROUTE"] = {"all-rivals": "allRivals:song:Solo_Guitar",
                                  "rival-detail": "rivalDetail:fixture-player-1:song:Solo_Guitar",
                                  "rivalry": "rivalry:fixture-player-1:shared:song:Solo_Guitar"}[page]
    if page in {"songs-filter", "songs-sort", "suggestions-filter"} or page.startswith("songs-filter-sub:"):
        env["FST_DEBUG_SHEET"] = page
    if page in {"search", "global-search"}:
        env["FST_DEBUG_TAB"] = "search"
    if page == "notifications":
        env["FST_DEBUG_SHEET"] = "notifications"
    if (page in {"suggestions", "suggestions-filter", "rivals", "compete", "statistics", "player-profile", "notifications",
                 "player-history", "all-rivals", "rival-detail", "rivalry"}
            or page.startswith("songs-filter-sub:score") or page in {
                "songs-filter-sub:season", "songs-filter-sub:percentile", "songs-filter-sub:stars",
                "songs-filter-sub:intensity"}):
        env.pop("FST_DEBUG_ANONYMOUS", None)
        env["FST_DEBUG_PROFILE"] = "fixture-player-2:Fixture Player 2"
    if page == "player-bands":
        env.pop("FST_DEBUG_ANONYMOUS", None)
        env["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        env["FST_DEBUG_ROUTE"] = "playerBands:fixture-player-1"
    if page == "player-profile":
        env["FST_DEBUG_ROUTE"] = "player:fixture-player-2"
    return env


def build_command():
    """Return the Release-optimized, ad-hoc, isolated and non-distributable build command."""
    return ["xcodebuild", "-project", "FestivalNativeApple.xcodeproj", "-scheme", "FestivalDesktop",
            "-configuration", "Release", "-destination", "platform=macOS", "-derivedDataPath", str(DERIVED),
            "build", "-quiet", *FLAGS]


def command_text(argv):
    """Return shell-safe copyable output."""
    import shlex
    return shlex.join(argv)


def output(path, value):
    """Write a new, bounded evidence file without overwriting prior captures."""
    with path.open("x", encoding="utf-8") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")


def sysctl(name):
    """Read one machine identity field; an unavailable field is not guessed."""
    return subprocess.run(["sysctl", "-n", name], capture_output=True, text=True, check=True).stdout.strip()


def host():
    """Read model, physical memory and CPU; M5 or an unavailable field is never certified."""
    return {"model": sysctl("hw.model"), "memory_bytes": int(sysctl("hw.memsize")),
            "cpu": sysctl("machdep.cpu.brand_string")}


def display_snapshot():
    """Read fixed/VRR and external DisplayPort evidence without assuming a 120 Hz mode."""
    raw = run(["system_profiler", "SPDisplaysDataType", "-json"], capture_output=True, text=True, timeout=45).stdout
    data = json.loads(raw)
    displays = []
    for gpu in data.get("SPDisplaysDataType", []):
        for key, value in gpu.items():
            if key.startswith("spdisplays_") and isinstance(value, list):
                displays.extend(value)
            elif key == "spdisplays_ndrvs" and isinstance(value, dict):
                displays.append(value)
    selected = []
    for item in displays:
        if not isinstance(item, dict):
            continue
        name = item.get("_name", "")
        connection = item.get("spdisplays_connection_type") or item.get("_spdisplays_connection_type") or ""
        display_type = item.get("spdisplays_display_type") or ""
        builtin = (item.get("spdisplays_builtin") in ("spdisplays_yes", True)
                   or "internal" in str(connection).lower() or "built-in" in str(display_type).lower())
        if builtin:
            continue
        info = str(connection)
        if "displayport" in info.lower().replace("_", "").replace("-", ""):
            info = "DisplayPort"
        resolution = item.get("_spdisplays_resolution") or item.get("spdisplays_resolution") or ""
        if isinstance(resolution, dict):
            resolution = str(resolution)
        mode = item.get("spdisplays_refresh_rate") or item.get("_spdisplays_refresh_rate") or ""
        vrr = next((item[key] for key in ("spdisplays_vrr", "_spdisplays_vrr", "spdisplays_variable_refresh_rate")
                    if key in item), None)
        if isinstance(vrr, str):
            vrr = vrr.lower() not in {"no", "off", "disabled", "false", "spdisplays_no"}
        fixed = vrr is False and (mode != "" or "hz" in str(resolution).lower())
        selected.append({"name": name, "connection": info, "refresh_hz": parse_refresh(mode, resolution),
                        "fixed": fixed, "vrr": vrr, "external": True})
    return selected


def parse_refresh(mode, resolution):
    """Read explicit 120 Hz evidence; never infer it from a resolution alone."""
    import re
    raw = str(mode)
    if not raw:
        raw = str(resolution)
    match = re.search(r"(?<!\d)(\d+(?:\.\d+)?)\s*(?:Hz|hz)", raw)
    return float(match.group(1)) if match else None


def current_display():
    """Use CoreGraphics to verify the main display's actual refresh, separately from profiler claims."""
    library = ctypes.CDLL(ctypes.util.find_library("CoreGraphics"))
    library.CGMainDisplayID.restype = ctypes.c_uint32
    library.CGDisplayCopyDisplayMode.argtypes = [ctypes.c_uint32]
    library.CGDisplayCopyDisplayMode.restype = ctypes.c_void_p
    library.CGDisplayModeGetRefreshRate.argtypes = [ctypes.c_void_p]
    library.CGDisplayModeGetRefreshRate.restype = ctypes.c_double
    library.CGDisplayModeRelease.argtypes = [ctypes.c_void_p]
    library.CGDisplayIsBuiltin.argtypes = [ctypes.c_uint32]
    library.CGDisplayIsBuiltin.restype = ctypes.c_int
    identifier = library.CGMainDisplayID()
    mode = library.CGDisplayCopyDisplayMode(identifier)
    if not mode:
        return {"id": identifier, "refresh_hz": None, "external": False}
    try:
        return {"id": identifier, "refresh_hz": library.CGDisplayModeGetRefreshRate(mode),
                "external": not bool(library.CGDisplayIsBuiltin(identifier))}
    finally:
        library.CGDisplayModeRelease(mode)


def pressure():
    """Read system pressure and swap usage as diagnostic and rejection inputs."""
    swap = subprocess.run(["sysctl", "-n", "vm.swapusage"], capture_output=True, text=True, check=True).stdout
    import re
    amount = re.search(r"used\s*=\s*([\d.]+)([KMG])", swap)
    result = subprocess.run(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"],
                            capture_output=True, text=True, check=False)
    level = int(result.stdout.strip()) if result.returncode == 0 and result.stdout.strip().isdecimal() else None
    return {"pressure": level, "swap": float(amount.group(1)) * {"K": 1024, "M": 1024 ** 2, "G": 1024 ** 3}[amount.group(2)]
            if amount else None}


def qualifies(machine, current, profiler, memory):
    """Report whether this physical host/display/pressure can qualify without a capture."""
    external = [item for item in profiler if item["connection"] == "DisplayPort"]
    return (machine.get("model") == "Macmini9,1" and machine.get("memory_bytes") == 8 * 1024 ** 3
            and machine.get("cpu") == "Apple M1" and current.get("external") is True
            and current.get("refresh_hz") == 120 and len(external) == len(profiler) == 1
            and external[0].get("refresh_hz") == 120 and external[0].get("fixed") is True
            and external[0].get("vrr") is False and memory.get("pressure") == 1
            and memory.get("swap") == 0)


def metadata(pid, page, origin, smoke, ready=None):
    """Capture target, physical host, display and resource evidence without inventing values."""
    current = current_display()
    profiler = display_snapshot()
    external = [item for item in profiler if item["connection"] == "DisplayPort"]
    display = external[0] if len(external) == len(profiler) == 1 else {"connection": None, "fixed": False, "vrr": None}
    display = dict(display, refresh_hz=current["refresh_hz"], external=current["external"],
                   fixed=display["fixed"] and display.get("refresh_hz") == current["refresh_hz"])
    memory = pressure()
    low = (ready or {}).get("low_power")
    state = (ready or {}).get("thermal")
    return {"version": 1, "pid": pid, "page": canonical(page), "requested_page": page, "host": host(), "display": display,
            "mode": "smoke" if smoke else "probe", "driver": (ready or {}).get("driver"), "thermal": state, "low_power": low,
            "identifier": (ready or {}).get("identifier"),
            "viewport": (ready or {}).get("viewport"),
            "pressure": memory["pressure"], "swap_before": memory["swap"],
            "occluded": False, "fixture": bool(origin), "origin": origin, "nonfixture_network": False,
            "executable": str(APP / "Contents" / "MacOS" / "FestivalDesktop"),
            "build": {"configuration": "Release", "optimized": True, "probe": True}}


def wait_for(path, process, seconds):
    """Wait on an explicit driver file; fail when its own process exits."""
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if path.is_file():
            return read_json(path)
        if process.poll() is not None:
            raise EvidenceError("driver-exited-before-readiness")
        time.sleep(0.05)
    raise EvidenceError("driver-readiness-timeout")


def toc_process(toc, pid):
    """Verify exactly one target process from the recorder's own target attribution."""
    root = ET.fromstring(toc)
    runs = root.findall("./run")
    require(len(runs) == 1 and runs[0].get("number") == "1", "ambiguous-trace-run")
    targets = runs[0].findall("info/target/process")
    require(len(targets) == 1 and targets[0].get("pid") == str(pid), "wrong-target-pid")
    return runs[0]


def table_selector(run, schema, pid):
    """Select one unambiguous target lifetime table or a single auxiliary table."""
    tables = [table for table in run.findall("data/table") if table.get("schema") == schema
              and table.get("target-pid") in (None, "SINGLE", str(pid))]
    if schema == "os-signpost":
        tables = [table for table in tables if SIGNPOST in table.get("dynamic-tracing-enabled-subsystems", "")]
    require(len(tables) == 1, "missing-or-ambiguous-" + schema)
    target = tables[0].get("target-pid")
    if schema == "coreanimation-lifetime-interval":
        require(target is not None, "frame-lifetimes-not-target-scoped")
    scope = f' and @target-pid="{target}"' if target is not None else ""
    if schema == "os-signpost":
        scope += " and @dynamic-tracing-enabled-subsystems"
    return f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"{scope}]'


def capture(args):
    """Launch only our process, start a real recorder and retain all offline evidence."""
    require(canonical(args.page) in SURFACES, "unknown-surface")
    origin = fixture_origin(args.origin)
    require(not args.render_only or (args.smoke and not args.trackpad), "render-only-requires-wheel-smoke")
    trackpad = args.trackpad or not args.smoke
    executable = APP / "Contents" / "MacOS" / "FestivalDesktop"
    require(executable.is_file(), "build-mac-probe-first")
    if not args.smoke:
        require(qualifies(host(), current_display(), display_snapshot(), pressure()), "host-not-qualified")
    require(not args.out.exists(), "output-already-exists")
    args.out.mkdir(parents=True)
    root = Path(tempfile.mkdtemp(prefix="fst-mac-perf-"))
    env = probe_environment(environment(), origin, root, args.page)
    if args.render_only:
        env["FST_MAC_PERF_RENDER_ONLY"] = "1"
    if trackpad:
        env["FST_MAC_PERF_TRACKPAD"] = "1"
    started = time.monotonic()
    with (args.out / "launch.log").open("wb") as log:
        process = subprocess.Popen([str(executable), "-ApplePersistenceIgnoreState", "YES"],
                                   env=env, stdout=log, stderr=subprocess.STDOUT)
    recorder = None
    try:
        ready = wait_for(root / "ready.json", process, 35)
        require(ready["pid"] == process.pid and ready["page"] == canonical(args.page), "wrong-driver-pid")
        expected = "appkit-trackpad-v1" if trackpad else "appkit-clip-v1" if args.render_only else "appkit-wheel-v1"
        require(ready.get("driver") == expected, "wrong-driver")
        ready_ms = (time.monotonic() - started) * 1000
        details = metadata(process.pid, args.page, origin, args.smoke, ready)
        details["ready_ms"] = ready_ms
        output(args.out / "capture-metadata.json", details)
        trace = args.out / "frames.trace"
        options = args.out / "recording-options.json"
        output(options, {"os_signpost": {"dynamicTracingEnabledSubsystems": [SIGNPOST],
                                         "recordAllProcessesInSingleProcessMode": False}})
        command = ["xcrun", "xctrace", "record", "--attach", str(process.pid), "--no-prompt",
                   "--time-limit", "60s" if trackpad else "20s", "--output", str(trace), "--instrument", "Frame Lifetimes",
                   "--instrument", "os_signpost", "--recording-options", str(options)]
        with (args.out / "instruments.log").open("wb") as stream:
            recorder = subprocess.Popen(command, env=environment(), stdout=stream, stderr=subprocess.STDOUT)
            for _ in range(100):
                if recorder.poll() is not None:
                    raise EvidenceError("recorder-failed")
                if "ctrl-c to stop" in (args.out / "instruments.log").read_text(errors="replace").lower():
                    break
                time.sleep(0.1)
            else:
                raise EvidenceError("recorder-not-attached")
            (root / "start").touch()
            if trackpad:
                print("On the probe's list, scroll down then up three times. Lift and let momentum end "
                      "after each stroke. Avoid the edges. Recording for 60 seconds.", flush=True)
            receipt = wait_for(root / "receipt.json", process, 65 if trackpad else 25)
            output(args.out / "receipt.json", receipt)
            require(not receipt.get("error"), "driver-" + str(receipt.get("error")))
            postflight = pressure()
            usage = run(["ps", "-p", str(process.pid), "-o", "rss=,%cpu="], capture_output=True, text=True)
            rss, cpu = usage.stdout.split()
            output(args.out / "diagnostics.json", {"ready_ms": ready_ms, "rss_kib": int(rss), "cpu_percent": float(cpu)})
            # Frame Lifetimes can take longer to finalize than to record on a busy host.
            recorder.wait(timeout=120)
            require(recorder.returncode == 0, "recorder-failed")
        export = ["xcrun", "xctrace", "export", "--input", str(trace)]
        toc = run([*export, "--toc"], capture_output=True, timeout=60).stdout
        (args.out / "trace-toc.xml").write_bytes(toc)
        trace_run = toc_process(toc, process.pid)
        for schema in ("coreanimation-lifetime-interval", "time-info", "os-signpost"):
            selector = table_selector(trace_run, schema, process.pid)
            raw = run([*export, "--xpath", selector], capture_output=True, timeout=120).stdout
            (args.out / (schema + ".xml")).write_bytes(raw)
        final = read_json(args.out / "capture-metadata.json")
        final.update(pressure_after=postflight["pressure"], swap_after=postflight["swap"])
        (args.out / "capture-metadata.json").write_text(json.dumps(final, indent=2) + "\n")
        code, result = grade(args.out)
        print(json.dumps(result, indent=2, sort_keys=True))
        return code
    finally:
        if recorder is not None and recorder.poll() is None:
            recorder.send_signal(signal.SIGINT)
            try:
                recorder.wait(timeout=15)
            except subprocess.TimeoutExpired:
                recorder.kill()
                recorder.wait()
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
        shutil.rmtree(root)


def main(argv=None):
    """Run build/preflight/capture/rescore/compare without a live fallback."""
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    build = commands.add_parser("build")
    build.add_argument("--dry-run", action="store_true")
    commands.add_parser("preflight")
    record = commands.add_parser("capture")
    record.add_argument("--page", required=True)
    record.add_argument("--origin", required=True)
    record.add_argument("--out", required=True, type=Path)
    record.add_argument("--smoke", action="store_true")
    record.add_argument("--trackpad", action="store_true", help="record real trackpad gestures (default outside smoke)")
    record.add_argument("--render-only", action="store_true", help="clip-view diagnostic (requires --smoke)")
    rescore = commands.add_parser("rescore")
    rescore.add_argument("directory", type=Path)
    ab = commands.add_parser("compare")
    ab.add_argument("baseline", type=Path)
    ab.add_argument("candidate", type=Path)
    args = parser.parse_args(argv)
    try:
        if args.command == "build":
            if args.dry_run:
                print(command_text(build_command()))
                return 0
            with devcap.hold(pools=["build"], purpose="FST Mac perf probe", hold_seconds=None, wait_seconds=float("inf")):
                run(["xcodegen", "generate", "-q"], cwd=APPLE)
                return run(build_command(), cwd=APPLE).returncode
        if args.command == "preflight":
            machine, current, profiler, memory = host(), current_display(), display_snapshot(), pressure()
            qualified = qualifies(machine, current, profiler, memory)
            print(json.dumps({"host": machine, "display": current, "profiler": profiler, "memory": memory,
                              "qualified": qualified}, indent=2))
            return 0 if qualified else 2
        if args.command == "capture":
            return capture(args)
        if args.command == "rescore":
            code, result = grade(args.directory)
        else:
            code, result = compare(args.baseline, args.candidate)
        print(json.dumps(result, indent=2, sort_keys=True))
        return code
    except (EvidenceError, OSError, subprocess.SubprocessError, ET.ParseError) as error:
        print(json.dumps({"status": "inconclusive", "reason": str(error) if isinstance(error, EvidenceError) else type(error).__name__}))
        return 2


if __name__ == "__main__":
    sys.exit(main())
