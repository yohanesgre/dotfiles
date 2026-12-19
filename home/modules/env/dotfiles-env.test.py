#!/usr/bin/env python3
"""Synthetic tests for the dotfiles-env renderer/installer/importer.

Run:
  python3 home/modules/env/dotfiles-env.test.py
"""

from __future__ import annotations

import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPT = HERE / "dotfiles-env.py"
LOCAL_FIRST = HERE / "local-first.py"
PY = sys.executable

TYPESAFE_LOCAL = "apikey_local_synthetic_typesafe_111"
DEEPSEEK_LOCAL = "sk-local-synthetic-deepseek-222"
OPENCODE_LOCAL = "oc_local_synthetic_opencode-333"
TYPESAFE_BWS = "apikey_bws_synthetic_typesafe_444"
DEEPSEEK_BWS = "sk-bws-synthetic-deepseek-555"
OPENCODE_BWS = "oc_bws_synthetic_opencode-666"
OLD_TYPESAFE = "apikey_old_good_synthetic_777"
OLD_DEEPSEEK = "sk-old-good-synthetic-888"
OLD_OPENCODE = "oc-old-good-synthetic-999"
ALL_LOCAL = (TYPESAFE_LOCAL, DEEPSEEK_LOCAL, OPENCODE_LOCAL)
ALL_BWS = (TYPESAFE_BWS, DEEPSEEK_BWS, OPENCODE_BWS)
ALL_SECRETS = ALL_LOCAL + ALL_BWS + (OLD_TYPESAFE, OLD_DEEPSEEK, OLD_OPENCODE)
SECRET_SPECS = (
    "TYPESAFE_API_KEY@typesafe.api_key@TYPESAFE_API_KEY",
    "DEEPSEEK_API_KEY@deepseek.api_key@DEEPSEEK_API_KEY",
    "OPENCODE_API_KEY@opencode.api_key@OPENCODE_API_KEY",
)


class DotfilesEnvTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp_obj = tempfile.TemporaryDirectory(prefix="dotfiles-env-test-")
        self.tmp = Path(self.tmp_obj.name)
        self.config = self.tmp / "local.toml"
        self.rendered = self.tmp / "rendered.env"
        self.key_file = self.tmp / "config" / "typesafe" / "key"
        self.env_file = self.tmp / "config" / "environment.d" / "90-dotfiles-env.conf"
        self.helper_calls = self.tmp / "helper-calls.jsonl"
        self.systemctl_calls = self.tmp / "systemctl-calls.jsonl"
        self.helper = self.tmp / "fake-bws-helper"
        self.systemctl = self.tmp / "fake-systemctl"
        self.spool_dir = self.tmp / "spool"
        self.spool_dir.mkdir(mode=0o700)
        self.spool = self.spool_dir / "dotfiles.env"
        self._write_helper()
        self._write_systemctl()

    def tearDown(self) -> None:
        self.tmp_obj.cleanup()

    def base_env(self, **extra: str) -> dict[str, str]:
        env = {
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "TEST_HELPER_CALLS": str(self.helper_calls),
            "TEST_RENDER": str(SCRIPT),
            "TEST_SPOOL": str(self.spool),
            "TEST_BWS_TYPESAFE": TYPESAFE_BWS,
            "TEST_BWS_DEEPSEEK": DEEPSEEK_BWS,
            "TEST_BWS_OPENCODE": OPENCODE_BWS,
        }
        env.update(extra)
        return env

    def _write_helper(self) -> None:
        self.helper.write_text(
            f"#!{PY}\n"
            "import json, os, pathlib, subprocess, sys\n"
            "calls = pathlib.Path(os.environ['TEST_HELPER_CALLS'])\n"
            "with calls.open('a', encoding='utf-8') as fh:\n"
            "    fh.write(json.dumps(sys.argv[1:]) + '\\n')\n"
            "mode = os.environ.get('TEST_HELPER_MODE', 'render')\n"
            "if mode == 'fail':\n"
            "    print('helper failed', file=sys.stderr)\n"
            "    raise SystemExit(1)\n"
            "if mode == 'not-registered':\n"
            "    print('bws-helper: profile not registered', file=sys.stderr)\n"
            "    raise SystemExit(1)\n"
            "if mode == 'partial':\n"
            "    env = {\n"
            "        'PATH': os.environ.get('PATH', '/usr/bin:/bin'),\n"
            "        'TYPESAFE_API_KEY': os.environ['TEST_BWS_TYPESAFE'],\n"
            "        'DEEPSEEK_API_KEY': os.environ['TEST_BWS_DEEPSEEK'],\n"
            "    }\n"
            "elif mode == 'render':\n"
            "    env = {\n"
            "        'PATH': os.environ.get('PATH', '/usr/bin:/bin'),\n"
            "        'TYPESAFE_API_KEY': os.environ['TEST_BWS_TYPESAFE'],\n"
            "        'DEEPSEEK_API_KEY': os.environ['TEST_BWS_DEEPSEEK'],\n"
            "        'OPENCODE_API_KEY': os.environ['TEST_BWS_OPENCODE'],\n"
            "    }\n"
            "else:\n"
            "    print('unexpected helper mode', file=sys.stderr)\n"
            "    raise SystemExit(64)\n"
            "argv = [sys.executable, os.environ['TEST_RENDER'], 'render', '--group-readable', os.environ['TEST_SPOOL']]\n"
            "res = subprocess.run(argv, env=env)\n"
            "raise SystemExit(res.returncode)\n",
            encoding="utf-8",
        )
        self.helper.chmod(0o700)

    def _write_systemctl(self) -> None:
        self.systemctl.write_text(
            f"#!{PY}\n"
            "import json, os, pathlib, sys\n"
            "marker = pathlib.Path(os.environ['TEST_SYSTEMCTL_CALLS'])\n"
            "keys = sys.argv[1:]\n"
            "env_dump = {}\n"
            "for key in sys.argv[3:]:\n"
            "    env_dump[key] = os.environ.get(key)\n"
            "with marker.open('a', encoding='utf-8') as fh:\n"
            "    fh.write(json.dumps({'argv': keys, 'env': env_dump}) + '\\n')\n"
            "if os.environ.get('TEST_SYSTEMCTL_FAIL'):\n"
            "    print(os.environ.get('TEST_SYSTEMCTL_LEAK', 'synthetic-error'), file=sys.stderr)\n"
            "    raise SystemExit(3)\n",
            encoding="utf-8",
        )
        # Marker path comes through the environment so fake systemctl never
        # needs the real secret values in its argv.
        self.systemctl.write_text(
            self.systemctl.read_text(encoding="utf-8").replace(
                "os.environ['TEST_SYSTEMCTL_CALLS']",
                "os.environ.get('TEST_SYSTEMCTL_CALLS', '')",
            ),
            encoding="utf-8",
        )
        self.systemctl.chmod(0o700)

    def write_config(self, text: str) -> None:
        self.config.write_text(text, encoding="utf-8")

    def assert_no_secret(self, result: subprocess.CompletedProcess, *values: str) -> None:
        blob = result.stdout + result.stderr
        joined = " ".join(str(arg) for arg in result.args)
        for value in values:
            if not value:
                continue
            self.assertNotIn(value, blob)
            self.assertNotIn(value, joined)

    def assert_no_temp_files(self, *directories: Path) -> None:
        for directory in directories:
            if not directory.exists():
                continue
            leftovers = [p.name for p in directory.iterdir() if p.name.startswith(".dotfiles-env.")]
            self.assertEqual(leftovers, [], f"temporary files left in {directory}: {leftovers}")

    def run_script(self, *args: str, env: dict[str, str] | None = None):
        child_env = self.base_env(**(env or {}))
        return subprocess.run(
            [PY, str(SCRIPT), *args],
            env=child_env,
            capture_output=True,
            text=True,
            timeout=15,
        )

    def run_render(self, *extra: str, env: dict[str, str] | None = None):
        return self.run_script("render", *extra, str(self.rendered), env=env)

    def run_install(self, rendered: Path | None = None, *, config: Path | None = None):
        args = ["install"]
        if config is not None:
            args += ["--config", str(config)]
        args += [str(rendered or self.rendered), str(self.key_file), str(self.env_file)]
        return self.run_script(*args)

    def run_flow(self, helper_mode: str, *, config_text: str, extra_env: dict[str, str] | None = None):
        """Mirror activation: local-first-run -> renderer -> installer."""
        self.write_config(config_text)
        self.rendered.write_text("", encoding="utf-8")
        self.rendered.chmod(0o600)
        if self.spool.exists():
            self.spool.unlink()
        env = self.base_env(TEST_HELPER_MODE=helper_mode, **(extra_env or {}))
        argv = [
            PY,
            str(LOCAL_FIRST),
            "--profile",
            "dotfiles-env",
            "--config",
            str(self.config),
        ]
        for spec in SECRET_SPECS:
            argv += ["--secret", spec]
        argv += [
            "--helper",
            str(self.helper),
            "--",
            PY,
            str(SCRIPT),
            "render",
            str(self.rendered),
        ]
        result = subprocess.run(argv, env=env, capture_output=True, text=True, timeout=15)
        if result.returncode != 0:
            return result, None
        if self.rendered.stat().st_size == 0:
            if self.spool.exists() and self.spool.stat().st_size > 0:
                data = self.spool.read_bytes()
                self.spool.unlink()
                self.rendered.write_bytes(data)
                self.rendered.chmod(0o600)
            else:
                self.fail("resolver succeeded but produced no rendered/spool file")
        install = self.run_install(config=self.config)
        if install.returncode != 0:
            return result, install
        return result, install

    def helper_call_list(self) -> list[list[str]]:
        if not self.helper_calls.exists():
            return []
        return [json.loads(line) for line in self.helper_calls.read_text().splitlines() if line]

    def systemctl_call_list(self) -> list[dict]:
        if not self.systemctl_calls.exists():
            return []
        return [json.loads(line) for line in self.systemctl_calls.read_text().splitlines() if line]

    def prepopulate_good_outputs(self) -> tuple[bytes, bytes]:
        key_bytes = f"{OLD_TYPESAFE}\n".encode()
        env_bytes = (
            f'TYPESAFE_API_KEY="{OLD_TYPESAFE}"\n'
            f'DEEPSEEK_API_KEY="{OLD_DEEPSEEK}"\n'
            f'OPENCODE_API_KEY="{OLD_OPENCODE}"\n'
            'KEEP_ME="yes"\n'
        ).encode()
        self.key_file.parent.mkdir(parents=True, exist_ok=True)
        self.env_file.parent.mkdir(parents=True, exist_ok=True)
        self.key_file.write_bytes(key_bytes)
        self.env_file.write_bytes(env_bytes)
        self.key_file.chmod(0o600)
        self.env_file.chmod(0o600)
        return key_bytes, env_bytes

    # ------------------------------------------------------------------ render

    def test_render_writes_all_keys_and_0600(self) -> None:
        result = self.run_render(
            env={
                "TYPESAFE_API_KEY": TYPESAFE_LOCAL,
                "DEEPSEEK_API_KEY": DEEPSEEK_LOCAL,
                "OPENCODE_API_KEY": OPENCODE_LOCAL,
            }
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.rendered.read_text(encoding="utf-8").splitlines(),
            [
                f"TYPESAFE_API_KEY={TYPESAFE_LOCAL}",
                f"DEEPSEEK_API_KEY={DEEPSEEK_LOCAL}",
                f"OPENCODE_API_KEY={OPENCODE_LOCAL}",
            ],
        )
        self.assertEqual(stat.S_IMODE(self.rendered.stat().st_mode), 0o600)
        self.assertEqual(result.stdout, "")
        self.assertEqual(result.stderr, "")
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assert_no_temp_files(self.tmp)

    def test_render_group_readable_spool_mode_0640(self) -> None:
        result = self.run_render(
            "--group-readable",
            env={
                "TYPESAFE_API_KEY": TYPESAFE_BWS,
                "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                "OPENCODE_API_KEY": OPENCODE_BWS,
            },
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(stat.S_IMODE(self.rendered.stat().st_mode), 0o640)
        self.assert_no_secret(result, *ALL_SECRETS)

    def test_render_missing_or_invalid_secret_leaves_existing_output_untouched(self) -> None:
        self.prepopulate_good_outputs()
        self.rendered.write_text("KEEP=1\n", encoding="utf-8")
        self.rendered.chmod(0o600)
        for value in ("", "   ", "abc\nDEF=1", "abc\r"):
            with self.subTest(value=repr(value)):
                env = {
                    "TYPESAFE_API_KEY": TYPESAFE_BWS,
                    "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                    "OPENCODE_API_KEY": OPENCODE_BWS,
                }
                env["OPENCODE_API_KEY"] = value
                result = self.run_render(env=env)
                self.assertEqual(result.returncode, 2)
                self.assertIn("OPENCODE_API_KEY", result.stderr)
                self.assertEqual(self.rendered.read_text(encoding="utf-8"), "KEEP=1\n")
                self.assert_no_secret(result, *ALL_SECRETS, value)
        for missing in (
            "TYPESAFE_API_KEY",
            "DEEPSEEK_API_KEY",
            "OPENCODE_API_KEY",
        ):
            with self.subTest(missing=missing):
                env = {
                    "TYPESAFE_API_KEY": TYPESAFE_BWS,
                    "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                    "OPENCODE_API_KEY": OPENCODE_BWS,
                }
                del env[missing]
                result = self.run_render(env=env)
                self.assertEqual(result.returncode, 2)
                self.assertIn(f"{missing} is not set", result.stderr)
                self.assertEqual(self.rendered.read_text(encoding="utf-8"), "KEEP=1\n")
                self.assert_no_secret(result, *ALL_SECRETS)
        self.assert_no_temp_files(self.tmp)

    # ----------------------------------------------------------------- install

    def test_all_local_wins_without_helper_and_keeps_other_vars_and_quoting(self) -> None:
        config_text = (
            "FLAT_BOOL = true\n"
            "FLAT_NUM = 42\n"
            'QUOTED = "a \\"quote\\" and \\\\ slash"\n'
            "[deepseek]\n"
            f'api_key = "{DEEPSEEK_LOCAL}"\n'
            "[extra]\n"
            'public_url = "http://synthetic.invalid"\n'
            'token = "other-local-synthetic-token"\n'
            "[opencode]\n"
            f'api_key = "{OPENCODE_LOCAL}"\n'
            "[typesafe]\n"
            f'api_key = "{TYPESAFE_LOCAL}"\n'
        )
        result, install = self.run_flow("render", config_text=config_text)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIsNotNone(install)
        self.assertEqual(install.returncode, 0, install.stderr)
        self.assertEqual(self.helper_call_list(), [])
        self.assertIn("legacy local secret TYPESAFE_API_KEY", result.stderr)
        self.assertIn("legacy local secret DEEPSEEK_API_KEY", result.stderr)
        self.assertIn("legacy local secret OPENCODE_API_KEY", result.stderr)
        self.assertIn("legacy local secret EXTRA_TOKEN", install.stderr)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assert_no_secret(install, *ALL_SECRETS)

        self.assertEqual(self.key_file.read_text(encoding="utf-8"), f"{TYPESAFE_LOCAL}\n")
        self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.env_file.stat().st_mode), 0o600)
        lines = self.env_file.read_text(encoding="utf-8").splitlines()
        self.assertEqual(
            lines,
            [
                'FLAT_BOOL="true"',
                'FLAT_NUM="42"',
                'QUOTED="a \\"quote\\" and \\\\ slash"',
                f'DEEPSEEK_API_KEY="{DEEPSEEK_LOCAL}"',
                'EXTRA_PUBLIC_URL="http://synthetic.invalid"',
                'EXTRA_TOKEN="other-local-synthetic-token"',
                f'OPENCODE_API_KEY="{OPENCODE_LOCAL}"',
                f'TYPESAFE_API_KEY="{TYPESAFE_LOCAL}"',
            ],
        )
        self.assert_no_temp_files(self.key_file.parent, self.env_file.parent)

    def test_all_bws_updates_empty_local_keys_and_preserves_other_vars(self) -> None:
        config_text = (
            "[deepseek]\n"
            'api_key = ""\n'
            "[extra]\n"
            'public_url = "http://synthetic.invalid"\n'
            "[opencode]\n"
            'api_key = ""\n'
            "[typesafe]\n"
            'api_key = ""\n'
        )
        result, install = self.run_flow("render", config_text=config_text)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIsNotNone(install)
        self.assertEqual(install.returncode, 0, install.stderr)
        self.assertEqual(self.helper_call_list(), [["run", "dotfiles-env"]])
        for call in self.helper_call_list():
            for value in ALL_SECRETS:
                self.assertNotIn(value, " ".join(call))
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assert_no_secret(install, *ALL_SECRETS)
        self.assertEqual(self.key_file.read_text(encoding="utf-8"), f"{TYPESAFE_BWS}\n")
        self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.env_file.stat().st_mode), 0o600)
        self.assertEqual(
            self.env_file.read_text(encoding="utf-8").splitlines(),
            [
                f'DEEPSEEK_API_KEY="{DEEPSEEK_BWS}"',
                'EXTRA_PUBLIC_URL="http://synthetic.invalid"',
                f'OPENCODE_API_KEY="{OPENCODE_BWS}"',
                f'TYPESAFE_API_KEY="{TYPESAFE_BWS}"',
            ],
        )
        self.assert_no_temp_files(self.key_file.parent, self.env_file.parent)

    def test_mixed_local_and_empty_fails_closed_without_helper(self) -> None:
        self.prepopulate_good_outputs()
        old_key, old_env = self.key_file.read_bytes(), self.env_file.read_bytes()
        config_text = (
            "[deepseek]\n"
            f'api_key = "{DEEPSEEK_LOCAL}"\n'
            "[opencode]\n"
            'api_key = ""\n'
            "[typesafe]\n"
            'api_key = ""\n'
        )
        result, install = self.run_flow("render", config_text=config_text)
        self.assertNotEqual(result.returncode, 0)
        self.assertIsNone(install)
        self.assertEqual(self.helper_call_list(), [])
        self.assertIn("mixed local and missing", result.stderr)
        self.assertIn("DEEPSEEK_API_KEY", result.stderr)
        self.assertIn("OPENCODE_API_KEY", result.stderr)
        self.assertIn("TYPESAFE_API_KEY", result.stderr)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assertEqual(self.key_file.read_bytes(), old_key)
        self.assertEqual(self.env_file.read_bytes(), old_env)
        self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.env_file.stat().st_mode), 0o600)

    def test_helper_failure_fails_closed_and_preserves_good_files(self) -> None:
        old_key, old_env = self.prepopulate_good_outputs()
        config_text = "[typesafe]\napi_key = \"\"\n[deepseek]\napi_key = \"\"\n[opencode]\napi_key = \"\"\n"
        for mode in ("fail", "not-registered"):
            with self.subTest(mode=mode):
                result, install = self.run_flow(mode, config_text=config_text)
                self.assertNotEqual(result.returncode, 0)
                self.assertIsNone(install)
                self.assertEqual(self.helper_call_list(), [["run", "dotfiles-env"]])
                self.helper_calls.unlink()
                self.assert_no_secret(result, *ALL_SECRETS)
                self.assertEqual(self.key_file.read_bytes(), old_key)
                self.assertEqual(self.env_file.read_bytes(), old_env)
                self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
                self.assertEqual(stat.S_IMODE(self.env_file.stat().st_mode), 0o600)

    def test_missing_secret_from_helper_fails_closed_and_preserves_good_files(self) -> None:
        old_key, old_env = self.prepopulate_good_outputs()
        config_text = "[typesafe]\napi_key = \"\"\n[deepseek]\napi_key = \"\"\n[opencode]\napi_key = \"\"\n"
        result, install = self.run_flow("partial", config_text=config_text)
        self.assertNotEqual(result.returncode, 0)
        self.assertIsNone(install)
        self.assertIn("OPENCODE_API_KEY is not set", result.stderr)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assertEqual(self.key_file.read_bytes(), old_key)
        self.assertEqual(self.env_file.read_bytes(), old_env)
        self.assertFalse(self.spool.exists())
        self.assert_no_temp_files(self.tmp, self.key_file.parent, self.env_file.parent)

    def test_missing_helper_fails_closed_and_preserves_good_files(self) -> None:
        old_key, old_env = self.prepopulate_good_outputs()
        self.write_config(
            "[typesafe]\napi_key = \"\"\n[deepseek]\napi_key = \"\"\n[opencode]\napi_key = \"\"\n"
        )
        self.rendered.write_text("", encoding="utf-8")
        argv = [PY, str(LOCAL_FIRST), "--profile", "dotfiles-env", "--config", str(self.config)]
        for spec in SECRET_SPECS:
            argv += ["--secret", spec]
        argv += [
            "--helper",
            str(self.tmp / "missing-helper"),
            "--",
            PY,
            str(SCRIPT),
            "render",
            str(self.rendered),
        ]
        result = subprocess.run(
            argv,
            env=self.base_env(),
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("helper unavailable", result.stderr)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assertEqual(self.key_file.read_bytes(), old_key)
        self.assertEqual(self.env_file.read_bytes(), old_env)

    def test_old_persist_behavior_does_not_clobber_with_empty_strings(self) -> None:
        config_text = (
            "[typesafe]\napi_key = \"\"\n"
            "[deepseek]\napi_key = \"\"\n"
            "[opencode]\napi_key = \"\"\n"
            "[extra]\npublic_url = \"http://synthetic.invalid\"\n"
        )
        self.write_config(config_text)
        render = self.run_render(
            env={
                "TYPESAFE_API_KEY": TYPESAFE_BWS,
                "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                "OPENCODE_API_KEY": OPENCODE_BWS,
            }
        )
        self.assertEqual(render.returncode, 0, render.stderr)
        install = self.run_install(config=self.config)
        self.assertEqual(install.returncode, 0, install.stderr)
        conf = self.env_file.read_text(encoding="utf-8")
        self.assertNotIn('TYPESAFE_API_KEY=""', conf)
        self.assertNotIn('DEEPSEEK_API_KEY=""', conf)
        self.assertNotIn('OPENCODE_API_KEY=""', conf)
        self.assertIn(f'TYPESAFE_API_KEY="{TYPESAFE_BWS}"', conf)
        self.assertIn(f'DEEPSEEK_API_KEY="{DEEPSEEK_BWS}"', conf)
        self.assertIn(f'OPENCODE_API_KEY="{OPENCODE_BWS}"', conf)
        self.assertIn('EXTRA_PUBLIC_URL="http://synthetic.invalid"', conf)
        self.assertEqual(self.key_file.read_text(encoding="utf-8"), f"{TYPESAFE_BWS}\n")

    def test_install_rejects_invalid_rendered_and_unreadable_config_atomically(self) -> None:
        old_key, old_env = self.prepopulate_good_outputs()
        self.rendered.write_text(f"TYPESAFE_API_KEY={TYPESAFE_BWS}\n", encoding="utf-8")
        result = self.run_install()
        self.assertEqual(result.returncode, 1)
        self.assertIn("invalid or incomplete", result.stderr)
        self.assertEqual(self.key_file.read_bytes(), old_key)
        self.assertEqual(self.env_file.read_bytes(), old_env)
        self.assert_no_secret(result, *ALL_SECRETS)

        self.write_config("[broken\n")
        self.assertEqual(
            self.run_render(
                env={
                    "TYPESAFE_API_KEY": TYPESAFE_BWS,
                    "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                    "OPENCODE_API_KEY": OPENCODE_BWS,
                }
            ).returncode,
            0,
        )
        result = self.run_install(config=self.config)
        self.assertEqual(result.returncode, 1)
        self.assertIn("cannot read or parse local config", result.stderr)
        self.assertEqual(self.key_file.read_bytes(), old_key)
        self.assertEqual(self.env_file.read_bytes(), old_env)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assert_no_temp_files(self.key_file.parent, self.env_file.parent)

    @unittest.skipIf(os.geteuid() == 0, "root bypasses directory write permissions")
    def test_install_staging_failure_leaves_existing_files_untouched(self) -> None:
        old_key, old_env = self.prepopulate_good_outputs()
        self.write_config("[deepseek]\napi_key = \"\"\n")
        self.assertEqual(
            self.run_render(
                env={
                    "TYPESAFE_API_KEY": TYPESAFE_BWS,
                    "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                    "OPENCODE_API_KEY": OPENCODE_BWS,
                }
            ).returncode,
            0,
        )
        # Preflight passes, the key temp is staged, then staging the environment
        # conf fails because its directory is not writable: the key target must
        # stay untouched and no temp file may remain.
        parent = self.env_file.parent
        parent.chmod(0o500)
        try:
            result = self.run_script(
                "install",
                "--config",
                str(self.config),
                str(self.rendered),
                str(self.key_file),
                str(self.env_file),
            )
        finally:
            parent.chmod(0o700)
        self.assertEqual(result.returncode, 1)
        self.assertIn("cannot install env files", result.stderr)
        self.assertEqual(self.key_file.read_bytes(), old_key)
        self.assertEqual(self.env_file.read_bytes(), old_env)
        self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assert_no_temp_files(self.key_file.parent, self.env_file.parent, self.tmp)

    def test_install_rejects_directory_target_before_touching_other_file(self) -> None:
        old_key, _old_env = self.prepopulate_good_outputs()
        self.write_config("[extra]\npublic_url = \"http://synthetic.invalid\"\n")
        self.assertEqual(
            self.run_render(
                env={
                    "TYPESAFE_API_KEY": TYPESAFE_BWS,
                    "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                    "OPENCODE_API_KEY": OPENCODE_BWS,
                }
            ).returncode,
            0,
        )
        # Point ENV_CONF at a directory: both targets must stay untouched.
        bad_env = self.tmp / "dir-target"
        bad_env.mkdir()
        result = self.run_script(
            "install",
            "--config",
            str(self.config),
            str(self.rendered),
            str(self.key_file),
            str(bad_env),
        )
        self.assertEqual(result.returncode, 1)
        self.assertIn("target is a directory", result.stderr)
        self.assertEqual(self.key_file.read_bytes(), old_key)
        self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assert_no_temp_files(self.key_file.parent, self.env_file.parent, self.tmp)

    def test_install_rejects_non_directory_parent_before_touching_other_file(self) -> None:
        old_key, _old_env = self.prepopulate_good_outputs()
        self.write_config("[extra]\npublic_url = \"http://synthetic.invalid\"\n")
        self.assertEqual(
            self.run_render(
                env={
                    "TYPESAFE_API_KEY": TYPESAFE_BWS,
                    "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                    "OPENCODE_API_KEY": OPENCODE_BWS,
                }
            ).returncode,
            0,
        )
        bad_parent = self.tmp / "not-a-directory"
        bad_parent.write_text("x", encoding="utf-8")
        bad_env = bad_parent / "90-dotfiles-env.conf"
        result = self.run_script(
            "install",
            "--config",
            str(self.config),
            str(self.rendered),
            str(self.key_file),
            str(bad_env),
        )
        self.assertEqual(result.returncode, 1)
        self.assertIn("cannot inspect env files", result.stderr)
        self.assertEqual(self.key_file.read_bytes(), old_key)
        self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assert_no_temp_files(self.key_file.parent, self.env_file.parent, self.tmp)

    def test_install_repairs_widened_mode_and_is_idempotent(self) -> None:
        self.write_config("[extra]\npublic_url = \"http://synthetic.invalid\"\n")
        render_env = {
            "TYPESAFE_API_KEY": TYPESAFE_BWS,
            "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
            "OPENCODE_API_KEY": OPENCODE_BWS,
        }
        self.assertEqual(self.run_render(env=render_env).returncode, 0)
        first = self.run_install(config=self.config)
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertIn("wrote jev key file", first.stdout)
        self.assertIn("wrote environment.d/90-dotfiles-env.conf", first.stdout)
        self.key_file.chmod(0o644)
        self.env_file.chmod(0o640)
        second = self.run_install(config=self.config)
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual(stat.S_IMODE(self.key_file.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.env_file.stat().st_mode), 0o600)
        third = self.run_install(config=self.config)
        self.assertEqual(third.returncode, 0, third.stderr)
        self.assertEqual(third.stdout, "")
        self.assert_no_temp_files(self.key_file.parent, self.env_file.parent)

    # ------------------------------------------------------------------ import

    def test_import_passes_names_only_and_all_resolved_values_via_env(self) -> None:
        config_text = (
            "[extra]\n"
            'public_url = "http://synthetic.invalid"\n'
            "[deepseek]\n"
            'api_key = ""\n'
            "[typesafe]\n"
            'api_key = ""\n'
        )
        self.write_config(config_text)
        render = self.run_render(
            env={
                "TYPESAFE_API_KEY": TYPESAFE_BWS,
                "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                "OPENCODE_API_KEY": OPENCODE_BWS,
            }
        )
        self.assertEqual(render.returncode, 0, render.stderr)
        result = self.run_script(
            "import",
            "--systemctl",
            str(self.systemctl),
            "--config",
            str(self.config),
            str(self.rendered),
            env={"TEST_SYSTEMCTL_CALLS": str(self.systemctl_calls)},
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertEqual(result.stderr, "")
        self.assert_no_secret(result, *ALL_SECRETS)
        calls = self.systemctl_call_list()
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0]["argv"][:3], ["--user", "import-environment", "EXTRA_PUBLIC_URL"])
        self.assertEqual(
            set(calls[0]["argv"][3:]),
            {"TYPESAFE_API_KEY", "DEEPSEEK_API_KEY", "OPENCODE_API_KEY"},
        )
        for arg in calls[0]["argv"]:
            for value in ALL_SECRETS:
                self.assertNotIn(value, arg)
        self.assertEqual(
            calls[0]["env"],
            {
                "EXTRA_PUBLIC_URL": "http://synthetic.invalid",
                "TYPESAFE_API_KEY": TYPESAFE_BWS,
                "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                "OPENCODE_API_KEY": OPENCODE_BWS,
            },
        )

    def test_import_systemctl_failure_returns_nonzero_without_leak(self) -> None:
        self.write_config(
            "[extra]\n"
            'public_url = "http://synthetic.invalid"\n'
            "[deepseek]\n"
            'api_key = ""\n'
        )
        render = self.run_render(
            env={
                "TYPESAFE_API_KEY": TYPESAFE_BWS,
                "DEEPSEEK_API_KEY": DEEPSEEK_BWS,
                "OPENCODE_API_KEY": OPENCODE_BWS,
            }
        )
        self.assertEqual(render.returncode, 0, render.stderr)
        result = self.run_script(
            "import",
            "--systemctl",
            str(self.systemctl),
            "--config",
            str(self.config),
            str(self.rendered),
            env={
                "TEST_SYSTEMCTL_CALLS": str(self.systemctl_calls),
                "TEST_SYSTEMCTL_FAIL": "1",
                "TEST_SYSTEMCTL_LEAK": DEEPSEEK_BWS,
            },
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertIn("systemctl import-environment failed (rc=3)", result.stderr)
        self.assert_no_secret(result, *ALL_SECRETS)
        self.assertEqual(len(self.systemctl_call_list()), 1)

    def test_import_invalid_rendered_does_not_call_systemctl(self) -> None:
        self.write_config("[extra]\npublic_url = \"http://synthetic.invalid\"\n")
        self.rendered.write_text("TYPESAFE_API_KEY=only\n", encoding="utf-8")
        result = self.run_script(
            "import",
            "--systemctl",
            str(self.systemctl),
            "--config",
            str(self.config),
            str(self.rendered),
            env={"TEST_SYSTEMCTL_CALLS": str(self.systemctl_calls)},
        )
        self.assertEqual(result.returncode, 1)
        self.assertIn("invalid or incomplete", result.stderr)
        self.assertEqual(self.systemctl_call_list(), [])
        self.assert_no_secret(result, *ALL_SECRETS)


if __name__ == "__main__":
    unittest.main(verbosity=2)
