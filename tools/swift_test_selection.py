#!/usr/bin/env python3
"""Run one named SwiftPM suite and reject an empty or skipped selection."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SUMMARY = re.compile(r"Test run with\s+(\d+)\s+tests?\s+in\s+\d+\s+suites?\s+(passed|failed)\b")
XCTEST = re.compile(r"Executed\s+(\d+)\s+tests?,\s+with\s+(\d+)\s+failures?\b")
SKIPPED = re.compile(r"\b(?:[1-9]\d*\s+skipped|(?:Test|Suite)\s+.+\bskipped\b|with\s+[1-9]\d*\s+skips?\b)", re.I)
TEST_FUNCTION = re.compile(r"@Test(?:\([^\n]*\))?\s*(?:(?:public|private|internal|static|nonisolated)\s+)*func\s+([A-Za-z_]\w*)")


def suite_source(root: Path, suite: str) -> Path:
    """Resolve a named Swift Testing suite or file of top-level tests."""
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*", suite):
        raise ValueError(f"invalid Swift suite name: {suite}")
    source = root / "apple" / "Tests" / "FestivalUITests" / f"{suite}.swift"
    if not source.is_file():
        raise ValueError(f"missing Swift suite: {source}")
    text = source.read_text(encoding="utf-8")
    if not re.search(r"@Test\b", text):
        raise ValueError(f"{source}: {suite} declares no @Test")
    if not re.search(rf"\b(?:struct|class|enum)\s+{re.escape(suite)}\b", text) and not TEST_FUNCTION.search(text):
        raise ValueError(f"{source}: does not declare {suite} or top-level @Test functions")
    return source


def suite_filter(root: Path, suite: str) -> str:
    """Use the suite type when present or exact top-level test names in its file."""
    text = suite_source(root, suite).read_text(encoding="utf-8")
    if re.search(rf"\b(?:struct|class|enum)\s+{re.escape(suite)}\b", text):
        return suite
    names = TEST_FUNCTION.findall(text)
    return "|".join(dict.fromkeys(names))


def selection_error(output: str) -> str | None:
    """Reject absent or skipped tests, preserving all native test failures."""
    if SKIPPED.search(output):
        return "the selected Swift tests skipped"
    if re.search(r"No matching test cases were run|No tests matched|No tests found|0 tests executed", output, re.I):
        return "the selected Swift tests ran zero tests"
    summaries = SUMMARY.findall(output)
    xctest = XCTEST.findall(output)
    if output.count("Test run started.") > len(summaries):
        return "Swift exited before completing the selected test run"
    if "recorded an issue" in output:
        return "the selected Swift tests recorded an issue"
    if not summaries and not xctest:
        return "Swift reported no test summary for the selected suite"
    # SwiftPM may start an empty XCTest runner before a nonempty Swift Testing selection.
    if any(int(count) == 0 for count, _ in (summaries or xctest)):
        return "the selected Swift tests ran zero tests"
    if any(state == "failed" for _, state in summaries) or any(int(failed) for _, failed in xctest):
        return "the selected Swift tests failed"
    return None


def main(argv: list[str] | None = None) -> int:
    """Run a named suite in a Swift package and preserve its output and exit code."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--suite", required=True)
    args, command = parser.parse_known_args(argv)
    if command[:1] == ["--"]:
        command = command[1:]
    if command and (command[0] != "--skip-build" or command[1:2] != ["--filter"] or command[2:] != [args.suite]):
        parser.error("only --skip-build --filter <suite> may follow --")
    try:
        selected = suite_filter(args.root, args.suite)
    except (OSError, ValueError) as error:
        print(f"Swift test selection: {error}", file=sys.stderr)
        return 1
    if command:
        command[-1] = selected
    process = subprocess.Popen(
        ["swift", "test", *(command or ["--filter", selected])],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    assert process.stdout is not None
    lines = []
    for line in process.stdout:
        print(line, end="", flush=True)
        lines.append(line)
    code = process.wait()
    error = selection_error("".join(lines))
    if error:
        print(f"Swift test selection: {error}", file=sys.stderr)
    return code or (1 if error else 0)


if __name__ == "__main__":
    raise SystemExit(main())
