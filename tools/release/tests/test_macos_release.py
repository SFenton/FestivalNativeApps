"""Offline Mac release, tag, signing and bundle tests; no service or credentials."""

import io
import json
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from contextlib import redirect_stdout
from copy import deepcopy
from pathlib import Path
from unittest.mock import patch

from tools.release import actions_job as aj
from tools.release import fst_release as fr
from tools.release import macos_bundle as bundle
from tools.release import macos_tag as tag
from tools.release import versioning
from tools.release.tests.test_actions_job import FakeMain
from tools.release.tests.test_fst_release import FakeAsc, build_doc, standard_routes, version

ROOT = Path(__file__).resolve().parents[3]
SHA = "a" * 40
VERSION = "2612.18.01"
TAG = "macos/v" + VERSION
BUNDLE = "com.sfenton.festivalscoretracker.mac"
OTHER = "2612.18.02"


def job_section(text, job):
    """Extract a job's indented section without evaluating workflow expressions.

    Args:
        text: The workflow source.
        job: The top-level job ID.

    Returns:
        The job's lines, excluding its header and the next top-level section.
    """
    lines = text.splitlines()
    marker = f"  {job}:"
    if marker not in lines:
        return ""
    start = lines.index(marker) + 1
    for index in range(start, len(lines)):
        line = lines[index]
        if line.strip() and not line.startswith("   "):
            return "\n".join(lines[start:index])
    return "\n".join(lines[start:])


def job_if(text, job):
    """Read one job's if expression, collapsing folded continuation whitespace.

    Args:
        text: The workflow source.
        job: The top-level job ID.

    Returns:
        The exact expression with whitespace collapsed, or an empty string if absent.
    """
    lines = job_section(text, job).splitlines()
    for index, line in enumerate(lines):
        if not line.startswith("    if:"):
            continue
        value = line[len("    if:"):].strip()
        if value == ">-":
            value = ""
            for continuation in lines[index + 1:]:
                if continuation.strip() and not continuation.startswith("     "):
                    break
                value += " " + continuation.strip()
        return " ".join(value.split())
    return ""


def marker(**extra):
    """One real-shaped Mac build marker."""
    return dict({"platform": "macos", "built": True, "dry_run": False, "build": "42", "version": VERSION,
                 "version_tag": TAG, "sha": SHA, "store_notes": "Mac notes",
                 "whats_new_baseline": None}, **extra)


class RepoFixture(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.repo = Path(self.tmp.name)
        self.git("init", "-q")
        self.git("config", "user.name", "Fixture")
        self.git("config", "user.email", "fixture@example.invalid")
        (self.repo / "file").write_text("first")
        self.git("add", "file")
        self.git("commit", "-qm", "first")
        self.sha = self.git("rev-parse", "HEAD")

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.repo), *args], capture_output=True, text=True,
                              check=True).stdout.strip()


class TagTests(RepoFixture):
    def test_exact_syntax_and_annotated_trusted_ancestry(self):
        for bad in ("ios/v2612.18.01", "macos/v2612.18.1", "macos/v2613.18.01",
                    "macos/v2612.00.01", "macos/v2612.18.00", "macos/v2612.18.01;echo"):
            self.assertFalse(tag.valid_tag(bad), bad)
        self.git("tag", "-a", TAG, "-m", "Mac version")
        with self.assertRaisesRegex(ValueError, "not reachable"):
            tag.validate(self.repo, TAG)
        self.git("update-ref", "refs/remotes/origin/releases/2612.18", self.sha)
        self.assertEqual(tag.validate(self.repo, TAG), {"tag": TAG, "sha": self.sha,
                                                       "trusted_ref": "refs/remotes/origin/releases/2612.18",
                                                       "version": VERSION})
        self.git("update-ref", "-d", "refs/remotes/origin/releases/2612.18")
        self.git("update-ref", "refs/remotes/origin/master", self.sha)
        self.assertEqual(tag.validate(self.repo, TAG)["trusted_ref"], "refs/remotes/origin/master")

    def test_lightweight_and_untrusted_refs_fail(self):
        self.git("tag", TAG)
        self.git("update-ref", "refs/remotes/origin/master", self.sha)
        with self.assertRaisesRegex(ValueError, "annotated"):
            tag.validate(self.repo, TAG)
        self.git("tag", "-d", TAG)
        self.git("tag", "-a", TAG, "-m", "Mac version")
        (self.repo / "file").write_text("second")
        self.git("commit", "-qam", "second")
        head = self.git("rev-parse", "HEAD")
        self.git("update-ref", "refs/remotes/origin/master", head)
        self.git("update-ref", "refs/remotes/origin/feature/untrusted", self.sha)
        self.assertEqual(tag.validate(self.repo, TAG)["sha"], self.sha)
        self.git("update-ref", "refs/remotes/origin/master", self.sha)
        self.git("checkout", "-qb", "untrusted")
        (self.repo / "file").write_text("third")
        self.git("commit", "-qam", "third")
        self.git("update-ref", "refs/remotes/origin/master", self.git("rev-parse", "HEAD"))
        self.git("tag", "-d", TAG)
        self.git("tag", "-a", TAG, head, "-m", "older")
        self.git("update-ref", "refs/remotes/origin/master", self.git("rev-parse", "HEAD"))
        self.git("update-ref", "-d", "refs/remotes/origin/master")
        self.git("update-ref", "refs/remotes/origin/feature/untrusted", head)
        with self.assertRaisesRegex(ValueError, "not reachable"):
            tag.validate(self.repo, TAG)


