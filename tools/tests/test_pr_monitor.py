"""Hermetic tests for continuous PR monitoring and tree-bound remediation."""

from __future__ import annotations

import contextlib
import hashlib
import io
import json
import os
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

from tools import pr_code, pr_monitor, tandem_signoff

CONFIG = str(Path(__file__).resolve().parent.parent / "pr_repos.json")
PR = "https://github.com/SFenton/FestivalNativeApps/pull/932"
SERVICE = "https://github.com/SFenton/FortniteFestivalLeaderboardScraper/pull/2"
HEAD = "a" * 40
OTHER = "b" * 40
THIRD = "c" * 40


def _check(name="inventory", conclusion="SUCCESS", status="COMPLETED", **kwargs):
    """Create a normalized check with optional GitHub fields."""
    return dict(name=name, conclusion=conclusion, status=status, **kwargs)


def _snapshot(checks=None, **kwargs):
    """Create an isolated PR snapshot."""
    data = dict(headSha=HEAD, state="OPEN", checks=checks if checks is not None else [_check()])
    data.update(kwargs)
    return data


def _sha(body):
    """Return the spec's edit-sensitive SHA-8."""
    return hashlib.sha256(body.strip().encode("utf-8")).hexdigest()[:8]


class MonitorTests(unittest.TestCase):
    """Exercise every decision and mutation using explicit configuration."""

    def setUp(self):
        """Create an external state directory and isolated Git environment."""
        self.temp = TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.state = self.root / "state"
        self.env = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1",
                        GIT_AUTHOR_NAME="Monitor", GIT_AUTHOR_EMAIL="monitor@example.invalid",
                        GIT_COMMITTER_NAME="Monitor", GIT_COMMITTER_EMAIL="monitor@example.invalid")
        self.addCleanup(self.temp.cleanup)
        self.env_patch = mock.patch.dict(os.environ, self.env)
        self.env_patch.start()
        self.addCleanup(self.env_patch.stop)

    def call(self, command, *args, pr=PR, config=CONFIG, stdin=None, state=True):
        """Invoke the real CLI parser and return its code and sole JSON object."""
        argv = [command, "--pr", pr, "--config", str(config), "--json"]
        if state:
            argv += ["--state-dir", str(self.state)]
        argv += list(str(arg) for arg in args)
        output = io.StringIO()
        with contextlib.redirect_stdout(output), mock.patch.object(sys, "stdin", io.StringIO(stdin or "")):
            code = pr_monitor.main(argv)
        lines = output.getvalue().splitlines()
        self.assertEqual(len(lines), 1, lines)
        data = json.loads(lines[0])
        self.assertEqual(data["schema"], pr_monitor.SCHEMA)
        return code, data

    def snapshot(self, data, name="snapshot.json"):
        """Write a snapshot outside the repository."""
        path = self.root / name
        path.write_text(json.dumps(data), encoding="utf-8")
        return path

    def log(self, text, name="log.txt"):
        """Write a diagnostic log outside the repository."""
        path = self.root / name
        path.write_text(text, encoding="utf-8")
        return path

    def advisory_config(self):
        """Configure one advisory sibling for stateful triage."""
        config = {"repos": [{"key": "app", "slug": "SFenton/FestivalNativeApps",
                              "mustExistChecks": ["inventory"], "advisoryChecks": ["sibling"]}]}
        return self.log(json.dumps(config), "advisory.json")

    def init(self, head=HEAD, pr=PR, *flags):
        """Initialize an external ledger."""
        return self.call("init", "--head", head, *flags, pr=pr)

    def triage(self, data=None, *flags, pr=PR):
        """Run triage with an explicit fixture."""
        return self.call("triage", "--snapshot", self.snapshot(data or _snapshot()), *flags, pr=pr)

    def inspect(self, data=None, *flags, pr=PR):
        """Run stateless triage with an explicit fixture."""
        return self.call("inspect", "--snapshot", self.snapshot(data or _snapshot()), *flags, pr=pr)

    def ledger(self):
        """Read the external ledger."""
        return json.loads((self.state / "SFenton__FestivalNativeApps__pr-932.json").read_text())

    def git(self, worktree, *args, check=True):
        """Run isolated Git without consulting global config."""
        result = subprocess.run(["git", "-C", str(worktree)] + list(args), env=self.env,
                                capture_output=True, text=True, check=False)
        if check:
            self.assertEqual(result.returncode, 0, result.stderr)
        return result

    def worktree(self):
        """Create an isolated Git worktree with explicit local identity."""
        worktree = self.root / "repo"
        worktree.mkdir()
        self.git(worktree, "init")
        self.git(worktree, "config", "user.name", "Monitor")
        self.git(worktree, "config", "user.email", "monitor@example.invalid")
        self.git(worktree, "config", "commit.gpgsign", "false")
        (worktree / "tracked").write_text("initial\n")
        self.git(worktree, "add", "-A")
        self.git(worktree, "commit", "-m", "initial")
        return worktree

    def edit(self, worktree, text="edited\n"):
        """Change a tracked file without staging."""
        (worktree / "tracked").write_text(text)

    def commit(self, worktree, message="fix"):
        """Commit staged and unstaged changes forward."""
        self.git(worktree, "add", "-A")
        self.git(worktree, "commit", "-m", message)
        return self.git(worktree, "rev-parse", "HEAD").stdout.strip()

    def start(self, worktree, *items):
        """Initialize and start a fix for a real HEAD."""
        head = self.git(worktree, "rev-parse", "HEAD").stdout.strip()
        self.init(head)
        flags = [part for item in (items or ("check:build",)) for part in ("--item", item)]
        self.assertEqual(self.call("record-fix-start", *flags)[0], 0)
        return head

    def candidate(self, worktree):
        """Record a working-tree candidate."""
        return self.call("record-candidate", "--worktree", worktree)

    def verdict(self, worktree, text="VALIDATION: PASS"):
        """Run the real validator and tree gate."""
        return self.call("record-validation", "--worktree", worktree, "--verdict-file", self.log(text, "verdict.txt"))

    # region Ledger and init

    def test_init_atomic_idempotent_reset_and_ownership(self):
        self.assertEqual(self.init(HEAD, PR, "--thread-owner", "parent")[0], 0)
        self.assertTrue((self.state / "artifacts" / "SFenton__FestivalNativeApps__pr-932").is_dir())
        self.call("record-comment", "--item", "comment:1", "--as", "declined")
        self.call("record-watch")
        self.assertEqual(self.init(HEAD, PR, "--thread-owner", "parent")[0], 0)
        self.assertEqual(self.ledger()["handledItems"]["comment:1"]["disposition"], "declined")
        self.assertEqual(self.init(HEAD)[1]["reason"], "owner-mismatch")
        self.assertEqual(self.init(HEAD, PR, "--thread-owner", "different")[0], 3)
        self.assertEqual(self.init(OTHER, PR, "--thread-owner", "parent")[0], 3)
        self.assertEqual(self.call("record-unwatch", "--reason", "clean")[0], 0)
        self.assertEqual(self.init(HEAD, PR, "--thread-owner", "parent")[1]["reason"], "ledger-terminal")
        self.assertEqual(self.init(OTHER, PR, "--reset")[0], 0)
        self.assertEqual(self.ledger()["threadOwner"], "")
        self.assertEqual(self.ledger()["handledItems"], {})
        self.assertEqual(self.ledger()["pushedHeads"], [OTHER])
        self.assertEqual(self.ledger()["counters"]["totalWakes"], 0)
        self.assertEqual(self.ledger()["phase"], "pre_watch")
        previous = (self.state / "SFenton__FestivalNativeApps__pr-932.json").read_bytes()
        with mock.patch.object(pr_monitor.os, "replace", side_effect=OSError("denied")):
            self.assertEqual(self.call("record-watch")[1]["reason"], "ledger-write-failed")
        self.assertEqual((self.state / "SFenton__FestivalNativeApps__pr-932.json").read_bytes(), previous)
        self.assertEqual(self.call("status")[0], 0)

    def test_init_reset_requires_renewed_merged_authorization_and_refreshes_owner(self):
        self.assertEqual(self.init(HEAD, PR, "--watch-until", "merged", "--auto-merge-enabled",
                                   "--thread-owner", "old-owner")[0], 0)
        self.assertEqual(self.ledger()["watchUntil"], "merged")
        self.assertEqual(self.ledger()["threadOwner"], "old-owner")
        self.assertEqual(self.init(OTHER, PR, "--reset")[0], 0)
        self.assertEqual(self.ledger()["watchUntil"], "checks")
        self.assertEqual(self.ledger()["threadOwner"], "")
        self.assertEqual(self.init(OTHER, PR, "--reset", "--watch-until", "merged", "--auto-merge-enabled",
                                   "--thread-owner", "old-owner")[0], 0)
        self.assertEqual(self.ledger()["watchUntil"], "merged")
        previous = (self.state / "SFenton__FestivalNativeApps__pr-932.json").read_bytes()
        code, result = self.init(OTHER, PR, "--reset", "--watch-until", "merged")
        self.assertEqual((code, result["reason"]), (2, "merged-watch-requires-auto-merge"))
        self.assertEqual((self.state / "SFenton__FestivalNativeApps__pr-932.json").read_bytes(), previous)
        self.assertEqual(self.ledger()["watchUntil"], "merged")
        self.assertEqual(self.ledger()["threadOwner"], "old-owner")
        code, result = self.init(OTHER, PR, "--reset", "--watch-until", "merged", "--auto-merge-enabled",
                                 "--thread-owner", "new-owner")
        self.assertEqual((code, result["action"]), (0, "init"))
        self.assertEqual(self.ledger()["watchUntil"], "merged")
        self.assertEqual(self.ledger()["threadOwner"], "new-owner")
        self.assertEqual(self.init(OTHER, PR, "--reset")[0], 0)
        self.assertEqual(self.ledger()["watchUntil"], "checks")
        self.assertEqual(self.ledger()["threadOwner"], "")

    def test_init_reset_refreshes_repo_policy_lists(self):
        config = self.log(json.dumps({"repos": [{
            "key": "app", "slug": "SFenton/FestivalNativeApps", "mustExistChecks": ["old-check"],
            "advisoryChecks": ["old-advice"], "aggregateChecks": ["old-aggregate"], "expectAnyCheck": False,
        }]}), "old-policy.json")
        self.assertEqual(self.call("init", "--head", HEAD, config=config)[0], 0)
        self.assertEqual(self.ledger()["mustExistChecks"], ["old-check"])
        self.assertEqual(self.ledger()["advisoryChecks"], ["old-advice"])
        self.assertEqual(self.ledger()["aggregateChecks"], ["old-aggregate"])
        self.assertFalse(self.ledger()["expectAnyCheck"])
        self.assertEqual(self.init(OTHER, PR, "--reset")[0], 0)
        self.assertEqual(self.ledger()["mustExistChecks"], ["inventory"])
        self.assertEqual(self.ledger()["advisoryChecks"], [])
        self.assertEqual(self.ledger()["aggregateChecks"], ["apple-ci"])
        self.assertTrue(self.ledger()["expectAnyCheck"])

    def test_fresh_init_persists_no_expect_any_check_for_service_triage(self):
        self.assertFalse(self.state.exists())
        code, result = self.init(HEAD, SERVICE, "--no-expect-any-check")
        self.assertEqual((code, result["action"]), (0, "init"))
        self.assertIs(result["ledger"]["expectAnyCheck"], False)
        ledger_path = self.state / "SFenton__FortniteFestivalLeaderboardScraper__pr-2.json"
        self.assertIs(json.loads(ledger_path.read_text())["expectAnyCheck"], False)

        code, result = self.triage(_snapshot({"passing": 0, "failing": 0, "pending": 0}), pr=SERVICE)
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        code, result = self.triage(_snapshot({"failing": 0, "pending": 0}), pr=SERVICE)
        self.assertEqual((code, result["action"], result["reason"], result["message"]),
                         (2, "refused", "invalid-snapshot", "incomplete checks summary"))

    def test_invalid_config_missing_ledger_and_inspect_no_write(self):
        bad = self.log("{bad", "bad.json")
        self.assertEqual(self.call("init", "--head", HEAD, config=bad)[0:2], (2, {
            "schema": pr_monitor.SCHEMA, "action": "refused", "reason": "invalid-config",
            "message": str(bad) + ": Expecting property name enclosed in double quotes: line 1 column 2 (char 1)",
            "shouldWatch": False, "shouldUnwatch": False,
        }))
        self.assertEqual(self.call("status")[1]["reason"], "ledger-missing")
        self.assertEqual(self.init(HEAD, PR, "--watch-until", "merged")[0], 2)
        self.assertEqual(self.init(HEAD, PR, "--watch-until", "merged", "--auto-merge-enabled")[0], 0)
        self.assertEqual(self.ledger()["watchUntil"], "merged")
        self.assertEqual(self.inspect()[0], 0)
        self.assertEqual(len(list(self.state.glob("*.json"))), 1)
        isolated = self.root / "stateless"
        self.assertEqual(self.call("inspect", "--snapshot", self.snapshot(_snapshot()), "--state-dir", isolated)[0], 0)
        self.assertFalse(isolated.exists())

    def test_missing_or_invalid_snapshot_head_never_falls_back(self):
        self.init()
        self.call("record-watch")
        for head in (None, "", "invalid"):
            with self.subTest(head=head):
                data = _snapshot(headSha=head)
                code, result = self.triage(data)
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "missing headSha"))
        data = _snapshot()
        del data["headSha"]
        self.assertEqual(self.inspect(data)[0:2], (2, {
            "schema": pr_monitor.SCHEMA, "action": "refused", "reason": "invalid-snapshot",
            "message": "missing headSha", "shouldWatch": False, "shouldUnwatch": False,
        }))
        data = _snapshot(headRef={"target": {"oid": HEAD}})
        del data["headSha"]
        self.assertEqual(self.inspect(data)[0], 0)

    def test_refuses_state_inside_git_worktree(self):
        worktree = self.worktree()
        self.assertEqual(self.call("init", "--head", HEAD, "--state-dir", worktree / "state")[1]["reason"], "unsafe-state-path")
        self.assertFalse((worktree / "state").exists())

    # endregion

    # region Precedence and wake accounting

    def test_terminal_preempts_busy_and_wake_budgets(self):
        self.init()
        self.call("record-fix-start", "--item", "conflict")
        for state, action in (("MERGED", "terminate_merged"), ("CLOSED", "terminate_closed")):
            code, data = self.triage(_snapshot(state=state), "--wake")
            self.assertEqual((code, data["action"]), (0, action))
            self.assertEqual(self.ledger()["counters"]["totalWakes"], 0)
        self.assertEqual(self.triage(_snapshot(), "--wake")[1]["reason"], "busy")
        self.assertEqual(self.ledger()["counters"]["totalWakes"], 0)
        self.call("record-watch", "--ended")
        self.assertEqual(self.ledger()["phase"], "fixing")
        self.call("record-abort", "--reason", "test")
        self.call("record-watch")
        self.assertEqual(self.triage(_snapshot(headSha=OTHER), "--wake")[1]["reason"], "foreign-head")
        self.assertEqual(self.ledger()["counters"]["totalWakes"], 1)
        ledger = self.ledger()
        ledger["counters"]["totalWakes"] = 25
        pr_monitor._save(self.state / "SFenton__FestivalNativeApps__pr-932.json", ledger)
        self.assertEqual(self.triage(_snapshot(), "--wake")[1]["reason"], "max-total-wakes-exceeded")
        self.assertEqual(self.ledger()["counters"]["totalWakes"], 26)

    def test_stale_heads_and_watch_end_in_fixing_and_pushing(self):
        self.init()
        ledger = self.ledger()
        ledger["pushedHeads"].append(OTHER)
        pr_monitor._save(self.state / "SFenton__FestivalNativeApps__pr-932.json", ledger)
        self.assertEqual(self.triage(_snapshot(headSha=OTHER), "--wake")[0], 20)
        self.call("record-watch")
        self.assertEqual(self.triage(_snapshot(headSha=OTHER), "--wake")[1]["reason"], "stale-head-wake")
        self.assertEqual(self.ledger()["counters"]["totalWakes"], 0)
        self.call("record-fix-start", "--item", "conflict")
        self.call("record-watch", "--ended")
        self.assertEqual(self.ledger()["phase"], "fixing")
        ledger = self.ledger()
        ledger["phase"], ledger["watching"] = "pushing", True
        pr_monitor._save(self.state / "SFenton__FestivalNativeApps__pr-932.json", ledger)
        self.call("record-watch", "--ended")
        self.assertEqual(self.ledger()["phase"], "pushing")
        self.assertFalse(self.ledger()["watching"])

    def test_comment_classification_precedes_inspect_logs(self):
        self.init()
        self.call("record-watch")
        data = _snapshot([_check("build", "FAILURE", runId="42")],
                         comments=[{"id": "1", "body": "Please fix this", "author": {"login": "SFenton"}}])
        code, result = self.triage(data, "--wake")
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        key = result["items"][0]["key"]
        self.call("record-comment", "--item", key, "--as", "informational")
        code, result = self.triage(data)
        self.assertEqual((code, result["action"]), (11, "inspect_logs"))
        self.assertEqual(self.ledger()["counters"]["totalWakes"], 1)

    # endregion

    # region Checks and deduplication

    def test_registry_and_required_check_behavior(self):
        self.assertEqual(self.inspect(_snapshot([]))[0], 20)
        self.assertEqual(self.inspect(_snapshot([_check("unit")]), "--must-exist-check", "inventory")[0], 20)
        self.init()
        self.call("record-watch")
        self.assertEqual(self.triage(_snapshot([_check("unit")]), "--wake")[1]["reason"], "required-check-missing")
        self.assertEqual(self.triage(_snapshot([_check("unit", "FAILURE", isRequired=False)]))[0], 10)
        self.assertEqual(self.triage(_snapshot([_check("inventory"), _check("advice", "FAILURE")]))[0], 10)
        self.assertEqual(self.inspect(_snapshot([_check("inventory"), _check("advice", "FAILURE")]),
                                      "--advisory-check", "advice")[1]["advisoryFailures"][0]["name"], "advice")
        self.assertEqual(self.inspect(_snapshot([_check("inventory"), _check("unit", "ACTION_REQUIRED")]))[1]["reason"], "action-required")
        self.assertEqual(self.inspect(_snapshot([]), pr=SERVICE)[0], 20)
        self.init(HEAD, SERVICE)
        self.call("record-watch", pr=SERVICE)
        self.assertEqual(self.triage(_snapshot([]), "--wake", pr=SERVICE)[0], 21)
        self.assertEqual(self.triage(_snapshot([_check("unit")]), pr=SERVICE)[0], 0)

    def test_latest_zero_dates_pending_siblings_and_aggregates(self):
        old = _check("build", "FAILURE", workflowName="native", runId="42", startedAt="2026-01-01T00:00:00Z", databaseId=10)
        new = _check("build", "", "QUEUED", workflowName="native", runId="43", startedAt="0001-01-01T00:00:00Z", databaseId=11)
        result = self.inspect(_snapshot([_check(), old, new]))[1]
        self.assertEqual(len([check for check in result["checks"] if check["name"] == "build"]), 1)
        self.assertEqual(result["checks"][1]["runId"], "43")
        self.assertEqual(self.inspect(_snapshot([_check(), _check("android-unit", "FAILURE", runId="7"),
                                                 _check("windows", "", "IN_PROGRESS", runId="7")]))[0], 20)
        self.init()
        self.call("record-watch")
        self.assertEqual(self.triage(_snapshot([_check(), _check("android-unit", "FAILURE", runId="7"),
                                               _check("windows", "", "IN_PROGRESS", runId="7")]))[0], 21)
        log = self.log("No space left on device\n")
        data = _snapshot([_check(), _check("apple-ci", "FAILURE", runId="5"),
                          _check("build", "FAILURE", runId="5")])
        code, result = self.triage(data, "--log", "build=" + str(log))
        self.assertEqual((code, result["action"], result["rerunKeys"]), (12, "rerun_checks", ["run:5"]))
        agg = next(check for check in result["checks"] if check["name"] == "apple-ci")
        self.assertEqual((agg["derivative"], agg["verdict"]), (True, "transient"))
        self.assertEqual(result["itemSignatures"], [])
        self.assertEqual(self.triage(_snapshot([_check(), _check("apple-ci", "FAILURE", runId="8")])),
                         self.triage(_snapshot([_check(), _check("apple-ci", "FAILURE", runId="8")])))
        self.assertEqual(self.triage(_snapshot([_check(), _check("apple-ci", "FAILURE", runId="8")]))[0], 11)

    def test_aggregator_inherits_deterministic_unknown_and_pending(self):
        checks = [_check(), _check("apple-ci", "FAILURE", runId="8"),
                  _check("one", "FAILURE", runId="8"), _check("two", "FAILURE", runId="8")]
        log1 = self.log("XCTAssertEqual failed\n", "one.txt")
        log2 = self.log("plain output\n", "two.txt")
        result = self.inspect(_snapshot(checks), "--log", "one=" + str(log1), "--log", "two=" + str(log2))[1]
        self.assertEqual(next(check for check in result["checks"] if check["name"] == "apple-ci")["verdict"], "deterministic")
        self.assertEqual(result["itemSignatures"], ["check:one", "check:two"])
        result = self.inspect(_snapshot(checks), "--log", "one=" + str(log2), "--log", "two=" + str(log2))[1]
        self.assertEqual(next(check for check in result["checks"] if check["name"] == "apple-ci")["verdict"], "unknown")
        self.assertEqual(self.inspect(_snapshot(checks), "--log", "one=" + str(log1))[0], 11)

    def test_count_only_and_raw_formats(self):
        self.assertEqual(self.inspect(_snapshot({"passing": 2, "failing": 1, "pending": 0}))[0], 10)
        self.assertEqual(self.inspect(_snapshot({"passing": 0, "failing": 0, "pending": 1}))[0], 20)
        self.assertEqual(self.inspect(_snapshot({"passing": 2, "failing": 0, "pending": 0}))[0], 20)
        self.assertEqual(self.inspect(_snapshot({"passing": 2, "failing": 0, "pending": 0}), pr=SERVICE)[0], 0)
        gh = {"state": "OPEN", "headRefOid": HEAD, "statusCheckRollup": [
            {"__typename": "StatusContext", "context": "inventory", "state": "SUCCESS"},
            {"__typename": "CheckRun", "name": "build", "workflowName": "native", "status": "COMPLETED",
             "conclusion": "FAILURE", "detailsUrl": "https://github.com/o/r/actions/runs/10/job/11"}],
              "reviewThreads": [], "reviews": [], "comments": []}
        code, result = self.inspect(gh)
        self.assertEqual(code, 11)
        self.assertEqual(result["checksToInspect"][0]["checkKey"], "native/build")
        self.assertEqual(result["checksToInspect"][0]["runId"], "10")
        self.assertEqual(result["checksToInspect"][0]["jobId"], "11")
        self.assertEqual(self.inspect({"data": {"pullRequest": gh}})[0], 11)

    def test_partial_count_only_summaries_fail_closed(self):
        self.init()
        self.init(HEAD, SERVICE)
        for pr in (PR, SERVICE):
            for summary in ({"passing": 1}, {"passing": 1, "failing": 0}, {"passing": 1, "pending": 0},
                            {"passing": 0}, {"passing": 1, "failing": None, "pending": 0},
                            {"passing": 1, "failing": 0, "pending": None},
                            {"passed": 1, "failed": 0}, {"passed": 1, "queued": 0},
                            {"failing": 0, "pending": 0}, {"failed": 0, "queued": 0},
                            {"passing": None, "failing": 0, "pending": 0}):
                with self.subTest(pr=pr, summary=summary):
                    for snapshot in (_snapshot(summary), _snapshot({"checks": [], "summary": summary})):
                        for command in (self.inspect, self.triage):
                            for flags in ((), ("--no-expect-any-check",)):
                                with self.subTest(command=command.__name__, flags=flags):
                                    code, result = command(snapshot, *flags, pr=pr)
                                    self.assertEqual((code, result["action"], result.get("reason"), result.get("message")),
                                                     (2, "refused", "invalid-snapshot", "incomplete checks summary"))
        for summary, code, action in (({"failing": 1}, 10, "delegate_fix"), ({"pending": 1}, 20, "watch"),
                                      ({"failed": 1}, 10, "delegate_fix"), ({"queued": 1}, 20, "watch")):
            with self.subTest(summary=summary):
                for pr in (PR, SERVICE):
                    actual, result = self.inspect(_snapshot(summary), pr=pr)
                    self.assertEqual((actual, result["action"]), (code, action))
        for summary in ({"passing": 1, "failing": 0, "pending": 0}, {"passed": 1, "failed": 0, "queued": 0},
                        {"passing": 1, "failing": None, "failed": 0, "pending": None, "queued": 0}):
            with self.subTest(summary=summary):
                code, result = self.inspect(_snapshot(summary), pr=SERVICE)
                self.assertEqual((code, result["action"]), (0, "handback_clean"))
                code, result = self.inspect(_snapshot(summary))
                self.assertEqual((code, result["action"]), (20, "watch"))
        zero = {"passing": 0, "failing": 0, "pending": 0}
        for command in (self.inspect, self.triage):
            for pr in (PR, SERVICE):
                with self.subTest(command=command.__name__, pr=pr, summary=zero):
                    code, result = command(_snapshot(zero), pr=pr)
                    self.assertEqual((code, result["action"]), (20, "watch"))
            code, result = command(_snapshot(zero), "--no-expect-any-check", pr=SERVICE)
            self.assertEqual((code, result["action"]), (0, "handback_clean"))
            code, result = command(_snapshot(zero), "--no-expect-any-check")
            self.assertEqual((code, result["action"]), (20, "watch"))
        code, result = self.triage(_snapshot(zero), "--no-expect-any-check", "--wake", pr=SERVICE)
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        code, result = self.triage(_snapshot(zero), pr=SERVICE)
        self.assertEqual((code, result["action"]), (20, "watch"))
        self.assertEqual(self.init(HEAD, SERVICE, "--reset", "--no-expect-any-check")[0], 0)
        code, result = self.triage(_snapshot(zero), pr=SERVICE)
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        code, result = self.inspect(_snapshot({"checks": [_check("inventory")], "summary": {"passing": 1}}))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        code, result = self.inspect(_snapshot({"checks": [_check("inventory")],
                                               "summary": {"failing": 0, "pending": 0}}))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        for pr in (PR, SERVICE):
            with self.subTest(pr=pr, summary="empty"):
                code, result = self.inspect(_snapshot({"checks": [], "summary": {}}), pr=pr)
                self.assertEqual((code, result["action"]), (20, "watch"))
        code, result = self.inspect(_snapshot({"checks": [], "summary": {}}), "--no-expect-any-check", pr=SERVICE)
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        code, result = self.inspect(_snapshot({"checks": [], "summary": {}}), "--no-expect-any-check")
        self.assertEqual((code, result["action"]), (20, "watch"))
        config = self.log(json.dumps({"repos": [{
            "key": "service", "slug": "SFenton/FortniteFestivalLeaderboardScraper",
            "mustExistChecks": [], "expectAnyCheck": False,
        }]}), "no-checks.json")
        code, result = self.call("inspect", "--snapshot", self.snapshot(_snapshot({"checks": [], "summary": {}})),
                                 pr=SERVICE, config=config)
        self.assertEqual((code, result["action"]), (0, "handback_clean"))

    def test_summary_failures_reconcile_with_listed_checks(self):
        self.init()
        self.call("record-watch")
        for key in ("failing", "failed"):
            with self.subTest(key=key):
                summary = {"passing": 1, key: 1, "pending": 0}
                code, result = self.triage(_snapshot({"summary": summary, "checks": [_check("inventory")]}))
                self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                self.assertNotEqual(result["action"], "handback_clean")
                self.assertEqual(result["itemSignatures"], ["check:ci-summary"])
                check = next(check for check in result["checks"] if check["checkKey"] == "ci-summary")
                self.assertEqual((check["status"], check["conclusion"], check["runId"]),
                                 ("COMPLETED", "FAILURE", None))
                for advisory in (False, True):
                    checks = [_check("inventory"), _check("lint", conclusion="FAILURE")]
                    snapshot = _snapshot({"summary": summary, "checks": checks})
                    code, result = (self.inspect(snapshot, "--advisory-check", "lint") if advisory
                                    else self.triage(snapshot))
                    self.assertEqual((code, result["action"]), (0, "handback_clean") if advisory else (10, "delegate_fix"))
                    self.assertEqual(result["itemSignatures"], [] if advisory else ["check:lint"])
                    self.assertNotIn("ci-summary", [check["checkKey"] for check in result["checks"]])
                code, result = self.triage(_snapshot({"summary": dict(summary, pending=1), "checks": [_check("inventory")]}))
                self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                self.assertEqual(result["itemSignatures"], ["check:ci-summary"])
                code, result = self.triage(_snapshot({"summary": {"passing": 1, key: 0, "queued": 1},
                                                      "checks": [_check("inventory")]}))
                self.assertEqual((code, result["action"]), (21, "wait"))
                self.assertNotIn("ci-summary", [check["checkKey"] for check in result["checks"]])
                code, result = self.triage(_snapshot({key: 1, "checks": [_check("inventory")]}))
                self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                self.assertEqual(result["itemSignatures"], ["check:ci-summary"])
        code, result = self.triage(_snapshot({"summary": {"failing": 0}, "checks": [_check("inventory")]}))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        self.assertNotIn("ci-summary", [check["checkKey"] for check in result["checks"]])
        checks = [_check("inventory"), _check("ci-summary"), _check("ci-summary-2", conclusion="FAILURE")]
        code, result = self.triage(_snapshot({"summary": {"failing": 2}, "checks": checks}))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(result["itemSignatures"], ["check:ci-summary-2", "check:ci-summary-3"])
        self.assertEqual([check["checkKey"] for check in result["checks"]],
                         ["ci-summary", "ci-summary-2", "ci-summary-3", "inventory"])

    def test_malformed_summary_counts_fail_closed(self):
        self.init()
        for key in ("failing", "failed", "pending", "queued", "passing", "passed"):
            for invalid in ("1", True, -1, 1.5, {}):
                with self.subTest(key=key, invalid=invalid):
                    snapshot = _snapshot({"summary": {key: invalid}, "checks": [_check("inventory")]})
                    for command in (self.inspect, self.triage):
                        code, result = command(snapshot)
                        self.assertEqual((code, result["reason"], result["message"]),
                                         (2, "invalid-snapshot", "malformed summary." + key))
                        self.assertNotEqual(result["action"], "handback_clean")
            with self.subTest(key=key, invalid="masked alias"):
                other = {"failing": "failed", "failed": "failing", "pending": "queued",
                         "queued": "pending", "passing": "passed", "passed": "passing"}[key]
                snapshot = _snapshot({"summary": {key: 0, other: True}, "checks": [_check("inventory")]})
                code, result = self.inspect(snapshot)
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "malformed summary." + other))
        for key in ("failing", "failed", "pending", "queued", "passing", "passed"):
            with self.subTest(key=key, invalid="legacy count"):
                code, result = self.inspect(_snapshot({key: "1", "checks": [_check("inventory")]}))
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "malformed summary." + key))
        for alias, primary in (("failed", "failing"), ("queued", "pending"), ("passed", "passing")):
            with self.subTest(primary=primary, alias=alias):
                summary = {primary: None, alias: 1}
                code, result = self.inspect(_snapshot({"summary": summary, "checks": [_check("inventory")]}))
                self.assertEqual((code, result["action"]), (10, "delegate_fix") if primary == "failing" else
                                 ((20, "watch") if primary == "pending" else (0, "handback_clean")))

    def test_malformed_checks_and_summaries_fail_closed(self):
        self.init()
        for value in ("bad", 123, True):
            for field in ("checks", "statusCheckRollup", "statusChecks"):
                with self.subTest(field=field, value=value):
                    snapshot = _snapshot()
                    snapshot[field] = value
                    code, result = self.triage(snapshot)
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", "malformed " + field + " connection"))
        for value in ("bad", [], True, 1):
            with self.subTest(summary=value):
                code, result = self.inspect(_snapshot({"summary": value, "checks": [_check("inventory")]}))
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "malformed checks summary"))
        for value in ("bad", 123, True):
            with self.subTest(nested=value):
                code, result = self.inspect(_snapshot({"checks": value}))
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "malformed checks connection"))
        for field in ("checks", "statusCheckRollup", "statusChecks"):
            for key, value in (("nodes", "bad"), ("nodes", {}), ("nodes", None), ("edges", "bad"), ("items", 1)):
                with self.subTest(field=field, key=key, value=value):
                    snapshot = _snapshot()
                    snapshot[field] = {key: value}
                    code, result = self.inspect(snapshot)
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", "malformed " + field + " connection"))
            for key in ("checkRuns", "statusContexts"):
                for value in ("bad", 123, True, {}, {"unexpected": []}, {"nodes": "bad"}, {"edges": None}):
                    with self.subTest(field=field, key=key, value=value):
                        snapshot = _snapshot()
                        snapshot[field] = {"nodes": [_check()], key: value}
                        code, result = self.inspect(snapshot)
                        self.assertEqual((code, result["reason"]), (2, "invalid-snapshot"))
                        self.assertNotEqual(result["action"], "handback_clean")
                code, result = self.inspect({field: {key: [{"node": "bad"}]}, "headSha": HEAD})
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "malformed check entry"))
        code, result = self.inspect(_snapshot({"checks": {"summary": "bad"}}))
        self.assertEqual((code, result["reason"], result["message"]),
                         (2, "invalid-snapshot", "malformed checks summary"))
        for field in ("checks", "statusCheckRollup", "statusChecks"):
            code, result = self.inspect({field: {"checkRuns": {"nodes": [_check()]},
                                                 "statusContexts": {"edges": []}}, "headSha": HEAD})
            self.assertEqual((code, result["action"]), (0, "handback_clean"))
        snapshot = _snapshot()
        snapshot["checks"] = None
        self.assertEqual(self.inspect(snapshot)[0], 20)

    def test_secondary_connection_keys_cannot_be_masked_by_nodes(self):
        self.init()
        check = _check()
        failure = _check("lint", "FAILURE")
        connections = [
            {"nodes": [check], "edges": "bad"},
            {"nodes": [check], "items": 1},
            {"nodes": [check], "edges": [{"node": failure}]},
            {"nodes": [check], "items": [failure]},
            {"edges": [], "items": [failure]},
            {"nodes": [check], "edges": "bad", "totalCount": None},
        ]
        for field in ("checks", "reviewThreads", "reviews", "comments"):
            for connection in connections:
                with self.subTest(field=field, connection=connection):
                    snapshot = _snapshot()
                    snapshot[field] = connection
                    for command in (self.inspect, self.triage):
                        code, result = command(snapshot)
                        self.assertEqual((code, result["reason"], result["message"]),
                                         (2, "invalid-snapshot", "malformed " + field + " connection"))
                        self.assertNotEqual(result["action"], "handback_clean")

    def test_null_and_invalid_pagination_metadata_cannot_be_masked_by_nodes(self):
        self.init()
        values = {
            "hasNextPage": (None, "false", 0),
            "truncated": (None, "false", 1),
            "totalCount": (None, "1", True, -1, 1.5),
        }
        for field in ("checks", "reviewThreads", "reviews", "comments", "thread comments"):
            for key, invalid in values.items():
                for value in invalid:
                    with self.subTest(field=field, key=key, value=value):
                        connection = {"nodes": [_check()], key: value}
                        snapshot = _snapshot()
                        if field == "thread comments":
                            snapshot["reviewThreads"] = [{"id": "t1", "comments": connection}]
                        else:
                            snapshot[field] = connection
                        for command in (self.inspect, self.triage):
                            code, result = command(snapshot)
                            self.assertEqual((code, result["reason"], result["message"]),
                                             (2, "invalid-snapshot", "incomplete " + field + " connection"))
                            self.assertNotEqual(result["action"], "handback_clean")

    def test_coexisting_check_containers_keep_all_checks_and_count_them(self):
        self.init()
        passing = _check("inventory")
        failure = _check("build", "FAILURE")
        for value in (
                {"nodes": [passing], "checkRuns": {"nodes": [failure]}},
                {"checks": [passing], "checkRuns": [failure]},
                {"nodes": [passing], "statusContexts": [failure]},
                {"nodes": [passing], "checks": [failure], "checkRuns": [], "statusContexts": []},
                {"nodes": [passing], "checks": [], "checkRuns": [], "statusContexts": [failure]}):
            with self.subTest(value=value):
                for command in (self.inspect, self.triage):
                    code, result = command(_snapshot(value))
                    self.assertEqual((code, result["action"], result["itemSignatures"]),
                                     (10, "delegate_fix", ["check:build"]))
                    self.assertEqual([check["checkKey"] for check in result["checks"]], ["build", "inventory"])
        lint = _check("lint", "FAILURE")
        value = {"nodes": [passing], "checks": [failure], "checkRuns": [lint],
                 "statusContexts": [_check("context")], "totalCount": 4}
        self.assertEqual(pr_monitor._connection_size(value), 4)
        code, result = self.inspect(_snapshot(value))
        self.assertEqual((code, result["action"], result["itemSignatures"]),
                         (10, "delegate_fix", ["check:build", "check:lint"]))
        for key in ("checks", "checkRuns", "statusContexts"):
            for malformed in ("bad", {"nodes": None}, {"nodes": [], "items": []}):
                with self.subTest(key=key, malformed=malformed):
                    value = {"nodes": [passing], key: malformed}
                    self.assertIsNone(pr_monitor._connection_size(value))
                    self.assertEqual(self.inspect(_snapshot(value))[1]["reason"], "invalid-snapshot")
        self.assertIsNone(pr_monitor._connection_size({"nodes": [passing], "checkRuns": {}}))
        self.assertEqual(pr_monitor._connection_size({"checks": {}, "totalCount": 0}), 0)
        value = {"nodes": [passing], "checks": [failure], "checkRuns": [], "statusContexts": [], "totalCount": 3}
        self.assertEqual(self.inspect(_snapshot(value))[1]["reason"], "invalid-snapshot")
        self.assertEqual(self.inspect(_snapshot({"checks": [], "checkRuns": [failure],
                                                 "statusContexts": [_check("lint", "FAILURE")]}))[1]["itemSignatures"],
                         ["check:build", "check:lint"])
        code, result = self.inspect(_snapshot({"nodes": [passing], "statusContexts": [_check("lint", "FAILURE")]}))
        self.assertEqual((code, result["action"], result["itemSignatures"]), (10, "delegate_fix", ["check:lint"]))

    def test_summary_alias_conflicts_and_merged_levels_fail_closed(self):
        self.init()
        passing = [_check()]
        conflicts = [
            {"summary": {"failing": 0, "failed": 1}, "checks": passing},
            {"summary": {"passing": 1, "passed": 0}, "checks": passing},
            {"summary": {"failing": 0}, "failing": 1, "checks": passing},
            {"summary": {"pending": 0}, "pending": 1, "checks": passing},
            {"summary": {"queued": 0}, "queued": 1, "checks": passing},
            {"summary": {"failing": 0}, "checks": {"summary": {"failed": 1}, "nodes": passing}},
            {"summary": {"passing": 1}, "checks": {"summary": {"passing": 0}, "nodes": passing}},
            {"failed": 1, "checks": {"summary": {"failing": 0}, "nodes": passing}},
            {"checks": {"summary": {"passed": 0}, "passing": 1, "nodes": passing}},
        ]
        for value in conflicts:
            with self.subTest(value=value):
                for command in (self.inspect, self.triage):
                    code, result = command(_snapshot(value))
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", "conflicting summary counts"))
                    self.assertNotEqual(result["action"], "handback_clean")
        for key in ("failing", "failed", "passing", "passed"):
            with self.subTest(key=key):
                alias = {"failing": "failed", "failed": "failing",
                         "passing": "passed", "passed": "passing"}[key]
                snapshot = _snapshot({"summary": {key: None, alias: 1}, "checks": passing})
                code, result = self.inspect(snapshot)
                self.assertEqual((code, result["action"]),
                                 (10, "delegate_fix") if key in ("failing", "failed") else (0, "handback_clean"))
        for summary in ({"pending": 0, "queued": 1}, {"pending": 1, "queued": 0},
                        {"pending": 1, "queued": 1}):
            with self.subTest(summary=summary):
                code, result = self.inspect(_snapshot({"summary": summary, "checks": passing}))
                self.assertEqual((code, result["action"]), (20, "watch"))
                code, result = self.triage(_snapshot({"summary": summary, "checks": passing}))
                self.assertEqual((code, result["action"]), (21, "wait") if self.ledger()["watching"] else (20, "watch"))
        snapshot = _snapshot({"summary": {"failing": 0, "pending": 0},
                              "checks": {"summary": {"failed": 0, "queued": 1}, "nodes": passing}})
        self.assertEqual(self.inspect(snapshot)[1]["action"], "watch")
        self.call("record-watch")
        self.assertEqual(self.triage(snapshot)[1]["action"], "wait")

    def test_top_level_check_fields_and_pr_sources_combine_without_masking(self):
        self.init()
        passing = _check("inventory")
        failure = _check("build", "FAILURE")
        for field in ("statusCheckRollup", "statusChecks"):
            for primary in ([], {"nodes": []}, {"summary": {"failing": 0}, "checks": [passing]}):
                with self.subTest(field=field, primary=primary):
                    snapshot = _snapshot(primary)
                    snapshot[field] = [failure]
                    code, result = self.inspect(snapshot)
                    self.assertEqual((code, result["action"], result["itemSignatures"]),
                                     (10, "delegate_fix", ["check:build"]))
        snapshot = _snapshot({"checks": [passing], "summary": {"passing": 1}})
        snapshot["pr"] = {"statusCheckRollup": {"summary": {"failing": 1}, "checks": []}}
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"], result["itemSignatures"]),
                         (10, "delegate_fix", ["check:ci-summary"]))
        snapshot["pr"]["statusCheckRollup"]["summary"] = {"passing": 0}
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["reason"], result["message"]),
                         (2, "invalid-snapshot", "conflicting summary counts"))
        snapshot = _snapshot({"checks": [passing], "summary": {"passing": 1}})
        snapshot["statusCheckRollup"] = {"summary": {"passed": 0}}
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["reason"], result["message"]),
                         (2, "invalid-snapshot", "conflicting summary counts"))
        snapshot = _snapshot({"checks": [passing]})
        snapshot["pr"] = {"checks": [failure]}
        self.assertEqual(self.inspect(snapshot)[1]["itemSignatures"], ["check:build"])
        snapshot = _snapshot({"checks": [passing]})
        snapshot["pr"] = {"checks": {"nodes": [passing], "items": "bad"}}
        self.assertEqual(self.inspect(snapshot)[1]["reason"], "invalid-snapshot")

    def test_review_and_comment_aliases_combine_when_primary_is_empty(self):
        thread = {"id": "t1", "comments": {"nodes": [{"id": "c1", "body": "Please fix", "author": "reviewer"}]}}
        comment = {"id": "c2", "body": "Please fix this too", "author": "reviewer"}
        for field, alias, entry, expected in (("reviewThreads", "threads", thread, "thread"),
                                               ("comments", "issueComments", comment, "comment")):
            for primary in ([], {"nodes": []}):
                for nested in (False, True):
                    with self.subTest(field=field, primary=primary, nested=nested):
                        snapshot = _snapshot()
                        if nested:
                            snapshot[field] = primary
                            snapshot["pr"] = {alias: [entry]}
                        else:
                            snapshot[field] = primary
                            snapshot[alias] = [entry]
                        code, result = self.inspect(snapshot)
                        self.assertEqual((code, result["action"]), (10, "delegate_fix") if expected == "thread"
                                         else (15, "classify_comments"))
                        self.assertEqual(result["comments"][0]["kind"], expected)
                        self.assertEqual(result["comments"][0]["body"], "Please fix" if expected == "thread"
                                         else "Please fix this too")
        snapshot = _snapshot(reviewThreads=[thread], threads=[dict(thread, id="t2")],
                             comments=[comment], issueComments=[dict(comment, id="c3")])
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        self.assertEqual(len(result["comments"]), 4)

    def test_synthetic_summary_failure_cannot_be_advisory(self):
        snapshot = _snapshot({"summary": {"failing": 1}, "checks": [_check("inventory")]})
        code, result = self.inspect(snapshot, "--advisory-check", "ci-summary")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertNotEqual(result["action"], "handback_clean")
        self.assertEqual(result["advisoryFailures"], [])
        self.assertNotIn("advisory-check-failed", result["warnings"])
        check = next(check for check in result["checks"] if check["checkKey"] == "ci-summary")
        self.assertFalse(check["advisory"])
        self.assertNotIn("synthetic", check)
        self.assertEqual(result["failingChecks"], [check])
        self.assertEqual(result["itemSignatures"], ["check:ci-summary"])

        explicit = _check("ci-summary", "FAILURE")
        snapshot = _snapshot({"summary": {"failing": 2}, "checks": [_check("inventory"), explicit]})
        code, result = self.inspect(snapshot, "--advisory-check", "ci-summary")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual([check["checkKey"] for check in result["advisoryFailures"]], ["ci-summary"])
        self.assertEqual([check["checkKey"] for check in result["failingChecks"]], ["ci-summary-2"])
        self.assertEqual(result["itemSignatures"], ["check:ci-summary-2"])

    def test_unnamed_failure_cannot_be_advisory(self):
        unnamed = {"status": "COMPLETED", "conclusion": "FAILURE"}
        snapshot = _snapshot([unnamed, _check("inventory")])
        code, result = self.inspect(snapshot, "--advisory-check", "unnamed-check-1")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertNotEqual(result["action"], "handback_clean")
        self.assertEqual(result["advisoryFailures"], [])
        self.assertNotIn("advisory-check-failed", result["warnings"])
        check = next(check for check in result["checks"] if check["checkKey"] == "unnamed-check-1")
        self.assertFalse(check["advisory"])
        self.assertNotIn("unnamed", check)
        self.assertEqual(result["failingChecks"], [check])
        self.assertEqual(result["itemSignatures"], ["check:unnamed-check-1"])

        explicit = _check("unnamed-check-1", "FAILURE")
        snapshot = _snapshot([unnamed, explicit, _check("inventory")])
        code, result = self.inspect(snapshot, "--advisory-check", "unnamed-check-1")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual([check["checkKey"] for check in result["advisoryFailures"]], ["unnamed-check-1"])
        self.assertEqual([check["checkKey"] for check in result["failingChecks"]], ["unnamed-check-1-2"])
        self.assertEqual(result["itemSignatures"], ["check:unnamed-check-1-2"])

    def test_synthetic_and_unnamed_checks_never_match_aggregate_or_must_exist(self):
        synthetic = _snapshot({"summary": {"failing": 1}, "checks": [_check("inventory")]})
        unnamed = _snapshot([{"status": "COMPLETED", "conclusion": "SUCCESS"}, _check("inventory")])
        for snapshot, name in ((synthetic, "ci-summary"), (unnamed, "unnamed-check-1")):
            with self.subTest(name=name):
                code, result = self.inspect(snapshot, "--aggregate-check", name)
                self.assertEqual((code, result["action"]), (10, "delegate_fix") if name == "ci-summary" else (0, "handback_clean"))
                self.assertTrue(all("synthetic" not in check and "unnamed" not in check for check in result["checks"]))
                self.assertFalse(next(check for check in result["checks"] if check["checkKey"] == name)["derivative"])
                code, result = self.inspect(snapshot, "--must-exist-check", name)
                if name == "ci-summary":
                    self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                else:
                    self.assertEqual((code, result["action"]), (20, "watch"))
                    self.assertEqual(result["missingChecks"], [name])

        unnamed = _snapshot([{"status": "COMPLETED", "conclusion": "FAILURE", "runId": "42"},
                             _check("sibling", "FAILURE", runId="42"), _check("inventory")])
        code, result = self.inspect(unnamed, "--aggregate-check", "unnamed-check-1",
                                    "--log-unavailable", "unnamed-check-1", "--log-unavailable", "sibling")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(result["itemSignatures"], ["check:sibling", "check:unnamed-check-1"])
        self.assertTrue(all(not check["derivative"] for check in result["checks"]))

        explicit = _snapshot([_check("unnamed-check-1"), _check("inventory")])
        code, result = self.inspect(explicit, "--must-exist-check", "unnamed-check-1")
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        explicit = _snapshot([_check("ci-summary"), _check("inventory")])
        code, result = self.inspect(explicit, "--must-exist-check", "ci-summary")
        self.assertEqual((code, result["action"]), (0, "handback_clean"))

        ledger = {"advisoryChecks": ["ci-summary", "unnamed-check-1"],
                  "aggregateChecks": ["ci-summary", "unnamed-check-1"]}
        for name in ("ci-summary", "unnamed-check-1"):
            check = pr_monitor._check(_check(name), 0)
            self.assertFalse(check["synthetic"])
            self.assertTrue(pr_monitor._advisory(check, ledger))
            self.assertTrue(pr_monitor._aggregate(check, ledger))
        unnamed_check = pr_monitor._check({}, 0)
        self.assertFalse(unnamed_check["synthetic"])
        self.assertTrue(unnamed_check["unnamed"])
        self.assertFalse(pr_monitor._advisory(unnamed_check, ledger))
        self.assertFalse(pr_monitor._aggregate(unnamed_check, ledger))
        synthetic_check = next(check for check in pr_monitor._normalize(synthetic, ledger)["checks"]
                               if check["checkKey"] == "ci-summary")
        self.assertTrue(synthetic_check["synthetic"])
        self.assertFalse(pr_monitor._advisory(synthetic_check, ledger))
        self.assertFalse(pr_monitor._aggregate(synthetic_check, ledger))

    def test_unknown_status_without_conclusion_is_pending_and_completed_empty_fails(self):
        pending = _check("build", "", "UNRECOGNIZED", runId="42")
        code, result = self.inspect(_snapshot([_check(), pending]))
        self.assertEqual((code, result["action"]), (20, "watch"))
        self.assertEqual(result["pendingRunIds"], ["42"])
        self.assertEqual(next(check for check in result["checks"] if check["name"] == "build")["verdict"], "pending")
        self.init()
        self.call("record-watch")
        code, result = self.triage(_snapshot([_check(), pending]))
        self.assertEqual((code, result["action"]), (21, "wait"))
        self.assertEqual(result["itemSignatures"], [])
        completed = _check("build", "", "COMPLETED")
        code, result = self.triage(_snapshot([_check(), completed]))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(result["itemSignatures"], ["check:build"])
        self.assertEqual(next(check for check in result["checks"] if check["name"] == "build")["verdict"], "unknown")
        with_id = _check("build", "", "COMPLETED", runId="42")
        code, result = self.triage(_snapshot([_check(), with_id]))
        self.assertEqual((code, result["action"]), (11, "inspect_logs"))
        self.assertEqual(result["checksToInspect"][0]["checkKey"], "build")
        code, result = self.triage(_snapshot([_check(), _check("build", "UNRECOGNIZED", "COMPLETED")]))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))

    def test_unknown_status_success_and_failure_and_unnamed_checks_fail_closed(self):
        for status in ("", "MYSTERY_STATUS", "COMPLETED") + tuple(sorted(pr_monitor.PENDING_STATUSES)):
            for conclusion in ("", "SUCCESS", "NEUTRAL", "SKIPPED", "FAILURE", "CANCELLED", "MYSTERY"):
                with self.subTest(status=status, conclusion=conclusion):
                    check = {"status": status, "conclusion": conclusion}
                    pending = status in pr_monitor.PENDING_STATUSES or (
                        status != "COMPLETED" and (not conclusion or conclusion in pr_monitor.PASS_CONCLUSIONS))
                    failing = not pending and (status != "COMPLETED" or conclusion not in pr_monitor.PASS_CONCLUSIONS)
                    self.assertEqual(pr_monitor._pending(check), pending)
                    self.assertEqual(pr_monitor._failing(check), failing)
                    self.assertEqual(not pending and not failing, status == "COMPLETED" and conclusion in pr_monitor.PASS_CONCLUSIONS)
        self.init()
        for status, conclusion, action, code in (
                ("MYSTERY_STATUS", "SUCCESS", "watch", 20),
                ("MYSTERY_STATUS", "FAILURE", "delegate_fix", 10),
                ("COMPLETED", "", "delegate_fix", 10)):
            with self.subTest(status=status, conclusion=conclusion):
                data = _snapshot([_check(), _check("build", conclusion, status)])
                result_code, result = self.triage(data)
                self.assertEqual((result_code, result["action"]), (code, action))
                self.assertNotEqual(result["action"], "handback_clean")
        self.call("record-watch")
        code, result = self.triage(_snapshot([_check(), _check("build", "SUCCESS", "MYSTERY_STATUS")]))
        self.assertEqual((code, result["action"]), (21, "wait"))
        unnamed = {"status": "COMPLETED", "conclusion": "FAILURE"}
        code, result = self.triage(_snapshot([_check(), unnamed]))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(result["failingChecks"][0]["checkKey"], "unnamed-check-2")
        self.assertEqual(result["itemSignatures"], ["check:unnamed-check-2"])
        self.assertNotEqual(result["action"], "handback_clean")
        code, result = self.triage(_snapshot([_check(), dict(unnamed, name="  ", context="\t", runId="42")]))
        self.assertEqual((code, result["action"]), (11, "inspect_logs"))
        self.assertEqual(result["checksToInspect"][0]["checkKey"], "unnamed-check-2")
        code, result = self.triage(_snapshot([_check(), dict(unnamed, status="MYSTERY_STATUS", conclusion="SUCCESS")]))
        self.assertEqual((code, result["action"]), (21, "wait"))
        self.assertEqual(result["checks"][1]["checkKey"], "unnamed-check-2")
        for malformed in (None, "bad", [], {"node": None}, {"node": "bad"}):
            with self.subTest(malformed=malformed):
                code, result = self.triage(_snapshot([_check(), malformed]))
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "malformed check entry"))

    def test_empty_or_null_check_status_never_promotes_success_to_completed(self):
        self.init()
        for status in ("", None):
            with self.subTest(status=status):
                data = _snapshot([{"name": "inventory", "status": status, "conclusion": "SUCCESS"}])
                for command in (self.inspect, self.triage):
                    code, result = command(data)
                    self.assertEqual((code, result["action"]), (20, "watch"))
                    self.assertNotEqual(result["action"], "handback_clean")
                    self.assertEqual(result["checks"][0]["status"], "")
                    self.assertEqual(result["checks"][0]["conclusion"], "SUCCESS")
                data = _snapshot([{"name": "inventory", "status": status, "conclusion": "FAILURE"}])
                code, result = self.triage(data)
                self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                self.assertNotEqual(result["action"], "handback_clean")
        context = _snapshot([{"__typename": "StatusContext", "context": "inventory", "state": "SUCCESS"}])
        code, result = self.triage(context)
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        self.assertEqual((result["checks"][0]["status"], result["checks"][0]["conclusion"]), ("COMPLETED", "SUCCESS"))
        self.call("record-watch")
        for status in ("", None):
            with self.subTest(watching=True, status=status):
                data = _snapshot([{"name": "inventory", "status": status, "conclusion": "SUCCESS"}])
                code, result = self.triage(data)
                self.assertEqual((code, result["action"]), (21, "wait"))
                self.assertNotEqual(result["action"], "handback_clean")
        self.assertEqual(self.triage(context)[1]["action"], "handback_clean")

    def test_unnamed_failure_cannot_collide_with_explicit_fallback_name(self):
        checks = [{"status": "COMPLETED", "conclusion": "FAILURE"},
                  {"name": "unnamed-check-1", "status": "COMPLETED", "conclusion": "SUCCESS",
                   "startedAt": "2026-01-01T00:00:00Z"}]
        self.init()
        code, result = self.triage(_snapshot(checks))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertNotEqual(result["action"], "handback_clean")
        self.assertEqual(len(result["checks"]), 2)
        self.assertEqual(len({check["checkKey"] for check in result["checks"]}), 2)
        unnamed = next(check for check in result["checks"] if check["conclusion"] == "FAILURE")
        explicit = next(check for check in result["checks"] if check["name"] == "unnamed-check-1")
        self.assertNotEqual(unnamed["checkKey"], explicit["checkKey"])
        self.assertEqual(explicit["conclusion"], "SUCCESS")
        self.assertEqual(result["failingChecks"], [unnamed])
        self.assertEqual(result["itemSignatures"], ["check:" + unnamed["checkKey"]])
        self.assertTrue(all("unnamed" not in check for check in result["checks"]))
        for index, check in enumerate(checks):
            normalized = pr_monitor._check(check, index)
            self.assertEqual(normalized["unnamed"], index == 0)
        checks += [{"status": "COMPLETED", "conclusion": "FAILURE"},
                   {"name": "unnamed-check-1-2", "status": "COMPLETED", "conclusion": "SUCCESS"}]
        code, result = self.triage(_snapshot(checks))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(len(result["checks"]), 4)
        self.assertEqual(len({check["checkKey"] for check in result["checks"]}), 4)
        self.assertEqual(len(result["failingChecks"]), 2)

    def test_unnamed_failure_cannot_collide_with_named_check_across_workflows(self):
        checks = [{"name": "build/unnamed-check-2", "status": "COMPLETED", "conclusion": "SUCCESS"},
                  {"workflowName": "build", "status": "COMPLETED", "conclusion": "FAILURE",
                   "__typename": "CheckRun", "runId": "42"}]
        self.init()
        code, result = self.triage(_snapshot(checks))
        self.assertEqual((code, result["action"]), (11, "inspect_logs"))
        emitted = result["checksToInspect"][0]["checkKey"]
        self.assertEqual(emitted, "build/unnamed-check-2-2")
        self.assertEqual(len({check["checkKey"] for check in result["checks"]}), 2)
        self.assertEqual(next(check for check in result["checks"] if check["name"] == "build/unnamed-check-2")["conclusion"],
                         "SUCCESS")
        log = self.log("XCTAssertEqual failed\n")
        code, result = self.triage(_snapshot(checks), "--log", emitted + "=" + str(log))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        failing = next(check for check in result["checks"] if check["checkKey"] == emitted)
        self.assertEqual(failing["verdict"], "deterministic")
        self.assertEqual(result["itemSignatures"], ["check:" + emitted])

    def test_unnamed_check_reserves_named_check_name_and_key_across_workflows(self):
        checks = [
            {"workflowName": "ci", "name": "build/unnamed-check-2", "status": "COMPLETED",
             "conclusion": "FAILURE", "detailsUrl": "https://github.com/SFenton/FestivalNativeApps/actions/runs/901/job/1"},
            {"workflowName": "build", "status": "COMPLETED", "conclusion": "FAILURE",
             "detailsUrl": "https://github.com/SFenton/FestivalNativeApps/actions/runs/902/job/2"},
        ]
        named_key = "ci/build/unnamed-check-2"
        unnamed_key = "build/unnamed-check-2-2"
        data = _snapshot(checks)
        code, result = self.inspect(data)
        self.assertEqual((code, result["action"]), (11, "inspect_logs"))
        by_key = {check["checkKey"]: check for check in result["checks"]}
        self.assertEqual(set(by_key), {named_key, unnamed_key})
        self.assertEqual(by_key[named_key]["name"], "build/unnamed-check-2")
        self.assertEqual(by_key[unnamed_key]["name"], "unnamed-check-2-2")
        self.assertEqual({check["checkKey"] for check in result["checksToInspect"]}, {named_key, unnamed_key})

        for identifier in ("build/unnamed-check-2", named_key):
            with self.subTest(identifier=identifier):
                code, result = self.inspect(data, "--log-unavailable", identifier)
                self.assertEqual((code, result["action"]), (11, "inspect_logs"))
                by_key = {check["checkKey"]: check for check in result["checks"]}
                self.assertEqual(by_key[named_key]["verdict"], "unknown")
                self.assertEqual(by_key[unnamed_key]["verdict"], "needs_logs")
                self.assertEqual([check["checkKey"] for check in result["checksToInspect"]], [unnamed_key])

        code, result = self.inspect(data, "--log-unavailable", "build/unnamed-check-2",
                                    "--log-unavailable", "build/unnamed-check-2-2")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertNotEqual(result.get("reason"), "ambiguous-check")
        self.assertEqual({check["checkKey"]: check["verdict"] for check in result["checks"]},
                         {named_key: "unknown", unnamed_key: "unknown"})
        self.assertEqual(result.get("checksToInspect", []), [])

    def test_incomplete_snapshot_connections_are_rejected(self):
        self.init()
        complete = _check()
        thread = {"id": "t1", "isResolved": True, "comments": {"nodes": []}}
        checks = [_check()]
        incomplete = [
            {"pageInfo": {"hasNextPage": True}, "nodes": []},
            {"pageInfo": {}, "nodes": []},
            {"pageInfo": None, "nodes": []},
            {"pageInfo": {"hasNextPage": "false"}, "nodes": []},
            {"hasNextPage": True, "nodes": []},
            {"truncated": True, "nodes": []},
            {"totalCount": 2, "edges": [{"node": complete}]},
            {"totalCount": 2, "items": [complete]},
        ]
        for value in incomplete:
            for field in ("checks", "statusCheckRollup", "statusChecks", "reviewThreads", "threads", "reviews", "comments", "issueComments"):
                with self.subTest(value=value, field=field):
                    snapshot = _snapshot()
                    snapshot[field] = value
                    code, result = self.triage(snapshot)
                    self.assertEqual((code, result["reason"]), (2, "invalid-snapshot"))
                    self.assertIn("incomplete ", result["message"])
                    self.assertNotEqual(result["action"], "handback_clean")
            for nested in ("checks", "checkRuns", "statusContexts"):
                with self.subTest(value=value, nested=nested):
                    code, result = self.triage(_snapshot({"checks": checks, nested: value}))
                    self.assertEqual((code, result["reason"]), (2, "invalid-snapshot"))
                    self.assertIn(nested, result["message"])
            code, result = self.triage(_snapshot(threads={"nodes": [dict(thread, comments=value)]}))
            self.assertEqual((code, result["reason"], result["message"]),
                             (2, "invalid-snapshot", "incomplete thread comments connection"))
        for snapshot in (
                _snapshot({"totalCount": 1, "nodes": checks}),
                _snapshot(threads={"nodes": [thread]}),
                _snapshot(reviews={"pageInfo": {"hasNextPage": False}, "nodes": []}),
                _snapshot(comments={"totalCount": 0, "nodes": []})):
            self.assertEqual(self.triage(snapshot)[0], 0)
        self.assertEqual(self.inspect(_snapshot(threads={"nodes": [dict(thread, comments={"truncated": True})]}))[0], 2)

    def test_malformed_review_thread_and_comment_connections_fail_closed(self):
        self.init()
        fields = ("reviews", "reviewThreads", "threads", "comments", "issueComments", "thread comments")
        bad_connections = ("bad", 123, True, {}, {"unexpected": []}, {"nodes": {}}, {"nodes": None},
                           {"edges": "bad"}, {"items": 1}, {"nodes": [], "totalCount": "1"},
                           {"nodes": [], "totalCount": True}, {"nodes": [], "totalCount": -1},
                           {"nodes": [], "totalCount": 1.5}, {"nodes": [], "hasNextPage": "false"},
                           {"nodes": [], "hasNextPage": 1}, {"nodes": [], "truncated": "false"},
                           {"nodes": [], "truncated": 0}, {"nodes": None, "edges": []},
                           ["bad"], [None], [{"node": "bad"}], [{"node": None}])
        for field in fields:
            for value in bad_connections:
                with self.subTest(field=field, value=value):
                    snapshot = _snapshot()
                    if field == "thread comments":
                        snapshot["threads"] = [{"id": "t1", "isResolved": True, "comments": value}]
                    else:
                        snapshot[field] = value
                    for command in (self.inspect, self.triage):
                        code, result = command(snapshot)
                        self.assertEqual((code, result["reason"]), (2, "invalid-snapshot"))
                        if value in (["bad"], [None], [{"node": "bad"}], [{"node": None}]):
                            self.assertEqual(result["message"], "malformed " + field + " entry")
                        self.assertNotEqual(result["action"], "handback_clean")
        for field in ("reviews", "reviewThreads", "threads", "comments", "issueComments"):
            for value in ("bad", {}, {"nodes": "bad"}, ["bad"]):
                with self.subTest(field=field, masked=value):
                    snapshot = _snapshot(pr={field: value})
                    if field in ("reviewThreads", "threads"):
                        snapshot["reviewThreads"] = []
                    elif field in ("comments", "issueComments"):
                        snapshot["comments"] = []
                    else:
                        snapshot["reviews"] = []
                    code, result = self.inspect(snapshot)
                    self.assertEqual((code, result["reason"]), (2, "invalid-snapshot"))
        for field in ("reviews", "comments", "reviewThreads"):
            with self.subTest(field=field, empty="does not hide nested data"):
                entry = {"id": "masked", "body": "Please fix"}
                if field == "reviewThreads":
                    entry = {"id": "masked"}
                snapshot = _snapshot(pr={field: [entry]})
                snapshot[field] = []
                code, result = self.inspect(snapshot)
                if field == "comments":
                    self.assertEqual((code, result["action"]), (15, "classify_comments"))
                    self.assertEqual(result["comments"][0]["body"], "Please fix")
                elif field == "reviewThreads":
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", "incomplete review thread comments"))
                    self.assertNotEqual(result["action"], "handback_clean")
                    entry["comments"] = [{"id": "c1", "body": "Please fix", "author": "reviewer"}]
                    code, result = self.inspect(snapshot)
                    self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                    self.assertEqual(result["comments"][0]["body"], "Please fix")
                else:
                    self.assertEqual((code, result["action"]), (0, "handback_clean"))
                    self.assertEqual(result["comments"], [])
        for field in ("reviews", "reviewThreads", "threads", "comments", "issueComments"):
            with self.subTest(field=field, empty="connection fields are required"):
                snapshot = _snapshot()
                snapshot[field] = {}
                code, result = self.inspect(snapshot)
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "malformed " + field + " connection"))
            with self.subTest(field=field, empty="count without entries"):
                snapshot = _snapshot()
                snapshot[field] = {"totalCount": 1}
                code, result = self.inspect(snapshot)
                self.assertEqual((code, result["reason"], result["message"]),
                                 (2, "invalid-snapshot", "malformed " + field + " connection"))

    def test_unresolved_threads_without_comments_fail_closed(self):
        self.init()
        for field in ("reviewThreads", "threads"):
            for nested in (False, True):
                for flags in ({}, {"isResolved": False, "isOutdated": False}):
                    for label, comments in (("omitted", {}),
                                            ("null", {"comments": None}),
                                            ("list", {"comments": []}),
                                            ("nodes", {"comments": {"nodes": []}}),
                                            ("edges", {"comments": {"edges": []}}),
                                            ("items", {"comments": {"items": []}})):
                        thread = dict(id="t1", **flags, **comments)
                        for entry in (thread, {"node": thread}):
                            with self.subTest(field=field, nested=nested, flags=flags, comments=label, entry=entry):
                                snapshot = _snapshot(**{field: [entry]}) if not nested else _snapshot(pr={field: [entry]})
                                for command in (self.inspect, self.triage):
                                    code, result = command(snapshot)
                                    self.assertEqual((code, result["action"], result.get("reason"), result.get("message")),
                                                     (2, "refused", "invalid-snapshot", "incomplete review thread comments"))
                for entry in ({}, {"node": {}}):
                    with self.subTest(field=field, nested=nested, entry=entry):
                        snapshot = _snapshot(**{field: [entry]}) if not nested else _snapshot(pr={field: [entry]})
                        for command in (self.inspect, self.triage):
                            code, result = command(snapshot)
                            self.assertEqual((code, result["action"], result.get("reason"), result.get("message")),
                                             (2, "refused", "invalid-snapshot", "incomplete review thread comments"))
        for thread in ({}, {"id": "t1"}, {"comments": None}, {"comments": []}, {"comments": {"nodes": []}}):
            with self.subTest(direct=thread):
                with self.assertRaises(pr_monitor.MonitorError) as raised:
                    pr_monitor._reviews({"threads": [thread], "reviews": [], "comments": []}, {})
                self.assertEqual((raised.exception.reason, raised.exception.message),
                                 ("invalid-snapshot", "incomplete review thread comments"))

    def test_resolved_or_outdated_threads_allow_missing_or_empty_comments(self):
        self.init()
        for field in ("reviewThreads", "threads"):
            for nested in (False, True):
                for status in ({"isResolved": True}, {"isOutdated": True},
                               {"isResolved": True, "isOutdated": False},
                               {"isResolved": False, "isOutdated": True}):
                    for comments in ({}, {"comments": None}, {"comments": []}, {"comments": {"nodes": []}}):
                        with self.subTest(field=field, nested=nested, status=status, comments=comments):
                            thread = dict(id="t1", **status, **comments)
                            snapshot = _snapshot(**{field: [thread]}) if not nested else _snapshot(pr={field: [thread]})
                            for command in (self.inspect, self.triage):
                                code, result = command(snapshot)
                                self.assertEqual((code, result["action"]), (0, "handback_clean"))
                                self.assertEqual(result["itemSignatures"], [])

    def test_unresolved_threads_distinguish_marker_and_empty_comments(self):
        self.init()
        marker = {"id": "c1", "author": "reviewer", "body": "<!-- fst-pr-monitor --> addressed"}
        for field in ("reviewThreads", "threads"):
            for nested in (False, True):
                for comments in ([marker], {"nodes": [marker]}, {"edges": [{"node": marker}]},
                                 [marker, dict(marker, id="c2", body="another <!-- fst-pr-monitor -->")]):
                    with self.subTest(field=field, nested=nested, comments=comments):
                        thread = {"id": "t1", "isResolved": False, "isOutdated": False, "comments": comments}
                        snapshot = _snapshot(**{field: [thread]}) if not nested else _snapshot(pr={field: [thread]})
                        for command in (self.inspect, self.triage):
                            code, result = command(snapshot)
                            self.assertEqual((code, result["action"]), (0, "handback_clean"))
                            self.assertEqual(result["itemSignatures"], [])
                for comments in ([{}], {"nodes": [{}]}, {"edges": [{"node": {}}]}):
                    with self.subTest(field=field, nested=nested, empty_comment=comments):
                        thread = {"id": "t1", "isResolved": False, "isOutdated": False, "comments": comments}
                        snapshot = _snapshot(**{field: [thread]}) if not nested else _snapshot(pr={field: [thread]})
                        for command in (self.inspect, self.triage):
                            code, result = command(snapshot)
                            self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                            self.assertEqual(result["itemSignatures"], ["thread:t1::" + _sha("")])
                            self.assertEqual(result["comments"][0]["body"], "")
                            self.assertTrue(result["comments"][0]["actionable"])

    def test_review_decision_is_not_a_reviews_connection(self):
        self.init()
        for reviews in ([], {"nodes": []}, {"edges": []}, {"items": []}, None):
            with self.subTest(reviews=reviews):
                snapshot = _snapshot(reviewDecision="APPROVED")
                if reviews is not None:
                    snapshot["reviews"] = reviews
                code, result = self.triage(snapshot)
                self.assertEqual((code, result["action"]), (0, "handback_clean"))
                self.assertNotIn("awaiting-re-review", result["warnings"])
        snapshot = _snapshot(reviewDecision="APPROVED", reviews=[{"id": "r1", "state": "CHANGES_REQUESTED",
                                                                  "author": "reviewer", "body": ""}])
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        self.assertIn("awaiting-re-review", result["warnings"])
        snapshot = _snapshot(reviewDecision="APPROVED", reviews="bad")
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["reason"], result["message"]),
                         (2, "invalid-snapshot", "malformed reviews connection"))
        for field in ("reviews", "reviewThreads", "threads", "comments", "issueComments"):
            with self.subTest(field=field, null="allowed"):
                snapshot = _snapshot()
                snapshot[field] = None
                code, result = self.inspect(snapshot)
                self.assertEqual((code, result["action"]), (0, "handback_clean"))

    # endregion

    # region Logs

    def test_log_verdicts_and_ambiguous_bare_names(self):
        failing = _check("build", "FAILURE", workflowName="native", runId="42", jobId="43")
        data = _snapshot([_check(), failing])
        result = self.inspect(data)[1]
        self.assertEqual(result["checksToInspect"][0]["logCommand"], ["gh", "run", "view", "42", "--log-failed"])
        for text, verdict in [
            ("job\tstep\t2026-01-01T00:00:00.123Z Error: The runner has received a shutdown signal\n", "transient"),
            ("Error: Process completed with exit code 1.\nRun python3 .agents/_tools/check_docs.py\nwarning CS8618: x\n", "unknown"),
            ("warning: XCTAssertEqual failed\n", "unknown"),
            ("Source.swift:12:3: warning: XCTAssertEqual failed\n", "unknown"),
            ("warning CS8618: XCTAssertEqual failed\n", "unknown"),
            ("##[warning]XCTAssertEqual failed\n", "unknown"),
            ("warning: XCTAssertEqual failed\nError: The runner has received a shutdown signal\n", "transient"),
            ("error CS0103: x\n", "deterministic"),
            ("XCTAssertEqual failed\n", "deterministic"),
            ("check_docs: 10 files, 2 errors, 0 warnings\n", "deterministic"),
            ("pattern_guard: 1 error(s), 0 warning(s)\n", "deterministic"),
            ("has no Release-Note trailer\n", "deterministic"),
            ("Source.swift:12:3: error: bad\n", "deterministic"),
            ("Error: The runner has received a shutdown signal\nXCTAssertEqual failed\n", "deterministic"),
            ("Error: The runner has received a shutdown signal: XCTAssertEqual failed\n", "transient"),
        ]:
            with self.subTest(text=text):
                code, result = self.inspect(data, "--log", "native/build=" + str(self.log(text)))
                self.assertEqual(result["checks"][1]["verdict"], verdict)
                self.assertEqual(code, 12 if verdict == "transient" else 10)
        self.assertEqual(self.inspect(data, "--log-unavailable", "build")[1]["checks"][1]["verdict"], "unknown")
        no_id = _snapshot([_check(), _check("build", "STARTUP_FAILURE")])
        self.assertEqual(next(check for check in self.inspect(no_id)[1]["checks"] if check["name"] == "build")["verdict"], "unknown")
        self.assertEqual(self.inspect(no_id)[0], 10)
        ambiguous = _snapshot([_check(), failing, _check("build", "FAILURE", workflowName="other", runId="50")])
        self.assertEqual(self.inspect(ambiguous, "--log-unavailable", "build")[1]["reason"], "ambiguous-check")

    def test_bare_name_conflicts_with_empty_workflow_and_canonical_name_wins(self):
        bare = _check("build", "FAILURE", workflowName="", runId="41")
        scoped = _check("build", "FAILURE", workflowName="ci", runId="42")
        data = _snapshot([_check(), bare, scoped])
        log = self.log("XCTAssertEqual failed\n")
        for flag, value in (("--log-unavailable", "build"), ("--log", "build=" + str(log))):
            with self.subTest(flag=flag):
                code, result = self.inspect(data, flag, value)
                self.assertEqual((code, result["reason"], result["message"]), (2, "ambiguous-check", "build"))
        code, result = self.inspect(data, "--log", "ci/build=" + str(log), "--log-unavailable", "ci/build")
        self.assertEqual(code, 11)
        self.assertEqual(next(check for check in result["checks"] if check["checkKey"] == "ci/build")["verdict"], "unknown")
        self.assertEqual(next(check for check in result["checks"] if check["checkKey"] == "build")["verdict"], "needs_logs")
        code, result = self.inspect(data, "--log", "ci/build=" + str(log))
        self.assertEqual(code, 11)
        self.assertEqual(next(check for check in result["checks"] if check["checkKey"] == "ci/build")["verdict"], "deterministic")
        passing = _snapshot([_check(), _check("build", "SUCCESS", workflowName=""),
                             _check("build", "SUCCESS", workflowName="ci")])
        self.assertEqual(self.inspect(passing, "--log", "ci/build=" + str(log))[0], 0)

    def test_slash_in_name_matches_keys_and_names_but_rejects_ambiguity(self):
        data = _snapshot([_check("x", "FAILURE", workflowName="build", runId="41"),
                          _check("build/x", "FAILURE", workflowName="ci", runId="42")])
        log = self.log("XCTAssertEqual failed\n")
        for flag, value in (("--log-unavailable", "build/x"), ("--log", "build/x=" + str(log))):
            with self.subTest(flag=flag):
                code, result = self.inspect(data, flag, value)
                self.assertEqual((code, result["action"], result.get("reason"), result.get("message")),
                                 (2, "refused", "ambiguous-check", "build/x"))

        code, result = self.inspect(data, "--log-unavailable", "ci/build/x")
        self.assertEqual((code, result["action"]), (11, "inspect_logs"))
        self.assertEqual({check["checkKey"]: check["verdict"] for check in result["checks"]},
                         {"build/x": "needs_logs", "ci/build/x": "unknown"})
        self.assertEqual([check["checkKey"] for check in result["checksToInspect"]], ["build/x"])

        code, result = self.inspect(data, "--log-unavailable", "ci/build/x", "--log-unavailable", "x")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual({check["checkKey"]: check["verdict"] for check in result["checks"]},
                         {"build/x": "unknown", "ci/build/x": "unknown"})

    def test_transient_waits_for_sibling_and_caps_evidence(self):
        log = self.log("Error: HTTP 503 Service Unavailable\n")
        data = _snapshot([_check(), _check("build", "FAILURE", runId="5"), _check("sibling", "", "IN_PROGRESS", runId="5")])
        self.init()
        self.call("record-watch")
        self.assertEqual(self.triage(data, "--log", "build=" + str(log))[0], 21)
        large = self.log("\n".join("XCTAssertEqual failed " + "x" * 500 for _ in range(30)))
        data = _snapshot([_check(), _check("build", "FAILURE", runId="5")])
        result = self.inspect(data, "--log", "build=" + str(large))[1]
        evidence = result["checks"][0]["evidence"]
        self.assertEqual(len(evidence), 13)
        self.assertTrue(all(len(line) <= 300 for line in evidence))
        self.assertLessEqual(sum(len(line.encode()) for line in evidence), 4096)

    def test_transient_waits_for_same_run_pending_advisory_sibling(self):
        log = self.log("Error: HTTP 503 Service Unavailable\n")
        data = _snapshot([_check(), _check("build", "FAILURE", runId="5"),
                          _check("sibling", "", "IN_PROGRESS", runId="5")])
        config = self.advisory_config()
        self.assertEqual(self.call("init", "--head", HEAD, config=config)[0], 0)
        for phase, run in (
                ("inspect", lambda: self.inspect(data, "--advisory-check", "sibling", "--log", "build=" + str(log))),
                ("pre_watch", lambda: self.call("triage", "--snapshot", self.snapshot(data),
                                                 "--log", "build=" + str(log), config=config)),
                ("watching", lambda: self.call("triage", "--snapshot", self.snapshot(data),
                                               "--log", "build=" + str(log), config=config))):
            with self.subTest(phase=phase):
                if phase == "watching":
                    self.assertEqual(self.call("record-watch", config=config)[0], 0)
                code, result = run()
                self.assertEqual((code, result["action"]), (21, "wait") if phase == "watching" else (20, "watch"))
                self.assertEqual((result["phase"], result["watching"], result["shouldWatch"]),
                                 ("watching", True, False) if phase == "watching" else ("pre_watch", False, True))
                self.assertEqual(result["pendingRunIds"], ["5"])
                self.assertEqual(result["pending_run_ids"], ["5"])
                self.assertEqual(result["itemSignatures"], [])
                self.assertEqual(result["failingChecks"][0]["verdict"], "transient")
                self.assertEqual(result["failingChecks"][0]["runId"], "5")
                self.assertEqual(result["advisoryFailures"], [])
                self.assertNotIn("rerunKeys", result)

    def test_transient_reruns_completed_run_with_different_pending_advisory(self):
        log = self.log("Error: HTTP 503 Service Unavailable\n")
        data = _snapshot([_check(), _check("build", "FAILURE", runId="5"),
                          _check("sibling", "", "IN_PROGRESS", runId="6")])
        config = self.advisory_config()
        self.assertEqual(self.call("init", "--head", HEAD, config=config)[0], 0)
        for phase, run in (
                ("inspect", lambda: self.inspect(data, "--advisory-check", "sibling", "--log", "build=" + str(log))),
                ("pre_watch", lambda: self.call("triage", "--snapshot", self.snapshot(data),
                                                 "--log", "build=" + str(log), config=config)),
                ("watching", lambda: self.call("triage", "--snapshot", self.snapshot(data),
                                               "--log", "build=" + str(log), config=config))):
            with self.subTest(phase=phase):
                if phase == "watching":
                    self.assertEqual(self.call("record-watch", config=config)[0], 0)
                code, result = run()
                self.assertEqual((code, result["action"], result["rerunKeys"]), (12, "rerun_checks", ["run:5"]))
                self.assertEqual(result["pendingRunIds"], ["6"])
                self.assertEqual(result["itemSignatures"], [])
                self.assertEqual(result["failingChecks"][0]["verdict"], "transient")
                self.assertEqual(result["failingChecks"][0]["runId"], "5")
                self.assertEqual(result["advisoryFailures"], [])
                self.assertFalse(result["shouldWatch"])

    def test_passing_blocking_checks_hand_back_with_pending_advisory(self):
        data = _snapshot([_check(), _check("sibling", "", "IN_PROGRESS", runId="6")])
        config = self.advisory_config()
        self.assertEqual(self.call("init", "--head", HEAD, config=config)[0], 0)
        for phase, run in (
                ("inspect", lambda: self.inspect(data, "--advisory-check", "sibling")),
                ("pre_watch", lambda: self.call("triage", "--snapshot", self.snapshot(data), config=config)),
                ("watching", lambda: self.call("triage", "--snapshot", self.snapshot(data), config=config))):
            with self.subTest(phase=phase):
                if phase == "watching":
                    self.assertEqual(self.call("record-watch", config=config)[0], 0)
                code, result = run()
                self.assertEqual((code, result["action"]), (0, "handback_clean"))
                self.assertEqual(result["pendingRunIds"], ["6"])
                self.assertEqual(result["failingChecks"], [])
                self.assertEqual(result["advisoryFailures"], [])
                self.assertEqual(result["itemSignatures"], [])
                self.assertEqual(result["shouldUnwatch"], phase == "watching")
                self.assertFalse(result["shouldWatch"])
                self.assertNotIn("rerunKeys", result)

    def test_mixed_and_transient_evidence_share_per_check_limits(self):
        def lines(prefix, count):
            return [prefix + str(index).zfill(2) + " " + "x" * (300 - len(prefix) - 3)
                    for index in range(count)]

        def assert_bounds(result):
            for check in result["checks"] + result["failingChecks"]:
                with self.subTest(check=check["checkKey"]):
                    combined = check["evidence"] + check["transientEvidence"]
                    self.assertLessEqual(len(combined), 20)
                    self.assertLessEqual(sum(len(line.encode("utf-8")) for line in combined), 4096)
                    self.assertTrue(all(len(line) <= 300 for line in combined))

        mixed = lines("XCTAssertEqual failed ", 25) + lines("No space left on device ", 25)
        transient = lines("HTTP 503 Service Unavailable ", 25)
        checks = [_check(), _check("build", "FAILURE", runId="5"),
                  _check("apple-ci", "FAILURE", runId="5"), _check("transient", "FAILURE", runId="6")]
        code, result = self.inspect(_snapshot(checks), "--log", "build=" + str(self.log("\n".join(mixed), "mixed.txt")),
                                    "--log", "transient=" + str(self.log("\n".join(transient), "transient.txt")))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        assert_bounds(result)
        by_key = {check["checkKey"]: check for check in result["checks"]}
        self.assertEqual(len(by_key["build"]["evidence"]), 13)
        self.assertEqual(by_key["build"]["transientEvidence"], [])
        self.assertEqual(len(by_key["transient"]["evidence"]), 13)
        self.assertEqual(by_key["transient"]["transientEvidence"], [])
        self.assertTrue(by_key["apple-ci"]["derivative"])
        self.assertEqual(by_key["apple-ci"]["evidence"], by_key["build"]["evidence"])
        self.assertEqual(by_key["apple-ci"]["transientEvidence"], [])

        partial = lines("XCTAssertEqual failed ", 2) + lines("No space left on device ", 25)
        code, result = self.inspect(_snapshot(checks), "--log", "build=" + str(self.log("\n".join(partial), "partial.txt")),
                                    "--log", "transient=" + str(self.log("\n".join(transient), "transient.txt")))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        assert_bounds(result)
        by_key = {check["checkKey"]: check for check in result["checks"]}
        self.assertEqual((len(by_key["build"]["evidence"]), len(by_key["build"]["transientEvidence"])), (2, 11))
        self.assertEqual(by_key["apple-ci"]["evidence"], by_key["build"]["evidence"])
        self.assertEqual(by_key["apple-ci"]["transientEvidence"], [])

        unicode_lines = [line[:-20] + "\u00e9" * 20 for line in transient]
        code, result = self.inspect(_snapshot(checks), "--log", "build=" + str(self.log("\n".join(partial), "partial.txt")),
                                    "--log", "transient=" + str(self.log("\n".join(unicode_lines), "unicode.txt")))
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        assert_bounds(result)
        by_key = {check["checkKey"]: check for check in result["checks"]}
        self.assertEqual(len(by_key["transient"]["evidence"]), 12)
        self.assertEqual(by_key["transient"]["transientEvidence"], [])

    # endregion

    # region Reviews, comments and conflicts

    def test_outer_empty_feedback_fields_do_not_mask_nested_actionable_entries(self):
        feedback = {
            "reviews": ({"id": "r1", "state": "CHANGES_REQUESTED", "author": "reviewer",
                         "body": "Please change"}, "review", 10, "delegate_fix"),
            "reviewThreads": ({"id": "t1", "comments": {"nodes": [
                {"id": "c1", "body": "Please fix", "author": "reviewer"}]}}, "thread", 10, "delegate_fix"),
            "threads": ({"id": "t2", "comments": [
                {"id": "c2", "body": "Please fix too", "author": "reviewer"}]}, "thread", 10, "delegate_fix"),
            "comments": ({"id": "c3", "body": "Please explain", "author": "reviewer"}, "comment", 15, "classify_comments"),
            "issueComments": ({"id": "c4", "body": "Please explain too", "author": "reviewer"}, "comment", 15, "classify_comments"),
        }
        for field, (entry, kind, exit_code, action) in feedback.items():
            for empty in ([], {"nodes": []}):
                with self.subTest(field=field, empty=empty):
                    snapshot = {"headSha": HEAD, "checks": [_check()], "reviews": empty, "reviewThreads": empty,
                                "threads": empty, "comments": empty, "issueComments": empty, "pr": {field: [entry]}}
                    for command in (self.inspect, self.triage):
                        if command == self.triage:
                            self.init()
                        code, result = command(snapshot)
                        self.assertEqual((code, result["action"]), (exit_code, action))
                        self.assertNotEqual(result["action"], "handback_clean")
                        self.assertEqual([item["kind"] for item in result["comments"]], [kind])
                        if kind == "comment":
                            self.assertEqual([item["key"] for item in result["items"]], [result["comments"][0]["key"]])
                        else:
                            self.assertEqual(result["itemSignatures"], [result["comments"][0]["key"]])

    def test_outer_and_nested_feedback_are_deduplicated_by_item_key(self):
        thread = {"id": "t1", "comments": [{"id": "c1", "body": "Please fix", "author": "reviewer"}]}
        other_thread = {"id": "t2", "comments": [{"id": "c2", "body": "Please fix too", "author": "reviewer"}]}
        review = {"id": "r1", "state": "CHANGES_REQUESTED", "author": "reviewer", "body": "Please change"}
        other_review = {"id": "r2", "state": "CHANGES_REQUESTED", "author": "another", "body": "Please change too"}
        comment = {"id": "c3", "body": "Please explain", "author": "reviewer"}
        other_comment = {"id": "c4", "body": "Please explain too", "author": "reviewer"}
        for outer_alias, nested_alias in (("reviewThreads", "reviewThreads"), ("threads", "threads"),
                                           ("reviewThreads", "threads"), ("threads", "reviewThreads")):
            with self.subTest(outer=outer_alias, nested=nested_alias):
                snapshot = _snapshot(**{outer_alias: [thread]}, reviews=[review], comments=[comment],
                                      pr={nested_alias: [dict(thread), other_thread],
                                          "reviews": [dict(review), other_review],
                                          "comments": [dict(comment), other_comment]})
                code, result = self.inspect(snapshot)
                self.assertEqual((code, result["action"]), (15, "classify_comments"))
                items = result["comments"]
                self.assertEqual(len(items), 6)
                self.assertEqual(len({item["key"] for item in items}), 6)
                self.assertEqual([item["key"] for item in items], [
                    "thread:t1:c1:" + _sha("Please fix"), "thread:t2:c2:" + _sha("Please fix too"),
                    "review:reviewer:r1:" + _sha("Please change"), "review:another:r2:" + _sha("Please change too"),
                    "comment:c3:" + _sha("Please explain"), "comment:c4:" + _sha("Please explain too"),
                ])
                self.assertEqual([item["kind"] for item in items], ["thread", "thread", "review", "review", "comment", "comment"])
                self.assertEqual([item["key"] for item in result["items"]], [item["key"] for item in items[4:]])
        snapshot = _snapshot(reviewThreads=[thread], reviews=[review], comments=[comment],
                             pr={"reviewThreads": [thread], "reviews": [review], "comments": [comment]})
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        self.assertEqual(len(result["comments"]), 3)
        self.assertEqual(len({item["key"] for item in result["comments"]}), 3)
        self.assertEqual(result["comments"][0]["key"], "thread:t1:c1:" + _sha("Please fix"))
        snapshot = _snapshot(reviewThreads=[thread], threads=[dict(thread)], reviews=[review],
                             pr={"reviewThreads": [dict(thread)], "threads": [dict(thread)], "reviews": [dict(review)]})
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(len(result["comments"]), 2)
        self.assertEqual(result["itemSignatures"], ["review:reviewer:r1:" + _sha("Please change"),
                                                    "thread:t1:c1:" + _sha("Please fix")])

    def test_conflict_precedence_never_masks_outer_or_nested_indicators(self):
        for field, conflict, clean in (("mergeable", "CONFLICTING", "MERGEABLE"),
                                       ("mergeable", "DIRTY", "MERGEABLE"),
                                       ("mergeStateStatus", "DIRTY", "CLEAN"),
                                       ("hasConflicts", True, False)):
            for nested in (False, True):
                with self.subTest(field=field, conflict=conflict, nested=nested):
                    snapshot = {"headSha": HEAD, "checks": [_check()],
                                field: clean if nested else conflict, "pr": {field: conflict if nested else clean}}
                    for command in (self.inspect, self.triage):
                        if command == self.triage:
                            self.init()
                        code, result = command(snapshot)
                        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                        self.assertIn("conflict", result["itemSignatures"])
                        self.assertNotEqual(result["action"], "handback_clean")
        for field, values in (("mergeable", ("UNKNOWN", "MERGEABLE")), ("mergeable", ("", "MERGEABLE")),
                              ("mergeable", (" ", "MERGEABLE")), ("mergeable", ("DIRTY", "CONFLICTING")),
                              ("mergeable", ("UNKNOWN", "CONFLICTING")), ("mergeable", ("CONFLICTING", "UNKNOWN")),
                              ("mergeStateStatus", ("CLEAN", "DIRTY")), ("mergeStateStatus", ("UNKNOWN", "CLEAN")),
                              ("mergeStateStatus", (" ", "CLEAN"))):
            for outer, inner in (values, tuple(reversed(values))):
                with self.subTest(field=field, outer=outer, inner=inner):
                    snapshot = _snapshot(**{field: outer}, pr={field: inner})
                    result = pr_monitor._normalize(snapshot, {})
                    if field == "mergeable":
                        expected = next((value for value in (outer, inner) if value in {"CONFLICTING", "DIRTY"}),
                                        "UNKNOWN" if "UNKNOWN" in (outer, inner) else "MERGEABLE")
                    else:
                        expected = "DIRTY" if "DIRTY" in (outer, inner) else (
                            outer if outer.strip() else inner)
                    self.assertEqual(result[field], expected)
                    if field == "mergeable" and "UNKNOWN" in (outer, inner) and "CONFLICTING" not in (outer, inner):
                        code, result = self.inspect(snapshot)
                        self.assertEqual((code, result["action"]), (0, "handback_clean"))
                        self.assertIn("mergeable-unknown", result["warnings"])
        self.assertEqual(pr_monitor._normalize(_snapshot(mergeable=" ", mergeStateStatus=None, pr={}), {})["mergeable"], "")
        self.assertEqual(pr_monitor._normalize(_snapshot(mergeable=" ", mergeStateStatus=None, pr={}), {})["mergeStateStatus"], "")
        self.assertEqual(pr_monitor._normalize(_snapshot(mergeable=" conflicting ", pr={"mergeable": "MERGEABLE"}), {})["mergeable"],
                         "CONFLICTING")

    def test_distinct_feedback_sources_validate_all_entries_and_comment_aliases(self):
        thread = {"id": "t1", "comments": [{"id": "c1", "body": "Please fix", "author": "reviewer"}]}
        review = {"id": "r1", "state": "CHANGES_REQUESTED", "author": "reviewer", "body": "Please change"}
        comment = {"id": "c2", "body": "Please explain", "author": "reviewer"}
        for field, entry in (("reviewThreads", thread), ("threads", thread), ("reviews", review),
                             ("comments", comment), ("issueComments", comment)):
            for nested in (False, True):
                with self.subTest(field=field, nested=nested):
                    snapshot = _snapshot(**{field: [entry] if nested else {"nodes": "bad"}},
                                         pr={field: {"nodes": "bad"} if nested else [entry]})
                    code, result = self.inspect(snapshot)
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", "malformed " + field + " connection"))
        for outer_alias, nested_alias in (("comments", "issueComments"), ("issueComments", "comments"),
                                           ("issueComments", "issueComments")):
            with self.subTest(outer=outer_alias, nested=nested_alias):
                snapshot = _snapshot(**{outer_alias: [comment]}, pr={nested_alias: [dict(comment)]})
                code, result = self.inspect(snapshot)
                self.assertEqual((code, result["action"]), (15, "classify_comments"))
                self.assertEqual([item["key"] for item in result["items"]], ["comment:c2:" + _sha("Please explain")])

    def test_malformed_conflicts_states_heads_and_pr_wrappers_fail_closed(self):
        self.init()
        for malformed in ("true", "false", 0, 1, [], {}):
            for nested in (False, True):
                with self.subTest(malformed=malformed, nested=nested):
                    snapshot = _snapshot(hasConflicts=not nested, pr={"hasConflicts": malformed if nested else False})
                    if not nested:
                        snapshot["hasConflicts"] = malformed
                    for command in (self.inspect, self.triage):
                        code, result = command(snapshot)
                        self.assertEqual((code, result["reason"], result["message"]),
                                         (2, "invalid-snapshot", "malformed hasConflicts"))
        for outer, nested in (({"state": "OPEN"}, {"state": "CLOSED"}),
                              ({"state": "CLOSED"}, {"state": "OPEN"}),
                              ({"status": "MERGED"}, {"state": "OPEN"}),
                              ({"state": "OPEN", "status": "CLOSED"}, {}),
                              ({}, {"state": "OPEN", "status": "CLOSED"})):
            with self.subTest(outer=outer, nested=nested):
                snapshot = {"headSha": HEAD, "checks": [_check()], **outer, "pr": nested}
                for command in (self.inspect, self.triage):
                    code, result = command(snapshot)
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", "conflicting PR state"))
        snapshot = {"headSha": HEAD, "checks": [_check()], "state": "OPEN", "pr": {"state": "open"}}
        self.assertEqual(self.inspect(snapshot)[1]["action"], "handback_clean")
        snapshot["pr"] = {"status": "unknown"}
        self.assertEqual(self.inspect(snapshot)[1]["action"], "handback_clean")
        for outer, nested in (({"headSha": HEAD}, {"headSha": OTHER}), ({"headRefOid": HEAD}, {"head": {"sha": OTHER}}),
                              ({"headRef": {"target": {"oid": HEAD}}}, {"headSHA": OTHER}),
                              ({"head_sha": HEAD}, {"headRef": {"oid": OTHER}})):
            with self.subTest(outer=outer, nested=nested):
                snapshot = {"checks": [_check()], **outer, "pr": nested}
                for command in (self.inspect, self.triage):
                    code, result = command(snapshot)
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", "conflicting headSha"))
        snapshot = {"headSha": HEAD, "checks": [_check()], "pr": {"headSHA": HEAD.upper()}}
        self.assertEqual(self.inspect(snapshot)[1]["action"], "handback_clean")
        snapshot = {"headSha": "invalid", "checks": [_check()], "pr": {"headSha": HEAD}}
        self.assertEqual(self.inspect(snapshot)[1]["headSha"], HEAD)
        snapshot = {"headSha": HEAD, "checks": [_check()], "pr": {"headSha": "invalid"}}
        self.assertEqual(self.inspect(snapshot)[1]["headSha"], HEAD)
        for field in ("pr", "pullRequest", "pull_request"):
            for malformed in ("bad", [], 0, False):
                with self.subTest(field=field, malformed=malformed):
                    for snapshot in (_snapshot(**{field: malformed}),
                                     {"data": _snapshot(**{field: malformed})},
                                     {"data": {"repository": _snapshot(**{field: malformed})}},
                                     _snapshot(pr={field: malformed})):
                        for command in (self.inspect, self.triage):
                            code, result = command(snapshot)
                            self.assertEqual((code, result["reason"], result["message"]),
                                             (2, "invalid-snapshot", "expected a PR object"))
        for field in ("pr", "pullRequest", "pull_request"):
            with self.subTest(field=field, malformed=None):
                self.assertEqual(self.inspect(_snapshot(**{field: None}))[1]["action"], "handback_clean")
        self.assertEqual(self.inspect({"data": {"repository": {"pullRequest": _snapshot()}}})[1]["action"], "handback_clean")
        self.assertEqual(self.inspect({"data": {"pull_request": _snapshot()}})[1]["action"], "handback_clean")

    def test_all_wrapper_layers_preserve_outer_checks_feedback_and_conflicts(self):
        failure = _check("build", "FAILURE")
        passing = _check("build")
        thread = {"id": "t1", "comments": [{"id": "c1", "body": "Please fix", "author": "reviewer"}]}
        review = {"id": "r1", "state": "CHANGES_REQUESTED", "author": "reviewer", "body": "Please change"}
        comment = {"id": "c2", "body": "Please explain", "author": "reviewer"}
        empty = {"checks": [passing], "reviewThreads": [], "threads": [], "reviews": [],
                 "comments": [], "issueComments": [], "mergeable": "MERGEABLE",
                 "mergeStateStatus": "CLEAN", "hasConflicts": False}
        wrappers = (lambda child: {"pullRequest": child},
                    lambda child: {"pull_request": child},
                    lambda child: {"pr": child},
                    lambda child: {"data": {"repository": {"pullRequest": child}}},
                    lambda child: {"data": {"pullRequest": {"repository": {"pr": {"pull_request": child}}}}})
        for wrap in wrappers:
            for field, value, expected, signature in (
                    ("checks", [failure], "delegate_fix", "check:build"),
                    ("statusCheckRollup", [failure], "delegate_fix", "check:build"),
                    ("statusChecks", [failure], "delegate_fix", "check:build"),
                    ("comments", [comment], "classify_comments", None),
                    ("issueComments", [comment], "classify_comments", None),
                    ("reviews", [review], "delegate_fix", "review:reviewer:r1:" + _sha("Please change")),
                    ("reviewThreads", [thread], "delegate_fix", "thread:t1:c1:" + _sha("Please fix")),
                    ("threads", [thread], "delegate_fix", "thread:t1:c1:" + _sha("Please fix")),
                    ("mergeable", "CONFLICTING", "delegate_fix", "conflict"),
                    ("mergeStateStatus", "DIRTY", "delegate_fix", "conflict"),
                    ("hasConflicts", True, "delegate_fix", "conflict")):
                with self.subTest(wrapper=wrap(empty), field=field):
                    snapshot = _snapshot(**{field: value})
                    snapshot.update(wrap(empty))
                    for command in (self.inspect, self.triage):
                        if command == self.triage:
                            self.init()
                        code, result = command(snapshot)
                        self.assertEqual((code, result["action"]), (15 if expected == "classify_comments" else 10, expected))
                        self.assertNotEqual(result["action"], "handback_clean")
                        if signature:
                            self.assertEqual(result["itemSignatures"], [signature])
                        elif field in ("comments", "issueComments"):
                            self.assertEqual([item["key"] for item in result["items"]],
                                             ["comment:c2:" + _sha("Please explain")])
        snapshot = {"headSha": HEAD, "checks": [_check()],
                    "data": {"reviews": [review], "repository": {"mergeStateStatus": "DIRTY",
                              "pullRequest": {"checks": [_check()], "comments": []}}}}
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(result["itemSignatures"], ["conflict", "review:reviewer:r1:" + _sha("Please change")])

    def test_same_named_checks_keep_source_ties_conservative_and_rank_real_reruns(self):
        failure = _check("build", "FAILURE")
        passing = _check("build")
        for outer, inner in ((failure, passing), (passing, failure)):
            with self.subTest(outer=outer, inner=inner):
                code, result = self.inspect(_snapshot([_check(), outer], pullRequest={"checks": [inner]}))
                self.assertEqual((code, result["action"], result["itemSignatures"]),
                                 (10, "delegate_fix", ["check:build"]))
        code, result = self.inspect(_snapshot([_check(), failure, passing]))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        older = dict(failure, startedAt="2026-01-01T00:00:00Z", databaseId=1)
        newer = dict(passing, startedAt="2026-01-02T00:00:00Z", databaseId=2)
        code, result = self.inspect(_snapshot([_check(), older], pullRequest={"checks": [newer]}))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        code, result = self.inspect(_snapshot([_check(), newer], pullRequest={"checks": [older]}))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))

    def test_same_object_check_fields_keep_conservative_cross_field_ties(self):
        failure = _check("build", "FAILURE")
        passing = _check("build")
        for field in ("statusCheckRollup", "statusChecks"):
            for checks, rollup in (([failure], [passing]), ([passing], [failure])):
                with self.subTest(field=field, checks=checks, rollup=rollup):
                    snapshot = {"headSha": HEAD, "checks": checks, field: rollup}
                    for command in (self.inspect, self.triage):
                        if command == self.triage:
                            self.init()
                        code, result = command(snapshot)
                        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                        self.assertNotEqual(result["action"], "handback_clean")
                        self.assertEqual(result["itemSignatures"], ["check:build"])
        self.assertEqual(self.inspect({"headSha": HEAD, "checks": [_check(), failure, passing]})[1]["action"],
                         "handback_clean")
        older = dict(failure, startedAt="2026-01-01T00:00:00Z", databaseId=1)
        newer = dict(passing, startedAt="2026-01-02T00:00:00Z", databaseId=2)
        snapshot = {"headSha": HEAD, "checks": [_check(), older], "statusCheckRollup": [newer]}
        self.assertEqual(self.inspect(snapshot)[1]["action"], "handback_clean")

    def test_snapshot_wrapper_preserves_checks_conflicts_feedback_and_head(self):
        snapshot = {"headSha": HEAD, "checks": [_check()],
                    "snapshot": {"checks": [_check("build", "FAILURE")]}}
        for command in (self.inspect, self.triage):
            if command == self.triage:
                self.init()
            code, result = command(snapshot)
            self.assertEqual((code, result["action"], result["itemSignatures"]),
                             (10, "delegate_fix", ["check:build"]))
            self.assertNotEqual(result["action"], "handback_clean")
            code, result = command({"headSha": HEAD, "checks": [_check()],
                                    "snapshot": {"mergeable": "CONFLICTING"}})
            self.assertEqual((code, result["action"], result["itemSignatures"]),
                             (10, "delegate_fix", ["conflict"]))
            self.assertNotEqual(result["action"], "handback_clean")
            for malformed in ("bad", [], 0, False):
                with self.subTest(command=command.__name__, malformed=malformed):
                    for data in ({"headSha": HEAD, "checks": [_check()], "snapshot": malformed},
                                 {"data": {"repository": {"pullRequest": {"snapshot": malformed}}}, **snapshot}):
                        code, result = command(data)
                        self.assertEqual((code, result["reason"], result["message"]),
                                         (2, "invalid-snapshot", "expected a PR object"))
        for field, entry, action, signature in (
                ("reviews", {"id": "r1", "state": "CHANGES_REQUESTED", "author": "alice", "body": "Fix"},
                 "delegate_fix", "review:alice:r1:" + _sha("Fix")),
                ("threads", {"id": "t1", "comments": [{"id": "c1", "body": "Fix", "author": "alice"}]},
                 "delegate_fix", "thread:t1:c1:" + _sha("Fix")),
                ("comments", {"id": "c2", "body": "Fix", "author": "alice"},
                 "classify_comments", "comment:c2:" + _sha("Fix"))):
            with self.subTest(field=field):
                snapshot = {"headSha": HEAD, "checks": [_check()], "snapshot": {"snapshot": {field: [entry]}}}
                code, result = self.inspect(snapshot)
                self.assertEqual((code, result["action"]), (15 if action == "classify_comments" else 10, action))
                self.assertEqual([item["key"] for item in result["comments"]], [signature])
        snapshot = {"checks": [_check()], "snapshot": {"headSha": HEAD, "state": "CLOSED"}}
        self.assertEqual(self.inspect(snapshot)[1]["action"], "terminate_closed")
        snapshot["headSha"] = OTHER
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["reason"], result["message"]), (2, "invalid-snapshot", "conflicting headSha"))
        snapshot = {"headSha": HEAD, "checks": [_check()], "state": "OPEN", "snapshot": {"state": "CLOSED"}}
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["reason"], result["message"]), (2, "invalid-snapshot", "conflicting PR state"))

    def test_wrapper_hierarchy_validates_every_container_and_source(self):
        for field in ("data", "repository"):
            for malformed in ("bad", [], 0, False):
                for snapshot in (dict(_snapshot(), **{field: malformed}),
                                 {"data": {"repository": {"pullRequest": {"headSha": HEAD, field: malformed}}}},
                                 _snapshot(pullRequest={"pr": {field: malformed}})):
                    with self.subTest(field=field, malformed=malformed, snapshot=snapshot):
                        code, result = self.inspect(snapshot)
                        self.assertEqual((code, result["reason"], result["message"]),
                                         (2, "invalid-snapshot", "expected a PR object"))
        for field, malformed, message in (
                ("checks", {"nodes": "bad"}, "malformed checks connection"),
                ("statusCheckRollup", {"nodes": "bad"}, "malformed statusCheckRollup connection"),
                ("statusChecks", {"nodes": "bad"}, "malformed statusChecks connection"),
                ("reviews", {"nodes": "bad"}, "malformed reviews connection"),
                ("reviewThreads", {"nodes": "bad"}, "malformed reviewThreads connection"),
                ("threads", {"nodes": "bad"}, "malformed threads connection"),
                ("comments", {"nodes": "bad"}, "malformed comments connection"),
                ("issueComments", {"nodes": "bad"}, "malformed issueComments connection"),
                ("state", "CLOSED", "conflicting PR state"),
                ("status", "MERGED", "conflicting PR state"),
                ("hasConflicts", "true", "malformed hasConflicts")):
            for wrap in (lambda bad: {"data": bad},
                         lambda bad: {"repository": bad},
                         lambda bad: {"pullRequest": {"pr": bad}},
                         lambda bad: {"data": {"repository": {"pull_request": bad}}}):
                with self.subTest(field=field, wrapper=wrap({field: malformed})):
                    snapshot = _snapshot(**wrap({field: malformed}))
                    code, result = self.inspect(snapshot)
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", message))
        self.assertEqual(self.inspect({"data": None, "repository": None, **_snapshot()})[1]["action"], "handback_clean")
        outer = _snapshot()
        child = {"headSha": HEAD}
        outer["pullRequest"] = child
        child["pr"] = outer
        self.assertEqual(pr_monitor._pr_sources(outer), (outer, child))
        self.assertEqual(pr_monitor._normalize(outer, {})["headSha"], HEAD)
        distinct = {"pr": {"headSha": HEAD}}
        outer = {"data": {"repository": {"pullRequest": distinct}},
                 "pullRequest": distinct, "pr": {"headSha": HEAD}}
        self.assertEqual(pr_monitor._pr_sources(outer),
                         (outer, outer["data"], outer["data"]["repository"], distinct, distinct["pr"], outer["pr"]))

    def test_all_head_aliases_in_one_object_and_across_wrappers_are_checked(self):
        for head_fields in ({"headSha": HEAD, "headRefOid": OTHER},
                            {"headSha": HEAD, "head": {"sha": OTHER}},
                            {"headSHA": HEAD, "headRef": {"target": {"oid": OTHER}}},
                            {"head_sha": HEAD, "headRef": {"name": OTHER}},
                            {"headRef": {"oid": HEAD, "target": OTHER}},
                            {"head": {"oid": HEAD, "refOid": OTHER}},
                            {"head": {"sha": HEAD, "oid": OTHER}}):
            with self.subTest(head_fields=head_fields):
                snapshot = {"checks": [_check()], **head_fields}
                for command in (self.inspect, self.triage):
                    if command == self.triage:
                        self.init()
                    code, result = command(snapshot)
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (2, "invalid-snapshot", "conflicting headSha"))
        for field in ("pullRequest", "pull_request", "pr"):
            snapshot = {"checks": [_check()], "headSha": HEAD, field: {"headSha": OTHER, "checks": [_check()]}}
            code, result = self.inspect(snapshot)
            self.assertEqual((code, result["reason"], result["message"]),
                             (2, "invalid-snapshot", "conflicting headSha"))
        snapshot = {"data": {"repository": {"pullRequest": {"head": {"sha": OTHER}}}},
                    "checks": [_check()], "headSha": HEAD}
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["reason"], result["message"]),
                         (2, "invalid-snapshot", "conflicting headSha"))
        for field, value in (("headSha", HEAD), ("headSHA", HEAD), ("headRefOid", HEAD), ("head_sha", HEAD),
                             ("headRef", {"oid": HEAD}), ("headRef", {"target": HEAD}),
                             ("headRef", {"target": {"oid": HEAD}}), ("headRef", {"name": HEAD}),
                             ("head", {"sha": HEAD}), ("head", {"oid": HEAD}), ("head", {"refOid": HEAD}),
                             ("head", HEAD)):
            with self.subTest(field=field, value=value):
                code, result = self.inspect({"checks": [_check()], field: value})
                self.assertEqual((code, result["action"], result["headSha"]), (0, "handback_clean", HEAD))
        snapshot = {"checks": [_check()], "headSha": HEAD.upper(), "headRefOid": HEAD,
                    "pullRequest": {"head": {"sha": HEAD}}}
        self.assertEqual(self.inspect(snapshot)[1]["headSha"], HEAD.upper())
        code, result = self.inspect({"checks": [_check()], "headSha": "invalid",
                                     "pullRequest": {"headRef": {"name": "not-a-sha"}}})
        self.assertEqual((code, result["reason"], result["message"]), (2, "invalid-snapshot", "missing headSha"))

    def test_threads_reviews_and_edit_sensitive_keys(self):
        thread = {"id": "t1", "isResolved": False, "comments": {"nodes": [
            {"id": "c1", "body": "Fix it", "author": {"login": "reviewer"}},
            {"id": "c2", "body": "<!-- fst-pr-monitor --> addressed", "author": {"login": "SFenton"}}]}}
        data = _snapshot(threads=[thread], mergeable="UNKNOWN")
        result = self.inspect(data)[1]
        key = "thread:t1:c1:" + _sha("Fix it")
        self.assertEqual(result["itemSignatures"], [key])
        self.assertIn("mergeable-unknown", result["warnings"])
        thread["comments"]["nodes"][0]["body"] = "Fix it now"
        self.assertNotEqual(self.inspect(data)[1]["itemSignatures"], [key])
        self.init()
        self.call("record-watch")
        review = {"id": "r1", "author": {"login": "reviewer"}, "state": "CHANGES_REQUESTED", "body": "Please change"}
        data = _snapshot(reviews=[review], threads=[])
        key = self.triage(data)[1]["itemSignatures"][0]
        self.call("record-comment", "--item", key, "--as", "declined")
        result = self.triage(data)[1]
        self.assertIn("awaiting-re-review", result["warnings"])
        self.assertIn("declined-comments", result["warnings"])
        self.assertEqual(result["action"], "handback_clean")
        review["body"] = ""
        self.assertEqual(self.triage(_snapshot(reviews=[review], threads=[]))[0], 15)
        review["id"] = "r2"
        self.assertEqual(self.triage(_snapshot(reviews=[review], threads=[thread]))[0], 10)
        thread["comments"]["nodes"] = [{"id": "c1", "body": "Fix it now", "author": {"login": "reviewer"}}]
        self.assertEqual(self.triage(_snapshot(reviews=[review], threads=[thread]))[0], 10)
        thread["isResolved"] = True
        self.assertEqual(self.triage(_snapshot(reviews=[review], threads=[thread]))[1]["action"], "handback_clean")
        newer = {"id": "r3", "author": {"login": "reviewer"}, "state": "APPROVED", "body": ""}
        self.assertNotIn("awaiting-re-review", self.triage(_snapshot(reviews=[review, newer]))[1]["warnings"])

    def test_empty_change_request_is_not_suppressed_by_reply_to_another_reviewers_thread(self):
        thread = {"id": "t1", "isResolved": True, "comments": {"nodes": [
            {"id": "c2", "databaseId": 2, "author": {"login": "alice"}, "body": "I agree",
             "createdAt": "2026-01-02T00:00:00Z"},
            {"id": "c1", "databaseId": 1, "author": {"login": "bob"}, "body": "Please fix this",
             "createdAt": "2026-01-01T00:00:00Z"}]}}
        review = {"id": "r1", "author": {"login": "alice"}, "state": "CHANGES_REQUESTED", "body": ""}
        self.init()
        self.call("record-watch")
        code, result = self.triage(_snapshot(reviews=[review], threads=[thread]))
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        self.assertEqual([item["key"] for item in result["items"]], ["review:alice:r1:empty"])
        self.assertEqual(result["items"][0]["author"], "alice")
        self.assertIn("awaiting-re-review", result["warnings"])

    def test_empty_change_request_is_suppressed_by_own_resolved_thread(self):
        thread = {"id": "t1", "isResolved": True, "comments": {"nodes": [
            {"id": "c2", "databaseId": 2, "author": {"login": "bob"}, "body": "Fixed",
             "createdAt": "2026-01-02T00:00:00Z"},
            {"id": "c1", "databaseId": 1, "author": {"login": "Alice"}, "body": "Please fix this",
             "createdAt": "2026-01-01T00:00:00Z"}]}}
        review = {"id": "r1", "author": {"login": "alice"}, "state": "CHANGES_REQUESTED", "body": ""}
        self.init()
        self.call("record-watch")
        code, result = self.triage(_snapshot(reviews=[review], threads=[thread]))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        self.assertEqual(result["comments"], [])
        self.assertIn("awaiting-re-review", result["warnings"])

    def test_thread_author_prefers_explicit_author_and_chronological_non_marker_comments(self):
        marker = {"author": "marker", "body": "<!-- fst-pr-monitor --> addressed",
                  "createdAt": "2025-01-01T00:00:00Z", "databaseId": 1}
        bob = {"user": {"login": "bob"}, "body": "First by date",
               "submittedAt": "2026-01-01T00:00:00Z", "databaseId": 99}
        alice = {"author": "alice", "body": "Later by date",
                 "createdAt": "2026-01-02T00:00:00Z", "id": 1}
        self.assertEqual(pr_monitor._thread_author({"author": {"login": "explicit"}, "user": "other",
                                                    "comments": [bob]}), "explicit")
        self.assertEqual(pr_monitor._thread_author({"author": {}, "user": "fallback",
                                                    "comments": [bob]}), "fallback")
        self.assertEqual(pr_monitor._thread_author({"comments": {"edges": [
            {"node": marker}, {}, {"node": alice}, {"node": bob}]}}), "bob")
        self.assertEqual(pr_monitor._thread_author({"comments": [marker, {}]}), "")
        with self.assertRaises(pr_monitor.MonitorError) as raised:
            pr_monitor._thread_author({"comments": [marker, {}, None]})
        self.assertEqual((raised.exception.reason, raised.exception.message),
                         ("invalid-snapshot", "malformed thread comments entry"))
        tied = {"author": "tied", "body": "Same date and ID", "createdAt": bob["submittedAt"], "id": 99}
        self.assertEqual(pr_monitor._thread_author({"comments": [tied, bob]}), "tied")

    def test_latest_reviews_are_case_insensitive_and_anonymous_reviews_stay_distinct(self):
        earlier = {"id": "r1", "databaseId": 1, "author": {"login": "Alice"}, "state": "CHANGES_REQUESTED",
                   "body": "", "submittedAt": "2026-01-01T00:00:00Z"}
        later = {"id": "r2", "databaseId": 2, "author": {"login": "alice"}, "state": "APPROVED",
                 "body": "", "submittedAt": "2026-01-02T00:00:00Z"}
        self.init()
        code, result = self.triage(_snapshot(reviews=[later, earlier]))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        self.assertNotIn("awaiting-re-review", result["warnings"])
        later.update(state="CHANGES_REQUESTED", author={"login": "Alice"})
        code, result = self.triage(_snapshot(reviews=[earlier, later]))
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        self.assertEqual([item["key"] for item in result["items"]], ["review:Alice:r2:empty"])
        anonymous = [{"id": "a", "author": None, "state": "CHANGES_REQUESTED", "body": ""},
                     {"id": "b", "author": "", "state": "CHANGES_REQUESTED", "body": ""}]
        code, result = self.triage(_snapshot(reviews=anonymous, threads=[{"id": "t1", "author": "alice", "isResolved": True}]))
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        self.assertEqual([item["key"] for item in result["items"]], ["review::a:empty", "review::b:empty"])
        self.assertTrue(all(item["author"] == "" for item in result["items"]))

    def test_anonymous_reviews_rank_by_group_and_entry_indices(self):
        comment = {"id": "c", "state": "COMMENTED"}
        first = {"id": "a", "state": "CHANGES_REQUESTED"}
        second = {"id": "b", "state": "CHANGES_REQUESTED"}
        reviews, decisive = pr_monitor._ranked_reviews([[comment], [first, second], [first]])
        self.assertEqual([review["id"] for review in reviews], ["c", "a", "b"])
        self.assertEqual([review["id"] for review in decisive], ["a", "b", "a"])

    def test_superseded_nonempty_approval_still_requires_classification(self):
        earlier = {"id": "r1", "databaseId": 1, "author": {"login": "reviewer"}, "state": "APPROVED",
                   "body": "One question before merging", "submittedAt": "2026-01-01T00:00:00Z"}
        later = {"id": "r2", "databaseId": 2, "author": {"login": "reviewer"}, "state": "APPROVED",
                 "body": "", "submittedAt": "2026-01-02T00:00:00Z"}
        key = "review:reviewer:r1:" + _sha(earlier["body"])
        self.init()
        code, result = self.triage(_snapshot(reviews=[earlier, later]))
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        self.assertEqual([item["key"] for item in result["items"]], [key])
        self.assertFalse(result["items"][0]["actionable"])
        self.call("record-comment", "--item", key, "--as", "informational")
        code, result = self.triage(_snapshot(reviews=[earlier, later]))
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        self.assertEqual(result["comments"][0]["disposition"], "informational")

    def test_mirrored_and_cross_source_reviews_do_not_mask_newer_change_requests(self):
        approval = {"id": "r1", "state": "APPROVED", "author": "reviewer"}
        change = {"id": "r2", "state": "CHANGES_REQUESTED", "author": "reviewer", "body": "Fix this"}
        for field in ("pr", "pullRequest", "pull_request"):
            for outer, inner in (([approval, change], [approval]), ([change], [approval]),
                                 ([approval, change], [dict(approval, author={"login": "REVIEWER"})])):
                with self.subTest(field=field, outer=outer, inner=inner):
                    snapshot = _snapshot(reviews=outer, **{field: {"reviews": {"nodes": inner}}})
                    for command in (self.inspect, self.triage):
                        if command == self.triage:
                            self.init()
                        code, result = command(snapshot)
                        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
                        self.assertNotEqual(result["action"], "handback_clean")
                        self.assertEqual(result["itemSignatures"], ["review:reviewer:r2:" + _sha("Fix this")])
                        self.assertIn("awaiting-re-review", result["warnings"])
        snapshot = _snapshot(reviews=[dict(change, submittedAt="2026-01-01T00:00:00Z")],
                             pr={"reviews": [dict(approval, submittedAt="2026-01-02T00:00:00Z")]})
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        self.assertNotIn("awaiting-re-review", result["warnings"])
        snapshot = _snapshot(reviews=[dict(change, databaseId=10)],
                             data={"repository": {"pullRequest": {"reviews": [dict(approval, databaseId=11)]}}})
        self.assertEqual(self.inspect(snapshot)[1]["action"], "handback_clean")

    def test_oppositely_ordered_mirrored_reviews_rank_each_group_before_deduplication(self):
        change = {"id": "r1", "state": "CHANGES_REQUESTED", "author": "alice", "body": "Fix"}
        approval = {"id": "r2", "state": "APPROVED", "author": "alice", "body": ""}
        for field in ("pr", "pullRequest"):
            for inner, expected in (([approval, change], "delegate_fix"),
                                    ([change, approval], "handback_clean")):
                with self.subTest(field=field, inner=inner):
                    snapshot = {"headSha": HEAD, "checks": [_check()], "reviews": [change, approval],
                                field: {"reviews": inner}}
                    for command in (self.inspect, self.triage):
                        if command == self.triage:
                            self.init()
                        code, result = command(snapshot)
                        self.assertEqual((code, result["action"]),
                                         (10 if expected == "delegate_fix" else 0, expected))
                        if expected == "delegate_fix":
                            self.assertNotEqual(result["action"], "handback_clean")
                            self.assertEqual(result["itemSignatures"], ["review:alice:r1:" + _sha("Fix")])
                            self.assertIn("awaiting-re-review", result["warnings"])
                        else:
                            self.assertEqual(result["itemSignatures"], [])
                            self.assertNotIn("awaiting-re-review", result["warnings"])
                        self.assertEqual(len(result["comments"]), 1 if expected == "delegate_fix" else 0)

    def test_review_group_ranking_is_chronological_with_conservative_ties(self):
        def review(identifier, state, body="", **fields):
            return dict(id=identifier, state=state, body=body, author="reviewer", **fields)

        approval = review("r1", "APPROVED")
        change = review("r2", "CHANGES_REQUESTED", "Fix")
        for outer, inner, expected in (([change, approval], [], "handback_clean"),
                                       ([approval, change], [], "delegate_fix"),
                                       ([change], [approval], "delegate_fix"),
                                       ([approval], [change], "delegate_fix"),
                                       ([change, approval], [approval], "handback_clean"),
                                       ([approval, change], [approval], "delegate_fix")):
            with self.subTest(outer=outer, inner=inner):
                code, result = self.inspect(_snapshot(reviews=outer, pr={"reviews": inner}))
                self.assertEqual((code, result["action"]), (10 if expected == "delegate_fix" else 0, expected))
        for state in ("APPROVED", "DISMISSED"):
            other = review("r3", state)
            code, result = self.inspect(_snapshot(reviews=[change], pr={"reviews": [other]}))
            self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        date = "2026-01-01T00:00:00Z"
        tied_a = review("r2", "CHANGES_REQUESTED", "Fix A", submittedAt=date, databaseId=10)
        tied_b = review("r3", "CHANGES_REQUESTED", "Fix B", submittedAt=date, databaseId=10)
        newer = review("r4", "APPROVED", submittedAt="2026-01-02T00:00:00Z", databaseId=11)
        snapshot = _snapshot(reviews=[tied_a, newer], pullRequest={"reviews": [tied_b]},
                             pr={"reviews": [dict(tied_a), dict(tied_b)]})
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (0, "handback_clean"))
        snapshot["reviews"] = [tied_a]
        snapshot["pullRequest"]["reviews"] = [tied_b, review("r5", "APPROVED", submittedAt=date, databaseId=10)]
        snapshot["pr"]["reviews"] = [dict(tied_a), dict(tied_b)]
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(result["itemSignatures"], ["review:reviewer:r2:" + _sha("Fix A"),
                                                     "review:reviewer:r3:" + _sha("Fix B")])
        snapshot["pullRequest"]["reviews"] = [tied_b]
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(result["itemSignatures"], ["review:reviewer:r2:" + _sha("Fix A"),
                                                     "review:reviewer:r3:" + _sha("Fix B")])
        self.assertEqual(len(result["comments"]), 2)
        snapshot["pr"]["reviews"] = [dict(tied_a, author="REVIEWER", body=" Fix A ")]
        self.assertEqual(self.inspect(snapshot)[1]["itemSignatures"], result["itemSignatures"])

    def test_review_identity_preserves_nonempty_feedback_and_anonymous_entries(self):
        approval = {"id": "r1", "state": "APPROVED", "author": "reviewer", "body": "Question"}
        comment = {"id": "r2", "state": "COMMENTED", "author": "reviewer", "body": "Another question"}
        anonymous = [{"id": "a", "state": "CHANGES_REQUESTED", "body": ""},
                     {"id": "b", "state": "CHANGES_REQUESTED", "body": ""}]
        snapshot = _snapshot(reviews=[approval, comment] + anonymous,
                             pr={"reviews": [dict(approval, author={"login": "REVIEWER"}, body=" Question "),
                                             dict(comment), dict(anonymous[0])]})
        code, result = self.inspect(snapshot)
        self.assertEqual((code, result["action"]), (15, "classify_comments"))
        self.assertEqual([item["key"] for item in result["comments"]], [
            "review::a:empty", "review::b:empty", "review:reviewer:r1:" + _sha("Question"),
            "review:reviewer:r2:" + _sha("Another question")])
        self.assertEqual([item["key"] for item in result["items"]], [
            "review::a:empty", "review::b:empty", "review:reviewer:r1:" + _sha("Question"),
            "review:reviewer:r2:" + _sha("Another question")])

    def test_comments_acks_bots_and_conflicts(self):
        for body in ("LGTM!", "Thanks.", "<!-- pr_code:related -->", "👍"):
            self.assertEqual(self.inspect(_snapshot(comments=[{"id": "1", "body": body, "author": "SFenton"}]))[0], 0)
        self.assertEqual(self.inspect(_snapshot(comments=[{"id": "1", "body": "please fix", "author": "github-actions[bot]"}]))[0], 0)
        self.assertEqual(self.inspect(_snapshot(comments=[{"id": "1", "body": "please fix", "author": "SFenton"}]))[0], 15)
        self.assertEqual(self.inspect(_snapshot(reviews=[{"id": "1", "state": "COMMENTED", "body": "please fix", "author": "reviewer"}]))[0], 15)
        self.assertEqual(self.inspect(_snapshot(reviews=[{"id": "1", "state": "APPROVED", "body": "please fix", "author": "reviewer"}]))[0], 15)
        self.assertEqual(self.inspect(_snapshot([_check("pending", "", "QUEUED")], mergeable="CONFLICTING"))[1]["itemSignatures"], ["conflict"])
        self.assertEqual(self.inspect(_snapshot([_check("pending", "", "QUEUED")], mergeStateStatus="DIRTY"))[0], 10)

    # endregion

    # region Worktree gates and budgets

    def test_candidate_tree_ignored_index_and_no_diff(self):
        worktree = self.worktree()
        (worktree / ".gitignore").write_text("tracked_ignored\nuntracked_ignored\n")
        (worktree / "tracked_ignored").write_text("initial ignored\n")
        self.git(worktree, "add", ".gitignore")
        self.git(worktree, "add", "-f", "tracked_ignored")
        self.git(worktree, "commit", "-m", "track ignored file")
        self.start(worktree)
        self.assertEqual(self.candidate(worktree)[1]["reason"], "no-diff-candidate")
        (worktree / "tracked_ignored").write_text("keep\n")
        (worktree / "untracked_ignored").write_text("ignore\n")
        (worktree / "untracked").write_text("track\n")
        self.edit(worktree)
        real_index = worktree / ".git" / "index"
        before = real_index.read_bytes()
        code, data = self.candidate(worktree)
        self.assertEqual(code, 0)
        self.assertEqual(real_index.read_bytes(), before)
        self.git(worktree, "add", "-A")
        self.assertEqual(self.git(worktree, "write-tree").stdout.strip(), data["candidateTree"])
        files = self.git(worktree, "ls-files").stdout.splitlines()
        tree_files = self.git(worktree, "ls-tree", "-r", "--name-only", data["candidateTree"]).stdout.splitlines()
        self.assertIn("tracked_ignored", files)
        self.assertIn("tracked_ignored", tree_files)
        self.assertNotIn("untracked_ignored", files)
        self.assertNotIn("untracked_ignored", tree_files)
        self.assertEqual(self.git(worktree, "status", "--porcelain").stdout.strip().splitlines()[0], "M  tracked")

    def test_candidate_rejects_unchecked_prior_commit_and_bad_git(self):
        worktree = self.worktree()
        self.start(worktree)
        self.edit(worktree)
        self.commit(worktree)
        self.assertEqual(self.candidate(worktree)[1]["reason"], "head-mismatch")
        self.assertEqual(self.candidate(self.root / "missing")[1]["reason"], "git-failed")
        self.assertEqual(self.candidate(self.root / "missing")[0], 3)

    def test_validation_drift_fail_missing_and_cap(self):
        worktree = self.worktree()
        self.start(worktree)
        self.assertEqual(self.verdict(worktree)[1]["reason"], "candidate-not-recorded")
        self.edit(worktree)
        self.candidate(worktree)
        self.edit(worktree, "drift\n")
        self.assertEqual(self.verdict(worktree)[1]["reason"], "tree-drifted-during-validation")
        self.edit(worktree)
        self.assertEqual(self.verdict(worktree, "VALIDATION: FAIL")[0], 13)
        self.assertIsNone(self.ledger()["activeFix"]["candidateTree"])
        self.candidate(worktree)
        self.assertEqual(self.verdict(worktree, "missing")[0], 14)
        self.assertIsNotNone(self.ledger()["activeFix"]["candidateTree"])
        code, result = self.verdict(worktree, "VALIDATION: FAIL")
        self.assertEqual((code, result["reason"]), (4, "validation-cap-exceeded"))
        self.assertEqual(result["counters"]["validationAttempts"], 3)
        self.assertEqual(result["lastValidatorVerdict"], str((self.root / "verdict.txt").resolve()))
        self.assertIsNone(self.ledger()["activeFix"])
        self.assertEqual(self.ledger()["phase"], "pre_watch")
        self.call("record-fix-start", "--item", "check:build")
        self.candidate(worktree)
        self.commit(worktree)
        self.assertEqual(self.verdict(worktree)[1]["reason"], "head-drifted-during-validation")

    def test_commit_push_bounce_file_edit_and_message_only(self):
        worktree = self.worktree()
        expected = self.start(worktree)
        self.edit(worktree)
        self.candidate(worktree)
        self.assertEqual(self.verdict(worktree)[1]["action"], "commit_and_push")
        self.assertEqual(self.call("record-commit", "--worktree", worktree)[1]["reason"], "unchanged-head")
        head = self.commit(worktree)
        self.assertEqual(self.call("record-commit", "--worktree", worktree)[1]["pushHead"], head)
        self.assertEqual(self.call("record-push-failed", "--reason", "release notes", "--bounce", "--worktree", worktree)[0], 13)
        self.assertEqual(self.ledger()["activeFix"]["bouncedHead"], head)
        self.assertEqual(self.candidate(worktree)[0], 0)
        self.git(worktree, "commit", "--amend", "-m", "fixed message")
        amended = self.git(worktree, "rev-parse", "HEAD").stdout.strip()
        self.assertNotEqual(amended, head)
        self.assertEqual(self.candidate(worktree)[0], 0)
        self.assertEqual(self.verdict(worktree)[0], 0)
        self.assertEqual(self.call("record-commit", "--worktree", worktree)[0], 0)
        self.assertEqual(self.call("record-push", "--head", head, "--worktree", worktree)[1]["reason"], "head-mismatch")
        self.assertEqual(self.call("record-push", "--head", amended, "--worktree", worktree)[0], 0)
        self.assertEqual(self.ledger()["expectedHead"], amended)
        self.assertEqual(self.ledger()["pushedHeads"], [expected, amended])

    def test_bounce_file_edit_and_rogue_tree(self):
        worktree = self.worktree()
        self.start(worktree)
        self.edit(worktree)
        self.candidate(worktree)
        self.verdict(worktree)
        head = self.commit(worktree)
        self.call("record-commit", "--worktree", worktree)
        self.call("record-push-failed", "--reason", "preflight", "--bounce", "--worktree", worktree)
        self.edit(worktree, "new edit\n")
        self.assertEqual(self.candidate(worktree)[0], 0)
        self.verdict(worktree)
        new = self.commit(worktree)
        self.assertNotEqual(new, head)
        self.assertEqual(self.call("record-commit", "--worktree", worktree)[0], 0)
        self.call("record-push-failed", "--reason", "preflight", "--bounce", "--worktree", worktree)
        self.edit(worktree, "rogue\n")
        self.commit(worktree)
        self.assertEqual(self.candidate(worktree)[1]["reason"], "head-mismatch")

    def test_commit_and_push_recheck_ancestry_tree_dirty_and_merge_head(self):
        worktree = self.worktree()
        expected = self.start(worktree)
        self.edit(worktree)
        self.candidate(worktree)
        self.verdict(worktree)
        head = self.commit(worktree)
        self.assertEqual(self.call("record-push", "--head", head, "--worktree", worktree)[1]["reason"], "commit-not-recorded")
        self.assertEqual(self.call("record-commit", "--worktree", worktree)[0], 0)
        (worktree / "untracked").write_text("dirty")
        self.assertEqual(self.call("record-push", "--head", head, "--worktree", worktree)[1]["reason"], "dirty-worktree")
        (worktree / "untracked").unlink()
        branch = self.git(worktree, "symbolic-ref", "--short", "HEAD").stdout.strip()
        self.git(worktree, "checkout", "--orphan", "other")
        self.git(worktree, "commit", "-m", "other")
        self.assertEqual(self.call("record-push", "--head", head, "--worktree", worktree)[1]["reason"], "head-mismatch")
        self.git(worktree, "checkout", branch)
        self.assertEqual(self.call("record-push", "--head", head, "--worktree", worktree)[0], 0)
        self.assertEqual(self.ledger()["expectedHead"], head)
        self.assertNotEqual(expected, head)

    def test_merge_head_tree_and_ancestry_refusals(self):
        worktree = self.worktree()
        self.start(worktree)
        self.edit(worktree)
        self.candidate(worktree)
        self.verdict(worktree)
        head = self.commit(worktree)
        self.call("record-commit", "--worktree", worktree)
        other = self.root / "other"
        other.mkdir()
        self.git(other, "init")
        self.git(other, "config", "user.name", "Monitor")
        self.git(other, "config", "user.email", "monitor@example.invalid")
        self.git(other, "config", "commit.gpgsign", "false")
        (other / "tracked").write_text("other\n")
        self.git(other, "add", "-A")
        self.git(other, "commit", "-m", "other")
        other_head = self.git(other, "rev-parse", "HEAD").stdout.strip()
        self.assertNotEqual(head, other_head)
        self.assertEqual(self.call("record-push", "--head", head, "--worktree", other)[1]["reason"], "head-mismatch")
        branch = self.git(worktree, "symbolic-ref", "--short", "HEAD").stdout.strip()
        self.git(worktree, "checkout", "-b", "merge-side")
        (worktree / "side").write_text("side\n")
        self.commit(worktree, "side")
        self.git(worktree, "checkout", branch)
        self.git(worktree, "merge", "--no-ff", "--no-commit", "merge-side")
        self.assertTrue(pr_monitor.has_merge_head(worktree))
        self.assertEqual(self.call("record-push", "--head", head, "--worktree", worktree)[1]["reason"], "dirty-worktree")
        self.assertEqual(self.call("record-abort", "--reason", "merge")[0], 4)
        self.assertTrue(pr_monitor.has_merge_head(worktree))

    def test_active_push_failure_and_bounce_cap(self):
        worktree = self.worktree()
        self.start(worktree)
        self.edit(worktree)
        self.candidate(worktree)
        self.verdict(worktree)
        first = self.commit(worktree)
        self.assertEqual(self.call("record-push-failed", "--reason", "network")[1]["reason"], "push-failed:network")
        self.assertIsNone(self.ledger()["activeFix"])
        self.init(first, PR, "--reset")
        self.call("record-fix-start", "--item", "another")
        self.edit(worktree, "again\n")
        self.candidate(worktree)
        self.verdict(worktree)
        self.commit(worktree)
        for _ in range(2):
            self.assertEqual(self.call("record-push-failed", "--reason", "notes", "--bounce", "--worktree", worktree)[0], 13)
            self.assertEqual(self.candidate(worktree)[0], 0)
            self.assertEqual(self.verdict(worktree)[0], 0)
        code, result = self.call("record-push-failed", "--reason", "notes", "--bounce", "--worktree", worktree)
        self.assertEqual((code, result["reason"]), (4, "validation-cap-exceeded"))
        self.assertEqual(result["counters"]["validationAttempts"], 3)
        self.assertEqual(result["lastValidatorVerdict"], str((self.root / "verdict.txt").resolve()))
        self.assertIsNone(self.ledger()["activeFix"])
        self.assertEqual(self.ledger()["phase"], "pre_watch")

    def test_abort_preserves_attempts_and_last_verdict_after_clearing_fix(self):
        worktree = self.worktree()
        head = self.git(worktree, "rev-parse", "HEAD").stdout.strip()
        self.init(head)
        self.assertEqual(self.call("record-watch")[0], 0)
        self.start(worktree)
        self.edit(worktree)
        self.candidate(worktree)
        first = self.log("VALIDATION: FAIL", "first-verdict.txt")
        self.assertEqual(self.call("record-validation", "--worktree", worktree, "--verdict-file", first)[0], 13)
        self.candidate(worktree)
        self.assertEqual(self.verdict(worktree, "VALIDATION: FAIL")[0], 13)
        self.assertEqual(self.ledger()["activeFix"]["validationAttempts"], 2)
        code, result = self.call("record-abort", "--reason", "operator-stop")
        self.assertEqual((code, result["action"], result["reason"]), (4, "escalate", "abort:operator-stop"))
        self.assertEqual(result["counters"]["validationAttempts"], 2)
        self.assertEqual(result["lastValidatorVerdict"], str((self.root / "verdict.txt").resolve()))
        self.assertTrue(result["shouldUnwatch"])
        self.assertIsNone(self.ledger()["activeFix"])
        self.assertEqual(self.ledger()["phase"], "watching")

    def test_non_bounce_push_failure_preserves_attempts_and_last_verdict(self):
        worktree = self.worktree()
        self.start(worktree)
        self.edit(worktree)
        self.candidate(worktree)
        first = self.log("VALIDATION: FAIL", "first-verdict.txt")
        self.assertEqual(self.call("record-validation", "--worktree", worktree, "--verdict-file", first)[0], 13)
        self.candidate(worktree)
        self.assertEqual(self.verdict(worktree)[0], 0)
        self.assertEqual(self.ledger()["activeFix"]["validationAttempts"], 1)
        self.assertEqual(self.ledger()["activeFix"]["lastValidation"], "pass")
        code, result = self.call("record-push-failed", "--reason", "auth-error")
        self.assertEqual((code, result["action"], result["reason"]), (4, "escalate", "push-failed:auth-error"))
        self.assertEqual(result["counters"]["validationAttempts"], 1)
        self.assertEqual(result["lastValidatorVerdict"], str((self.root / "verdict.txt").resolve()))
        self.assertFalse(result["shouldUnwatch"])
        self.assertIsNone(self.ledger()["activeFix"])
        self.assertEqual(self.ledger()["phase"], "pre_watch")

    def test_reruns_fix_caps_abort_and_push_failed(self):
        self.init()
        self.assertEqual(self.call("record-rerun", "--head", OTHER, "--key", "run:1")[1]["reason"], "head-mismatch")
        self.assertEqual(self.call("record-rerun", "--head", HEAD, "--key", "run:1", "--key", "run:2")[0], 0)
        self.assertEqual(self.call("record-rerun", "--head", HEAD, "--key", "run:3")[1]["reason"], "flake-rerun-cap-exceeded")
        self.assertEqual(self.ledger()["counters"]["rerunsTotal"], 2)
        for _ in range(2):
            self.call("record-fix-start", "--item", "conflict")
            self.assertEqual(self.call("record-abort", "--reason", "done")[0], 4)
        self.assertEqual(self.call("record-fix-start", "--item", "conflict")[1]["reason"], "repeated-failure-signature")
        for item in ("one", "two"):
            self.call("record-fix-start", "--item", item)
            self.call("record-abort", "--reason", "done")
        self.assertEqual(self.call("record-fix-start", "--item", "fifth")[1]["reason"], "fix-cycle-cap-exceeded")
        self.assertEqual(self.call("record-push-failed", "--reason", "oops")[1]["reason"], "invalid-phase")
        self.assertEqual(self.call("record-push-failed", "--reason", "oops", "--bounce")[0], 2)

    # endregion

    # region Network fallback and escalation shape

    def test_fetch_gh_opt_in_and_uniform_escalation(self):
        with mock.patch.object(pr_monitor.shutil, "which", return_value=None):
            self.assertEqual(self.call("inspect", "--fetch-gh")[0], 2)
        with mock.patch.object(pr_monitor.shutil, "which", return_value="/bin/gh"), \
                mock.patch.object(pr_monitor, "_run", return_value=subprocess.CompletedProcess(["gh"], 1, "", "denied")) as run:
            code, data = self.call("inspect", "--fetch-gh")
            self.assertEqual((code, data["reason"]), (5, "github-read-failed"))
            self.assertEqual(run.call_args.args[0][0], "gh")
        self.assertIs(pr_monitor.pr_code, pr_code)
        self.assertIs(pr_monitor.tandem_signoff, tandem_signoff)
        self.init()
        self.call("record-watch")
        code, data = self.triage(_snapshot(headSha=OTHER), "--wake")
        self.assertEqual(code, 4)
        for key in ("pr", "expectedHead", "headSha", "reason", "budgets", "counters", "failureCounts",
                    "worktreeState", "lastValidatorVerdict", "manualNextSteps"):
            self.assertIn(key, data)
        self.assertTrue(data["shouldUnwatch"])

    def test_fetch_gh_reads_pr_and_graphql_threads(self):
        snapshot = {"state": "OPEN", "headRefOid": HEAD, "statusCheckRollup": []}
        thread = {"id": "thread", "isResolved": False, "isOutdated": False,
                  "comments": {"nodes": [{"id": "comment", "databaseId": 1, "body": "Fix it",
                                          "createdAt": "2026-01-01T00:00:00Z", "author": {"login": "reviewer"}}],
                               "pageInfo": {"hasNextPage": False}}}
        response = {"data": {"repository": {"pullRequest": {"reviewThreads": {
            "nodes": [thread], "pageInfo": {"hasNextPage": False}}}}}}
        def completed(data):
            return subprocess.CompletedProcess(["gh"], 0, json.dumps(data), "")
        with mock.patch.object(pr_monitor.shutil, "which", return_value="/bin/gh"), \
                mock.patch.object(pr_monitor, "_run", side_effect=[completed(snapshot), completed(response)]) as run:
            code, result = self.call("inspect", "--fetch-gh")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual(result["itemSignatures"], ["thread:thread:comment:" + _sha("Fix it")])
        self.assertEqual(run.call_count, 2)
        self.assertEqual(run.call_args_list[0].args[0], ["gh", "pr", "view", "932", "--repo",
                         "SFenton/FestivalNativeApps", "--json",
                         "state,headRefOid,mergeable,mergeStateStatus,statusCheckRollup,reviews,comments"])
        command = run.call_args_list[1].args[0]
        self.assertEqual(command[:4], ["gh", "api", "graphql", "-f"])
        self.assertTrue(command[4].startswith("query="))
        self.assertIn("reviewThreads(first: 100, after: $cursor) { pageInfo { hasNextPage endCursor } nodes { id isResolved isOutdated comments(first: 100) { pageInfo { hasNextPage endCursor } nodes { id databaseId body createdAt author { login } } } } }", command[4])
        self.assertEqual(command[5:], ["-f", "owner=SFenton", "-f", "name=FestivalNativeApps", "-F", "number=932"])

    def test_fetch_gh_rejects_missing_or_invalid_page_info_and_thread_comments(self):
        snapshot = {"state": "OPEN", "headRefOid": HEAD}
        def completed(data):
            return subprocess.CompletedProcess(["gh"], 0, json.dumps(data), "")

        def response(connection):
            return {"data": {"repository": {"pullRequest": {"reviewThreads": connection}}}}

        complete = {"hasNextPage": False}
        for label, page_info in (("missing", None), ("null", None), ("empty", {}), ("null-flag", {"hasNextPage": None}),
                                 ("string-flag", {"hasNextPage": "false"}), ("missing-flag", {"endCursor": "cursor"})):
            for kind in ("reviewThreads", "thread comments"):
                with self.subTest(kind=kind, page_info=label):
                    connection = {"nodes": []}
                    if label != "missing":
                        connection["pageInfo"] = page_info
                    if kind == "thread comments":
                        thread = {"id": "t1", "comments": connection}
                        connection = {"nodes": [thread], "pageInfo": complete}
                    with mock.patch.object(pr_monitor.shutil, "which", return_value="/bin/gh"), \
                            mock.patch.object(pr_monitor, "_run", side_effect=[completed(snapshot), completed(response(connection))]):
                        code, result = self.call("inspect", "--fetch-gh")
                    self.assertEqual((code, result["reason"], result["message"]), (5, "github-read-failed", "missing " + kind + " pageInfo"))
                    self.assertNotEqual(result["action"], "handback_clean")
        for label, comments in (("missing", None), ("null", None), ("scalar", "bad"), ("list", []), ("no-page-info", {"nodes": []})):
            with self.subTest(comments=label):
                thread = {"id": "t1"}
                if label != "missing":
                    thread["comments"] = comments
                connection = {"nodes": [thread], "pageInfo": complete}
                with mock.patch.object(pr_monitor.shutil, "which", return_value="/bin/gh"), \
                        mock.patch.object(pr_monitor, "_run", side_effect=[completed(snapshot), completed(response(connection))]):
                    code, result = self.call("inspect", "--fetch-gh")
                if comments == {"nodes": []}:
                    self.assertEqual((code, result["reason"], result["message"]), (5, "github-read-failed", "missing thread comments pageInfo"))
                else:
                    self.assertEqual((code, result["reason"], result["message"]),
                                     (5, "github-read-failed", "expected review thread comments object"))

    def test_fetch_gh_paginates_threads_and_comments_before_triage(self):
        def completed(data):
            return subprocess.CompletedProcess(["gh"], 0, json.dumps(data), "")

        def page(nodes, cursor=None):
            return {"nodes": nodes, "pageInfo": {"hasNextPage": cursor is not None, "endCursor": cursor}}

        def thread(identifier, comments):
            return {"id": identifier, "isResolved": False, "isOutdated": False, "comments": comments}

        def comment(identifier, body):
            return {"id": identifier, "databaseId": int(identifier[1:]), "body": body,
                    "createdAt": "2026-01-0" + identifier[1:] + "T00:00:00Z", "author": {"login": "reviewer"}}

        def response(connection):
            return {"data": {"repository": {"pullRequest": {"reviewThreads": connection}}}}

        snapshot = {"state": "OPEN", "headRefOid": HEAD, "statusCheckRollup": [{"name": "inventory", "status": "COMPLETED", "conclusion": "SUCCESS"}]}
        first = thread("t1", page([comment("c1", "first")], "comments-2"))
        second = thread("t2", page([comment("c3", "second page thread")]))
        values = [completed(snapshot), completed(response(page([first], "threads-2"))),
                  completed(response(page([second]))),
                  completed({"data": {"node": {"comments": page([comment("c2", "second page comment")])}}})]
        with mock.patch.object(pr_monitor.shutil, "which", return_value="/bin/gh"), \
                mock.patch.object(pr_monitor, "_run", side_effect=values) as run:
            code, result = self.call("inspect", "--fetch-gh")
        self.assertEqual((code, result["action"]), (10, "delegate_fix"))
        self.assertEqual([item["body"] for item in result["comments"]], ["second page comment", "second page thread"])
        self.assertEqual(result["itemSignatures"], ["thread:t1:c2:" + _sha("second page comment"),
                                                    "thread:t2:c3:" + _sha("second page thread")])
        self.assertEqual(run.call_count, 4)
        self.assertEqual(run.call_args_list[1].args[0][-2:], ["-F", "number=932"])
        self.assertEqual(run.call_args_list[2].args[0][-2:], ["-f", "cursor=threads-2"])
        command = run.call_args_list[3].args[0]
        self.assertIn("query($id: ID!, $cursor: String) { node(id: $id) { ... on PullRequestReviewThread { comments(first: 100, after: $cursor) { pageInfo { hasNextPage endCursor } nodes { id databaseId body createdAt author { login } } } } } }", command[4])
        self.assertEqual(command[5:], ["-f", "id=t1", "-f", "cursor=comments-2"])

    def test_fetch_gh_pagination_rejects_missing_cursor_and_page_cap(self):
        def completed(data):
            return subprocess.CompletedProcess(["gh"], 0, json.dumps(data), "")

        def page(cursor, more=True):
            return {"nodes": [], "pageInfo": {"hasNextPage": more, "endCursor": cursor}}

        def response(connection):
            return {"data": {"repository": {"pullRequest": {"reviewThreads": connection}}}}

        snapshot = {"state": "OPEN", "headRefOid": HEAD}
        for cursor in (None, "", "  "):
            for kind in ("threads", "comments"):
                with self.subTest(cursor=cursor, kind=kind):
                    if kind == "threads":
                        values = [completed(snapshot), completed(response(page(cursor)))]
                    else:
                        thread = {"id": "t1", "comments": page(cursor)}
                        values = [completed(snapshot), completed(response({"nodes": [thread], "pageInfo": {"hasNextPage": False}}))]
                    with mock.patch.object(pr_monitor.shutil, "which", return_value="/bin/gh"), \
                            mock.patch.object(pr_monitor, "_run", side_effect=values):
                        code, result = self.call("inspect", "--fetch-gh")
                    self.assertEqual((code, result["reason"]), (5, "github-read-failed"))
                    self.assertIn("endCursor", result["message"])
        for kind in ("threads", "comments"):
            with self.subTest(kind=kind):
                if kind == "threads":
                    values = [completed(snapshot)] + [completed(response(page(str(index)))) for index in range(1, 51)]
                else:
                    thread = {"id": "t1", "comments": page("1")}
                    values = [completed(snapshot), completed(response({"nodes": [thread], "pageInfo": {"hasNextPage": False}}))]
                    values += [completed({"data": {"node": {"comments": page(str(index))}}}) for index in range(2, 51)]
                with mock.patch.object(pr_monitor.shutil, "which", return_value="/bin/gh"), \
                        mock.patch.object(pr_monitor, "_run", side_effect=values) as run:
                    code, result = self.call("inspect", "--fetch-gh")
                self.assertEqual((code, result["reason"]), (5, "github-read-failed"))
                self.assertIn("50 pages", result["message"])
                self.assertEqual(run.call_count, 51)

    def test_fetch_gh_fails_for_either_command_or_malformed_json(self):
        snapshot = {"state": "OPEN", "headRefOid": HEAD}
        response = {"data": {"repository": {"pullRequest": {"reviewThreads": {
            "nodes": [], "pageInfo": {"hasNextPage": False}}}}}}
        for failed_call in (0, 1):
            bad_outputs = (None, "{broken", "[]") if failed_call == 0 else (
                None, "{broken", "[]", "{}", '{"data":{"repository":null}}', '{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":{}}}}}}')
            for bad_output in bad_outputs:
                with self.subTest(failed_call=failed_call, bad_output=bad_output):
                    values = [subprocess.CompletedProcess(["gh"], 0, json.dumps(snapshot), ""),
                              subprocess.CompletedProcess(["gh"], 0, json.dumps(response), "")]
                    if bad_output is None:
                        values[failed_call] = subprocess.CompletedProcess(["gh"], 1, "", "denied")
                    else:
                        values[failed_call] = subprocess.CompletedProcess(["gh"], 0, bad_output, "")
                    with mock.patch.object(pr_monitor.shutil, "which", return_value="/bin/gh"), \
                            mock.patch.object(pr_monitor, "_run", side_effect=values) as run:
                        code, result = self.call("inspect", "--fetch-gh")
                    self.assertEqual((code, result["reason"]), (5, "github-read-failed"))
                    self.assertEqual(run.call_count, failed_call + 1)

    def test_non_snapshot_escalations_report_the_last_triaged_head_and_failing_checks(self):
        worktree = self.worktree()
        worktree_head = self.git(worktree, "rev-parse", "HEAD").stdout.strip()
        for triaged in (False, True):
            for command in ("record-validation", "record-push-failed", "record-rerun", "record-fix-start", "abort"):
                with self.subTest(triaged=triaged, command=command):
                    self.init()
                    self.init(HEAD, PR, "--reset")
                    if triaged:
                        log = self.log("\n".join("XCTAssertEqual failed " + "x" * 500 for _ in range(25)))
                        code, data = self.triage(_snapshot([_check(), _check("build", "FAILURE", runId="42")]),
                                                  "--log", "build=" + str(log))
                        self.assertEqual((code, data["action"]), (10, "delegate_fix"))
                        expected = data["failingChecks"]
                        self.assertEqual(self.ledger()["lastSnapshotHead"], HEAD)
                        self.assertEqual(self.ledger()["lastFailingChecks"], expected)
                        self.assertEqual(len(expected[0]["evidence"]), 13)
                        self.assertTrue(all(len(line) <= 300 for line in expected[0]["evidence"]))
                    else:
                        expected = []
                        self.assertIsNone(self.ledger()["lastSnapshotHead"])
                        self.assertEqual(self.ledger()["lastFailingChecks"], [])
                    if command in {"record-validation", "record-push-failed"}:
                        head = worktree_head
                        self.init(head, PR, "--reset")
                        if triaged:
                            data = self.triage(_snapshot([_check(), _check("build", "FAILURE")], headSha=head))[1]
                            expected = data["failingChecks"]
                        self.call("record-fix-start", "--item", "check:build")
                        self.edit(worktree)
                        self.candidate(worktree)
                        if command == "record-validation":
                            for verdict, exit_code in (("FAIL", 13), ("MISSING", 14), ("FAIL", 4)):
                                code, data = self.verdict(worktree, "VALIDATION: " + verdict)
                                self.assertEqual(code, exit_code)
                                if exit_code != 4 and verdict == "FAIL":
                                    self.candidate(worktree)
                            self.assertEqual(data["reason"], "validation-cap-exceeded")
                        else:
                            self.verdict(worktree)
                            code, data = self.call("record-push-failed", "--reason", "network")
                            self.assertEqual((code, data["reason"]), (4, "push-failed:network"))
                        self.assertEqual(data["headSha"], head)
                    elif command == "record-rerun":
                        self.call("record-rerun", "--head", HEAD, "--key", "run:1")
                        code, data = self.call("record-rerun", "--head", HEAD, "--key", "run:1")
                        self.assertEqual((code, data["reason"]), (4, "flake-rerun-cap-exceeded"))
                        self.assertEqual(data["headSha"], HEAD)
                    elif command == "record-fix-start":
                        for _ in range(2):
                            self.call("record-fix-start", "--item", "conflict")
                            self.call("record-abort", "--reason", "again")
                        code, data = self.call("record-fix-start", "--item", "conflict")
                        self.assertEqual((code, data["reason"]), (4, "repeated-failure-signature"))
                        self.assertEqual(data["headSha"], HEAD)
                    else:
                        code, data = self.call("record-abort", "--reason", "operator")
                        self.assertEqual((code, data["reason"]), (4, "abort:operator"))
                        self.assertEqual(data["headSha"], HEAD)
                    self.assertEqual(data["failingChecks"], expected)
                    self.assertEqual(self.ledger()["lastFailingChecks"], expected)

    def test_snapshot_cache_is_triage_only_and_cleared_on_reset_and_push(self):
        self.init()
        failing = _snapshot([_check(), _check("build", "FAILURE")])
        self.assertEqual(self.inspect(failing)[0], 10)
        self.assertIsNone(self.ledger()["lastSnapshotHead"])
        self.assertEqual(self.ledger()["lastFailingChecks"], [])
        self.assertEqual(self.triage(failing)[0], 10)
        self.assertEqual(self.ledger()["lastSnapshotHead"], HEAD)
        self.assertEqual(self.ledger()["lastFailingChecks"][0]["name"], "build")
        self.assertEqual(self.ledger()["counters"]["totalWakes"], 0)
        self.assertEqual(self.ledger()["phase"], "pre_watch")
        self.assertEqual(self.triage(_snapshot())[0], 0)
        self.assertEqual(self.ledger()["lastFailingChecks"], [])
        self.assertEqual(self.triage(failing)[0], 10)
        self.init(HEAD, PR, "--reset")
        self.assertIsNone(self.ledger()["lastSnapshotHead"])
        self.assertEqual(self.ledger()["lastFailingChecks"], [])
        worktree = self.worktree()
        head = self.git(worktree, "rev-parse", "HEAD").stdout.strip()
        self.init(head, PR, "--reset")
        self.triage(_snapshot([_check(), _check("build", "FAILURE")], headSha=head))
        self.call("record-fix-start", "--item", "check:build")
        self.edit(worktree)
        self.candidate(worktree)
        self.verdict(worktree)
        new = self.commit(worktree)
        self.call("record-commit", "--worktree", worktree)
        self.assertEqual(self.call("record-push", "--head", new, "--worktree", worktree)[0], 0)
        self.assertIsNone(self.ledger()["lastSnapshotHead"])
        self.assertEqual(self.ledger()["lastFailingChecks"], [])
        code, data = self.call("record-abort", "--reason", "after-push")
        self.assertEqual((code, data["headSha"], data["failingChecks"]), (4, new, []))

    # endregion


if __name__ == "__main__":
    unittest.main()
