#!/usr/bin/env python3
"""Deterministic, snapshot-first PR monitoring and tree-bound remediation."""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))
from tools import pr_code, tandem_signoff

# region Configuration

SCHEMA = "fst.pr-monitor/v1"
LEDGER_SCHEMA = "fst.pr-monitor-ledger/v1"
DEFAULT_MAX_FIX_CYCLES = 4
DEFAULT_MAX_SAME_FAILURE = 2
DEFAULT_MAX_VALIDATION_ATTEMPTS = 3
DEFAULT_MAX_RERUNS_PER_KEY_PER_HEAD = 1
DEFAULT_MAX_RERUNS_TOTAL = 2
DEFAULT_MAX_TOTAL_WAKES = 25
MAX_EVIDENCE_CHARS = 300
MAX_EXCERPT_LINES = 20
MAX_EXCERPT_BYTES = 4096
PASS_CONCLUSIONS = {"SUCCESS", "NEUTRAL", "SKIPPED"}
TRANSIENT_CONCLUSIONS = {"CANCELLED", "TIMED_OUT", "STARTUP_FAILURE", "STALE"}
PENDING_STATUSES = {"QUEUED", "IN_PROGRESS", "PENDING", "WAITING", "REQUESTED", "EXPECTED"}
SUMMARY_COUNTS = ("failing", "failed", "pending", "queued", "passing", "passed")
CONNECTION_KEYS = ("nodes", "edges", "items")
INFORMATIONAL_AUTHORS = {
    "github-actions[bot]", "codecov[bot]", "vercel[bot]", "netlify[bot]", "dependabot[bot]",
}
TRANSIENT_PATTERNS = [
    r"The runner has received a shutdown signal", r"lost communication with the server",
    r"hosted runner encountered an error", r"No space left on device",
    r"Unable to reserve cache|Cache service responded with 5\d\d",
    r"\b(?:ECONNRESET|ETIMEDOUT|ECONNREFUSED|EAI_AGAIN)\b|Connection reset by peer|Could not resolve host|RPC failed; curl \d+",
    r"HTTP/?\s*(?:1\.[01]|2)?\s*50[234]\b|502 Bad Gateway|503 Service Unavailable|504 Gateway Timeout",
    r"API rate limit exceeded|curl: \((?:28|56)\)|Failed to download resource",
    r"Unable to boot .* Simulator|CoreSimulatorService connection (?:became invalid|interrupted)",
]
DETERMINISTIC_PATTERNS = [
    r"\.(?:swift|kt|kts|cs|py|ts|tsx|js|c|cc|cpp|h|m|mm):\d+(?::\d+)?:\s*error:",
    r"xcodebuild:\s*error:|swiftc:\s*error:|Compilation failed|\berror\s+CS\d{4}:|^e:\s+file://",
    r"Test Case '.*' failed|Test Suite '.*' failed|\bXCTAssert\w*\s+failed\b|\bAssertionError\b|Traceback \(most recent call last\)|FAILED \((?:failures|errors)=|with [1-9]\d* failures?|^\s*FAIL:\s+",
    r"\b(?:SyntaxError|TypeError|NameError|ImportError|ModuleNotFoundError)\b",
    r"check_docs:\s+\d+\s+files,\s+[1-9]\d*\s+errors|pattern_guard:\s+[1-9]\d*\s+error\(s\)|has no Release-Note trailer|^(?:ERROR|FAIL|VIOLATION)\b.*(?:check_docs|pattern_guard|verify_product|release-notes|versioning)|check_docs\.py.*(?:error|failed)|pattern_guard.*(?:violation|failed)|release-notes-(?:missing|invalid)|missing release note",
]
TRANSIENT_RE = [re.compile(value, re.I) for value in TRANSIENT_PATTERNS]
DETERMINISTIC_RE = [re.compile(value, re.I) for value in DETERMINISTIC_PATTERNS]
WARNING_RE = re.compile(r"^(?:.*:\d+(?::\d+)?:\s*)?warning:|\bwarning\s+CS\d{4}:|^##\[warning\]", re.I)
PREFIX_RE = re.compile(r"^(?:(?:[^\t\n]+\t){1,2})?\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z\s+")
HEADER_RE = re.compile(r"^(?:##\[group\]|##\[endgroup\]|Run\s+|shell:\s+|env:$)")
EXIT_RE = re.compile(r"^(?:##\[error\]|Error:\s*)Process completed with exit code \d+\.?$")
ACK_RE = re.compile(r"^(?:lgtm|looks good|thanks|thank you|\+1|ship it|[👍🚀✅]+)[.! ]*$", re.I)
RUN_RE = re.compile(r"/actions/runs/(\d+)(?:/job/(\d+))?")
PR_RE = re.compile(r"^https?://github\.com/([^/]+)/([^/]+)/pull/(\d+)/?$", re.I)
BUDGETS = {
    "maxFixCycles": DEFAULT_MAX_FIX_CYCLES, "maxSameFailure": DEFAULT_MAX_SAME_FAILURE,
    "maxValidationAttempts": DEFAULT_MAX_VALIDATION_ATTEMPTS,
    "maxRerunsPerKeyPerHead": DEFAULT_MAX_RERUNS_PER_KEY_PER_HEAD,
    "maxRerunsTotal": DEFAULT_MAX_RERUNS_TOTAL, "maxTotalWakes": DEFAULT_MAX_TOTAL_WAKES,
}
EXIT = {
    "terminal": 0, "handback_clean": 0, "terminate_merged": 0, "terminate_closed": 0,
    "commit_and_push": 0, "ready_to_push": 0, "escalate": 4, "delegate_fix": 10,
    "inspect_logs": 11, "rerun_checks": 12, "bounce_to_fixer": 13, "revalidate": 14,
    "classify_comments": 15, "watch": 20, "wait": 21,
}
PHASES = {"pre_watch", "watching", "fixing", "pushing"}

# endregion


# region Decision precedence and commands


def _read_snapshot(args: argparse.Namespace, repo: str, number: int) -> Dict[str, Any]:
    """Read one snapshot or explicitly fetch all GitHub review threads and comments."""
    if args.fetch_gh:
        if not shutil.which("gh"):
            raise MonitorError(2, "gh-missing", "gh is unavailable")
        owner, name = repo.split("/", 1)
        query = ("query($owner: String!, $name: String!, $number: Int!, $cursor: String) { "
                 "repository(owner: $owner, name: $name) { pullRequest(number: $number) { "
                 "reviewThreads(first: 100, after: $cursor) { pageInfo { hasNextPage endCursor } "
                 "nodes { id isResolved isOutdated comments(first: 100) { pageInfo { hasNextPage endCursor } "
                 "nodes { id databaseId body createdAt author { login } } } } } } } }")
        comment_query = ("query($id: ID!, $cursor: String) { node(id: $id) { ... on PullRequestReviewThread { "
                         "comments(first: 100, after: $cursor) { pageInfo { hasNextPage endCursor } "
                         "nodes { id databaseId body createdAt author { login } } } } } }")
        try:
            result = _run(["gh", "pr", "view", str(number), "--repo", repo, "--json",
                           "state,headRefOid,mergeable,mergeStateStatus,statusCheckRollup,reviews,comments"])
            if result.returncode:
                raise MonitorError(5, "github-read-failed", (result.stderr or result.stdout or "").strip())
            snapshot = json.loads(result.stdout)
            if not isinstance(snapshot, dict):
                raise ValueError("expected a PR JSON object")
            threads = []
            cursor = None
            for page in range(1, 51):
                flags = ["-f", "owner=" + owner, "-f", "name=" + name, "-F", "number=" + str(number)]
                if cursor is not None:
                    flags += ["-f", "cursor=" + cursor]
                response = _graphql(query, flags)
                connection = response["data"]["repository"]["pullRequest"]["reviewThreads"]
                if not isinstance(connection, dict) or not isinstance(connection.get("nodes"), list):
                    raise ValueError("expected reviewThreads nodes to be a list")
                threads.extend(connection["nodes"])
                cursor = _next_cursor(connection, "reviewThreads", page)
                if cursor is None:
                    break
            for raw in threads:
                if not isinstance(raw, dict):
                    raise ValueError("expected a review thread object")
                thread = raw.get("node", raw)
                if not isinstance(thread, dict):
                    raise ValueError("expected a review thread object")
                comments = thread.get("comments")
                if not isinstance(comments, dict):
                    raise ValueError("expected review thread comments object")
                if not isinstance(comments.get("nodes"), list):
                    raise ValueError("expected review thread comments nodes to be a list")
                cursor = _next_cursor(comments, "thread comments", 1)
                if cursor is None:
                    continue
                identifier = thread.get("id")
                if not isinstance(identifier, str) or not identifier.strip():
                    raise ValueError("missing review thread id for comments pagination")
                for page in range(2, 52):
                    response = _graphql(comment_query, ["-f", "id=" + identifier, "-f", "cursor=" + cursor])
                    connection = response["data"]["node"]["comments"]
                    if not isinstance(connection, dict) or not isinstance(connection.get("nodes"), list):
                        raise ValueError("expected review thread comments nodes to be a list")
                    comments["nodes"].extend(connection["nodes"])
                    cursor = _next_cursor(connection, "thread comments", page)
                    if cursor is None:
                        break
                comments["pageInfo"] = {"hasNextPage": False, "endCursor": None}
            snapshot["reviewThreads"] = {"nodes": threads, "pageInfo": {"hasNextPage": False, "endCursor": None}}
        except (KeyError, TypeError, ValueError) as error:
            raise MonitorError(5, "github-read-failed", str(error))
    else:
        try:
            if args.snapshot == "-":
                snapshot = json.load(sys.stdin)
            else:
                with Path(args.snapshot).expanduser().open(encoding="utf-8") as stream:
                    snapshot = json.load(stream)
        except (OSError, ValueError, UnicodeError) as error:
            raise MonitorError(2, "invalid-snapshot", str(error))
    if not isinstance(snapshot, dict):
        raise MonitorError(2, "invalid-snapshot", "expected a JSON object")
    return snapshot


