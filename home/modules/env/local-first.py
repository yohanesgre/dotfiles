#!/usr/bin/env python3
"""Local-first secret resolver/wrapper for Bitwarden Secrets Manager consumers.

Resolution order is strict:

1. A non-empty local value from the process environment or the configured local
   TOML file wins. Local secrets are legacy: a warning with the key name only
   is printed and the Bitwarden helper is not called.
2. If the declared secrets are empty locally, the wrapper delegates to
   `bws-helper run <profile>`. The helper daemon stays BWS-only and accepts
   only the profile name; it runs an owner-reviewed command with the project
   secrets in that child's environment.
3. Errors, missing values, unsafe names, or a failed helper call fail closed:
   the local command is never started with a partial environment.

Secret values are only placed in the child environment. They never appear in
argv, stdout/stderr, error messages, or logs emitted by this wrapper.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tomllib
from dataclasses import dataclass
from pathlib import Path

PROFILE_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,63}$")
ENV_RE = re.compile(r"^[A-Z_][A-Z0-9_]*$")
PATH_SEGMENT_RE = re.compile(r"^[A-Za-z0-9_-]{1,128}$")

# Same guard rail as the helper daemon: never let a vault/local secret or
# config value rewrite the loader, interpreter, shell, proxy, HOME, or the
# helper's own token configuration.
DENY_KEYS = {
    "PATH",
    "LD_PRELOAD",
    "LD_LIBRARY_PATH",
    "LD_AUDIT",
    "LD_DEBUG",
    "LD_DEBUG_OUTPUT",
    "LD_ORIGIN_PATH",
    "LD_PROFILE",
    "LD_DYNAMIC_WEAK",
    "BASH_ENV",
    "BASHOPTS",
    "ENV",
    "SHELLOPTS",
    "PS4",
    "PROMPT_COMMAND",
    "NODE_OPTIONS",
    "NODE_PATH",
    "PYTHONPATH",
    "PYTHONSTARTUP",
    "PYTHONHOME",
    "PERL5LIB",
    "PERL5OPT",
    "PERL5DB",
    "RUBYOPT",
    "RUBYLIB",
    "IFS",
    "CDPATH",
    "GLOBIGNORE",
    "FIGNORE",
    "HOME",
    "PWD",
    "OLDPWD",
    "SHELL",
    "USER",
    "LOGNAME",
    "TMPDIR",
    "TMP",
    "TEMP",
    "GCONV_PATH",
    "LOCPATH",
    "NLSPATH",
    "HOSTALIASES",
    "RESOLV_HOST_CONF",
    "SSL_CERT_FILE",
    "SSL_CERT_DIR",
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "ALL_PROXY",
    "NO_PROXY",
    "BWS_ACCESS_TOKEN",
    "BWS_CONFIG_FILE",
    "BWS_PROFILE",
    "BWS_SERVER_URL",
}
DENY_PREFIXES = ("LD_", "BASH_FUNC_", "GCONV_", "BWS_")


class UsageError(Exception):
    pass


class ResolveError(Exception):
    pass


@dataclass(frozen=True)
class EnvSpec:
    name: str
    paths: tuple[tuple[str, ...], ...]


def denied_name(name: str) -> bool:
    return name in DENY_KEYS or name.startswith(DENY_PREFIXES)


def parse_spec(raw: str, kind: str) -> EnvSpec:
    if not isinstance(raw, str) or not raw or len(raw) > 1024:
        raise UsageError(f"invalid {kind} specification")
    parts = raw.split("@")
    name = parts[0]
    if not ENV_RE.fullmatch(name) or denied_name(name):
        raise UsageError(f"invalid or unsafe {kind} env name")
    raw_paths = parts[1:] if len(parts) > 1 else [name]
    paths: list[tuple[str, ...]] = []
    for raw_path in raw_paths:
        if not raw_path or len(raw_path) > 512:
            raise UsageError(f"invalid {kind} TOML path")
        segments = raw_path.split(".")
        if any(not PATH_SEGMENT_RE.fullmatch(segment) for segment in segments):
            raise UsageError(f"invalid {kind} TOML path")
        paths.append(tuple(segments))
    return EnvSpec(name=name, paths=tuple(paths))


def load_config(paths: list[str]) -> dict:
    for raw_path in paths:
        path = Path(raw_path)
        try:
            if not path.exists():
                continue
            with path.open("rb") as handle:
                data = tomllib.load(handle)
        except FileNotFoundError:
            continue
        except Exception:
            raise ResolveError("cannot read or parse local config") from None
        if not isinstance(data, dict):
            raise ResolveError("invalid local config")
        return data
    return {}


def lookup_toml(data: dict, segments: tuple[str, ...]) -> str | None:
    current: object = data
    for segment in segments:
        if not isinstance(current, dict) or segment not in current:
            return None
        current = current[segment]
    if current is None or isinstance(current, (dict, list)):
        return None
    if isinstance(current, bool):
        value = "true" if current else "false"
    else:
        value = str(current)
    value = value.strip()
    return value or None


def resolve_one(spec: EnvSpec, env: dict[str, str], data: dict) -> str | None:
    from_env = env.get(spec.name)
    if isinstance(from_env, str) and from_env.strip():
        return from_env.strip()
    for segments in spec.paths:
        value = lookup_toml(data, segments)
        if value:
            return value
    return None


def warn_legacy(names: list[str]) -> None:
    for name in names:
        print(
            f"local-first-run: legacy local secret {name} in use; "
            "Bitwarden Secrets Manager not called",
            file=sys.stderr,
        )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="local-first-run",
        description="Run a command with local-first secrets, falling back to a registered bws-helper profile.",
        allow_abbrev=False,
    )
    parser.add_argument("--profile", default=None, help="registered BWS helper profile")
    parser.add_argument("--config", action="append", default=[], help="local TOML config candidate (first existing wins)")
    parser.add_argument("--secret", action="append", default=[], help="secret mapping ENV[@section.key...]")
    parser.add_argument("--non-secret", action="append", default=[], help="non-secret mapping ENV[@section.key...]")
    parser.add_argument("--helper", default=os.environ.get("BWS_HELPER", "bws-helper"), help="bws-helper client path")
    return parser


def split_command(argv: list[str]) -> tuple[list[str], list[str]]:
    if "--" in argv:
        index = argv.index("--")
        return argv[:index], argv[index + 1 :]
    return argv, []


def run_helper(helper: str, profile: str) -> int:
    argv = [helper, "run", profile]
    try:
        completed = subprocess.run(argv, env=os.environ.copy())
    except OSError:
        raise ResolveError("helper unavailable") from None
    if completed.returncode < 0:
        return 1
    return completed.returncode


def main(argv: list[str] | None = None) -> int:
    wrapper_argv, command = split_command(list(sys.argv[1:] if argv is None else argv))
    parser = build_parser()
    args = parser.parse_args(wrapper_argv)

    try:
        if args.profile is not None and not PROFILE_RE.fullmatch(args.profile):
            raise UsageError("invalid profile name")
        if not command or not command[0] or "\x00" in command[0]:
            raise UsageError("missing command after --")
        if not isinstance(args.helper, str) or not args.helper:
            raise UsageError("invalid helper path")

        secret_specs = [parse_spec(raw, "secret") for raw in args.secret]
        non_secret_specs = [parse_spec(raw, "non-secret") for raw in args.non_secret]
        if not secret_specs:
            raise UsageError("at least one --secret is required")
        names = [spec.name for spec in secret_specs]
        if len(set(names)) != len(names):
            raise UsageError("duplicate secret env name")
        ns_names = [spec.name for spec in non_secret_specs]
        if len(set(ns_names)) != len(ns_names):
            raise UsageError("duplicate non-secret env name")
        if set(names) & set(ns_names):
            raise UsageError("env name declared as both secret and non-secret")
    except UsageError as exc:
        print(f"local-first-run: {exc}", file=sys.stderr)
        return 2

    try:
        data = load_config(args.config)
        env = os.environ
        secret_values = {spec.name: resolve_one(spec, env, data) for spec in secret_specs}
        present = [name for name, value in secret_values.items() if value]
        missing = [name for name, value in secret_values.items() if not value]

        if present and missing:
            raise ResolveError(
                "mixed local and missing secrets "
                f"(local: {', '.join(present)}; missing: {', '.join(missing)}); refusing partial environment"
            )

        if missing:
            if non_secret_specs:
                raise ResolveError(
                    "non-secret variables cannot cross the helper boundary; "
                    "embed them in the reviewed profile command or remove --non-secret"
                )
            if not args.profile:
                raise ResolveError(
                    f"missing local secret(s): {', '.join(missing)}; no BWS profile configured"
                )
            return run_helper(args.helper, args.profile)

        child_env = os.environ.copy()
        for spec in non_secret_specs:
            value = resolve_one(spec, env, data)
            if not value:
                raise ResolveError(f"missing non-secret value: {spec.name}")
            child_env[spec.name] = value
        for name, value in secret_values.items():
            assert value is not None
            child_env[name] = value

        warn_legacy(present)
        try:
            os.execvpe(command[0], command, child_env)
        except FileNotFoundError:
            print("local-first-run: command unavailable", file=sys.stderr)
            return 127
        except OSError:
            print("local-first-run: cannot execute command", file=sys.stderr)
            return 126
    except ResolveError as exc:
        print(f"local-first-run: {exc}", file=sys.stderr)
        return 1
    except Exception:
        print("local-first-run: internal error", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