class PolicyTests(unittest.TestCase):
    def setUp(self):
        self.env = {"FST_RELEASE_MACOS_ENABLED": "true", "FST_MACOS_REVIEW_ENABLED": "true",
                    "FST_MACOS_RELEASE_ENABLED": "true"}

    def test_store_release_macos_opt_in_is_pinned(self):
        workflow = (ROOT / ".github/workflows/store-release.yml").read_text()
        self.assertEqual(job_if(workflow, "store-release"), (
            "github.ref == 'refs/heads/master' && "
            "(inputs.platform != 'macos' || "
            "(vars.FST_RELEASE_MACOS_ENABLED == 'true' && "
            "(inputs.command != 'submit' || vars.FST_MACOS_REVIEW_ENABLED == 'true') && "
            "(inputs.command != 'release' || vars.FST_MACOS_RELEASE_ENABLED == 'true')))"
        ))
        self.assertIn("options: [ios, macos, windows]", workflow)
        self.assertIn("options: [status, submit, release]", workflow)
        self.assertIn("    environment: store-release\n", job_section(workflow, "store-release"))
        call = workflow.split("      - name: Store call\n", 1)[1].split("\n        run:", 1)[0]
        for variable in ("FST_RELEASE_MACOS_ENABLED", "FST_MACOS_REVIEW_ENABLED",
                         "FST_MACOS_RELEASE_ENABLED", "ASC_MACOS_APP_ID"):
            self.assertIn(f"          {variable}: ${{{{ vars.{variable} }}}}\n", call)

    def test_macos_release_jobs_gate_on_the_opt_in(self):
        workflow = (ROOT / ".github/workflows/macos-release.yml").read_text()
        expected = {
            "validate": ("github.ref == 'refs/heads/master' && vars.FST_RELEASE_MACOS_ENABLED == 'true'", None),
            "dry-run": ("needs.validate.result == 'success' && inputs.dry_run", "validate"),
            "build": ("needs.validate.result == 'success' && !inputs.dry_run", "validate"),
            "notes": ("needs.build.result == 'success' && needs.build.outputs.build != ''", "[validate, build]"),
        }
        for job, (condition, needs) in expected.items():
            with self.subTest(job=job):
                self.assertEqual(job_if(workflow, job), condition)
                section = job_section(workflow, job)
                if needs is None:
                    self.assertNotIn("\n    needs:", section)
                else:
                    self.assertIn(f"    needs: {needs}\n", section)

    def test_version_bump_macos_opt_in(self):
        workflow = (ROOT / ".github/workflows/version-bump.yml").read_text()
        self.assertIn("options: [all, ios, windows, android, macos]", workflow)
        bump = workflow.split("      - name: Bump and dispatch\n", 1)[1].split("\n        run:", 1)[0]
        variable = "FST_RELEASE_MACOS_ENABLED"
        self.assertIn(f"          {variable}: ${{{{ vars.{variable} }}}}\n", bump)
        self.assertEqual(versioning.PLATFORMS["macos"]["workflow"], "macos-release.yml")
        self.assertEqual(versioning.PLATFORMS["macos"]["enabled_var"], variable)
        self.assertIn("macos", versioning.enabled_platforms({variable: "true"}))
        for env in ({}, {variable: "false"}, {variable: "TRUE"}, {variable: "1"}):
            with self.subTest(env=env):
                self.assertNotIn("macos", versioning.enabled_platforms(env))

    def test_all_downstream_checkouts_use_the_validated_tag_commit(self):
        workflow = (ROOT / ".github/workflows/macos-release.yml").read_text()
        for job in ("dry-run", "build", "notes"):
            with self.subTest(job=job):
                section = workflow.split(f"\n  {job}:\n", 1)[1]
                checkout = section.split("uses: actions/checkout@", 1)[1].split("\n      - ", 1)[0]
                self.assertIn("ref: ${{ needs.validate.outputs.sha }}", checkout)
                self.assertNotIn("ref: master", checkout)
        notes = workflow.split("\n  notes:\n", 1)[1]
        self.assertLess(notes.index('test "$(git rev-parse HEAD)" = "$VERSION_SHA"'), notes.index("ASC_KEY_ID:"))

    def test_independent_review_release_and_platform_gates(self):
        for command in ("status", "submit", "release"):
            fake = FakeMain()
            result = aj.run_job("macos", command, "42", "", False, {}, main=fake)
            self.assertEqual(result["output"], {"blocked": "macos_release_disabled"})
            self.assertEqual(fake.calls, [])
        fake = FakeMain()
        result = aj.run_job("macos", "submit", "42", "", False, {"FST_RELEASE_MACOS_ENABLED": "true"}, main=fake)
        self.assertEqual(result["output"], {"blocked": "macos_review_disabled"})
        result = aj.run_job("macos", "release", None, "", False, {"FST_RELEASE_MACOS_ENABLED": "true",
                           "FST_MACOS_REVIEW_ENABLED": "true"}, main=fake)
        self.assertEqual(result["output"], {"blocked": "macos_release_approval_required"})
        result = aj.run_job("macos", "status", None, "", False, {"FST_RELEASE_MACOS_ENABLED": "true"}, main=fake)
        self.assertEqual((result["exit_code"], fake.calls[-1]["argv"]), (0, ["macos", "status", "--json"]))

    def test_marker_is_required_and_never_crosses_platforms(self):
        fake = FakeMain()
        seen = []
        def lookup(platform, build, env):
            seen.append((platform, build))
            return None
        result = aj.run_job("macos", "submit", "42", "wrong notes", False, self.env, main=fake, marker_lookup=lookup)
        self.assertEqual(result["output"], {"blocked": "missing_macos_build_marker"})
        self.assertEqual(seen, [("macos", "42")])
        for change, reason in (({"platform": "ios"}, "macos_marker_build_mismatch"),
                               ({"dry_run": True}, "macos_marker_build_mismatch"),
                               ({"build": None}, "macos_marker_build_mismatch"),
                               ({"version_tag": "ios/v" + VERSION}, "macos_marker_tag_mismatch"),
                               ({"sha": "dispatch"}, "macos_marker_sha_mismatch"),
                               ({"version": "2612.18.02"}, "macos_marker_version_mismatch"),
                               ({"build": "43"}, "macos_marker_build_mismatch")):
            fake = FakeMain()
            result = aj.run_job("macos", "submit", "42", "", False, self.env, main=fake,
                                marker_lookup=lambda *_: marker(**change))
            self.assertEqual(result["output"], {"blocked": reason})
            self.assertEqual(fake.calls, [])

    def test_marker_notes_and_stale_rebuild_are_mac_only(self):
        fake = FakeMain(code=3, doc={"refused": "stale_whats_new"})
        calls = []
        def runner(args):
            calls.append(args)
            return "[]"
        result = aj.run_job("macos", "submit", "42", "wrong notes", False, self.env, main=fake,
                            marker_lookup=lambda *_: marker(), runner=runner)
        self.assertEqual(fake.calls[0]["stdin"], "Mac notes")
        self.assertEqual(fake.calls[0]["argv"][:2], ["macos", "submit"])
        self.assertEqual(result["rebuild"]["dispatched"], True)
        self.assertEqual(calls[-1][2], "macos-release.yml")
        self.assertIn("version_tag=" + TAG, calls[-1])
        self.assertEqual(aj.dispatch_rebuild("macos", marker(version_tag="ios/v" + VERSION), runner)["reason"],
                         "invalid_macos_marker")
        calls.clear()
        dry = aj.run_job("macos", "submit", "42", "", True, self.env, main=fake,
                         marker_lookup=lambda *_: marker(), runner=runner)
        self.assertNotIn("rebuild", dry)
        self.assertEqual(calls, [])

    def test_direct_cli_gates_and_mac_pin(self):
        fake = FakeAsc()
        for command in ("status", "submit", "release"):
            args = ["macos", command]
            if command == "submit":
                args += ["--build", "42", "--notes-stdin"]
            out = io.StringIO()
            with redirect_stdout(out):
                code = fr.main(args, env={"HOME": "/not/a/home"}, transport=fake, stdin=io.StringIO(""))
            self.assertEqual(code, 4)
            self.assertIn("blocked", json.loads(out.getvalue()))
        self.assertEqual(fake.calls, [])
        with tempfile.TemporaryDirectory() as tmp:
            key = Path(tmp) / "key"; key.write_text("fake")
            config = Path(tmp) / "config"; config.write_text(json.dumps({"app_id": "ios-pin", "macos_app_id": "mac-pin"}))
            env = {"HOME": tmp, "FST_RELEASE_CONFIG": str(config), "ASC_KEY_ID": "id",
                   "ASC_ISSUER_ID": "issuer", "ASC_KEY_PATH": str(key), "ASC_APP_ID": "ios-env-pin"}
            self.assertEqual(fr.load_credentials(env, "macos").app_id, "mac-pin")
            self.assertEqual(fr.load_credentials(env, "ios").app_id, "ios-env-pin")
            env["ASC_MACOS_APP_ID"] = "mac-env-pin"
            self.assertEqual(fr.load_credentials(env, "macos").app_id, "mac-env-pin")
            for args in (["macos", "status", "--bundle-id", "ios.bundle"],
                         ["macos", "status"]):
                if len(args) == 2:
                    env["FST_RELEASE_BUNDLE_ID"] = "ios.bundle"
                out = io.StringIO()
                with redirect_stdout(out):
                    code = fr.main(args, env=env, transport=fake)
                self.assertEqual((code, json.loads(out.getvalue())["blocked"]), (4, "macos_app_bundle_mismatch"))
            env.pop("FST_RELEASE_BUNDLE_ID")
            env["FST_RELEASE_MACOS_ENABLED"] = "true"
            out = io.StringIO()
            with redirect_stdout(out):
                code = fr.main(["macos", "status"], env=dict(env, ASC_KEY_PATH="/missing"), transport=fake)
            self.assertEqual((code, json.loads(out.getvalue())["blocked"]), (4, "missing_asc_credentials"))

    def test_mac_submission_always_manual_ios_setting_is_unchanged(self):
        with tempfile.TemporaryDirectory() as tmp:
            key = Path(tmp) / "key"; key.write_text("fake")
            env = dict(self.env, HOME=tmp, FST_RELEASE_CONFIG=str(Path(tmp) / "none"),
                       ASC_KEY_ID="id", ASC_ISSUER_ID="issuer", ASC_KEY_PATH=str(key),
                       FST_APPSTORE_RELEASE_TYPE="AFTER_APPROVAL")
            with patch.object(fr, "submit", return_value={"submitted": True}) as submit:
                for group, expected in (("macos", "MANUAL"), ("ios", "AFTER_APPROVAL")):
                    out = io.StringIO()
                    args = [group, "submit", "--build", "42", "--notes-stdin"]
                    if group == "macos":
                        args += ["--version", VERSION]
                    with redirect_stdout(out):
                        code = fr.main(args, env=env, transport=FakeAsc(), stdin=io.StringIO("notes"))
                    self.assertEqual(code, 0)
                    self.assertEqual(submit.call_args.args[5], expected)
                    self.assertEqual(submit.call_args.kwargs.get("expected_version"),
                                     VERSION if group == "macos" else None)
                    if group == "ios":
                        self.assertNotIn("expected_version", submit.call_args.kwargs)

    def test_mac_bundle_pin_is_verified_and_asc_platform_is_mac_os(self):
        routes = standard_routes([])
        routes[("GET", "/v1/apps/APP1")] = {"data": {"id": "APP1", "attributes": {"bundleId": BUNDLE}}}
        fake = FakeAsc(routes)
        creds = fr.Credentials("id", "issuer", Path("/unused"), "APP1")
        client = fr.AscClient(creds, transport=fake, signer=lambda *_: b"")
        with patch.object(fr, "make_jwt", return_value="token"):
            self.assertEqual(fr.resolve_app(client, BUNDLE, "macos"), "APP1")
            fr.collect_status(client, "macos", BUNDLE, {})
        self.assertIn("MAC_OS", [call[2].get("filter[platform]") for call in fake.calls])
        routes[("GET", "/v1/apps/APP1")] = {"data": {"id": "APP1", "attributes": {"bundleId": "ios-bundle"}}}
        with patch.object(fr, "make_jwt", return_value="token"), self.assertRaisesRegex(fr.Blocked, "bundle_mismatch"):
            fr.resolve_app(client, BUNDLE, "macos")

    def test_marker_sha_never_falls_back_to_dispatch(self):
        def runner(args):
            return json.dumps({"artifacts": [{"name": "fst-macos-build_42", "id": 1,
                                             "workflow_run": {"head_sha": "b" * 40}}]})
        with patch.object(fr, "artifact_marker", return_value=None):
            self.assertIsNone(fr.artifact_head_sha("fst-macos-build_42", "o/r", runner))
        with patch.object(fr, "artifact_marker", return_value={"sha": SHA}):
            self.assertEqual(fr.artifact_head_sha("fst-macos-build_42", "o/r", runner), SHA)