def _graphql(query: str, flags: List[str]) -> Dict[str, Any]:
    """Run one explicitly requested GraphQL read and reject errors."""
    result = _run(["gh", "api", "graphql", "-f", "query=" + query] + flags)
    if result.returncode:
        raise MonitorError(5, "github-read-failed", (result.stderr or result.stdout or "").strip())
    response = json.loads(result.stdout)
    if not isinstance(response, dict) or response.get("errors"):
        raise ValueError("expected a GraphQL response")
    return response


def _next_cursor(connection: Dict[str, Any], label: str, page: int) -> Optional[str]:
    """Return a validated next cursor or fail closed at a page boundary."""
    page_info = connection.get("pageInfo")
    if not isinstance(page_info, dict) or not isinstance(page_info.get("hasNextPage"), bool):
        raise ValueError("missing " + label + " pageInfo")
    if page_info["hasNextPage"] is not True:
        return None
    cursor = page_info.get("endCursor")
    if not isinstance(cursor, str) or not cursor.strip():
        raise ValueError("missing " + label + " endCursor")
    if page >= 50:
        raise ValueError(label + " pagination exceeded 50 pages")
    return cursor


def _public_check(check: Dict[str, Any]) -> Dict[str, Any]:
    """Expose stable check metadata without leaking sort bookkeeping."""
    data = {key: value for key, value in check.items() if key not in {"numericId", "index", "required", "isRequired", "unnamed", "synthetic"}}
    if check["runId"]:
        data["logCommand"] = ["gh", "run", "view", check["runId"], "--log-failed"]
    return data


def _batch(items: List[str]) -> str:
    """Hash sorted item signatures for a deterministic batch."""
    return "batch:" + _sha(",".join(sorted(items)), 12)


def _fix_cap(ledger: Dict[str, Any], items: List[str]) -> Optional[str]:
    """Return the first exhausted fix budget."""
    if ledger["counters"]["fixCycles"] >= ledger["budgets"]["maxFixCycles"]:
        return "fix-cycle-cap-exceeded"
    if any(ledger["failureCounts"].get(item, 0) >= ledger["budgets"]["maxSameFailure"] for item in items):
        return "repeated-failure-signature"
    return None


def _triage(ledger: Dict[str, Any], raw: Dict[str, Any], args: argparse.Namespace) -> Tuple[Dict[str, Any], int]:
    """Apply the strict first-match decision precedence."""
    if ledger["phase"] == "terminal":
        return _result(ledger, "terminal", reason=ledger.get("terminalReason"))
    snapshot = _normalize(raw, ledger, getattr(args, "expect_any_check", None))
    stale = snapshot["headSha"] != ledger["expectedHead"] and snapshot["headSha"] in ledger["pushedHeads"]
    if args.command == "triage" and (snapshot["state"] in {"MERGED", "CLOSED"} or ledger["phase"] in {"fixing", "pushing"} or stale):
        _classify_checks(snapshot, ledger, {}, set())
        _remember_snapshot(ledger, snapshot, args)
    if snapshot["state"] in {"MERGED", "CLOSED"}:
        action = "terminate_" + snapshot["state"].lower()
        return _result(ledger, action, shouldUnwatch=ledger["watching"], headSha=snapshot["headSha"])
    if ledger["phase"] in {"fixing", "pushing"}:
        return _result(ledger, "wait", reason="busy", headSha=snapshot["headSha"])
    if stale:
        if not ledger["watching"]:
            return _result(ledger, "watch", reason="stale-head-pre-watch", shouldWatch=True, headSha=snapshot["headSha"])
        return _result(ledger, "wait", reason="stale-head-wake", headSha=snapshot["headSha"])
    if getattr(args, "wake", False):
        ledger["counters"]["totalWakes"] += 1
        _history(ledger, "wake", head=snapshot["headSha"])
        _save(_paths(args)[0], ledger)
    head = snapshot["headSha"]
    if ledger["counters"]["totalWakes"] > ledger["budgets"]["maxTotalWakes"] or head != ledger["expectedHead"]:
        _classify_checks(snapshot, ledger, {}, set())
        _remember_snapshot(ledger, snapshot, args)
        reason = "max-total-wakes-exceeded" if ledger["counters"]["totalWakes"] > ledger["budgets"]["maxTotalWakes"] else "foreign-head"
        return _escalate(ledger, reason, headSha=head,
                         failingChecks=_failing_checks(snapshot))
    logs = _log_args(snapshot["checks"], getattr(args, "log", []) or [])
    unavailable = set(_log_args(snapshot["checks"], getattr(args, "log_unavailable", []) or []))
    logs = {key: _log_text(path) for key, path in logs.items()}
    _classify_checks(snapshot, ledger, logs, unavailable)
    _remember_snapshot(ledger, snapshot, args)
    checks = [_public_check(check) for check in snapshot["checks"]]
    failures = [check for check in snapshot["checks"] if _failing(check) and not check["advisory"]]
    advisory = [_public_check(check) for check in snapshot["checks"] if _failing(check) and check["advisory"]]
    items, warnings = _reviews(snapshot, ledger)
    if snapshot["mergeable"] == "UNKNOWN":
        warnings.append("mergeable-unknown")
    if advisory:
        warnings.append("advisory-check-failed")
    warnings = list(dict.fromkeys(warnings))
    fields = dict(headSha=head, checks=checks, advisoryFailures=advisory, warnings=warnings,
                  failingChecks=[_public_check(check) for check in failures],
                  pendingRunIds=sorted({check["runId"] for check in snapshot["checks"] if check["runId"] and _pending(check)}),
                  comments=items)
    fields["pending_run_ids"] = fields["pendingRunIds"]
    if any(check["conclusion"] == "ACTION_REQUIRED" for check in failures):
        return _escalate(ledger, "action-required", **fields)
    unhandled = [item for item in items if item["disposition"] is None and not item["actionable"]]
    if unhandled:
        return _result(ledger, "classify_comments", items=unhandled, **fields)
    needs_logs = [check for check in failures if not check["derivative"] and check["verdict"] == "needs_logs"]
    if needs_logs:
        inspect = [_public_check(check) for check in needs_logs]
        return _result(ledger, "inspect_logs", checksToInspect=inspect, inspectLogs=inspect, **fields)
    conflict = snapshot["mergeable"] in {"CONFLICTING", "DIRTY"} or snapshot["mergeStateStatus"] == "DIRTY" or snapshot["hasConflicts"]
    signatures = set()
    if conflict:
        signatures.add("conflict")
    for check in failures:
        if check["itemSignature"]:
            signatures.add(check["itemSignature"])
    for item in items:
        if item["actionable"] and item["disposition"] not in {"addressed", "informational", "declined"}:
            signatures.add(item["key"])
    signatures = sorted(signatures)
    fields.update(itemSignatures=signatures, signature=_batch(signatures) if signatures else None)
    if signatures:
        cap = _fix_cap(ledger, signatures)
        if cap:
            return _escalate(ledger, cap, **fields)
        return _result(ledger, "delegate_fix", **fields)
    pending_runs = set(fields["pendingRunIds"])
    pending = snapshot["pendingSummary"] or any(_pending(check) and not check["advisory"] for check in snapshot["checks"])
    pending = pending or any(check["verdict"] == "run_in_progress" for check in failures)
    pending = pending or any(check["verdict"] == "transient" and check["runId"] in pending_runs for check in failures)
    if pending:
        return _result(ledger, "wait" if ledger["watching"] else "watch", shouldWatch=not ledger["watching"], **fields)
    transient = [check for check in failures if check["verdict"] == "transient"]
    if transient:
        keys = sorted({"run:" + check["runId"] for check in transient if check["runId"]})
        if not keys:
            return _escalate(ledger, "flake-rerun-cap-exceeded", **fields)
        current = ledger["reruns"].get(head, {})
        if any(current.get(key, 0) >= ledger["budgets"]["maxRerunsPerKeyPerHead"] for key in keys) or (
                ledger["counters"]["rerunsTotal"] + len(keys) > ledger["budgets"]["maxRerunsTotal"]):
            return _escalate(ledger, "flake-rerun-cap-exceeded", **fields)
        return _result(ledger, "rerun_checks", rerunKeys=keys, **fields)
    missing = [name for name in ledger["mustExistChecks"] if not any(
        not check.get("synthetic") and not check.get("unnamed") and (check["name"] == name or check["checkKey"] == name)
        for check in snapshot["checks"])]
    if missing:
        if not ledger["watching"]:
            return _result(ledger, "watch", shouldWatch=True, missingChecks=missing, **fields)
        return _escalate(ledger, "required-check-missing", missingChecks=missing, **fields)
    if ledger["watchUntil"] == "merged":
        return _result(ledger, "wait" if ledger["watching"] else "watch", shouldWatch=not ledger["watching"], **fields)
    return _result(ledger, "handback_clean", shouldUnwatch=ledger["watching"], mergeDecision=False, **fields)


