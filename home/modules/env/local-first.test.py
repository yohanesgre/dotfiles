#!/usr/bin/env python3
"""Synthetic tests for local-first-run using fake helper and child scripts.

Run:
  python3 home/modules/env/local-first.test.py
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
RESOLVER = HERE / "local-first.py"
PY = sys.executable

LOCAL_SECRET = "local-synthetic-secret-111"
ENV_SECRET = "env-synthetic-secret-222"
BWS_SECRET = "bws-synthetic-secret-333"


class LocalFirstTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp_obj = tempfile.TemporaryDirectory(prefix="local-first-test-")
        self.tmp = Path(self.tmp_obj.name)
        self.config = self.tmp / "local.toml"
        self.child_marker = self.tmp / "child.jsonl"
        self.helper_calls = self.tmp / "helper-calls.jsonl"
        self.bws_marker = self.tmp / "bws-child.jsonl"
        self.helper = self.tmp / "fake-bws-helper"
        self.child = self.tmp / "child.py"
        self._write_child()
        self._write_helper()

    def tearDown(self) -> None:
        self.tmp_obj.cleanup()

    def _write_child(self) -> None:
        self.child.write_text(
            "import json, os, sys\n"
            "marker = os.environ['TEST_MARKER']\n"
            "with open(marker, 'a', encoding='utf-8') as fh:\n"
            "    fh.write(json.dumps({"
            "'env': os.environ.get('DEMO_API_KEY'), "
            "'other': os.environ.get('DEMO_PUBLIC_URL'), "
            "'argv': sys.argv[1:]}) + '\\n')\n"
            "if os.environ.get('TEST_CHILD_FAIL') == '1':\n"
            "    print('child failed', file=sys.stderr)\n"
            "    raise SystemExit(7)\n"
            "print('child ok')\n",
            encoding="utf-8",
        )

    def _write_helper(self) -> None:
        self.helper.write_text(
            f"#!{PY}\n"
            "import json, os, pathlib, subprocess, sys\n"
            "calls = pathlib.Path(os.environ['TEST_HELPER_CALLS'])\n"
            "with calls.open('a', encoding='utf-8') as fh:\n"
            "    fh.write(json.dumps(argv := sys.argv[1:]) + '\\n')\n"
            "if os.environ.get('TEST_HELPER_FAIL') == '1':\n"
            "    print('helper failed', file=sys.stderr)\n"
            "    raise SystemExit(1)\n"
            "mode = os.environ.get('TEST_HELPER_MODE', 'run')\n"
            "if mode == 'profile-not-registered':\n"
            "    print('bws-helper: profile not registered', file=sys.stderr)\n"
            "    raise SystemExit(1)\n"
            "if mode == 'bws-child':\n"
            "    marker = pathlib.Path(os.environ['TEST_BWS_MARKER'])\n"
            "    env = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'),\n"
            "           'DEMO_API_KEY': os.environ['TEST_BWS_SECRET'],\n"
            "           'TEST_BWS_MARKER': os.environ['TEST_BWS_MARKER']}\n"
            "    res = subprocess.run([sys.executable, os.environ['TEST_BWS_CHILD']], env=env)\n"
            "    with marker.open('a', encoding='utf-8') as fh:\n"
            "        fh.write(json.dumps({"
            "'helper_argv': argv, 'child_rc': res.returncode, "
            "'secret_was_in_argv': any(os.environ['TEST_BWS_SECRET'] in a for a in argv)}) + '\\n')\n"
            "    raise SystemExit(res.returncode)\n"
            "print('unexpected fake helper mode', file=sys.stderr)\n"
            "raise SystemExit(64)\n",
            encoding="utf-8",
        )
        self.helper.chmod(0o700)

    def write_config(self, text: str) -> None:
        self.config.write_text(text, encoding="utf-8")

    def base_env(self, **extra: str) -> dict[str, str]:
        env = {
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "TEST_MARKER": str(self.child_marker),
            "TEST_HELPER_CALLS": str(self.helper_calls),
            "TEST_BWS_MARKER": str(self.bws_marker),
            "TEST_BWS_SECRET": BWS_SECRET,
            "TEST_BWS_CHILD": str(self.bws_child()),
        }
        env.update(extra)
        return env

    def bws_child(self) -> Path:
        path = self.tmp / "bws-child.py"
        path.write_text(
            f"#!{PY}\n"
            "import json, os, pathlib, sys\n"
            "marker = pathlib.Path(os.environ['TEST_BWS_MARKER'])\n"
            "with marker.open('a', encoding='utf-8') as fh:\n"
            "    fh.write(json.dumps({"
            "'env': os.environ.get('DEMO_API_KEY'), "
            "'argv': sys.argv[1:]}) + '\\n')\n"
            "print('bws child ok')\n",
            encoding="utf-8",
        )
        return path

    def run_resolver(
        self,
        *args: str,
        env: dict[str, str] | None = None,
        use_config: bool = True,
    ) -> subprocess.CompletedProcess:
        config_args = ["--config", str(self.config)] if use_config else []
        argv = [
            PY,
            str(RESOLVER),
            *config_args,
            *args,
            "--helper",
            str(self.helper),
            "--",
            PY,
            str(self.child),
            "fixed-arg",
        ]
        return subprocess.run(argv, env=self.base_env(**(env or {})), capture_output=True, text=True, timeout=15)

    def child_records(self) -> list[dict]:
        if not self.child_marker.exists():
            return []
        return [json.loads(line) for line in self.child_marker.read_text().splitlines() if line]

    def helper_calls_list(self) -> list[list[str]]:
        if not self.helper_calls.exists():
            return []
        return [json.loads(line) for line in self.helper_calls.read_text().splitlines() if line]

    def bws_records(self) -> list[dict]:
        if not self.bws_marker.exists():
            return []
        return [json.loads(line) for line in self.bws_marker.read_text().splitlines() if line]

    def assert_no_secret(self, completed: subprocess.CompletedProcess, *values: str) -> None:
        blob = completed.stdout + completed.stderr
        for value in values:
            self.assertNotIn(value, blob)
            self.assertNotIn(value, " ".join(completed.args))

    # ------------------------------------------------------------------ tests

    def test_local_secret_wins_and_warns_without_helper(self) -> None:
        self.write_config(f"[demo]\napi_key = \"{LOCAL_SECRET}\"\npublic_url = \"http://demo.invalid\"\n")
        result = self.run_resolver(
            "--profile",
            "demo-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            "--non-secret",
            "DEMO_PUBLIC_URL@demo.public_url",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        records = self.child_records()
        self.assertEqual(len(records), 1)
        self.assertEqual(records[0]["env"], LOCAL_SECRET)
        self.assertEqual(records[0]["other"], "http://demo.invalid")
        self.assertEqual(records[0]["argv"], ["fixed-arg"])
        self.assertEqual(self.helper_calls_list(), [])
        self.assertIn("legacy local secret DEMO_API_KEY", result.stderr)
        self.assertIn("Bitwarden Secrets Manager not called", result.stderr)
        self.assert_no_secret(result, LOCAL_SECRET)

    def test_local_secret_failure_does_not_fall_back_to_bws(self) -> None:
        self.write_config(f"[demo]\napi_key = \"{LOCAL_SECRET}\"\n")
        result = self.run_resolver(
            "--profile",
            "demo-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            env={"TEST_CHILD_FAIL": "1", "TEST_HELPER_MODE": "bws-child"},
        )
        self.assertEqual(result.returncode, 7)
        self.assertEqual(self.helper_calls_list(), [])
        self.assertEqual(self.bws_records(), [])
        self.assertIn("child failed", result.stderr)
        self.assertIn("legacy local secret DEMO_API_KEY", result.stderr)
        self.assert_no_secret(result, LOCAL_SECRET, BWS_SECRET)

    def test_env_secret_wins_over_toml(self) -> None:
        self.write_config(f"[demo]\napi_key = \"{LOCAL_SECRET}\"\n")
        result = self.run_resolver(
            "--profile", "demo-profile", "--secret", "DEMO_API_KEY@demo.api_key", env={"DEMO_API_KEY": ENV_SECRET}
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.child_records()[0]["env"], ENV_SECRET)
        self.assertEqual(self.helper_calls_list(), [])
        self.assertIn("DEMO_API_KEY", result.stderr)
        self.assert_no_secret(result, ENV_SECRET, LOCAL_SECRET)

    def test_empty_local_uses_bws_helper(self) -> None:
        self.write_config("[demo]\napi_key = \"\"\n")
        result = self.run_resolver(
            "--profile",
            "demo-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            env={"TEST_HELPER_MODE": "bws-child"},
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.helper_calls_list()
        self.assertEqual(calls, [["run", "demo-profile"]])
        self.assertEqual(self.child_records(), [])
        records = [record for record in self.bws_records() if "env" in record]
        self.assertEqual(len(records), 1)
        self.assertEqual(records[0]["env"], BWS_SECRET)
        helper_results = [record for record in self.bws_records() if "helper_argv" in record]
        self.assertEqual(len(helper_results), 1)
        self.assertFalse(helper_results[0]["secret_was_in_argv"])
        self.assert_not_in_output(result, BWS_SECRET)

    def assert_not_in_output(self, completed: subprocess.CompletedProcess, value: str) -> None:
        self.assertNotIn(value, completed.stdout)
        self.assertNotIn(value, completed.stderr)

    def test_bws_failure_fails_closed_without_child(self) -> None:
        self.write_config("[demo]\napi_key = \"\"\n")
        result = self.run_resolver(
            "--profile",
            "demo-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            env={"TEST_HELPER_FAIL": "1"},
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.child_records(), [])
        self.assertEqual(len(self.helper_calls_list()), 1)
        self.assertEqual(self.helper_calls_list()[0], ["run", "demo-profile"])
        self.assertIn("helper failed", result.stderr)
        self.assert_no_secret(result, BWS_SECRET, LOCAL_SECRET)

    def test_unknown_profile_rejected_by_helper_fails_closed(self) -> None:
        self.write_config("[demo]\napi_key = \"\"\n")
        result = self.run_resolver(
            "--profile",
            "new-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            env={"TEST_HELPER_MODE": "profile-not-registered"},
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.child_records(), [])
        self.assertIn("profile not registered", result.stderr)

    def test_missing_profile_fails_closed(self) -> None:
        self.write_config("[demo]\napi_key = \"\"\n")
        result = self.run_resolver("--secret", "DEMO_API_KEY@demo.api_key")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.child_records(), [])
        self.assertEqual(self.helper_calls_list(), [])
        self.assertIn("DEMO_API_KEY", result.stderr)
        self.assert_no_secret(result, BWS_SECRET, LOCAL_SECRET)

    def test_mixed_local_and_missing_fails_closed(self) -> None:
        self.write_config(f"[demo]\napi_key = \"{LOCAL_SECRET}\"\nother = \"\"\n")
        result = self.run_resolver(
            "--profile",
            "demo-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            "--secret",
            "OTHER_SECRET@demo.other",
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.child_records(), [])
        self.assertEqual(self.helper_calls_list(), [])
        self.assertIn("mixed local and missing", result.stderr)
        self.assertIn("DEMO_API_KEY", result.stderr)
        self.assertIn("OTHER_SECRET", result.stderr)
        self.assert_no_secret(result, LOCAL_SECRET, BWS_SECRET)

    def test_non_secret_missing_fails_closed(self) -> None:
        self.write_config(f"[demo]\napi_key = \"{LOCAL_SECRET}\"\n")
        result = self.run_resolver(
            "--profile",
            "demo-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            "--non-secret",
            "DEMO_PUBLIC_URL@demo.public_url",
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.child_records(), [])
        self.assertIn("DEMO_PUBLIC_URL", result.stderr)
        self.assert_no_secret(result, LOCAL_SECRET)

    def test_bws_with_non_secret_fails_closed(self) -> None:
        self.write_config("[demo]\napi_key = \"\"\npublic_url = \"http://demo.invalid\"\n")
        result = self.run_resolver(
            "--profile",
            "demo-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            "--non-secret",
            "DEMO_PUBLIC_URL@demo.public_url",
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.child_records(), [])
        self.assertEqual(self.helper_calls_list(), [])
        self.assertIn("non-secret", result.stderr)
        self.assert_not_in_output(result, BWS_SECRET)

    def test_unsafe_names_and_profile_rejected(self) -> None:
        self.write_config(f"[demo]\napi_key = \"{LOCAL_SECRET}\"\n")
        invalid_profiles = ["Demo", "../bad", "a/b", "-leading"]
        for profile in invalid_profiles:
            with self.subTest(profile=profile):
                result = self.run_resolver(f"--profile={profile}", "--secret", "DEMO_API_KEY@demo.api_key")
                self.assertEqual(result.returncode, 2)
                self.assertEqual(self.child_records(), [])
                self.assertEqual(self.helper_calls_list(), [])
                self.assertIn("invalid profile name", result.stderr)

        invalid_secrets = [
            "PATH@demo.api_key",
            "LD_PRELOAD@demo.api_key",
            "BWS_ACCESS_TOKEN@demo.api_key",
            "lower@demo.api_key",
            "DEMO_API_KEY@../x",
            "DEMO_API_KEY@demo..api_key",
        ]
        for spec in invalid_secrets:
            with self.subTest(secret=spec):
                result = self.run_resolver("--profile", "demo-profile", "--secret", spec)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(self.child_records(), [])
                self.assertEqual(self.helper_calls_list(), [])
                self.assert_no_secret(result, LOCAL_SECRET)

    def test_invalid_config_fails_closed_without_value(self) -> None:
        self.write_config(f"[demo\napi_key = \"{LOCAL_SECRET}\"\n")
        result = self.run_resolver("--profile", "demo-profile", "--secret", "DEMO_API_KEY@demo.api_key")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.child_records(), [])
        self.assertEqual(self.helper_calls_list(), [])
        self.assertIn("cannot read or parse local config", result.stderr)
        self.assert_no_secret(result, LOCAL_SECRET)

    def test_env_only_local_secret_without_config(self) -> None:
        result = self.run_resolver(
            "--profile",
            "demo-profile",
            "--secret",
            "DEMO_API_KEY@demo.api_key",
            env={"DEMO_API_KEY": ENV_SECRET},
            use_config=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.child_records()[0]["env"], ENV_SECRET)
        self.assertEqual(self.helper_calls_list(), [])
        self.assert_no_secret(result, ENV_SECRET)


if __name__ == "__main__":
    unittest.main(verbosity=2)