def builds(*versions):
    """Create distinct ASC builds with the same number and explicit Mac platform."""
    documents = [build_doc("B%d" % index, "42", value) for index, value in enumerate(versions)]
    for document in documents:
        document["included"][0]["attributes"]["platform"] = "MAC_OS"
    return {"data": [doc["data"][0] for doc in documents],
            "included": [doc["included"][0] for doc in documents]}


class MacAscBindingTests(unittest.TestCase):
    def setUp(self):
        self.env = {"FST_RELEASE_MACOS_ENABLED": "true", "FST_MACOS_REVIEW_ENABLED": "true"}
        self.rebuilds = []
        for target in ("socket.socket.connect", "urllib.request.urlopen", "subprocess.run"):
            guard = patch(target, side_effect=AssertionError("unexpected external access"))
            guard.start()
            self.addCleanup(guard.stop)
        jwt = patch.object(fr, "make_jwt", return_value="fake-token")
        jwt.start()
        self.addCleanup(jwt.stop)

    def routes(self, returned_builds, lookup=None, busy=False, busy_version=VERSION, attached="42"):
        states = {"busy": "WAITING_FOR_REVIEW" if busy else None}
        routes = standard_routes([])
        routes[("GET", "/v1/apps")] = {"data": [{"id": "APP1", "attributes": {"bundleId": BUNDLE}}]}
        routes[("GET", "/v1/builds")] = lambda query, _: (
            lookup if "filter[preReleaseVersion.version]" in query and lookup is not None else returned_builds)
        routes[("GET", "/v1/apps/APP1/appStoreVersions")] = lambda _q, _b: {
            "data": [version("BUSY", busy_version, states["busy"], "2026-12-18T00:00:00Z")] if states["busy"] else []}

        def review_submissions(query, _body):
            if query.get("filter[state]") == "WAITING_FOR_REVIEW,IN_REVIEW":
                return {"data": [{"id": "INREV"}] if states["busy"] == "WAITING_FOR_REVIEW" else []}
            if query.get("filter[state]") == ",".join(fr.CANCELABLE_SUBMISSION_STATES):
                return {"data": [{"id": "INREV"}]}
            return {"data": []}

        def cancel(_query, _body):
            states["busy"] = "DEVELOPER_REJECTED"
            return {"data": {"id": "INREV"}}

        routes[("GET", "/v1/apps/APP1/reviewSubmissions")] = review_submissions
        routes[("GET", "/v1/reviewSubmissions/INREV/items")] = {"data": [
            {"relationships": {"appStoreVersion": {"data": {"id": "BUSY"}}}}]}
        routes[("GET", "/v1/appStoreVersions/BUSY/build")] = {"data": {"attributes": {"version": attached}}}
        routes[("GET", "/v1/appStoreVersions/BUSY/appStoreVersionLocalizations")] = {"data": []}
        routes[("PATCH", "/v1/reviewSubmissions/INREV")] = cancel
        routes[("PATCH", "/v1/appStoreVersions/BUSY")] = {"data": {"id": "BUSY"}}
        routes[("GET", "/v1/appStoreVersions/NEW/appStoreVersionLocalizations")] = {"data": []}
        routes[("POST", "/v1/appStoreVersions")] = {"data": {"id": "NEW"}}
        routes[("PATCH", "/v1/appStoreVersions/NEW")] = {"data": {"id": "NEW"}}
        routes[("POST", "/v1/reviewSubmissions")] = {"data": {"id": "SUB"}}
        routes[("POST", "/v1/reviewSubmissionItems")] = {"data": {"id": "ITEM"}}
        routes[("PATCH", "/v1/reviewSubmissions/SUB")] = {"data": {"id": "SUB"}}
        return routes

    def run_job(self, returned_builds, *, requested=VERSION, build="42", lookup=None,
                replace=False, dry_run=False, busy=False, busy_version=VERSION, attached="42", marker_value=None):
        fake = FakeAsc(self.routes(returned_builds, lookup=lookup, busy=busy,
                                   busy_version=busy_version, attached=attached))
        calls = []

        def cli(argv, env=None, stdin=None):
            calls.append(list(argv))
            return fr.main(argv, env=env, stdin=stdin, transport=fake)

        def runner(args):
            self.rebuilds.append(args)
            self.fail("unexpected GitHub call")

        creds = fr.Credentials("fake", "fake", Path("/not-used"), None)
        with patch.object(fr, "load_credentials", return_value=creds):
            result = aj.run_job("macos", "submit", build, "ignored", dry_run, self.env, main=cli,
                                marker_lookup=lambda *_: marker() if marker_value is None else marker_value,
                                version=requested, replace=replace, runner=runner)
        return result, fake, calls

    def assert_no_mutation(self, result, fake):
        self.assertNotEqual(result["exit_code"], fr.EXIT_OK)
        self.assertEqual(fake.writes(), [])
        self.assertEqual(result["output"].get("planned", []), [])
        self.assertNotIn("rebuild", result)
        self.assertEqual(self.rebuilds, [])

    def test_marker_and_requested_version_mismatch_is_rejected(self):
        result, fake, calls = self.run_job(builds(OTHER), requested=OTHER)
        self.assert_no_mutation(result, fake)
        self.assertEqual(calls, [])
        self.assertEqual(result["output"]["blocked"], "macos_marker_version_mismatch")

    def test_marker_and_returned_asc_version_mismatch_is_rejected(self):
        result, fake, _ = self.run_job(builds(OTHER))
        self.assert_no_mutation(result, fake)
        self.assertEqual(result["output"]["blocked"], "build_version_mismatch")

    def test_build_only_uses_marker_version_to_bind_asc_build(self):
        result, fake, calls = self.run_job(builds(OTHER), requested=None)
        self.assert_no_mutation(result, fake)
        self.assertEqual(calls[-1][calls[-1].index("--version") + 1], VERSION)

    def test_version_resolution_does_not_lose_binding_on_second_lookup(self):
        result, fake, calls = self.run_job(builds(OTHER), build=None, lookup=builds(VERSION))
        self.assertEqual(calls[0][:2], ["macos", "build-for-version"])
        self.assert_no_mutation(result, fake)
        self.assertEqual(result["output"]["blocked"], "build_version_mismatch")
        queries = [call[2] for call in fake.calls if call[1] == "/v1/builds"]
        self.assertEqual(len(queries), 2)
        self.assertEqual(queries[0]["filter[preReleaseVersion.version]"], VERSION)
        self.assertNotIn("filter[preReleaseVersion.version]", queries[1])

    def test_duplicate_build_number_is_not_selected_by_response_order(self):
        for versions in ((VERSION, OTHER), (OTHER, VERSION), (VERSION, VERSION)):
            for replace in (False, True):
                with self.subTest(versions=versions, replace=replace):
                    result, fake, _ = self.run_job(builds(*versions), replace=replace, busy=replace)
                    self.assert_no_mutation(result, fake)
                    self.assertEqual(result["output"]["blocked"], "build_number_ambiguous")
                    self.assertNotIn("/v1/appStoreVersions/BUSY/build", [call[1] for call in fake.calls])

    def test_missing_asc_marketing_version_is_rejected(self):
        for value in (None, ""):
            with self.subTest(version=value):
                result, fake, _ = self.run_job(builds(value))
                self.assert_no_mutation(result, fake)
                self.assertEqual(result["output"]["blocked"], "macos_build_identity_invalid")

    def test_matching_build_submits_exact_id_manual_and_cli_receives_marker_version(self):
        result, fake, calls = self.run_job(builds(VERSION), requested=None)
        self.assertEqual(result["exit_code"], fr.EXIT_OK)
        self.assertTrue(result["output"]["submitted"])
        self.assertEqual(result["output"]["version"], VERSION)
        self.assertIn(("PATCH", "/v1/reviewSubmissions/SUB"), fake.writes())
        self.assertEqual(calls[-1][calls[-1].index("--version") + 1], VERSION)
        bodies = {(m, p): b for m, p, _q, b, _h in fake.calls if m != "GET"}
        self.assertEqual(bodies[("POST", "/v1/appStoreVersions")]["data"]["attributes"],
                         {"platform": "MAC_OS", "versionString": VERSION, "releaseType": "MANUAL"})
        self.assertEqual(bodies[("PATCH", "/v1/appStoreVersions/NEW")]["data"]["relationships"]["build"]["data"],
                         {"type": "builds", "id": "B0"})
        query = [call[2] for call in fake.calls if call[1] == "/v1/builds"][0]
        self.assertEqual(query, {"filter[app]": "APP1", "filter[preReleaseVersion.platform]": "MAC_OS",
                                 "filter[version]": "42", "sort": "-uploadedDate", "limit": "2",
                                 "include": "preReleaseVersion"})

    def test_version_resolution_matching_build_submits(self):
        result, fake, calls = self.run_job(builds(VERSION), build=None, lookup=builds(VERSION))
        self.assertEqual(result["exit_code"], fr.EXIT_OK)
        self.assertTrue(result["output"]["submitted"])
        self.assertEqual(result["output"]["version"], VERSION)
        self.assertEqual(calls[0][:2], ["macos", "build-for-version"])
        self.assertIn(("PATCH", "/v1/reviewSubmissions/SUB"), fake.writes())
        self.assertEqual(calls[-1][calls[-1].index("--version") + 1], VERSION)
        queries = [call[2] for call in fake.calls if call[1] == "/v1/builds"]
        self.assertEqual(len(queries), 2)
        self.assertEqual(sum("filter[version]" in query for query in queries), 1)

    def test_version_lookup_rejects_invalid_exit_payload_and_build_without_marker(self):
        for code, document in ((0, {"version": OTHER, "build": "42", "found": True}),
                               (0, {"version": VERSION, "build": "42", "found": 1}),
                               (0, {"version": VERSION, "build": "42"}),
                               (0, {"version": VERSION, "build": "", "found": True}),
                               (0, {"version": VERSION, "build": "４２", "found": True}),
                               (0, {"version": VERSION, "build": "42\n", "found": True}),
                               (0, {"version": VERSION, "build": 42, "found": True}),
                               (0, []), (3, {"version": VERSION, "build": None, "found": False}),
                               (4, {"blocked": "x"}), (1, {"error": "x"})):
            with self.subTest(code=code, document=document):
                calls = []

                def main(argv, env=None, stdin=None):
                    calls.append(argv)
                    self.assertEqual(argv[1], "build-for-version")
                    print(json.dumps(document))
                    return code

                result = aj.run_job("macos", "submit", None, "", False, self.env, main=main,
                                    version=VERSION, marker_lookup=lambda *_: self.fail("marker lookup"))
                self.assertNotEqual(result["exit_code"], fr.EXIT_OK)
                self.assertEqual(result["exit_code"], fr.EXIT_REFUSED if code == fr.EXIT_OK else code)
                self.assertEqual(result["output"]["refused"], "build_not_found")
                self.assertEqual(len(calls), 1)

    def test_malformed_identity_and_pagination_block_before_writes(self):
        def change(document, path, value):
            target = document
            for key in path[:-1]:
                target = target[key]
            if value is ...:
                target.pop(path[-1])
            else:
                target[path[-1]] = value

        base = builds(VERSION)
        malformed = [
            (("data",), None), (("data",), {}), (("data", 0), None),
            (("data", 0, "type"), "apps"), (("data", 0, "id"), None),
            (("data", 0, "id"), ""), (("data", 0, "id"), "  "), (("data", 0, "id"), 42),
            (("data", 0, "attributes"), None), (("data", 0, "attributes", "version"), "43"),
            (("data", 0, "attributes", "version"), 42),
            (("data", 0, "relationships"), {}),
            (("data", 0, "relationships", "preReleaseVersion"), {"data": None}),
            (("data", 0, "relationships", "preReleaseVersion", "data", "type"), "wrong"),
            (("data", 0, "relationships", "preReleaseVersion", "data", "id"), ""),
            (("data", 0, "relationships", "preReleaseVersion", "data", "id"), 42),
            (("included",), None), (("included",), []), (("included",), [*base["included"], None]),
            (("included", 0, "type"), "builds"), (("included", 0, "id"), "other"),
            (("included", 0, "attributes"), None), (("included", 0, "attributes", "platform"), "IOS"),
            (("included", 0, "attributes", "platform"), "ios"),
            (("included", 0, "attributes", "platform"), ...),
            (("included", 0, "attributes", "version"), ...),
            (("links",), []), (("links",), {"next": "https://example.invalid/page2"}),
            (("meta",), {"paging": []}), (("meta",), {"paging": {"total": 2}}),
            (("meta",), {"paging": {"total": 0}}), (("meta",), {"paging": {"total": "1"}}),
            (("meta",), {"paging": {"total": True}})]
        for path, value in malformed:
            with self.subTest(path=path, value=value):
                document = deepcopy(base)
                change(document, path, value)
                result, fake, _ = self.run_job(document, replace=True, dry_run=True, busy=True)
                self.assert_no_mutation(result, fake)
                self.assertTrue(result["output"]["blocked"])
        for value in ("PROCESSING", "INVALID", None):
            with self.subTest(processing=value):
                document = deepcopy(base)
                change(document, ("data", 0, "attributes", "processingState"), value)
                result, fake, _ = self.run_job(document, replace=True)
                self.assert_no_mutation(result, fake)
                self.assertEqual(result["output"]["blocked"], "macos_build_not_submittable")
        for value in (True, None, "false", 0, ...):
            with self.subTest(expired=value):
                document = deepcopy(base)
                change(document, ("data", 0, "attributes", "expired"), value)
                result, fake, _ = self.run_job(document, replace=True)
                self.assert_no_mutation(result, fake)
                self.assertEqual(result["output"]["blocked"], "macos_build_not_submittable")
        document = deepcopy(base)
        document["included"].append(deepcopy(document["included"][0]))
        result, fake, _ = self.run_job(document)
        self.assert_no_mutation(result, fake)
        self.assertEqual(result["output"]["blocked"], "build_number_ambiguous")

    def test_absent_paging_and_unrelated_included_records_are_safe(self):
        document = builds(VERSION)
        document["links"] = {"next": None}
        document["meta"] = {"paging": {"total": 1}}
        document["included"].append({"type": "preReleaseVersions", "id": "unrelated",
                                     "attributes": {"platform": "IOS", "version": OTHER}})
        result, fake, _ = self.run_job(document)
        self.assertEqual(result["exit_code"], fr.EXIT_OK)
        self.assertIn(("PATCH", "/v1/reviewSubmissions/SUB"), fake.writes())

    def test_mismatch_before_replace_baseline_or_dry_run_planning(self):
        for dry_run in (False, True):
            with self.subTest(dry_run=dry_run):
                result, fake, _ = self.run_job(builds(OTHER), replace=True, busy=True, busy_version=OTHER,
                                                dry_run=dry_run,
                                                marker_value=marker(whats_new_baseline="2612.17.01"))
                self.assert_no_mutation(result, fake)
                self.assertNotIn("/v1/appStoreVersions/BUSY/build", [call[1] for call in fake.calls])

    def test_valid_replace_keeps_existing_number_keyed_attached_build_semantics(self):
        result, fake, _ = self.run_job(builds(VERSION), replace=True, busy=True)
        self.assertEqual(result["exit_code"], fr.EXIT_REFUSED)
        self.assertEqual(result["output"]["refused"], "already_submitted")
        self.assertEqual(fake.writes(), [])
        result, fake, _ = self.run_job(builds(VERSION), replace=True, busy=True, attached="41")
        self.assertEqual(result["exit_code"], fr.EXIT_OK)
        self.assertTrue(result["output"]["submitted"])
        self.assertEqual(result["output"]["replaced"]["submission_id"], "INREV")
        writes = fake.writes()
        self.assertLess(writes.index(("PATCH", "/v1/reviewSubmissions/INREV")),
                        writes.index(("PATCH", "/v1/appStoreVersions/BUSY")))

    def test_mac_cli_and_direct_submit_validate_before_credentials_or_transport(self):
        fake = FakeAsc()
        for version_value, build, reason in ((None, "42", "macos_version_required"),
                                             ("", "42", "macos_version_required"),
                                             ("2612.18.1", "42", "macos_version_invalid"),
                                             ("2612.18.01\n", "42", "macos_version_invalid"),
                                             ("２６１２.18.01", "42", "macos_version_invalid"),
                                             (VERSION, "４２", "macos_build_number_invalid"),
                                             (VERSION, "42\n", "macos_build_number_invalid"),
                                             (VERSION, "42.1", "macos_build_number_invalid")):
            with self.subTest(version=version_value, build=build):
                args = ["macos", "submit", "--build", build, "--notes-stdin"]
                if version_value is not None:
                    args += ["--version", version_value]
                out = io.StringIO()
                with patch.object(fr, "load_credentials", side_effect=AssertionError("credentials accessed")), \
                        redirect_stdout(out):
                    code = fr.main(args, env=self.env, transport=fake, stdin=io.StringIO("notes"))
                self.assertEqual((code, json.loads(out.getvalue())["blocked"]), (fr.EXIT_BLOCKED, reason))
                client = fr.AscClient(fr.Credentials("fake", "fake", Path("/not-used")), transport=fake)
                with self.assertRaises(fr.Blocked) as caught:
                    fr.submit(client, "macos", BUNDLE, build, "notes", expected_version=version_value)
                self.assertEqual(caught.exception.reason, reason)
        self.assertEqual(fake.calls, [])
        for value in ("AFTER_APPROVAL", "IMMEDIATE"):
            client = fr.AscClient(fr.Credentials("fake", "fake", Path("/not-used")), transport=fake)
            with self.assertRaises(fr.Blocked) as caught:
                fr.submit(client, "macos", BUNDLE, "42", "notes", value, expected_version=VERSION)
            self.assertEqual(caught.exception.reason, "macos_manual_release_required")
        self.assertEqual(fake.calls, [])

    def test_direct_mac_submit_bad_identity_has_no_planned_writes(self):
        fake = FakeAsc(self.routes(builds(OTHER), busy=True))
        client = fr.AscClient(fr.Credentials("fake", "fake", Path("/not-used")), transport=fake, dry_run=True)
        with self.assertRaises(fr.Blocked) as caught:
            fr.submit(client, "macos", BUNDLE, "42", "notes", replace=True, expected_version=VERSION)
        self.assertEqual(caught.exception.reason, "build_version_mismatch")
        self.assertEqual(fake.writes(), [])
        self.assertEqual(client.planned, [])

    def test_mac_job_invalid_version_and_build_are_not_ok(self):
        for value in ("", "2612.18.1", "2612.18.01\n", "２６１２.18.01"):
            with self.subTest(version=value):
                fake = FakeMain()
                result = aj.run_job("macos", "submit", None, "", False, self.env, main=fake, version=value)
                self.assertEqual((result["exit_code"], result["output"]["blocked"]),
                                 (fr.EXIT_BLOCKED, "macos_version_invalid"))
                self.assertEqual(fake.calls, [])
                result = aj.run_job("macos", "submit", "42", "", False, self.env, main=fake, version=value)
                self.assertEqual((result["exit_code"], result["output"]["blocked"]),
                                 (fr.EXIT_BLOCKED, "macos_version_invalid"))
                self.assertEqual(fake.calls, [])
        self.assertEqual(aj.tool_argv("macos", "submit", "42", False, version=VERSION),
                         ["macos", "submit", "--build", "42", "--notes-stdin", "--version", VERSION])
        self.assertEqual(aj.tool_argv("macos", "status", None, False), ["macos", "status", "--json"])
        self.assertEqual(aj.tool_argv("macos", "release", None, False, version=VERSION),
                         ["macos", "release", "--version", VERSION])
        self.assertEqual(aj.tool_argv("ios", "submit", "42", False, version=VERSION),
                         ["ios", "submit", "--build", "42", "--notes-stdin"])