def _command(args: argparse.Namespace) -> Tuple[Dict[str, Any], int]:
    """Run a single subcommand and save only intentional mutations."""
    repo, url, number = _pr(args.pr)
    path, artifact = _paths(args)
    config = _registry(repo, args.config)
    if args.command == "inspect":
        raw = _read_snapshot(args, repo, number)
        ledger = _new(repo, url, number, "", config, args)
        head = _normalize(raw, ledger)["headSha"]
        ledger["expectedHead"], ledger["pushedHeads"] = head, [head]
        return _triage(ledger, raw, args)
    if args.command == "init":
        if args.watch_until == "merged" and not args.auto_merge_enabled:
            raise MonitorError(2, "merged-watch-requires-auto-merge")
        if args.repo and args.repo.lower() != repo.lower():
            raise MonitorError(2, "repo-mismatch")
        if path.exists():
            ledger = _load(path)
            if not args.reset:
                if ledger["threadOwner"] and args.thread_owner != ledger["threadOwner"]:
                    raise MonitorError(3, "owner-mismatch")
                if ledger["phase"] == "terminal":
                    raise MonitorError(3, "ledger-terminal")
                if args.head != ledger["expectedHead"] and args.head not in ledger["pushedHeads"]:
                    raise MonitorError(3, "head-mismatch")
                return _result(ledger, "init", artifactDir=str(artifact), ledger=ledger)
            ledger.update(counters={"totalWakes": 0, "fixCycles": 0, "rerunsTotal": 0}, failureCounts={}, reruns={},
                          activeFix=None, handledItems={}, phase="pre_watch", watching=False, terminalReason=None,
                          expectedHead=args.head, pushedHeads=[args.head], lastSnapshotHead=None, lastFailingChecks=[])
            ledger["threadOwner"] = args.thread_owner or ""
            ledger["watchUntil"] = args.watch_until or "checks"
            ledger.update(_lists(config, args))
        else:
            ledger = _new(repo, url, number, args.head, config, args)
        _history(ledger, "init")
        _save(path, ledger)
        artifact.mkdir(parents=True, exist_ok=True)
        return _result(ledger, "init", artifactDir=str(artifact), ledger=ledger)
    ledger = _load(path)
    if args.command == "status":
        return _result(ledger, "status", ledger=ledger, artifactDir=str(artifact))
    if args.command == "triage":
        raw = _read_snapshot(args, repo, number)
        return _triage(ledger, raw, args)
    _nonterminal(ledger) if args.command != "record-unwatch" else None
    action = args.command
    fields = {}
    worktree = getattr(args, "worktree", None)
    if action == "record-watch":
        if args.ended:
            ledger["watching"] = False
            if ledger["phase"] == "watching":
                ledger["phase"] = "pre_watch"
        else:
            if ledger["phase"] not in {"pre_watch", "watching"}:
                raise MonitorError(3, "invalid-phase")
            ledger["watching"], ledger["phase"] = True, "watching"
    elif action == "record-comment":
        _record_item(ledger, args.item, args.disposition, args.note or "")
    elif action == "record-rerun":
        if ledger["phase"] not in {"pre_watch", "watching"}:
            raise MonitorError(3, "invalid-phase")
        if args.head != ledger["expectedHead"]:
            raise MonitorError(3, "head-mismatch")
        keys = sorted(set(args.key))
        counts = ledger["reruns"].setdefault(args.head, {})
        if any(counts.get(key, 0) >= ledger["budgets"]["maxRerunsPerKeyPerHead"] for key in keys) or ledger["counters"]["rerunsTotal"] + len(keys) > ledger["budgets"]["maxRerunsTotal"]:
            return _escalate(ledger, "flake-rerun-cap-exceeded")
        for key in keys:
            counts[key] = counts.get(key, 0) + 1
        ledger["counters"]["rerunsTotal"] += len(keys)
        fields = dict(action="wait" if ledger["watching"] else "watch", shouldWatch=not ledger["watching"])
    elif action == "record-fix-start":
        if ledger["phase"] not in {"pre_watch", "watching"}:
            raise MonitorError(3, "invalid-phase")
        items = sorted(set(args.item))
        cap = _fix_cap(ledger, items)
        if cap:
            return _escalate(ledger, cap)
        ledger["counters"]["fixCycles"] += 1
        for item in items:
            ledger["failureCounts"][item] = ledger["failureCounts"].get(item, 0) + 1
        ledger["activeFix"] = dict(cycle=ledger["counters"]["fixCycles"], signature=_batch(items), items=items,
                                   candidateTree=None, candidateHead=None, bouncedHead=None, bouncedTree=None,
                                   validationAttempts=0, lastValidation=None, validatedTree=None, pushHead=None, validations=[])
        ledger["phase"] = "fixing"
    elif action == "record-candidate":
        fields["candidateTree"] = _candidate(Path(args.worktree), ledger)
        fields["candidateHead"] = ledger["activeFix"]["candidateHead"]
    elif action == "record-validation":
        active = _active(ledger, "fixing")
        if not active["candidateTree"]:
            raise MonitorError(3, "candidate-not-recorded")
        verdict_doc, _ = tandem_signoff.check("validation", [Path(args.verdict_file)])
        verdict = verdict_doc["verdicts"][0]["verdict"]
        active["validations"].append(dict(file=verdict_doc["verdicts"][0]["file"], verdict=verdict, timestamp=_now()))
        _history(ledger, action, verdict=verdict, verdictFile=verdict_doc["verdicts"][0]["file"], worktree=worktree)
        if verdict == "PASS":
            worktree = Path(args.worktree)
            if _head(worktree) != active["candidateHead"]:
                raise MonitorError(3, "head-drifted-during-validation")
            current = snapshot_worktree_tree(worktree)
            if current != active["candidateTree"]:
                raise MonitorError(3, "tree-drifted-during-validation")
            active.update(lastValidation="pass", validatedTree=current, pushHead=None)
            ledger["phase"] = "pushing"
            fields["action"] = "commit_and_push"
        else:
            active["lastValidation"] = verdict.lower()
            if verdict == "FAIL":
                active["candidateTree"], active["candidateHead"] = None, None
            if _validation_cap(ledger):
                return _escalate_after_clear(ledger, path, action, "validation-cap-exceeded")
            fields["action"] = "bounce_to_fixer" if verdict == "FAIL" else "revalidate"
    elif action == "record-commit":
        active = ledger.get("activeFix")
        if ledger["phase"] != "pushing" or not active or active["lastValidation"] != "pass":
            raise MonitorError(3, "unvalidated-push")
        worktree = Path(args.worktree)
        head = _head(worktree)
        _verify_commit(worktree, ledger, head)
        active["pushHead"] = head
        fields = dict(action="ready_to_push", pushHead=head)
    elif action == "record-push-failed":
        active = _active(ledger, "pushing")
        if args.bounce:
            worktree = Path(args.worktree)
            head = _head(worktree)
            tree = _tree(worktree, head)
            if not _ancestor(worktree, ledger["expectedHead"], head):
                raise MonitorError(3, "non-fast-forward-head")
            if tree != active["validatedTree"]:
                raise MonitorError(3, "tree-mismatch")
            active.update(bouncedHead=head if head != ledger["expectedHead"] else None,
                          bouncedTree=tree if head != ledger["expectedHead"] else None,
                          lastValidation=None, validatedTree=None, pushHead=None, candidateTree=None, candidateHead=None)
            if _validation_cap(ledger):
                return _escalate_after_clear(ledger, path, action, "validation-cap-exceeded",
                                              worktree, dict(reason=args.reason))
            ledger["phase"] = "fixing"
            fields["action"] = "bounce_to_fixer"
        else:
            return _escalate_after_clear(ledger, path, action, "push-failed:" + args.reason,
                                          worktree, dict(reason=args.reason))
    elif action == "record-push":
        active = ledger.get("activeFix")
        if ledger["phase"] != "pushing" or not active or active["lastValidation"] != "pass":
            raise MonitorError(3, "unvalidated-push")
        if not active["pushHead"]:
            raise MonitorError(3, "commit-not-recorded")
        if args.head != active["pushHead"]:
            raise MonitorError(3, "head-mismatch")
        worktree = Path(args.worktree)
        if _head(worktree) != args.head:
            raise MonitorError(3, "head-mismatch")
        _verify_commit(worktree, ledger, args.head)
        ledger["expectedHead"] = args.head
        if args.head not in ledger["pushedHeads"]:
            ledger["pushedHeads"].append(args.head)
        for key in list(args.addressed_item or []) + [item for item in active["items"] if item.startswith(("review:", "comment:", "thread:"))]:
            _record_item(ledger, key, "addressed")
        ledger.update(lastSnapshotHead=None, lastFailingChecks=[])
        _return_phase(ledger)
        fields = dict(action="wait" if ledger["watching"] else "watch", shouldWatch=not ledger["watching"])
    elif action == "record-abort":
        return _escalate_after_clear(ledger, path, action, "abort:" + args.reason, extra_history=dict(reason=args.reason))
    elif action == "record-unwatch":
        ledger.update(watching=False, phase="terminal", terminalReason=args.reason, activeFix=None)
    if action != "record-validation":
        _history(ledger, action, worktree=worktree)
    _save(path, ledger)
    dispatch = fields.pop("action", action)
    result, code = _result(ledger, dispatch, **fields)
    if action in {"record-rerun", "record-push"} and code in (20, 21):
        code = 0
    return result, code


# endregion


# region CLI


def _common(parser: argparse.ArgumentParser) -> None:
    """Add flags that work before or after a subcommand."""
    parser.add_argument("--state-file", default=argparse.SUPPRESS)
    parser.add_argument("--state-dir", default=argparse.SUPPRESS)
    parser.add_argument("--config", default=argparse.SUPPRESS)
    parser.add_argument("--json", action="store_true", default=argparse.SUPPRESS)


