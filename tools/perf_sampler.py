#!/usr/bin/env python3
"""Samples the host while a simulator runs a scroll cost surface (`tools/uikit_perf.py`).

Each tick writes one TSV line: wall time, the Mac GPU's Device / Renderer / Tiler utilisation (IOAccelerator
PerformanceStatistics: the simulator renders with the Mac's GPU, so this is the only GPU signal a simulator has), the
cumulative CPU seconds of that simulator's render server (`backboardd`, the process that composites the app's layer
tree) and of the app's process (by bundle executable name), the app's resident memory, and the cumulative GPU seconds of
that simulator's own render processes (`SimRenderServer` and `SimMetalHost`; the Mac keeps a GPU-time total per process,
so this one is not disturbed by other apps drawing on the Mac).

    perf_sampler.py --udid UDID --executable FestivalMobile --out FILE [--interval 0.25]

Runs until killed (SIGTERM).
"""
from __future__ import annotations

import argparse
import re
import signal
import subprocess
import sys
import time

GPU_KEYS = ("Device Utilization %", "Renderer Utilization %", "Tiler Utilization %")


def gpu_values(text: str) -> list:
    """Device / Renderer / Tiler utilisation (-1 where absent) from ``ioreg`` IOAccelerator output.

    Args:
        text: ``ioreg -r -d 1 -w 0 -c IOAccelerator`` output.

    Returns:
        Three integers in ``GPU_KEYS`` order.
    """
    values = []
    for key in GPU_KEYS:
        match = re.search(r'"%s"=(\d+)' % re.escape(key), text)
        values.append(int(match.group(1)) if match else -1)
    return values


def gpu() -> list:
    out = subprocess.run(["ioreg", "-r", "-d", "1", "-w", "0", "-c", "IOAccelerator"], capture_output=True, text=True).stdout
    return gpu_values(out)


def find_rows(rows: list, udid: str, executable: str):
    """Pick the simulator's render server and the app's process out of ``ps`` rows.

    Args:
        rows: ``(pid, ppid, cpu_time, rss_kb, command)`` tuples from ``processes()``.
        udid: Simulator UDID (its ``launchd_sim`` parents the render server; the app path contains it).
        executable: The app's executable name.

    Returns:
        ``(backboardd_row, app_row)``, each None when not running.
    """
    launchd = [pid for pid, _, _, _, cmd in rows if "launchd_sim" in cmd and udid in cmd]
    backboard = next((r for r in rows if r[1] in launchd and r[4].endswith("/backboardd")), None)
    suffix = "/%s.app/%s" % (executable, executable)
    app = next((r for r in rows if suffix in r[4] and udid in r[4]), None)
    return backboard, app


#: Host processes that draw one simulator's screen with the Mac's GPU.
SIM_RENDER_NAMES = ("/SimRenderServer", "/SimMetalHost")


def elapsed_seconds(text: str) -> float:
    """Seconds of a ``ps`` ``etime`` value (``[[dd-]hh:]mm:ss``)."""
    days, _, rest = text.rpartition("-")
    return (int(days) if days else 0) * 86400 + seconds(rest)


def sim_render_pids(rows: list, udid: str, slack: float = 3.0) -> list:
    """The host render processes of one simulator.

    CoreSimulator starts a simulator's ``SimRenderServer`` and ``SimMetalHost`` processes in the same second as its
    ``launchd_sim``, so they are matched by age; nothing in their command line names the simulator.

    Args:
        rows: ``(pid, etime, command)`` tuples from ``process_ages()``.
        udid: Simulator UDID.
        slack: Largest age difference from the simulator's ``launchd_sim``, in seconds.

    Returns:
        Process ids, empty when the simulator is not booted.
    """
    launchd = next(((pid, age) for pid, age, cmd in rows if "launchd_sim" in cmd and udid in cmd), None)
    if launchd is None:
        return []
    return sorted(pid for pid, age, cmd in rows
                  if cmd.endswith(SIM_RENDER_NAMES) and abs(elapsed_seconds(age) - elapsed_seconds(launchd[1])) <= slack)


def process_ages() -> list:
    out = subprocess.run(["ps", "-axo", "pid=,etime=,command="], capture_output=True, text=True).stdout
    rows = []
    for line in out.splitlines():
        parts = line.split(None, 2)
        if len(parts) == 3:
            rows.append((int(parts[0]), parts[1], parts[2]))
    return rows


def gpu_seconds(text: str, pids: list):
    """Cumulative GPU seconds of some processes.

    Args:
        text: ``ioreg -r -w 0 -c AGXDeviceUserClient`` output: one entry per GPU client, with its creator
            (``"pid 123, Name"``) and ``accumulatedGPUTime`` in nanoseconds per API it uses.
        pids: Process ids to add up.

    Returns:
        Seconds, or None when none of the processes has a GPU client.
    """
    total, found = 0, False
    for entry in text.split("+-o ")[1:]:
        creator = re.search(r'"IOUserClientCreator" = "pid (\d+),', entry)
        if creator is None or int(creator.group(1)) not in pids:
            continue
        found = True
        total += sum(int(value) for value in re.findall(r'"accumulatedGPUTime"=(\d+)', entry))
    return total / 1e9 if found else None


def sim_gpu(pids: list):
    if not pids:
        return None
    out = subprocess.run(["ioreg", "-r", "-w", "0", "-c", "AGXDeviceUserClient"], capture_output=True, text=True).stdout
    return gpu_seconds(out, pids)


def processes() -> list:
    out = subprocess.run(["ps", "-axo", "pid=,ppid=,time=,rss=,command="], capture_output=True, text=True).stdout
    rows = []
    for line in out.splitlines():
        parts = line.split(None, 4)
        if len(parts) == 5:
            rows.append((int(parts[0]), int(parts[1]), parts[2], int(parts[3]), parts[4]))
    return rows


def seconds(text: str) -> float:
    total = 0.0
    for part in text.split(":"):
        total = total * 60 + float(part)
    return total


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--udid", required=True)
    parser.add_argument("--executable", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--interval", type=float, default=0.25)
    args = parser.parse_args()
    running = True

    def stop(*_):
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    with open(args.out, "w") as handle:
        handle.write("t\tgpu_device\tgpu_renderer\tgpu_tiler\tbackboardd_cpu_s\tapp_cpu_s\tapp_rss_mb\tsim_gpu_s\n")
        render_pids: list = []
        while running:
            rows = processes()
            backboard, app = find_rows(rows, args.udid, args.executable)
            g = gpu()
            if not render_pids:
                render_pids = sim_render_pids(process_ages(), args.udid)
            now = time.time()
            sim = sim_gpu(render_pids)
            handle.write("%.3f\t%d\t%d\t%d\t%s\t%s\t%s\t%s\n" % (
                now, g[0], g[1], g[2],
                "%.2f" % seconds(backboard[2]) if backboard else "",
                "%.2f" % seconds(app[2]) if app else "",
                "%.1f" % (app[3] / 1024) if app else "",
                "%.4f" % sim if sim is not None else ""))
            handle.flush()
            time.sleep(args.interval)
    return 0


if __name__ == "__main__":
    sys.exit(main())