class BundleTests(unittest.TestCase):
    def test_resources_and_source_icon(self):
        self.assertEqual(bundle.resources()["icons"], list(bundle.SIZES))
        for size in bundle.SIZES:
            self.assertEqual(bundle.png_size(bundle.ICON / ("AppIcon-%s.png" % size)), (size, size))

    def test_archive_identity_entitlements_and_hardened_runtime(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp) / "FestivalDesktop.app"
            contents = app / "Contents"; resources = contents / "Resources"; resources.mkdir(parents=True)
            info = {"CFBundleIdentifier": BUNDLE, "CFBundlePackageType": "APPL", "CFBundleShortVersionString": VERSION,
                    "CFBundleVersion": "42", "FSTGitSHA": SHA, "LSApplicationCategoryType": "public.app-category.games",
                    "ITSAppUsesNonExemptEncryption": False}
            (contents / "Info.plist").write_bytes(plistlib.dumps(info))
            shutil.copy(bundle.MAC / "PrivacyInfo.xcprivacy", resources)
            (resources / "AppIcon.icns").touch()
            def runner(args):
                if args[1] == "--verify":
                    return subprocess.CompletedProcess(args, 0, "", "")
                if args[1:3] == ["-d", "-vv"]:
                    return subprocess.CompletedProcess(args, 0, "", "Authority=Apple Distribution\nflags=0x10000(runtime)")
                return subprocess.CompletedProcess(args, 0, plistlib.dumps({
                    bundle.SANDBOX: True, bundle.CLIENT: True, bundle.USER_FILES: True}).decode(), "")
            self.assertTrue(bundle.audit(app, runner, VERSION, "42", SHA)["signed"])
            for name in ("Info.plist", "Release-Info.plist"):
                with self.subTest(resource=name):
                    shutil.copy(contents / "Info.plist", resources / name)
                    with self.assertRaisesRegex(ValueError, "source Info.plist"):
                        bundle.audit(app, runner, VERSION, "42", SHA)
                    (resources / name).unlink()

            def development(args):
                if args[1:3] == ["-d", "-vv"]:
                    return subprocess.CompletedProcess(args, 0, "", "Authority=Apple Development\nflags=0x10000(runtime)")
                return runner(args)
            self.assertTrue(bundle.audit(app, development, archive=True)["signed"])
            with self.assertRaisesRegex(ValueError, "signing identity"):
                bundle.audit(app, development)
            for field, value in (("version", "2612.18.02"), ("build", "43"), ("sha", "b" * 40)):
                with self.assertRaisesRegex(ValueError, "mismatch"):
                    bundle.audit(app, runner, **{field: value})
            for bad in ("Signature=adhoc", "Authority=Apple Development\nflags=0x10000(runtime)",
                        "Authority=Apple Distribution\nflags=0x0(none)"):
                def wrong(args):
                    return subprocess.CompletedProcess(args, 0, "", bad) if args[1:3] == ["-d", "-vv"] else runner(args)
                with self.assertRaisesRegex(ValueError, "hardened"):
                    bundle.audit(app, wrong)
            def unsandboxed(args):
                return runner(args) if args[1] == "--verify" or args[1:3] == ["-d", "-vv"] else subprocess.CompletedProcess(
                    args, 0, plistlib.dumps({bundle.SANDBOX: False, bundle.CLIENT: True}).decode(), "")
            with self.assertRaisesRegex(ValueError, "entitlements"):
                bundle.audit(app, unsandboxed)
            def invalid(args):
                return subprocess.CompletedProcess(args, 1, "", "") if args[1] == "--verify" else runner(args)
            with self.assertRaisesRegex(ValueError, "signature verification"):
                bundle.audit(app, invalid)