def build_parser() -> argparse.ArgumentParser:
    """Build all 15 commands and their exact flags."""
    parser = ArgumentParser(description=__doc__)
    _common(parser)
    parser.set_defaults(state_file=None, state_dir=None, config=None, json=False)
    sub = parser.add_subparsers(dest="command", required=True)
    commands = {}
    for name in ("inspect", "init", "triage", "record-watch", "record-comment", "record-rerun",
                 "record-fix-start", "record-candidate", "record-validation", "record-commit",
                 "record-push-failed", "record-push", "record-abort", "record-unwatch", "status"):
        command = sub.add_parser(name)
        _common(command)
        command.add_argument("--pr", required=True)
        commands[name] = command
    for name in ("inspect", "triage"):
        command = commands[name]
        command.add_argument("--snapshot")
        command.add_argument("--fetch-gh", action="store_true")
        command.add_argument("--log", action="append", default=[])
        command.add_argument("--log-unavailable", action="append", default=[])
    for name in ("inspect", "init", "triage"):
        commands[name].add_argument("--no-expect-any-check", dest="expect_any_check",
                                    action="store_false", default=None)
    commands["inspect"].add_argument("--must-exist-check", action="append")
    commands["inspect"].add_argument("--advisory-check", action="append")
    commands["inspect"].add_argument("--aggregate-check", action="append")
    commands["triage"].add_argument("--wake", action="store_true")
    commands["init"].add_argument("--head", required=True)
    commands["init"].add_argument("--repo")
    commands["init"].add_argument("--thread-owner")
    commands["init"].add_argument("--watch-until", choices=("checks", "merged"))
    commands["init"].add_argument("--auto-merge-enabled", action="store_true")
    commands["init"].add_argument("--reset", action="store_true")
    commands["record-watch"].add_argument("--ended", action="store_true")
    commands["record-comment"].add_argument("--item", required=True)
    commands["record-comment"].add_argument("--as", dest="disposition", choices=("actionable", "informational", "declined"), required=True)
    commands["record-comment"].add_argument("--note")
    commands["record-rerun"].add_argument("--head", required=True)
    commands["record-rerun"].add_argument("--key", action="append", required=True)
    commands["record-fix-start"].add_argument("--item", action="append", required=True)
    for name in ("record-candidate", "record-validation", "record-commit", "record-push"):
        commands[name].add_argument("--worktree", required=True)
    commands["record-validation"].add_argument("--verdict-file", required=True)
    commands["record-push-failed"].add_argument("--reason", required=True)
    commands["record-push-failed"].add_argument("--bounce", action="store_true")
    commands["record-push-failed"].add_argument("--worktree")
    commands["record-push"].add_argument("--head", required=True)
    commands["record-push"].add_argument("--addressed-item", action="append")
    commands["record-abort"].add_argument("--reason", required=True)
    commands["record-unwatch"].add_argument("--reason", choices=("clean", "merged", "closed", "escalated"), required=True)
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    """Run a monitor command and emit exactly one JSON object."""
    try:
        args = build_parser().parse_args(argv)
        if args.command in {"inspect", "triage"} and bool(args.snapshot) == args.fetch_gh:
            raise MonitorError(2, "usage", "supply exactly one of --snapshot and --fetch-gh")
        if args.command == "record-push-failed" and args.bounce and not args.worktree:
            raise MonitorError(2, "usage", "--bounce requires --worktree")
        if args.command in {"inspect", "triage"}:
            for value in args.log:
                if "=" not in value or not value.split("=", 1)[1]:
                    raise MonitorError(2, "usage", "--log requires CHECK=FILE")
        result, code = _command(args)
    except MonitorError as error:
        result, code = dict(schema=SCHEMA, action="refused", reason=error.reason, message=error.message,
                            shouldWatch=False, shouldUnwatch=False), error.code
    print(json.dumps(result, sort_keys=True))
    return code


# endregion


# region Errors, paths and atomic persistence


class MonitorError(Exception):
    """A JSON-compatible CLI refusal."""

    def __init__(self, code: int, reason: str, message: str = "") -> None:
        """Store the exit code and stable reason."""
        super().__init__(message or reason)
        self.code, self.reason, self.message = code, reason, message or reason


class ArgumentParser(argparse.ArgumentParser):
    """Argument parser with a JSON-friendly usage error."""

    def error(self, message: str) -> None:
        """Raise a usage failure instead of emitting plain text."""
        raise MonitorError(2, "usage", message)


def _run(argv: Sequence[str], **kwargs: Any) -> subprocess.CompletedProcess:
    """Run a captured command; this is also the network mock boundary."""
    try:
        return subprocess.run([str(item) for item in argv], capture_output=True, text=True, check=False, **kwargs)
    except FileNotFoundError as error:
        return subprocess.CompletedProcess(list(argv), 127, "", str(error))
    except (OSError, subprocess.SubprocessError) as error:
        return subprocess.CompletedProcess(list(argv), 1, "", str(error))


def _git(path: Path, args: Sequence[str], env: Optional[Dict[str, str]] = None) -> subprocess.CompletedProcess:
    """Run Git with a worktree argument and map operational failures to refusal."""
    result = _run(["git", "-C", str(path)] + list(args), env=env)
    if result.returncode not in (0, 1) or (result.returncode == 1 and args[0] not in ("merge-base", "rev-parse")):
        raise MonitorError(3, "git-failed", (result.stderr or result.stdout or "git failed").strip())
    return result


def _text(result: subprocess.CompletedProcess) -> str:
    """Return stripped command stdout."""
    return (result.stdout or "").strip()


def _git_text(path: Path, args: Sequence[str]) -> str:
    """Require a successful Git read."""
    result = _git(path, args)
    if result.returncode:
        raise MonitorError(3, "git-failed", _text(result) or (result.stderr or "").strip())
    return _text(result)


def _now() -> str:
    """Return an injectable UTC clock value."""
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def _sha(value: str, length: int = 8) -> str:
    """Hash stripped UTF-8 text for edit-sensitive keys."""
    return hashlib.sha256(value.strip().encode("utf-8")).hexdigest()[:length]


def _pr(value: str) -> Tuple[str, str, int]:
    """Parse a canonical GitHub PR URL."""
    match = PR_RE.fullmatch(value)
    if not match:
        raise MonitorError(2, "invalid-pr", "expected https://github.com/OWNER/REPO/pull/NUMBER")
    owner, repo, number = match.groups()
    return owner + "/" + repo, "https://github.com/%s/%s/pull/%s" % (owner, repo, number), int(number)


def _state_base(args: argparse.Namespace) -> Path:
    """Resolve the external state root."""
    if args.state_file:
        return Path(args.state_file).expanduser().resolve()
    base = args.state_dir or os.environ.get("FST_PR_MONITOR_STATE_DIR") or str(
        Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local/state"))) / "fst-pr-monitor"
    )
    return Path(base).expanduser().resolve()


def _paths(args: argparse.Namespace) -> Tuple[Path, Path]:
    """Return the ledger and artifact directory without creating either."""
    repo, _, number = _pr(args.pr)
    key = repo.replace("/", "__") + "__pr-" + str(number)
    base = _state_base(args)
    for parent in (base,) + tuple(base.parents):
        if parent.name == ".git" or (parent / ".git").exists():
            raise MonitorError(3, "unsafe-state-path", str(base))
    if args.state_file:
        return base, base.parent / "artifacts" / key
    return base / (key + ".json"), base / "artifacts" / key


def _load(path: Path) -> Dict[str, Any]:
    """Read an atomic ledger or refuse when it is absent or malformed."""
    try:
        with path.open(encoding="utf-8") as stream:
            data = json.load(stream)
    except FileNotFoundError:
        raise MonitorError(3, "ledger-missing", str(path))
    except (OSError, ValueError, UnicodeError) as error:
        raise MonitorError(2, "invalid-ledger", str(error))
    if not isinstance(data, dict) or data.get("schema") != LEDGER_SCHEMA:
        raise MonitorError(2, "invalid-ledger", "unknown ledger schema")
    return data


def _save(path: Path, ledger: Dict[str, Any]) -> None:
    """Atomically replace a ledger without destroying a prior snapshot."""
    path.parent.mkdir(parents=True, exist_ok=True)
    name = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=str(path.parent), delete=False) as stream:
            name = stream.name
            json.dump(ledger, stream, sort_keys=True, indent=2)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(name, str(path))
    except OSError as error:
        raise MonitorError(2, "ledger-write-failed", str(error))
    finally:
        if name and os.path.exists(name):
            os.unlink(name)


def _history(ledger: Dict[str, Any], event: str, **fields: Any) -> None:
    """Append a capped event to ledger history."""
    fields = {key: str(value) if isinstance(value, Path) else value for key, value in fields.items()}
    ledger["history"].append(dict(timestamp=_now(), event=event, **fields))
    ledger["history"] = ledger["history"][-100:]


def _registry(repo: str, config: Optional[str]) -> Dict[str, Any]:
    """Select a configured repo case-insensitively, preserving defaults."""
    try:
        entries = pr_code.load_registry(config)
    except pr_code.PrError as error:
        raise MonitorError(2, "invalid-config", error.message)
    for entry in entries:
        if str(entry.get("slug", "")).lower() == repo.lower() or str(entry.get("key", "")).lower() == repo.lower():
            if entry.get("policy") == "delegate":
                return entry
            return dict(entry)
    return {}


def _lists(config: Dict[str, Any], args: Optional[argparse.Namespace] = None) -> Dict[str, Any]:
    """Load registry lists and apply explicit command overrides."""
    fields = {
        "mustExistChecks": "must_exist_check", "advisoryChecks": "advisory_check",
        "aggregateChecks": "aggregate_check",
    }
    result = {}
    for key, flag in fields.items():
        value = getattr(args, flag, None) if args else None
        if value is None:
            value = config.get(key, [])
        if not isinstance(value, list) or any(not isinstance(item, str) for item in value):
            raise MonitorError(2, "invalid-config", key + " must be a list of names")
        result[key] = value
    expect = config.get("expectAnyCheck", config.get("policy", "pr") == "pr")
    if not isinstance(expect, bool):
        raise MonitorError(2, "invalid-config", "expectAnyCheck must be boolean")
    override = getattr(args, "expect_any_check", None) if args else None
    result["expectAnyCheck"] = expect if override is None else override
    return result


def _new(repo: str, url: str, number: int, head: str, config: Dict[str, Any], args: argparse.Namespace) -> Dict[str, Any]:
    """Create the initial monitoring ledger."""
    return dict(schema=LEDGER_SCHEMA, repo=repo, pr=number, url=url, threadOwner=getattr(args, "thread_owner", None) or "",
                watchUntil=getattr(args, "watch_until", None) or "checks", watching=False, phase="pre_watch", terminalReason=None,
                expectedHead=head, pushedHeads=[head], lastSnapshotHead=None, lastFailingChecks=[], budgets=dict(BUDGETS),
                counters={"totalWakes": 0, "fixCycles": 0, "rerunsTotal": 0},
                failureCounts={}, reruns={}, activeFix=None, handledItems={}, history=[], **_lists(config, args))


def _active(ledger: Dict[str, Any], phase: str) -> Dict[str, Any]:
    """Require an active remediation phase and return its state."""
    if ledger["phase"] != phase or not ledger.get("activeFix"):
        raise MonitorError(3, "invalid-phase")
    return ledger["activeFix"]


def _nonterminal(ledger: Dict[str, Any]) -> None:
    """Refuse a terminal ledger mutation."""
    if ledger["phase"] == "terminal":
        raise MonitorError(3, "ledger-terminal")


