"""Deterministic policy and registry tests for deploy_app.py."""

import argparse
import ast
import contextlib
import io
import json
import os
import subprocess
import sys
import types
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

from tools import deploy_app


class RegistryTests(unittest.TestCase):
    """Closed target registries cannot drift from their authorities."""

    def test_avd_registry_supports_annotated_assignment(self):
        self.assertIn("FST_Phone", deploy_app._android_avds())
        self.assertIn("FST_TriFold", deploy_app._android_avds())

    def test_physical_registry_matches_authorized_perf_devices_and_docs(self):
        source = (deploy_app.REPO_ROOT / "tools" / "live_suggestions_capture.py").read_text(
            encoding="utf-8"
        )
        tree = ast.parse(source)
        keys = set()
        for node in ast.walk(tree):
            if not isinstance(node, (ast.Assign, ast.AnnAssign)):
                continue
            targets = node.targets if isinstance(node, ast.Assign) else [node.target]
            if not any(isinstance(target, ast.Name)
                       and target.id == "AUTHORIZED_PERF_DEVICES" for target in targets):
                continue
            value = node.value
            if not isinstance(value, ast.Dict):
                continue
            for key in value.keys:
                if isinstance(key, ast.Constant) and isinstance(key.value, str):
                    keys.add(key.value.lower())
                elif isinstance(key, ast.Str) and isinstance(key.s, str):
                    keys.add(key.s.lower())
        self.assertEqual(keys, {udid.casefold() for udid in deploy_app.PHYSICAL_IOS})
        runbook = (
            deploy_app.REPO_ROOT / ".agents" / "platforms" / "apple" / "build-and-run.md"
        ).read_text(encoding="utf-8").casefold()
        for udid in keys:
            self.assertIn(udid, runbook)

    def test_simulator_resolution_isolated_from_host_override(self):
        with TemporaryDirectory() as folder:
            path = Path(folder) / "missing.json"
            with mock.patch.dict(os.environ, {"FST_SIM_DEVICES_FILE": str(path)}):
                target = deploy_app.resolve_target("duo", "auto")
                self.assertEqual(target["kind"], "apple-sim")
                self.assertEqual(target["id"], deploy_app._simulator_devices()["duo"])
                foreign = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
                with self.assertRaises(deploy_app.DeployError) as caught:
                    deploy_app.resolve_target(foreign, "auto")
                self.assertEqual(caught.exception.code, 3)

    def test_physical_aliases_and_refusal(self):
        self.assertEqual(
            deploy_app.resolve_target("duo", "physical")["id"],
            "00008160-000E30D934C00036",
        )
        self.assertEqual(
            deploy_app.resolve_target("iPhone 18 Pro", "auto")["kind"],
            "apple-physical",
        )
        with self.assertRaises(deploy_app.DeployError) as caught:
            deploy_app.resolve_target("physical:AAAAAAAA-0000000000000000", "auto")
        self.assertEqual(caught.exception.code, 3)