class BuildScriptTests(RepoFixture):
    def test_dry_run_no_credentials_or_upload_and_missing_signing(self):
        release = self.repo / "tools/release"; release.mkdir(parents=True)
        (self.repo / "apple").mkdir()
        for name in ("versioning.py", "macos_tag.py", "macos_bundle.py", "fst_release.py", "macos_appstore_build.sh"):
            shutil.copy(ROOT / "tools/release" / name, release / name)
        self.git("add", "tools")
        self.git("commit", "-qm", "release tools")
        sha = self.git("rev-parse", "HEAD")
        self.git("tag", "-a", TAG, "-m", "Mac version")
        self.git("update-ref", "refs/remotes/origin/master", sha)
        env = {"PATH": os.environ["PATH"], "HOME": str(self.repo), "FST_RELEASE_CONFIG": str(self.repo / "missing"),
               "FST_RELEASE_MACOS_ENABLED": "true", "FST_VERSION_TAG": TAG, "FST_VERSION_SHA": sha,
               "BUILD_NUMBER": "42", "FST_RELEASE_BUILD_DIR": str(self.repo / "output")}
        script = release / "macos_appstore_build.sh"
        def run(extra=(), config=env):
            return subprocess.run(["bash", str(script), *extra], cwd=self.repo, env=config,
                                  capture_output=True, text=True)
        result = run(["--dry-run"])
        self.assertEqual(result.returncode, 0, result.stderr)
        document = json.loads(result.stdout)
        self.assertEqual((document["platform"], document["sha"], document["build"], document["dry_run"]),
                         ("macos", sha, "42", True))
        self.assertIn("generic/platform=macOS", result.stderr)
        self.assertIn("-exportArchive", result.stderr)
        self.assertNotIn("security unlock", result.stderr)
        self.assertNotIn("released-versions", result.stderr)
        env["FST_VERSION_SHA"] = "b" * 40
        self.assertEqual(run(["--dry-run"]).returncode, 2)
        env["FST_VERSION_SHA"] = sha
        key = self.repo / "fake.p8"; key.write_text("not a real key")
        env.update(ASC_KEY_ID="fixture", ASC_ISSUER_ID="fixture", ASC_KEY_PATH=str(key))
        result = run()
        self.assertEqual(result.returncode, 4)
        self.assertEqual(json.loads(result.stdout), {"blocked": "missing_signing"})
        env["MACOS_DIST_P12_BASE64"] = "partial"
        result = run()
        self.assertEqual(result.returncode, 4)
        self.assertIn("together", result.stderr)
        env["FST_RELEASE_MACOS_ENABLED"] = "false"
        self.assertEqual(json.loads(run(["--dry-run"]).stdout), {"blocked": "macos_release_disabled"})


if __name__ == "__main__":
    unittest.main()