def _return_phase(ledger: Dict[str, Any]) -> None:
    """Clear an active fix and return to the applicable monitoring phase."""
    ledger["activeFix"] = None
    ledger["phase"] = "watching" if ledger["watching"] else "pre_watch"


def _escalate_after_clear(ledger: Dict[str, Any], path: Path, action: str, reason: str,
                          worktree: Optional[Path] = None,
                          extra_history: Optional[Dict[str, Any]] = None) -> Tuple[Dict[str, Any], int]:
    """Capture active validation evidence before clearing and persisting an escalation."""
    active = ledger.get("activeFix") or {}
    attempts = active.get("validationAttempts", 0)
    validations = active.get("validations") or []
    last_verdict = validations[-1].get("file") if validations else None
    fields = dict(counters=dict(ledger["counters"], validationAttempts=attempts))
    if last_verdict:
        fields["lastValidatorVerdict"] = last_verdict
    _return_phase(ledger)
    if extra_history is not None:
        _history(ledger, action, worktree=worktree, **extra_history)
    _save(path, ledger)
    return _escalate(ledger, reason, **fields)


def _result(state: Dict[str, Any], action: str, **fields: Any) -> Tuple[Dict[str, Any], int]:
    """Build one response with consistently named dispatch flags."""
    data = dict(schema=SCHEMA, action=action, pr=state["url"], repo=state["repo"],
                phase=state["phase"], watching=state["watching"], expectedHead=state["expectedHead"],
                shouldWatch=False, shouldUnwatch=False)
    data.update(fields)
    return data, EXIT.get(action, 0)


def _escalate(ledger: Dict[str, Any], reason: str, **fields: Any) -> Tuple[Dict[str, Any], int]:
    """Build a non-destructive escalation with the standard report fields."""
    active = ledger.get("activeFix") or {}
    used = dict(ledger["counters"], validationAttempts=active.get("validationAttempts", 0))
    budgets = dict(ledger["budgets"])
    data = dict(reason=reason, shouldUnwatch=ledger["watching"], budgets=budgets, counters=used,
                failureCounts=ledger["failureCounts"], worktreeState=None,
                headSha=ledger.get("lastSnapshotHead") or ledger["expectedHead"],
                failingChecks=list(ledger.get("lastFailingChecks") or []),
                lastValidatorVerdict=None, manualNextSteps=["Inspect the stated reason and local worktree; resolve it before restarting monitoring."])
    validations = active.get("validations") or [item for item in ledger["history"] if item.get("verdictFile")]
    if validations:
        data["lastValidatorVerdict"] = validations[-1].get("file") or validations[-1].get("verdictFile")
    worktrees = [item["worktree"] for item in ledger["history"] if item.get("worktree")]
    if worktrees:
        data["worktreeState"] = _worktree_state(Path(worktrees[-1]))
    data.update(fields)
    return _result(ledger, "escalate", **data)


def _worktree_state(path: Path) -> Dict[str, Any]:
    """Summarize a local worktree without mutating it."""
    try:
        return dict(path=str(path), status=_git_text(path, ["status", "--short"]),
                    mergeHead=has_merge_head(path))
    except MonitorError as error:
        return dict(path=str(path), error=error.reason)


# endregion


# region Check normalization and log classification


def _date(value: Any) -> str:
    """Sanitize missing and zero GitHub dates before ordering."""
    if not isinstance(value, str) or value.startswith(("0001-01-01", "0000-")):
        return ""
    return value


def _id(value: Any) -> int:
    """Parse numeric database or job IDs without trusting arbitrary values."""
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


def _first_id(raw: Dict[str, Any]) -> int:
    """Choose the first usable numeric identity for ordering."""
    return next((number for number in (_id(raw.get(key)) for key in ("databaseId", "id", "jobId", "job_id")) if number), 0)


def _status(value: Any) -> str:
    """Normalize GitHub status and conclusion casing."""
    return str(value or "").strip().upper().replace("-", "_")


def _obj(value: Any) -> Dict[str, Any]:
    """Treat absent scalar payloads as empty objects."""
    return value if isinstance(value, dict) else {}


def _connection_list(value: Any, label: str) -> List[Any]:
    """Extract a complete GitHub connection or reject malformed snapshot data."""
    if value is None:
        return []
    if isinstance(value, list):
        return value
    if isinstance(value, dict):
        present = [key for key in CONNECTION_KEYS if key in value]
        if len(present) > 1 or any(not isinstance(value[key], list) for key in present):
            raise MonitorError(2, "invalid-snapshot", "malformed " + label + " connection")
        _require_complete(value, label)
        if present:
            return value[present[0]]
        if label in {"checks", "statusCheckRollup", "statusChecks"} or label.endswith(".checks"):
            return []
    raise MonitorError(2, "invalid-snapshot", "malformed " + label + " connection")


def _require_complete(value: Any, label: str) -> None:
    """Refuse malformed pagination metadata and explicitly truncated or short connections."""
    if not isinstance(value, dict):
        return
    page_info = value.get("pageInfo")
    if "pageInfo" in value and (not isinstance(page_info, dict) or not isinstance(page_info.get("hasNextPage"), bool)):
        raise MonitorError(2, "invalid-snapshot", "incomplete " + label + " connection")
    for key in ("hasNextPage", "truncated"):
        if key in value and not isinstance(value[key], bool):
            raise MonitorError(2, "invalid-snapshot", "incomplete " + label + " connection")
    count = value.get("totalCount")
    if "totalCount" in value and (not isinstance(count, int) or isinstance(count, bool) or count < 0):
        raise MonitorError(2, "invalid-snapshot", "incomplete " + label + " connection")
    if _obj(page_info).get("hasNextPage") is True or value.get("hasNextPage") is True or value.get("truncated") is True:
        raise MonitorError(2, "invalid-snapshot", "incomplete " + label + " connection")
    if count is not None:
        size = _connection_size(value)
        if size is None and (label in {"checks", "statusCheckRollup", "statusChecks"} or label.endswith(".checks")) and not any(
                key in value for key in CONNECTION_KEYS + ("checks", "checkRuns", "statusContexts")):
            size = 0
        if size is not None and size < count:
            raise MonitorError(2, "invalid-snapshot", "incomplete " + label + " connection")


def _connection_size(value: Any, allow_empty: bool = False) -> Optional[int]:
    """Count available connection entries without hiding malformed list values."""
    if isinstance(value, list):
        return len(value)
    if not isinstance(value, dict):
        return None
    present = [key for key in CONNECTION_KEYS if key in value]
    if len(present) > 1:
        return None
    sizes = []
    if present:
        if not isinstance(value[present[0]], list):
            return None
        sizes.append(len(value[present[0]]))
    if "checks" in value:
        nested = value["checks"]
        sizes.append(0 if nested is None else _connection_size(nested, allow_empty=True))
    for key in ("checkRuns", "statusContexts"):
        if key not in value:
            continue
        group = value[key]
        if group is None:
            sizes.append(0)
        elif isinstance(group, list):
            sizes.append(len(group))
        elif isinstance(group, dict):
            group_keys = [field for field in CONNECTION_KEYS if field in group]
            if len(group_keys) != 1 or not isinstance(group[group_keys[0]], list):
                return None
            sizes.append(len(group[group_keys[0]]))
        else:
            return None
    if not sizes:
        return 0 if allow_empty else None
    return sum(size for size in sizes if size is not None) if all(size is not None for size in sizes) else None


def _summary(value: Any) -> Dict[str, Any]:
    """Validate every supplied summary count, preserving absent counts as absent."""
    if value is None:
        return {}
    if not isinstance(value, dict):
        raise MonitorError(2, "invalid-snapshot", "malformed checks summary")
    for key in SUMMARY_COUNTS:
        count = value.get(key)
        if count is not None and (not isinstance(count, int) or isinstance(count, bool) or count < 0):
            raise MonitorError(2, "invalid-snapshot", "malformed summary." + key)
    for primary, alias in (("failing", "failed"), ("passing", "passed")):
        if value.get(primary) is not None and value.get(alias) is not None and value[primary] != value[alias]:
            raise MonitorError(2, "invalid-snapshot", "conflicting summary counts")
    return value


def _merge_summaries(*summaries: Dict[str, Any]) -> Dict[str, Any]:
    """Merge validated count sources without hiding conflicts between spellings or levels."""
    merged = {}
    for summary in summaries:
        for key in SUMMARY_COUNTS:
            if key not in summary:
                continue
            count = summary[key]
            if count is None:
                if key not in merged:
                    merged[key] = None
                continue
            if key in merged and merged[key] is not None and merged[key] != count:
                raise MonitorError(2, "invalid-snapshot", "conflicting summary counts")
            for primary, alias in (("failing", "failed"), ("passing", "passed")):
                other = alias if key == primary else primary if key == alias else None
                if other is not None and merged.get(other) is not None and merged[other] != count:
                    raise MonitorError(2, "invalid-snapshot", "conflicting summary counts")
            merged[key] = count
    return merged


def _summary_count(summary: Dict[str, Any], *keys: str) -> int:
    """Select the first validated, non-null count for a summary alias."""
    return next((summary[key] for key in keys if summary.get(key) is not None), 0)


def _check_connection(value: Any, label: str) -> Tuple[List[Any], Dict[str, Any]]:
    """Validate check containers and extract their raw entries and count summary."""
    raw = _connection_list(value, label)
    for index, entry in enumerate(raw):
        _check(entry, index)
    if not isinstance(value, dict):
        return raw, {}
    summary = _summary(value.get("summary"))
    direct = _summary(value)
    nested = value.get("checks")
    if nested is not None and not isinstance(nested, (list, dict)):
        raise MonitorError(2, "invalid-snapshot", "malformed checks connection")
    nested_raw, nested_summary = _check_connection(nested, label + ".checks")
    summary = _merge_summaries(summary, direct, nested_summary)
    grouped = []
    for key in ("checkRuns", "statusContexts"):
        if key not in value:
            continue
        entries = _connection_list(value[key], label + "." + key)
        for index, entry in enumerate(entries):
            _check(entry, index)
        grouped.extend(entries)
    return raw + nested_raw + grouped, summary


