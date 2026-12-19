#!/usr/bin/env python3
"""Materialize the dotfiles personal API keys local-first or from BWS.

Managed keys: TYPESAFE_API_KEY, DEEPSEEK_API_KEY, OPENCODE_API_KEY.

Subcommands:
  render [--group-readable] OUTPUT
      Validate all three secrets from the environment and write them to OUTPUT
      (0600, or 0640 with --group-readable for the transient helper spool).
      Never writes a partial file: all values are validated before the
      temporary file is created. Secrets never appear in argv, stdout, stderr,
      or error messages.
  install [--config LOCAL_TOML] RENDERED KEY_FILE ENV_CONF
      Validate the rendered secret file and the local TOML, then atomically
      install ~/.config/typesafe/key and ~/.config/environment.d/90-dotfiles-env.conf
      as 0600. The TOML keeps every non-managed variable and its quoting; the
      three managed keys are replaced with the resolved values. On any error
      the existing output files are left untouched.
  import --systemctl SYSTEMCTL [--config LOCAL_TOML] RENDERED
      Import all local variables plus the resolved managed secrets into the
      systemd user manager (`systemctl --user import-environment KEYS`). Only
      key names are passed in argv; values stay in the child environment.

Local-first resolution (which value wins and when BWS is called) happens in
local-first-run before render/install; this script only materializes the final
validated values.
"""

from __future__ import annotations

import argparse
import os
import re
import stat
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

MANAGED = ("TYPESAFE_API_KEY", "DEEPSEEK_API_KEY", "OPENCODE_API_KEY")
SECRET_NAME_RE = re.compile(r"(^|_)(API_KEY|TOKEN|PASSWORD|SECRET)(_|$)")
MAX_BYTES = 64 * 1024


class MaterializeError(Exception):
    pass


def validate_secret(name: str, raw: str | None) -> str:
    if raw is None or not raw.strip():
        raise MaterializeError(f"{name} is not set")
    if any(ch in raw for ch in "\r\n\x00"):
        raise MaterializeError(f"{name} contains an invalid character")
    return raw


def rendered_bytes(values: dict[str, str]) -> bytes:
    return "".join(f"{name}={values[name]}\n" for name in MANAGED).encode("utf-8")


def _write_temp(directory: Path, data: bytes, mode: int) -> str:
    fd, tmp = tempfile.mkstemp(prefix=".dotfiles-env.", dir=str(directory))
    try:
        os.fchmod(fd, 0o600)
        view = memoryview(data)
        while view:
            written = os.write(fd, view)
            if written <= 0:
                raise OSError("short write")
            view = view[written:]
        os.fsync(fd)
    except Exception:
        try:
            os.close(fd)
        except OSError:
            pass
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    else:
        os.close(fd)
    try:
        os.chmod(tmp, mode)
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    return tmp


def atomic_write(path: str, data: bytes, mode: int) -> None:
    dst = Path(path)
    parent = dst.parent if str(dst.parent) else Path(".")
    tmp: str | None = None
    try:
        tmp = _write_temp(parent, data, mode)
        os.replace(tmp, dst)
        tmp = None
    finally:
        if tmp is not None:
            try:
                os.unlink(tmp)
            except OSError:
                pass


def parse_rendered(path: str) -> dict[str, str] | None:
    try:
        target = Path(path)
        if target.stat().st_size > MAX_BYTES:
            return None
        text = target.read_text(encoding="utf-8")
    except Exception:
        return None
    if not text or "\x00" in text:
        return None
    if text.endswith("\n"):
        text = text[:-1]
    values: dict[str, str] = {}
    for line in text.split("\n"):
        if not line or "=" not in line:
            return None
        key, value = line.split("=", 1)
        if key not in MANAGED or key in values:
            return None
        if not value or not value.strip():
            return None
        if any(ch in value for ch in "\r\n\x00"):
            return None
        values[key] = value
    if set(values) != set(MANAGED):
        return None
    return values