class PolicyTests(unittest.TestCase):
    """Unsafe or inapplicable launch options fail closed."""

    def setUp(self):
        clean_env = {
            k: v for k, v in os.environ.items() if k not in ("CI", "GITHUB_ACTIONS")
        }
        patcher = mock.patch.dict(os.environ, clean_env, clear=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def args(self, **overrides):
        values = dict(
            kind="auto", configuration=None, team=None, app=None, pose=None,
            hold=None, derived_data=None, size=None, profile=None, apk=None,
            no_build=False, no_launch=False, tab=None, route=None, env=[],
            dry_run=True, no_probe=True, target="duo",
        )
        values.update(overrides)
        return mock.Mock(**values)

    def test_forbidden_keys_and_physical_origins(self):
        target = deploy_app.resolve_target("duo", "auto")
        with self.assertRaises(deploy_app.DeployError) as caught:
            deploy_app._validate_args(self.args(env=["X_FST_SELECTED_x=1"]), target)
        self.assertEqual(caught.exception.code, 3)
        physical = deploy_app.resolve_target("duo-device", "auto")
        with self.assertRaises(deploy_app.DeployError) as caught:
            deploy_app._validate_args(
                self.args(
                    target="duo-device",
                    configuration="Debug",
                    env=["FST_API_BASE_URL=https://example.test"],
                ),
                physical,
            )
        self.assertEqual(caught.exception.code, 3)

    def test_emulator_loopback_is_allowed_only_in_debug(self):
        target = deploy_app.resolve_target("android", "auto")
        configuration, extras, _ = deploy_app._validate_args(
            self.args(
                target="android",
                configuration="Debug",
                env=["FST_API_BASE_URL=http://10.0.2.2:8765"],
            ),
            target,
        )
        self.assertEqual(configuration, "Debug")
        self.assertIn("FST_API_BASE_URL", extras)
        with self.assertRaises(deploy_app.DeployError):
            deploy_app._validate_args(
                self.args(
                    target="android",
                    configuration="Release",
                    env=["FST_API_BASE_URL=http://10.0.2.2:8765"],
                ),
                target,
            )

    def test_release_rejects_debug_overrides(self):
        target = deploy_app.resolve_target("mac", "auto")
        with self.assertRaises(deploy_app.DeployError) as caught:
            deploy_app._validate_args(
                self.args(target="mac", configuration="Release", size="1280x800"),
                target,
            )
        self.assertEqual(caught.exception.code, 3)

    def test_physical_release_profile_returns_policy_refusal_3(self):
        target = deploy_app.resolve_target("duo-device", "auto")
        for profile in ("sfentonx", "malformed-without-colon"):
            with self.subTest(profile=profile):
                with self.assertRaises(deploy_app.DeployError) as caught:
                    deploy_app._validate_args(
                        self.args(target="duo-device", configuration="Release", profile=profile),
                        target,
                    )
                self.assertEqual(caught.exception.code, 3)
                self.assertEqual(caught.exception.error_code, "release-debug-overrides-refused")

    def test_physical_in_ci_is_refused(self):
        target = deploy_app.resolve_target("duo-device", "auto")
        for var in ("CI", "GITHUB_ACTIONS"):
            with self.subTest(var=var):
                with mock.patch.dict(os.environ, {var: "true"}):
                    with self.assertRaises(deploy_app.DeployError) as caught:
                        deploy_app._validate_args(
                            self.args(target="duo-device", configuration="Debug"),
                            target,
                        )
                self.assertEqual(caught.exception.code, 3)
                self.assertEqual(caught.exception.error_code, "physical-in-ci-refused")

    def test_hold_nan_and_inf_rejected(self):
        target = deploy_app.resolve_target("duo", "auto")
        for bad_hold in (float("nan"), float("inf"), -1.0, 301.0):
            with self.subTest(hold=bad_hold):
                with self.assertRaises(deploy_app.DeployError) as caught:
                    deploy_app._validate_args(
                        self.args(target="duo", hold=bad_hold),
                        target,
                    )
                self.assertEqual(caught.exception.code, 2)

    def test_android_fst_origin_enforces_same_loopback_policy(self):
        emu = deploy_app.resolve_target("android", "auto")
        _, extras, _ = deploy_app._validate_args(
            self.args(
                target="android",
                configuration="Debug",
                env=["FST_ORIGIN=http://10.0.2.2:8791"],
            ),
            emu,
        )
        self.assertEqual(extras["FST_ORIGIN"], "http://10.0.2.2:8791")
        with self.assertRaises(deploy_app.DeployError) as caught:
            deploy_app._validate_args(
                self.args(
                    target="android",
                    configuration="Debug",
                    env=["FST_ORIGIN=https://evil.example"],
                ),
                emu,
            )
        self.assertEqual(caught.exception.code, 3)
        phys = deploy_app.resolve_target("android-device:ABC123", "auto")
        with self.assertRaises(deploy_app.DeployError) as caught:
            deploy_app._validate_args(
                self.args(
                    target="android-device:ABC123",
                    configuration="Debug",
                    env=["FST_ORIGIN=http://127.0.0.1:8791"],
                ),
                phys,
            )
        self.assertEqual(caught.exception.code, 3)

    def test_empty_userinfo_service_url_rejected(self):
        target = deploy_app.resolve_target("mac", "auto")
        for url in ("http://@localhost:8080", "http://:@127.0.0.1:8080"):
            with self.subTest(url=url):
                with self.assertRaises(deploy_app.DeployError) as caught:
                    deploy_app._validate_args(
                        self.args(
                            target="mac",
                            configuration="Debug",
                            env=["FST_API_BASE_URL=%s" % url],
                        ),
                        target,
                    )
                self.assertEqual(caught.exception.code, 3)


class OutputTests(unittest.TestCase):
    """Read-only commands are valid JSON and do not leak child output."""

    def setUp(self):
        clean_env = {
            k: v for k, v in os.environ.items() if k not in ("CI", "GITHUB_ACTIONS")
        }
        patcher = mock.patch.dict(os.environ, clean_env, clear=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def run_cli(self, argv):
        stdout = io.StringIO()
        stderr = io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = deploy_app.main(argv)
        return code, stdout.getvalue(), stderr.getvalue()

    def test_list_without_xcrun_or_probe_is_portable(self):
        with mock.patch.object(deploy_app.shutil, "which", return_value=None):
            code, stdout, stderr = self.run_cli(["list", "--json", "--no-probe"])
        self.assertEqual(code, 0)
        document = json.loads(stdout)
        self.assertEqual(document["schema"], deploy_app.SCHEMA)
        self.assertTrue(all(not item["available"] for item in document["physical"]))
        self.assertTrue(all(not item["available"] for item in document["simulators"]))
        self.assertFalse(document["macos"]["available"])

    def test_list_without_xcrun_with_probe_is_graceful(self):
        with mock.patch.object(deploy_app.shutil, "which", return_value=None):
            code, stdout, _ = self.run_cli(["list", "--json"])
        self.assertEqual(code, 0)
        self.assertTrue(json.loads(stdout)["notes"])

    def test_smoke_dry_runs_are_single_json_objects(self):
        with TemporaryDirectory() as folder:
            override = Path(folder) / "missing.json"
            with mock.patch.dict(os.environ, {"FST_SIM_DEVICES_FILE": str(override)}):
                for argv in (
                    ["deploy", "duo-device", "--dry-run", "--no-probe", "--json"],
                    ["deploy", "duo", "--pose", "unfolded", "--dry-run", "--no-probe", "--json"],
                    ["deploy", "mac", "--dry-run", "--no-probe", "--json"],
                ):
                    with self.subTest(argv=argv):
                        code, stdout, _ = self.run_cli(argv)
                        self.assertEqual(code, 0, stdout)
                        document = json.loads(stdout)
                        self.assertEqual(document["result"], "planned")
                        self.assertTrue(document["steps"])

    def test_subprocess_output_stays_off_json_stdout(self):
        completed = subprocess.CompletedProcess(["probe"], 0, '{"child": true}', "diagnostic")
        with mock.patch.object(deploy_app.subprocess, "run", return_value=completed):
            steps = []
            result = deploy_app._run_step(steps, "probe", ["probe"])
        self.assertEqual(result.returncode, 0)
        self.assertIn("diagnostic", steps[0]["stderrTail"])

    def test_macos_bundle_id_and_physical_debug_and_android_plans(self):
        code, stdout, _ = self.run_cli(["deploy", "mac", "--dry-run", "--no-probe", "--json"])
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(stdout)["bundleId"], deploy_app.MAC_BUNDLE_ID)

        code, stdout, _ = self.run_cli([
            "deploy", "duo-device", "--configuration", "Debug",
            "--tab", "songs", "--profile", "sfentonx",
            "--dry-run", "--no-probe", "--json",
        ])
        self.assertEqual(code, 0, stdout)
        launch_steps = [
            step for step in json.loads(stdout)["steps"] if step["name"] == "launch"
        ]
        self.assertEqual(len(launch_steps), 1)
        self.assertIn("--environment-variables", launch_steps[0]["argv"])
        env_idx = launch_steps[0]["argv"].index("--environment-variables") + 1
        env_payload = json.loads(launch_steps[0]["argv"][env_idx])
        self.assertEqual(env_payload["FST_DEBUG_TAB"], "songs")
        self.assertEqual(env_payload["FST_DEBUG_PROFILE"], deploy_app.PROFILE)

        code, stdout, _ = self.run_cli([
            "deploy", "android:FST_Phone", "--tab", "songs",
            "--dry-run", "--no-probe", "--json",
        ])
        self.assertEqual(code, 0, stdout)
        emu_launch = [
            step for step in json.loads(stdout)["steps"] if step["name"] == "launch"
        ][0]["argv"]
        self.assertNotIn("<args>", emu_launch)
        self.assertIn("--avd", emu_launch)
        self.assertIn("FST_Phone", emu_launch)

        code, stdout, _ = self.run_cli([
            "deploy", "android-device:ABC123", "--tab", "songs",
            "--dry-run", "--no-probe", "--json",
        ])
        self.assertEqual(code, 0, stdout)
        dev_launch = [
            step for step in json.loads(stdout)["steps"] if step["name"] == "launch"
        ][0]["argv"]
        self.assertNotIn("<am start>", dev_launch)
        self.assertIn("com.festivalscoretracker.android/.MainActivity", dev_launch[-1])

    def test_direct_script_invocation_without_pythonpath_imports_tools(self):
        env = {k: v for k, v in os.environ.items() if k != "PYTHONPATH"}
        with TemporaryDirectory() as folder:
            env["FST_SIM_DEVICES_FILE"] = str(Path(folder) / "missing.json")
            script = (
                "import importlib.util, json, sys; "
                "spec = importlib.util.spec_from_file_location('deploy_app', sys.argv[1]); "
                "mod = importlib.util.module_from_spec(spec); "
                "spec.loader.exec_module(mod); "
                "t = mod.resolve_target('duo', 'auto'); "
                "sel, key, path = mod._simulator_product(t, None, allow_fallback=False); "
                "print(json.dumps({'key': key, 'bundle': sel.bundle_id, 'app': path.name}))"
            )
            result = subprocess.run(
                [
                    sys.executable, "-c", script,
                    str(deploy_app.REPO_ROOT / "tools" / "deploy_app.py"),
                ],
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        parsed = json.loads(result.stdout)
        self.assertEqual(parsed["key"], "phone")
        self.assertEqual(parsed["bundle"], deploy_app.MOBILE_BUNDLE_ID)
        self.assertTrue(parsed["app"].endswith(".app"))

    def test_simulator_no_launch_installs_without_terminating(self):
        with TemporaryDirectory() as folder:
            app_dir = Path(folder) / "FestivalMobile.app"
            app_dir.mkdir()
            selected = types.SimpleNamespace(
                app_name="FestivalMobile", bundle_id=deploy_app.MOBILE_BUNDLE_ID
            )
            target = {
                "kind": "apple-sim",
                "id": "SIM-UDID-1",
                "name": "iPhone 17 Pro",
                "alias": "phone",
                "pose": None,
            }
            called_steps = []

            def fake_run_step(steps, name, argv, **_kwargs):
                called_steps.append((name, list(argv)))
                steps.append({
                    "name": name, "argv": list(argv), "locks": [],
                    "status": "ok", "seconds": 0, "stderrTail": "",
                })
                return subprocess.CompletedProcess(argv, 0, "", "")

            @contextlib.contextmanager
            def fake_lock(*_args, **_kwargs):
                yield

            base_args = {
                "app": None, "no_build": True, "no_launch": True, "dry_run": False,
                "pose": None, "hold": None, "tab": None, "route": None,
                "fixture": None, "service_url": None,
            }
            from tools import ios_sim as imported_ios_sim
            with mock.patch.object(
                deploy_app, "_simulator_product", return_value=(selected, "phone", app_dir)
            ), mock.patch.object(
                deploy_app, "_run_step", side_effect=fake_run_step
            ), mock.patch.object(
                imported_ios_sim, "sim_lock", fake_lock
            ), mock.patch.object(
                imported_ios_sim, "boot_exclusive", lambda _u: None
            ):
                steps = []
                artifact, installed, launched, _notes = deploy_app._deploy_simulator(
                    argparse.Namespace(**base_args), target, "Debug", {}, None, steps
                )
                self.assertEqual(artifact, app_dir)
                self.assertTrue(installed)
                self.assertFalse(launched)
                step_names = [name for name, _argv in called_steps]
                self.assertEqual(step_names, ["install"])
                self.assertNotIn("terminate", step_names)
                self.assertNotIn("launch", step_names)

                called_steps.clear()
                steps.clear()
                launch_args = dict(base_args, no_launch=False)
                _art, installed2, launched2, _notes2 = deploy_app._deploy_simulator(
                    argparse.Namespace(**launch_args), target, "Debug", {}, None, steps
                )
                self.assertTrue(installed2)
                self.assertTrue(launched2)
                self.assertEqual(
                    [name for name, _argv in called_steps],
                    ["install", "terminate", "launch"],
                )


if __name__ == "__main__":
    unittest.main()