def _review_connection(value: Any, label: str) -> List[Any]:
    """Validate review, thread and comment entries without dropping malformed data."""
    entries = _connection_list(value, label)
    for raw in entries:
        entry = _thread(raw, label)
        if label in {"reviewThreads", "threads"}:
            resolved = entry.get("isResolved") is True or entry.get("isOutdated") is True
            comments = _review_connection(entry["comments"], "thread comments") if "comments" in entry else []
            if not resolved and not comments:
                raise MonitorError(2, "invalid-snapshot", "incomplete review thread comments")
    return entries


def _connection_fields(sources: Tuple[Dict[str, Any], ...], *keys: str) -> List[Tuple[str, Any]]:
    """Collect every non-null alias from every source in first-occurrence order."""
    fields = []
    for key in keys:
        for source in sources:
            if source.get(key) is not None:
                fields.append((key, source[key]))
    return fields


def _login(value: Any) -> str:
    """Extract an author login from a scalar or GitHub author object."""
    return str(value or "") if isinstance(value, str) else str(_obj(value).get("login") or _obj(value).get("name") or "")


def _field(value: Dict[str, Any], *keys: str) -> Any:
    """Read the first present field."""
    for key in keys:
        if value.get(key) is not None:
            return value[key]
    return None


def _check(raw: Any, index: int) -> Dict[str, Any]:
    """Normalize T3, GraphQL and gh check variants to one shape."""
    if not isinstance(raw, dict):
        raise MonitorError(2, "invalid-snapshot", "malformed check entry")
    raw = raw.get("node", raw)
    if not isinstance(raw, dict):
        raise MonitorError(2, "invalid-snapshot", "malformed check entry")
    explicit_name = next((str(raw[key]).strip() for key in ("name", "context", "title")
                          if raw.get(key) is not None and str(raw[key]).strip()), "")
    unnamed = not bool(explicit_name)
    name = explicit_name or "unnamed-check-" + str(index + 1)
    workflow = _field(raw, "workflowName", "workflow")
    if isinstance(workflow, dict):
        workflow = _field(workflow, "name", "workflowName")
    workflow = str(workflow or "")
    run = _field(raw, "runId", "runID", "run_id")
    job = _field(raw, "jobId", "jobID", "job_id")
    for field in ("detailsUrl", "detailsURL", "link", "htmlUrl", "url"):
        link = raw.get(field)
        match = RUN_RE.search(str(link or ""))
        if match:
            if run is None:
                run = match.group(1)
            if job is None:
                job = match.group(2)
            break
    status = _status(_field(raw, "status", "state"))
    conclusion = _status(_field(raw, "conclusion", "state"))
    if raw.get("__typename") == "StatusContext" or (not raw.get("conclusion") and status in {"SUCCESS", "FAILURE", "ERROR", "PENDING", "EXPECTED"}):
        conclusion = status if status in {"SUCCESS", "FAILURE", "ERROR"} else ""
        status = "COMPLETED" if conclusion else status
    if conclusion == "ERROR":
        conclusion = "FAILURE"
    if status in {"IN_PROGRESS", "QUEUED", "PENDING", "WAITING", "REQUESTED", "EXPECTED"}:
        conclusion = ""
    return dict(checkKey=(workflow + "/" if workflow else "") + name, name=name, workflowName=workflow,
                status=status, conclusion=conclusion, runId=str(run) if run is not None and str(run).isdigit() else None,
                jobId=str(job) if job is not None and str(job).isdigit() else None,
                startedAt=_date(_field(raw, "startedAt", "started_at")), createdAt=_date(_field(raw, "createdAt", "created_at")),
                completedAt=_date(_field(raw, "completedAt", "completed_at")),
                numericId=_first_id(raw), index=index, unnamed=unnamed, synthetic=False,
                required=raw.get("required"), isRequired=raw.get("isRequired"))


def _sort(check: Dict[str, Any]) -> Tuple[Any, ...]:
    """Sort latest run first, including zero-date queued reruns."""
    pending = _pending(check)
    return (check["startedAt"] or check["createdAt"] or ("9999" if pending else ""),
            1 if pending else 0, check["numericId"], check["completedAt"], check["index"])


def _pending(check: Dict[str, Any]) -> bool:
    """Identify pending checks, including unknown statuses with passing or absent conclusions."""
    return check["status"] in PENDING_STATUSES or (
        check["status"] != "COMPLETED" and (not check["conclusion"] or check["conclusion"] in PASS_CONCLUSIONS))


def _failing(check: Dict[str, Any]) -> bool:
    """Identify non-pending checks without a known passing conclusion."""
    return not _pending(check) and (check["status"] != "COMPLETED" or check["conclusion"] not in PASS_CONCLUSIONS)


def _failing_checks(snapshot: Dict[str, Any]) -> List[Dict[str, Any]]:
    """Return capped public evidence for all failing blocking checks."""
    return [_public_check(check) for check in snapshot["checks"] if _failing(check) and not check["advisory"]]


def _remember_snapshot(ledger: Dict[str, Any], snapshot: Dict[str, Any], args: argparse.Namespace) -> None:
    """Persist the last triaged head and failing checks without advancing monitoring state."""
    if args.command != "triage":
        return
    head, checks = snapshot["headSha"], _failing_checks(snapshot)
    if ledger.get("lastSnapshotHead") != head or ledger.get("lastFailingChecks") != checks:
        ledger.update(lastSnapshotHead=head, lastFailingChecks=checks)
        _save(_paths(args)[0], ledger)


def _advisory(check: Dict[str, Any], ledger: Dict[str, Any]) -> bool:
    """Return whether a name or canonical key is explicitly advisory."""
    if check.get("synthetic") or check.get("unnamed"):
        return False
    return bool({check["name"], check["checkKey"]} & set(ledger["advisoryChecks"]))


def _aggregate(check: Dict[str, Any], ledger: Dict[str, Any]) -> bool:
    """Return whether a name or canonical key is an aggregator."""
    if check.get("synthetic") or check.get("unnamed"):
        return False
    return bool({check["name"], check["checkKey"]} & set(ledger["aggregateChecks"]))


def _validate_pr_objects(data: Dict[str, Any]) -> None:
    """Reject malformed PR wrappers instead of silently treating them as absent."""
    for key in ("data", "repository", "pr", "pullRequest", "pull_request", "snapshot"):
        if data.get(key) is not None and not isinstance(data[key], dict):
            raise MonitorError(2, "invalid-snapshot", "expected a PR object")


def _pr_sources(snapshot: Dict[str, Any]) -> Tuple[Dict[str, Any], ...]:
    """Collect distinct PR containers in outer-to-inner order, guarding wrapper cycles."""
    sources = []
    seen = set()
    pending = [snapshot]
    while pending:
        container = pending.pop()
        if id(container) in seen:
            continue
        seen.add(id(container))
        _validate_pr_objects(container)
        sources.append(container)
        for field in ("pr", "pull_request", "pullRequest", "repository", "data", "snapshot"):
            child = container.get(field)
            if isinstance(child, dict):
                pending.append(child)
    return tuple(sources)


def _normalize(snapshot: Dict[str, Any], ledger: Dict[str, Any],
               expect_any_check: Optional[bool] = None) -> Dict[str, Any]:
    """Normalize raw PR snapshots and select the latest check per canonical key."""
    sources = _pr_sources(snapshot)
    states = [_status(value) for source in sources for value in (source.get("state"), source.get("status"))
              if _status(value) in {"OPEN", "CLOSED", "MERGED"}]
    if len(set(states)) > 1:
        raise MonitorError(2, "invalid-snapshot", "conflicting PR state")
    state = states[0] if states else ""
    heads = []
    for source in sources:
        ref = _obj(source.get("headRef"))
        target = ref.get("target")
        head_obj = _obj(source.get("head"))
        candidates = [source.get("headSha"), source.get("headSHA"), source.get("headRefOid"), source.get("head_sha"),
                      ref.get("oid"), target, _obj(target).get("oid"), ref.get("name"),
                      head_obj.get("sha"), head_obj.get("oid"), head_obj.get("refOid"), source.get("head")]
        heads.extend(value for value in candidates if isinstance(value, str) and re.fullmatch(r"[0-9a-fA-F]{40}", value))
    if not heads:
        raise MonitorError(2, "invalid-snapshot", "missing headSha")
    if len({value.lower() for value in heads}) > 1:
        raise MonitorError(2, "invalid-snapshot", "conflicting headSha")
    head = heads[0]
    mergeables = [_status(source.get("mergeable")) for source in sources
                  if source.get("mergeable") is not None and str(source.get("mergeable")).strip()]
    mergeable = next((value for value in mergeables if value in {"CONFLICTING", "DIRTY"}),
                     "UNKNOWN" if "UNKNOWN" in mergeables else (mergeables[0] if mergeables else ""))
    merge_states = [_status(source.get("mergeStateStatus")) for source in sources
                    if source.get("mergeStateStatus") is not None and str(source.get("mergeStateStatus")).strip()]
    merge_state = "DIRTY" if "DIRTY" in merge_states else (merge_states[0] if merge_states else "")
    if any(source.get("hasConflicts") is not None and not isinstance(source["hasConflicts"], bool) for source in sources):
        raise MonitorError(2, "invalid-snapshot", "malformed hasConflicts")
    has_conflicts = any(source.get("hasConflicts") is True for source in sources)
    raw_checks, check_sources, summaries = [], [], []
    for source_index, source in enumerate(sources):
        for field in ("checks", "statusCheckRollup", "statusChecks"):
            if source.get(field) is not None:
                entries, summary = _check_connection(source[field], field)
                raw_checks.extend(entries)
                check_sources.extend((source_index, field) for _ in entries)
                summaries.append(summary)
        for field in ("threads", "reviewThreads", "reviews", "comments", "issueComments"):
            if field in source:
                _review_connection(source[field], field)
    summary = _merge_summaries(*summaries)
    normalized = [_check(raw, index) for index, raw in enumerate(raw_checks)]
    reserved = {ident for check in normalized if not check["unnamed"] for ident in (check["name"], check["checkKey"])}
    latest: Dict[Tuple[str, Optional[str], Optional[int]], Dict[str, Any]] = {}
    for check in normalized:
        workflow = check["workflowName"]
        if check["unnamed"]:
            fallback = check["name"]
            name, suffix = fallback, 2
            candidate_key = (workflow + "/" if workflow else "") + name
            while name in reserved or candidate_key in reserved:
                name = fallback + "-" + str(suffix)
                suffix += 1
                candidate_key = (workflow + "/" if workflow else "") + name
            reserved.update((name, candidate_key))
            check.update(name=name, checkKey=candidate_key)
            key = (workflow, None, check["index"])
        else:
            key = (workflow, check["name"], None)
        if key not in latest:
            latest[key] = check
            continue
        previous = latest[key]
        if check_sources[check["index"]] != check_sources[previous["index"]]:
            rank, previous_rank = _sort(check)[:-1], _sort(previous)[:-1]
            if rank > previous_rank or (rank == previous_rank and
                                        (_failing(check), _pending(check)) > (_failing(previous), _pending(previous))):
                latest[key] = check
        elif _sort(check) > _sort(previous):
            latest[key] = check
    checks = sorted(latest.values(), key=lambda check: check["checkKey"])
    reported_failing = _summary_count(summary, "failing", "failed")
    if reported_failing > sum(1 for check in checks if _failing(check)):
        name, suffix = "ci-summary", 2
        while name in reserved:
            name = "ci-summary-" + str(suffix)
            suffix += 1
        synthesized = _check(dict(name=name, status="COMPLETED", conclusion="FAILURE"), len(normalized))
        synthesized["synthetic"] = True
        checks.append(synthesized)
        checks.sort(key=lambda check: check["checkKey"])
    pending_summary = bool((summary.get("pending") or 0) + (summary.get("queued") or 0))
    if not checks and summary and not reported_failing and not pending_summary:
        if ((summary.get("passing") is None and summary.get("passed") is None) or
                (summary.get("failing") is None and summary.get("failed") is None) or
                (summary.get("pending") is None and summary.get("queued") is None)):
            raise MonitorError(2, "invalid-snapshot", "incomplete checks summary")
    if (not checks and not reported_failing and not _summary_count(summary, "passing", "passed") and
            (ledger["expectAnyCheck"] if expect_any_check is None else expect_any_check)):
        pending_summary = True
    threads = [entry for field, value in _connection_fields(sources, "reviewThreads", "threads")
               for entry in _review_connection(value, field)]
    review_groups = [_review_connection(value, field) for field, value in _connection_fields(sources, "reviews")]
    reviews = [entry for group in review_groups for entry in group]
    comments = [entry for field, value in _connection_fields(sources, "comments", "issueComments")
                for entry in _review_connection(value, field)]
    return dict(state=state, headSha=str(head), checks=checks, summary=summary, pendingSummary=pending_summary,
                threads=threads, reviews=reviews, reviewGroups=review_groups, comments=comments,
                mergeable=mergeable, mergeStateStatus=merge_state, hasConflicts=has_conflicts)