def load_toml(config: str | None) -> dict:
    if config is None:
        return {}
    try:
        with Path(config).open("rb") as handle:
            data = tomllib.load(handle)
    except Exception:
        raise MaterializeError("cannot read or parse local config") from None
    if not isinstance(data, dict):
        raise MaterializeError("invalid local config")
    return data


def flatten_toml(data: dict) -> list[tuple[str, str]]:
    entries: list[tuple[str, str]] = []

    def walk(prefix: str, value: object) -> None:
        if isinstance(value, dict):
            for subkey, subvalue in value.items():
                key = f"{prefix}_{subkey}" if prefix else str(subkey)
                walk(key, subvalue)
            return
        if isinstance(value, bool):
            raw = "true" if value else "false"
        elif value is None:
            raw = ""
        else:
            raw = str(value)
        entries.append((prefix.upper(), raw))

    for key, value in data.items():
        walk(str(key), value)
    return entries


def quote(value: str) -> str:
    return '"' + str(value).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def warn_legacy(name: str) -> None:
    print(
        f"env: legacy local secret {name} in use; Bitwarden Secrets Manager not called",
        file=sys.stderr,
    )


def build_env_conf(entries: list[tuple[str, str]], resolved: dict[str, str]) -> str:
    lines: list[str] = []
    warnings: list[str] = []
    seen: set[str] = set()
    for name, raw in entries:
        if name in resolved:
            if raw.strip():
                warnings.append(name)
            lines.append(f"{name}={quote(resolved[name])}")
            seen.add(name)
        else:
            if raw and SECRET_NAME_RE.search(name):
                warnings.append(name)
            lines.append(f"{name}={quote(raw)}")
    for name in MANAGED:
        if name not in seen:
            lines.append(f"{name}={quote(resolved[name])}")
    for name in sorted(set(warnings)):
        warn_legacy(name)
    return "\n".join(lines) + ("\n" if lines else "")


def file_matches(path: str, data: bytes, mode: int = 0o600) -> bool:
    try:
        info = os.lstat(path)
    except OSError:
        return False
    if not stat.S_ISREG(info.st_mode):
        return False
    if stat.S_IMODE(info.st_mode) != mode:
        return False
    try:
        return Path(path).read_bytes() == data
    except OSError:
        return False


def stage_target(path: str, data: bytes) -> str:
    dst = Path(path)
    dst.parent.mkdir(parents=True, exist_ok=True)
    return _write_temp(dst.parent, data, 0o600)


def cmd_render(argv: list[str]) -> int:
    args = list(argv)
    group_readable = False
    if args and args[0] == "--group-readable":
        group_readable = True
        args = args[1:]
    if len(args) != 1:
        print("usage: dotfiles-env-render.py [--group-readable] OUTPUT", file=sys.stderr)
        return 2
    try:
        values = {name: validate_secret(name, os.environ.get(name)) for name in MANAGED}
    except MaterializeError as exc:
        print(f"dotfiles-env-render: {exc}", file=sys.stderr)
        return 2
    data = rendered_bytes(values)
    try:
        atomic_write(args[0], data, 0o640 if group_readable else 0o600)
    except OSError:
        print("dotfiles-env-render: cannot write rendered file", file=sys.stderr)
        return 1
    return 0


def parse_install_args(argv: list[str]) -> tuple[str | None, str, str, str] | None:
    args = list(argv)
    config: str | None = None
    while args and args[0].startswith("--"):
        opt = args.pop(0)
        if opt == "--config" and args:
            config = args.pop(0)
        else:
            return None
    if len(args) != 3:
        return None
    return config, args[0], args[1], args[2]


