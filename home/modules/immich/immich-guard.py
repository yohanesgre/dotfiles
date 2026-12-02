"""Immich privacy guard for agent harnesses (omp, opencode, Claude Code).

Cloud agents reach Immich only through the immich-private MCP tools
(ask_photos, immich_status, check_folder, upload_folder, propose_albums,
game_mode). This checker refuses every other way in before the harness runs
it: the owner's `immich` command and its old script names, the API, the
containers and units, the database, the key and env files, and the library
on disk.

Shell commands are checked by what they run, not by what they mention: each
pipeline segment is unwrapped (env, sudo, timeout, nix shell -c, bash -c,
$(...)) down to the program and its arguments, so a grep over these docs
passes while `immich status` does not. File paths (any command argument, and
the Read/Grep/Glob tools) are checked against the protected locations.

It catches drift, not an adversary: anything the user can run, an agent with
a shell can obfuscate, because every agent runs as the same user.

Usage:
  immich-guard check        command on stdin; exit 2 + reason if refused
  immich-guard path         one path on stdin; exit 2 + reason if refused
  immich-guard claude-hook  Claude Code PreToolUse JSON on stdin; exit 2 refuses
"""

import json
import os
import re
import shlex
import sys

USE_MCP = (
    "Agents reach Immich only through the immich-private MCP tools: ask_photos "
    "(questions about the library), immich_status, check_folder, upload_folder, "
    "check_takeout, apply_takeout, propose_albums, game_mode. If none fits, tell "
    "the user what you need."
)

# Protected locations, matched in any path or command argument.
PATHS = [
    (r"\.config/immich\b|immich/api\.key|immich\.env\b", "the Immich key and env files"),
    (r"\.env\.toml(?!\.example)", ".env.toml, which holds every real secret"),
    (r"/mnt/nas/immich|\.local/share/immich", "the Immich library, thumbnails and database"),
    (r"\.local/state/(immich-import|immich-albums|immich-takeout|game-mode)\b", "the Immich tools' state"),
]

# Programs an agent may not run at all.
PROGRAMS = {
    "immich", "immich-ask", "immich-chat", "immich-import", "immich-albums",
    "immich-albums-panel", "immich-takeout", "game-mode", "queues.sh", "immich-ops", "immich-go",
    "immich-mcp-keyfile", "immich-ask-mcp", "immich-library-mcp",
    "psql", "pg_dump", "pg_dumpall", "redis-cli",
}
# Programs refused when an argument names Immich.
SCOPED = {"docker", "podman", "systemctl", "journalctl", "systemd-run", "kill", "pkill"}
HTTP = {"curl", "wget", "http", "https", "xh", "httpie", "aria2c"}
HOSTS = re.compile(r":2283\b|photos\.yohanesgre\.com|immich_server", re.I)
INTERP = r"^(python[0-9.]*|node|bun|deno|perl|ruby|php|lua|osascript)$"
# Commands that run another command: (name, number of option args to skip).
WRAPPERS = {"env", "sudo", "doas", "nice", "nohup", "exec", "command", "time",
            "setsid", "stdbuf", "ionice", "chronic", "unbuffer", "xargs", "watch"}
SHELLS = {"bash", "sh", "zsh", "dash", "fish"}


def path_reason(text):
    for pat, what in PATHS:
        if re.search(pat, text, re.I):
            return "Refused, off limits to agents: " + what + "."
    return None


def tokens(text):
    lex = shlex.shlex(text, posix=True, punctuation_chars=";&|()<>")
    lex.whitespace_split = True
    lex.commenters = ""
    try:
        return list(lex)
    except ValueError:
        return text.split()


def segments(text):
    seg = []
    for tok in tokens(text):
        if tok and set(tok) <= set(";&|()<>"):
            if seg:
                yield seg
            seg = []
        else:
            seg.append(tok)
    if seg:
        yield seg


def unwrap(seg):
    """Drop VAR=val prefixes and wrapper commands; return [program, *args]."""
    i = 0
    while i < len(seg):
        tok = seg[i]
        base = os.path.basename(tok)
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tok):
            i += 1
        elif base in WRAPPERS:
            i += 1
            while i < len(seg) and seg[i].startswith("-"):
                i += 1
        elif base == "timeout":
            i += 1
            while i < len(seg) and (seg[i].startswith("-") or re.match(r"^\d", seg[i])):
                i += 1
        elif base == "nix" and i + 1 < len(seg) and seg[i + 1] in ("shell", "run", "develop"):
            rest = seg[i + 2:]
            if "-c" in rest:
                i = i + 2 + rest.index("-c") + 1
            elif "--command" in rest:
                i = i + 2 + rest.index("--command") + 1
            else:
                return seg[i:]
        else:
            return seg[i:]
    return []


def check(text, depth=0):
    reason = path_reason(text)
    if reason:
        return reason
    if depth > 4:
        return None
    # $(...) and `...` run too.
    for inner in re.findall(r"\$\(([^()]*)\)|`([^`]*)`", text):
        r = check(inner[0] or inner[1], depth + 1)
        if r:
            return r
    for seg in segments(text):
        argv = unwrap(seg)
        if not argv:
            continue
        prog = os.path.basename(argv[0])
        args = argv[1:]
        joined = " ".join(args)
        if prog in SHELLS and "-c" in args:
            idx = args.index("-c")
            if idx + 1 < len(args):
                r = check(args[idx + 1], depth + 1)
                if r:
                    return r
            continue
        if prog in PROGRAMS or (prog.startswith("immich-") and prog != "immich-guard"):
            return "Refused: agents do not run `%s`." % prog
        if any(a.endswith("#immich-go") for a in args):
            return "Refused: agents do not run immich-go."
        if prog in SCOPED and re.search(r"immich", joined, re.I):
            return "Refused: agents do not touch the Immich containers or units."
        if prog in HTTP and HOSTS.search(joined):
            return "Refused: agents do not call the Immich API."
        # A script that talks HTTP itself: host plus an API path or the header.
        if re.match(INTERP, prog) and HOSTS.search(text) and re.search(r"/api/|x-api-key", text, re.I):
            return "Refused: agents do not call the Immich API."
    return None


def texts_from_claude(payload):
    inp = payload.get("tool_input") or {}
    if not isinstance(inp, dict):
        return []
    if payload.get("tool_name") == "Bash":
        return [("cmd", str(inp.get("command", "")))]
    # Read, Grep, Glob, LS, NotebookRead: paths only, never patterns or
    # file contents (editing these docs must stay possible).
    return [("path", str(inp[k])) for k in ("file_path", "path", "notebook_path") if inp.get(k)]


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "check"
    raw = sys.stdin.read()
    if mode == "claude-hook":
        try:
            items = texts_from_claude(json.loads(raw))
        except (ValueError, AttributeError):
            return 0
    elif mode == "check":
        items = [("cmd", raw)]
    elif mode == "path":
        items = [("path", raw.strip())]
    else:
        print(__doc__, file=sys.stderr)
        return 64
    for kind, text in items:
        reason = path_reason(text) if kind == "path" else check(text)
        if reason:
            print("immich-guard: " + reason + " " + USE_MCP, file=sys.stderr)
            return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