def _log_text(path: str) -> str:
    """Read a log explicitly supplied by the parent."""
    try:
        return Path(path).expanduser().read_text(encoding="utf-8", errors="replace")
    except OSError as error:
        raise MonitorError(2, "log-unreadable", str(error))


def _log_args(checks: List[Dict[str, Any]], values: List[str]) -> Dict[str, str]:
    """Resolve canonical or unambiguous bare check names for log flags."""
    resolved = {}
    for value in values:
        if "=" in value:
            name, path = value.split("=", 1)
        else:
            name, path = value, ""
        matches = [check for check in checks if check["checkKey"] == name or check["name"] == name]
        if len(matches) != 1:
            raise MonitorError(2, "ambiguous-check" if len(matches) > 1 else "unknown-check", name)
        resolved[matches[0]["checkKey"]] = path
    return resolved


def _capped(value: str) -> str:
    """Cap one evidence line in Unicode characters."""
    return value[:MAX_EVIDENCE_CHARS]


def _excerpt(lines: List[str], max_lines: int = MAX_EXCERPT_LINES, max_bytes: int = MAX_EXCERPT_BYTES) -> List[str]:
    """Cap diagnostic excerpts by lines and UTF-8 bytes."""
    result = []
    size = 0
    for line in lines[:max_lines]:
        line = _capped(line)
        encoded = line.encode("utf-8")
        if size + len(encoded) > max_bytes:
            break
        result.append(line)
        size += len(encoded)
    return result


def _classify(check: Dict[str, Any], log: Optional[str], unavailable: bool, pending: set) -> Dict[str, Any]:
    """Apply ordered per-line diagnostics and then the overall log verdict."""
    evidence = []
    transient = []
    if not check["runId"] or unavailable:
        verdict = "unknown"
    elif log is not None:
        for line in log.splitlines():
            line = PREFIX_RE.sub("", line)
            if HEADER_RE.search(line) or EXIT_RE.search(line):
                continue
            if any(pattern.search(line) for pattern in TRANSIENT_RE):
                transient.append(line)
            elif not WARNING_RE.search(line) and any(pattern.search(line) for pattern in DETERMINISTIC_RE):
                evidence.append(line)
        if evidence:
            verdict = "deterministic"
        elif transient or check["conclusion"] in TRANSIENT_CONCLUSIONS:
            verdict = "transient"
        else:
            verdict = "unknown"
    elif check["runId"] in pending:
        verdict = "run_in_progress"
    else:
        verdict = "needs_logs"
    if verdict == "deterministic":
        primary = _excerpt(evidence)
        rem_lines = MAX_EXCERPT_LINES - len(primary)
        rem_bytes = MAX_EXCERPT_BYTES - sum(len(line.encode("utf-8")) for line in primary)
        secondary = _excerpt(transient, max_lines=rem_lines, max_bytes=rem_bytes)
    elif verdict == "transient":
        primary, secondary = _excerpt(transient), []
    else:
        primary, secondary = [], []
    return dict(verdict=verdict, evidence=primary, transientEvidence=secondary)


def _classify_checks(snapshot: Dict[str, Any], ledger: Dict[str, Any], logs: Dict[str, str], unavailable: set) -> None:
    """Annotate blocking checks and aggregate sibling verdicts."""
    pending = {check["runId"] for check in snapshot["checks"] if check["runId"] and _pending(check)}
    for check in snapshot["checks"]:
        check["advisory"] = _advisory(check, ledger)
        check["derivative"] = False
        check["verdict"] = "pending" if _pending(check) else ("pass" if check["conclusion"] in PASS_CONCLUSIONS else "unknown")
        check["evidence"], check["transientEvidence"] = [], []
        if _failing(check):
            check.update(_classify(check, logs.get(check["checkKey"]), check["checkKey"] in unavailable, pending))
    for check in snapshot["checks"]:
        if not _failing(check) or check["advisory"] or not _aggregate(check, ledger) or not check["runId"]:
            continue
        siblings = [item for item in snapshot["checks"] if item is not check and item["runId"] == check["runId"]
                    and not item["advisory"] and _failing(item) and not _aggregate(item, ledger)]
        if not siblings:
            continue
        check["derivative"] = True
        verdicts = [item["verdict"] for item in siblings]
        if any(_pending(item) or item["verdict"] in {"needs_logs", "run_in_progress"} for item in siblings):
            check["verdict"] = "run_in_progress"
        elif "deterministic" in verdicts:
            check["verdict"] = "deterministic"
        elif "unknown" in verdicts:
            check["verdict"] = "unknown"
        else:
            check["verdict"] = "transient"
        check["evidence"] = _excerpt([line for item in siblings for line in item["evidence"]])
        check["transientEvidence"] = []
    for check in snapshot["checks"]:
        if _failing(check) and not check["advisory"] and not check["derivative"]:
            check["itemSignature"] = "check:" + check["checkKey"] if check["verdict"] in {"deterministic", "unknown"} else None
        else:
            check["itemSignature"] = None


# endregion


# region Review and comment normalization


def _ignored(body: str, author: str = "") -> bool:
    """Ignore known bot banners, marker bodies and pure acknowledgements."""
    return author.lower() in INFORMATIONAL_AUTHORS or "<!-- pr_code:related -->" in body or "<!-- fst-pr-monitor -->" in body or bool(ACK_RE.fullmatch(body.strip()))


def _item(kind: str, key: str, body: str, author: str, actionable: bool) -> Dict[str, Any]:
    """Build a canonical review/comment item."""
    return dict(kind=kind, key=key, body=body, author=author, actionable=actionable)


def _thread(raw: Any, label: str) -> Dict[str, Any]:
    """Unwrap an edge or GraphQL review thread, rejecting malformed entries."""
    if not isinstance(raw, dict) or ("node" in raw and not isinstance(raw["node"], dict)):
        raise MonitorError(2, "invalid-snapshot", "malformed " + label + " entry")
    return raw.get("node", raw)


def _thread_author(thread: Dict[str, Any]) -> str:
    """Return an explicit thread author or the first non-marker comment author."""
    author = _login(thread.get("author") or thread.get("user"))
    if author:
        return author
    comments = [_thread(raw, "thread comments") for raw in _review_connection(thread.get("comments"), "thread comments")]
    comments = [comment for comment in comments if comment and "<!-- fst-pr-monitor -->" not in str(comment.get("body") or "")]
    comments = [comment for _, comment in sorted(enumerate(comments), key=lambda pair: (
        _date(pair[1].get("createdAt") or pair[1].get("submittedAt")),
        _id(pair[1].get("databaseId") or pair[1].get("id")), pair[0]))]
    return _login(comments[0].get("author") or comments[0].get("user")) if comments else ""


def _review_key(author: str, identifier: Any, body: str) -> str:
    """Build the exact edit-sensitive review key."""
    return "review:%s:%s:%s" % (author, identifier or "", _sha(body) if body.strip() else "empty")


def _review_state(review: Dict[str, Any]) -> str:
    """Return the normalized decisive or informational review state."""
    return _status(review.get("state") or review.get("status"))


def _review_identity(review: Dict[str, Any]) -> Tuple[str, str, str, str, str]:
    """Identify mirrored reviews while retaining different edits and states."""
    author = _login(review.get("author") or review.get("user"))
    return (author.lower(), _review_state(review), str(_field(review, "id", "databaseId") or ""),
            _date(review.get("submittedAt") or review.get("createdAt")), str(review.get("body") or "").strip())