def cmd_install(argv: list[str]) -> int:
    parsed = parse_install_args(argv)
    if parsed is None:
        print(
            "usage: dotfiles-env-install.py [--config LOCAL_TOML] RENDERED KEY_FILE ENV_CONF",
            file=sys.stderr,
        )
        return 2
    config, staged, key_file, env_file = parsed
    resolved = parse_rendered(staged)
    if resolved is None:
        print("dotfiles-env-install: rendered secrets file is invalid or incomplete", file=sys.stderr)
        return 1
    try:
        data = load_toml(config)
    except MaterializeError as exc:
        print(f"dotfiles-env-install: {exc}", file=sys.stderr)
        return 1
    conf_text = build_env_conf(flatten_toml(data), resolved)
    key_data = (resolved["TYPESAFE_API_KEY"] + "\n").encode("utf-8")
    env_data = conf_text.encode("utf-8")

    # Preflight both destinations before staging so a directory or other
    # non-file target cannot leave one file updated and the other old.
    for target in (key_file, env_file):
        try:
            info = os.lstat(target)
        except FileNotFoundError:
            continue
        except OSError:
            print("dotfiles-env-install: cannot inspect env files", file=sys.stderr)
            return 1
        if stat.S_ISDIR(info.st_mode):
            print("dotfiles-env-install: env file target is a directory", file=sys.stderr)
            return 1

    key_needs = not file_matches(key_file, key_data)
    env_needs = not file_matches(env_file, env_data)
    staged_key: str | None = None
    staged_env: str | None = None
    try:
        if key_needs:
            staged_key = stage_target(key_file, key_data)
        if env_needs:
            staged_env = stage_target(env_file, env_data)
        if staged_key is not None:
            os.replace(staged_key, key_file)
            staged_key = None
        if staged_env is not None:
            os.replace(staged_env, env_file)
            staged_env = None
    except OSError:
        print("dotfiles-env-install: cannot install env files", file=sys.stderr)
        return 1
    finally:
        for tmp in (staged_key, staged_env):
            if tmp is not None:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
    if key_needs:
        print("env: wrote jev key file ~/.config/typesafe/key (0600)")
    if env_needs:
        print("env: wrote environment.d/90-dotfiles-env.conf (0600)")
    return 0


def parse_import_args(argv: list[str]) -> tuple[str, str | None, str] | None:
    args = list(argv)
    systemctl: str | None = None
    config: str | None = None
    while args and args[0].startswith("--"):
        opt = args.pop(0)
        if opt == "--systemctl" and args:
            systemctl = args.pop(0)
        elif opt == "--config" and args:
            config = args.pop(0)
        else:
            return None
    if len(args) != 1 or not systemctl:
        return None
    return systemctl, config, args[0]


def cmd_import(argv: list[str]) -> int:
    parsed = parse_import_args(argv)
    if parsed is None:
        print(
            "usage: dotfiles-env-import.py --systemctl SYSTEMCTL [--config LOCAL_TOML] RENDERED",
            file=sys.stderr,
        )
        return 2
    systemctl, config, rendered = parsed
    resolved = parse_rendered(rendered)
    if resolved is None:
        print("dotfiles-env-import: rendered secrets file is invalid or incomplete", file=sys.stderr)
        return 1
    try:
        entries = flatten_toml(load_toml(config))
    except MaterializeError as exc:
        print(f"dotfiles-env-import: {exc}", file=sys.stderr)
        return 1
    mapping: dict[str, str] = {}
    keys: list[str] = []
    for name, raw in entries:
        if name not in mapping:
            keys.append(name)
        mapping[name] = resolved[name] if name in resolved else raw
    for name in MANAGED:
        if name not in mapping:
            keys.append(name)
        mapping[name] = resolved[name]
    child_env = dict(os.environ)
    child_env.update(mapping)
    try:
        result = subprocess.run(
            [systemctl, "--user", "import-environment", *keys],
            env=child_env,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
    except OSError:
        print("dotfiles-env-import: systemctl unavailable", file=sys.stderr)
        return 1
    if result.returncode != 0:
        print(
            f"dotfiles-env-import: systemctl import-environment failed (rc={result.returncode})",
            file=sys.stderr,
        )
        return 1
    return 0


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv if argv is None else argv)
    if len(args) < 2:
        print("usage: dotfiles-env.py {render|install|import} ...", file=sys.stderr)
        return 2
    command, rest = args[1], args[2:]
    if command == "render":
        return cmd_render(rest)
    if command == "install":
        return cmd_install(rest)
    if command == "import":
        return cmd_import(rest)
    print("dotfiles-env: unknown subcommand", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
