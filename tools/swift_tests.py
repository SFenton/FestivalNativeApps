#!/usr/bin/env python3
"""Run the macOS Swift tests and trust the summary, not the exit code.

A test that stops the main run loop ends its whole process with status 0: every test still to run
is dropped and `swift test` reports success. A bundle therefore counts as finished only when it
prints its "Test run with N tests" line. The hosted UI tests share one main thread, so they also
run at a capped width; uncapped, about 2,000 start at once and time-based checks slip by seconds.

    python3 tools/swift_tests.py [any `swift test` option]
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

APPLE = Path(__file__).resolve().parent.parent / "apple"
WIDTH = 8
STARTED = re.compile(r"\bTest run started\.")
FINISHED = re.compile(r"\bTest run with \d+ tests?\b")


def command(extra: list[str]) -> list[str]:
    """Return the `swift test` command.

    Args:
        extra: Options passed through to `swift test`.
    """
    return ["swift", "test", "--parallel", "--experimental-maximum-parallelization-width", str(WIDTH), *extra]


def problem(lines: list[str]) -> str | None:
    """Return why the output is not a complete run, or None when every bundle finished.

    Args:
        lines: The run's output lines.
    """
    started = sum(1 for line in lines if STARTED.search(line))
    finished = sum(1 for line in lines if FINISHED.search(line))
    if started == 0:
        return "no test bundle started"
    if finished < started:
        return f"{started - finished} of {started} test bundles ended without a summary; the tests left in them never ran"
    return None


def main(argv: list[str]) -> int:
    """Run the tests, echo their output and return the exit status."""
    env = dict(os.environ)
    process = subprocess.Popen(command(argv), cwd=APPLE, env=env, text=True, errors="replace",
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    marks: list[str] = []
    assert process.stdout is not None
    for line in process.stdout:
        sys.stdout.write(line)
        if STARTED.search(line) or FINISHED.search(line):
            marks.append(line)
    status = process.wait()
    sys.stdout.flush()
    if reason := problem(marks):
        print(f"swift_tests: incomplete run: {reason}", file=sys.stderr)
        return status or 1
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