def _ranked_reviews(groups: List[List[Any]]) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
    """Deduplicate mirrors and rank decisive reviews within, then across, source groups."""
    reviews = []
    seen = set()
    latest: Dict[Any, List[Tuple[Tuple[str, int], Dict[str, Any]]]] = {}
    for group_index, group in enumerate(groups):
        group_latest = {}
        for index, raw in enumerate(group):
            review = _thread(raw, "reviews")
            if not review:
                continue
            identity = _review_identity(review)
            if identity not in seen:
                seen.add(identity)
                reviews.append(review)
            if _review_state(review) not in {"APPROVED", "CHANGES_REQUESTED", "DISMISSED"}:
                continue
            author = _login(review.get("author") or review.get("user"))
            author_key = author.lower() if author else ("", group_index, index)
            date = _date(review.get("submittedAt") or review.get("createdAt"))
            numeric_id = next((value for value in (_id(review.get("databaseId")), _id(review.get("id"))) if value), 0)
            rank = (date, numeric_id, index)
            if author_key not in group_latest or rank > group_latest[author_key][0]:
                group_latest[author_key] = (rank, review)
        for author_key, (rank, review) in group_latest.items():
            latest.setdefault(author_key, []).append((rank[:2], review))
    decisive = []
    for candidates in latest.values():
        maximum = max(rank for rank, _ in candidates)
        tied = [review for rank, review in candidates if rank == maximum]
        changes = [review for review in tied if _review_state(review) == "CHANGES_REQUESTED"]
        decisive.extend(changes if changes else tied[:1])
    return reviews, decisive


def _reviews(snapshot: Dict[str, Any], ledger: Dict[str, Any]) -> Tuple[List[Dict[str, Any]], List[str]]:
    """Classify threads, decisive reviews, and top-level comments."""
    items = []
    warnings = []
    threads = [_thread(raw, "threads") for raw in snapshot["threads"]]
    for thread in threads:
        if thread.get("isResolved") is True or thread.get("isOutdated") is True:
            continue
        raw_comments = _review_connection(thread.get("comments"), "thread comments")
        if not raw_comments:
            raise MonitorError(2, "invalid-snapshot", "incomplete review thread comments")
        comments = [_thread(raw, "thread comments") for raw in raw_comments]
        comments = [comment for comment in comments if "<!-- fst-pr-monitor -->" not in str(comment.get("body") or "")]
        if not comments:
            continue
        comments.sort(key=lambda comment: (_date(comment.get("createdAt") or comment.get("submittedAt")), _id(comment.get("databaseId") or comment.get("id"))))
        latest = comments[-1]
        body = str(latest.get("body") or "")
        author = _login(latest.get("author") or latest.get("user"))
        if _ignored(body, author):
            continue
        identifier = _field(latest, "id", "databaseId") or _field(latest, "commentId")
        key = "thread:%s:%s:%s" % (_field(thread, "id", "threadId") or "", identifier or "", _sha(body))
        items.append(_item("thread", key, body, author, True))
    reviews, decisive = _ranked_reviews(snapshot.get("reviewGroups", [snapshot["reviews"]]))
    for review in decisive:
        if _review_state(review) != "CHANGES_REQUESTED":
            continue
        author = _login(review.get("author") or review.get("user"))
        if author.lower() in INFORMATIONAL_AUTHORS:
            continue
        warnings.append("awaiting-re-review")
        body = str(review.get("body") or "")
        if not body.strip():
            if author and any(_thread_author(thread).lower() == author.lower() for thread in threads):
                continue
        if _ignored(body, author):
            continue
        key = _review_key(author, _field(review, "id", "databaseId"), body)
        items.append(_item("review", key, body, author, bool(body.strip())))
    for review in reviews:
        state = _review_state(review)
        if state not in {"COMMENTED", "APPROVED"}:
            continue
        author = _login(review.get("author") or review.get("user"))
        body = str(review.get("body") or "")
        if not body.strip() or _ignored(body, author):
            continue
        key = _review_key(author, _field(review, "id", "databaseId"), body)
        if not any(item["key"] == key for item in items):
            items.append(_item("review", key, body, author, False))
    for raw in snapshot["comments"]:
        comment = _thread(raw, "comments")
        body = str(comment.get("body") or "")
        author = _login(comment.get("author") or comment.get("user"))
        if not body.strip() or _ignored(body, author):
            continue
        key = "comment:%s:%s" % (_field(comment, "id", "databaseId", "commentId") or "", _sha(body))
        items.append(_item("comment", key, body, author, False))
    unique = {}
    for item in items:
        key = item["key"]
        if item["kind"] == "review":
            _, author, identifier = key.split(":", 2)
            key = "review:%s:%s" % (author.lower(), identifier)
        if key not in unique:
            unique[key] = item
    items = list(unique.values())
    for item in items:
        disposition = _disposition(ledger, item["key"])
        item["disposition"] = disposition
        if disposition == "actionable":
            item["actionable"] = True
        elif disposition in {"addressed", "informational", "declined"}:
            item["actionable"] = False
            if disposition == "declined" and "declined-comments" not in warnings:
                warnings.append("declined-comments")
    return items, list(dict.fromkeys(warnings))


def _disposition(ledger: Dict[str, Any], key: str) -> Optional[str]:
    """Read a persisted disposition, accepting a simple legacy value."""
    value = ledger["handledItems"].get(key)
    return value.get("disposition") if isinstance(value, dict) else value


def _record_item(ledger: Dict[str, Any], key: str, disposition: str, note: str = "") -> None:
    """Persist an item disposition and optional parent note."""
    ledger["handledItems"][key] = dict(disposition=disposition, note=note)


# endregion


# region Git tree and ancestry gates


def _head(path: Path) -> str:
    """Read and validate a full local commit SHA."""
    head = _git_text(path, ["rev-parse", "HEAD"])
    if not re.fullmatch(r"[0-9a-fA-F]{40}", head):
        raise MonitorError(3, "git-failed", "HEAD is not a 40-character Git object")
    return head


def _tree(path: Path, head: str) -> str:
    """Read a commit tree without trusting caller text."""
    return _git_text(path, ["rev-parse", head + "^{tree}"])


def _ancestor(path: Path, expected: str, head: str) -> bool:
    """Return whether expected is an ancestor of head."""
    result = _git(path, ["merge-base", "--is-ancestor", expected, head])
    if result.returncode not in (0, 1):
        raise MonitorError(3, "git-failed", (result.stderr or "").strip())
    return result.returncode == 0


def has_merge_head(path: Path) -> bool:
    """Check MERGE_HEAD via Git, including linked worktrees."""
    return _git(path, ["rev-parse", "--verify", "--quiet", "MERGE_HEAD"]).returncode == 0


def snapshot_worktree_tree(path: Path) -> str:
    """Capture the exact prospective commit tree without mutating the real index."""
    path = Path(path).resolve()
    index = _git_text(path, ["rev-parse", "--git-path", "index"])
    index_path = Path(index)
    if not index_path.is_absolute():
        index_path = path / index_path
    with tempfile.TemporaryDirectory() as temp:
        tmp_index = Path(temp) / "index"
        if index_path.exists():
            shutil.copy2(str(index_path), str(tmp_index))
        else:
            env = dict(os.environ, GIT_INDEX_FILE=str(tmp_index))
            result = _git(path, ["read-tree", "HEAD"], env)
            if result.returncode:
                raise MonitorError(3, "git-failed", (result.stderr or "").strip())
        env = dict(os.environ, GIT_INDEX_FILE=str(tmp_index))
        for command in (["add", "-A"], ["write-tree"]):
            result = _git(path, command, env)
            if result.returncode:
                raise MonitorError(3, "git-failed", (result.stderr or "").strip())
        tree = _text(result)
    if not re.fullmatch(r"[0-9a-fA-F]{40}", tree):
        raise MonitorError(3, "git-failed", "write-tree did not return a 40-character tree")
    return tree


def _clean(path: Path) -> bool:
    """Check tracked and untracked cleanliness, including unmerged state."""
    return not _git_text(path, ["status", "--porcelain=v1", "--untracked-files=all"]) and not has_merge_head(path)


def _verify_commit(path: Path, ledger: Dict[str, Any], head: str) -> None:
    """Verify a forward commit and its exact validated tree."""
    if head == ledger["expectedHead"]:
        raise MonitorError(3, "unchanged-head")
    if not _ancestor(path, ledger["expectedHead"], head):
        raise MonitorError(3, "non-fast-forward-head")
    if _tree(path, head) != ledger["activeFix"]["validatedTree"]:
        raise MonitorError(3, "tree-mismatch")
    if not _clean(path):
        raise MonitorError(3, "dirty-worktree")


def _candidate(path: Path, ledger: Dict[str, Any]) -> str:
    """Verify candidate HEAD and capture the exact working tree."""
    active = _active(ledger, "fixing")
    head = _head(path)
    head_tree = _tree(path, head)
    if active["bouncedHead"] is None:
        if head != ledger["expectedHead"]:
            raise MonitorError(3, "head-mismatch")
    else:
        if head == ledger["expectedHead"] or not _ancestor(path, ledger["expectedHead"], head):
            raise MonitorError(3, "non-fast-forward-head")
        if head != active["bouncedHead"] and head_tree != active["bouncedTree"]:
            raise MonitorError(3, "head-mismatch")
    tree = snapshot_worktree_tree(path)
    if head == ledger["expectedHead"] and tree == head_tree and not has_merge_head(path):
        raise MonitorError(3, "no-diff-candidate")
    active["candidateTree"], active["candidateHead"] = tree, head
    return tree


def _validation_cap(ledger: Dict[str, Any]) -> bool:
    """Increment validation attempts and report whether the cap was reached."""
    active = ledger["activeFix"]
    active["validationAttempts"] += 1
    return active["validationAttempts"] >= ledger["budgets"]["maxValidationAttempts"]


# endregion


if __name__ == "__main__":
    sys.exit(main())
