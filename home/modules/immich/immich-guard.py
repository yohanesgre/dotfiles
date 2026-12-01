"""Immich privacy guard for agent harnesses (omp, opencode, Claude Code).

Cloud agents must reach Immich only through the local tools (ask_photos,
immich-chat, immich-ask, immich-albums, immich-import, game-mode, the
immich-ops queues script). A shell lets them bypass that: read the
all-permission key, curl the API, query Postgres. This checker refuses such
commands and paths before the harness runs them.

It catches drift, not an adversary: anything the user can run, an agent with
a shell can obfuscate (base64, a script file written first). The rules match
command text, so a command that only mentions a protected path (grep in a
doc) is refused too; agents use their structured Read/Grep tools on docs.

Usage:
  immich-guard check        command or path on stdin; exit 2 + reason if blocked
  immich-guard claude-hook  Claude Code PreToolUse JSON on stdin; exit 2 blocks
"""

import json
import re
import sys

LOCAL = (
    "Use the local tools instead: ask_photos (immich-private) for library "
    "questions, `immich-import check|upload DIR` for crosschecks and imports, "
    "`immich-albums`, `game-mode`, the immich-ops `scripts/queues.sh`, or "
    "the admin UI. See the immich-ops skill."
)

# (pattern, reason). Case-insensitive, matched anywhere in the text.
RULES = [
    (
        r"\.config/immich\b|immich/api\.key|immich\.env\b",
        "The Immich key and env files are read only by the local tools.",
    ),
    (
        r"\.env\.toml(?!\.example)",
        ".env.toml holds every real secret; agents never read it.",
    ),
    (
        r"IMMICH_(API_KEY|DB_PASSWORD)\b",
        "Immich secrets stay with the local tools.",
    ),
    (
        r"x-api-key",
        "Agents never call the Immich API with a key.",
    ),
    (
        r"immich-mcp-keyfile|immich-library-mcp",
        "The raw Immich MCP server is for the local photo agent only.",
    ),
    (
        r"(?<![\w-])immich-go(?![\w-])",
        "Run imports and crosschecks through `immich-import`, which holds the key itself.",
    ),
    (
        r"/mnt/nas/immich|\.local/share/immich",
        "Immich originals, thumbnails and the database are off limits to agents.",
    ),
    (
        r"\b(psql|pg_dump|pg_dumpall)\b[^\n]*immich|immich[^\n]*\b(psql|pg_dump|pg_dumpall)\b",
        "Agents never query the Immich database.",
    ),
]

API_HOST = re.compile(r":2283\b|photos\.yohanesgre\.com", re.I)
# Health checks stay open; every other API path is refused.
API_PATH = re.compile(r"/api/(?!server/(?:ping|version)\b)", re.I)

# docker/podman verbs that reach inside a container or dump its env.
DOCKER = re.compile(r"\b(docker|podman)\b", re.I)
DOCKER_VERB = re.compile(r"\b(exec|cp|inspect|run|commit|export|save|diff|config|attach)\b", re.I)
DOCKER_OK = re.compile(r"^\s*docker\s+exec\s+immich_server\s+nvidia-smi(\s+-L)?\s*$", re.I)


def check(text: str) -> str | None:
    for pat, reason in RULES:
        if re.search(pat, text, re.I):
            return reason
    if API_HOST.search(text) and API_PATH.search(text):
        return "Agents never call the Immich API; only /api/server/ping and /api/server/version are open."
    for seg in re.split(r"[|;&\n]+", text):
        if (
            DOCKER.search(seg)
            and DOCKER_VERB.search(seg)
            and re.search("immich", seg, re.I)
            and not DOCKER_OK.match(seg)
        ):
            return "Agents never exec into, copy from, or inspect the Immich containers."
    return None


def texts_from_claude(payload: dict) -> list[str]:
    inp = payload.get("tool_input") or {}
    if not isinstance(inp, dict):
        return []
    tool = payload.get("tool_name", "")
    if tool == "Bash":
        return [str(inp.get("command", ""))]
    # Read, Grep, Glob, LS, NotebookRead: check paths only, never patterns or
    # file contents (editing these docs must stay possible).
    return [str(inp[k]) for k in ("file_path", "path", "notebook_path") if inp.get(k)]


def main() -> int:
    mode = sys.argv[1] if len(sys.argv) > 1 else "check"
    raw = sys.stdin.read()
    if mode == "claude-hook":
        try:
            texts = texts_from_claude(json.loads(raw))
        except (ValueError, AttributeError):
            return 0
    elif mode == "check":
        texts = [raw]
    else:
        print(__doc__, file=sys.stderr)
        return 64
    for t in texts:
        reason = check(t)
        if reason:
            print(f"Blocked by immich-guard: {reason} {LOCAL}", file=sys.stderr)
            return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
