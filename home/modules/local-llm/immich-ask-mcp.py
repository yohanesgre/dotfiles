"""immich-private: the MCP server that is cloud agents' only way into Immich.

Cloud agents (omp, opencode, Claude Code) never see the Immich API, the key or
a shell into Immich; immich-guard refuses those. They get six tools here:

- ask_photos: hands the question to the local photo agent (`immich chat`,
  qwen3.5 on Ollama at 127.0.0.1) and returns its answer after a redaction
  pass. Raw tool output (asset lists, image bytes, exact coordinates) stays
  on this machine; what crosses over is one short, filtered text answer.
- immich_status, check_folder, upload_folder, propose_albums, game_mode: run
  the owner's `immich` scripts and return their summaries (counts, states,
  no asset names). An upload still needs the owner's Yes in a desktop dialog.

Stdlib only, newline-delimited JSON-RPC over stdio (MCP stdio transport).
Paths come from the environment, set by the Nix wrapper.
"""

import json
import os
import re
import subprocess
import sys
import time
import urllib.request

ASK = os.environ["IMMICH_ASK_CMD"]
STATUS_CMD = os.environ.get("IMMICH_STATUS_CMD", "")
IMPORT_CMD = os.environ.get("IMMICH_IMPORT_CMD", "")
ALBUMS_CMD = os.environ.get("IMMICH_ALBUMS_CMD", "")
GAME_CMD = os.environ.get("IMMICH_GAME_CMD", "")
TAKEOUT_CMD = os.environ.get("IMMICH_TAKEOUT_CMD", "")
GAME_STATE = os.environ["GAME_MODE_STATE"]
KEY_FILE = os.environ["IMMICH_KEY_FILE"]
API = os.environ.get("IMMICH_URL", "http://127.0.0.1:2283") + "/api"
OLLAMA = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434")
MODEL = os.environ["IMMICH_ASK_MODEL"]
# One question, all parts and retries, must fit the clients' 300 s tool
# timeout (mcp.json, opencode.jsonc). A single run takes 8-50 s.
BUDGET = int(os.environ.get("IMMICH_ASK_BUDGET", "280"))
RUN_CAP = 140
# Jev (TypeSafe, cloud) labels each part. It receives only the question
# parts, never tool output or answers; everything else runs locally.
JEV_URL = os.environ.get("TYPESAFE_BASE_URL", "https://api.typesafe.ai").rstrip("/") + "/v1/systemone"
JEV_KEY = os.environ.get("TYPESAFE_API_KEY", "")
JEV_ON = os.environ.get("IMMICH_ASK_JEV", "1") != "0" and bool(JEV_KEY)
JEV_MIN = 0.7  # below this top probability, keep the local label

# Told to the local model; the regexes below are the enforcement.
POLICY = (
    "Your answer is forwarded to a cloud assistant, so keep it aggregate: "
    "counts, dates, album titles, city or country names. Never write people's "
    "names, file names, links, asset IDs or GPS coordinates. Answer briefly."
)

MEDIA_EXT = (
    "jpe?g|png|heic|heif|gif|webp|avif|tiff?|bmp|dng|raw|cr2|cr3|nef|arw|orf|rw2|"
    "mp4|mov|m4v|3gp|avi|mkv|webm|mts"
)
PATTERNS = [
    (re.compile(r"https?://\S+", re.I), "[link]"),
    (re.compile(r"[\w.+-]+@[\w-]+\.[\w.-]+"), "[email]"),
    (re.compile(r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b", re.I), "[id]"),
    (re.compile(r"-?\d{1,3}\.\d{3,}\s*[,;/ ]\s*-?\d{1,3}\.\d{3,}"), "[coordinates]"),
    (re.compile(r"(?:/[A-Za-z_.][\w.-]*){2,}"), "[path]"),
    (re.compile(r"\b[\w-][\w.-]*\.(?:" + MEDIA_EXT + r")\b", re.I), "[file]"),
]


def immich_get(path):
    try:
        with open(KEY_FILE) as handle:
            key = handle.read().strip()
        req = urllib.request.Request(API + path, headers={"x-api-key": key})
        with urllib.request.urlopen(req, timeout=10) as resp:
            return json.load(resp)
    except Exception:
        return None


def known_names():
    """Names of recognized people and account owners, longest first."""
    names = set()
    people = immich_get("/people?withHidden=true&size=1000") or {}
    for person in people.get("people", []):
        if person.get("name"):
            names.add(person["name"].strip())
    for user in immich_get("/users") or []:
        if isinstance(user, dict) and user.get("name"):
            names.add(user["name"].strip())
    full = {n for n in names if len(n) >= 2}
    # Also each part of a multi-word name ("Jane D." -> "Jane").
    parts = {p for n in full for p in n.split() if len(p) >= 3}
    return sorted(full | parts, key=len, reverse=True)


def redact(text):
    # Structured patterns first, so an email or path is replaced whole before
    # a name inside it is.
    for pattern, repl in PATTERNS:
        text = pattern.sub(repl, text)
    for name in known_names():
        text = re.sub(r"(?<!\w)" + re.escape(name) + r"(?!\w)", "[person]", text, flags=re.I)
    return text.strip()


# Step 1, classify (local, no tools): split the question into self-contained
# parts and label what each part counts. Same model, Ollama structured output,
# thinking off, ~1-3 s. The agent then answers one part per run, so a second
# part cannot be dropped, and the label drives the media check below.
SPLIT_PROMPT = """You prepare questions for a photo-library assistant. Split the user's message into independent questions, one per thing asked, and label each.

Rules:
- Each question must stand alone: repeat shared conditions (album, year, place, person) in every question that needs them.
- Keep the user's language and wording; do not answer anything.
- "asks_for" is what the question counts or wants:
  - "photos": photos/pictures only (foto, gambar, picture, photo), not videos.
  - "videos": videos only.
  - "items": everything together (items, assets, files, how big an album is, total media, "foto dan video" as one total).
  - "other": not a count of media (which album/city/person, dates, names, finding or describing photos).
- "berapa foto dan berapa video" is two questions: one "photos", one "videos". "berapa total foto dan video" is one "items" question.
- A message that asks one thing gives exactly one question.

Examples:
"Berapa video tahun 2024, dan berapa foto di album Trip?" -> [{"question": "Berapa video yang diambil tahun 2024?", "asks_for": "videos"}, {"question": "Berapa foto di album Trip?", "asks_for": "photos"}]
"Di album Trip ada berapa foto dan berapa video?" -> [{"question": "Berapa foto di album Trip?", "asks_for": "photos"}, {"question": "Berapa video di album Trip?", "asks_for": "videos"}]
"Seberapa besar album Trip?" -> [{"question": "Seberapa besar album Trip?", "asks_for": "items"}]
"Kota mana yang paling banyak fotonya?" -> [{"question": "Kota mana yang paling banyak fotonya?", "asks_for": "other"}]"""
SPLIT_SCHEMA = {
    "type": "object",
    "properties": {"parts": {"type": "array", "minItems": 1, "maxItems": 4, "items": {
        "type": "object",
        "properties": {
            "question": {"type": "string"},
            "asks_for": {"type": "string", "enum": ["photos", "videos", "items", "other"]},
        },
        "required": ["question", "asks_for"],
    }}},
    "required": ["parts"],
}


def split_question(question):
    """[(question, asks_for)]; the whole question as one "other" part on any failure."""
    body = json.dumps({
        "model": MODEL, "stream": False, "think": False, "format": SPLIT_SCHEMA,
        "options": {"temperature": 0},
        "messages": [{"role": "system", "content": SPLIT_PROMPT},
                     {"role": "user", "content": question}],
    }).encode()
    try:
        req = urllib.request.Request(OLLAMA + "/api/chat", data=body,
                                     headers={"content-type": "application/json"})
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = json.loads(json.load(resp)["message"]["content"])
        parts = [(str(p["question"]).strip(), p["asks_for"]) for p in data["parts"]
                 if str(p.get("question", "")).strip()
                 and p.get("asks_for") in ("photos", "videos", "items", "other")]
    except Exception:
        parts = []
    if len(parts) == 1:
        # One part: keep the user's own words (the splitter sometimes
        # rephrases or translates), take only the label.
        return [(question, parts[0][1])]
    return parts[:4] or [(question, "other")]


JEV_CRITERIA = {
    "photos": "Asks how many photos or pictures (foto, gambar) there are, not videos: "
              "e.g. 'how many pictures in album X', 'berapa foto tahun 2024'.",
    "videos": "Asks how many videos there are.",
    "items": "Asks for photos and videos counted together: items, assets, files, "
             "total media, how big an album is, how many albums.",
    "other": "Not a count: asks which album, city, country or person ranks highest "
             "or lowest (even if it says 'most photos'), dates, names, or to find, "
             "show or describe photos. 'Which city has the most photos' is other.",
}


def jev_ask(state, questions):
    """{id: (choice, top probability)}, or None on any failure (offline,
    key, API or malformed reply): callers then fall back to local."""
    if not JEV_ON:
        return None
    body = json.dumps({"model": "jev-latest", "state": state, "questions": questions}).encode()
    try:
        req = urllib.request.Request(JEV_URL, data=body, headers={
            "Authorization": "Bearer " + JEV_KEY,
            "Content-Type": "application/json", "Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=15) as resp:
            answers = json.load(resp)["answers"]
        out = {}
        for qid, spec in questions.items():
            answer = answers[qid]
            choice = answer["choice"]
            top = answer["probabilities"][choice]
            if choice not in spec["criteria"] or not isinstance(top, (int, float)):
                return None
            out[qid] = (choice, top)
        return out
    except Exception:
        return None


def label_question(text, ref):
    return {"type": "choice", "instructions": f"What does {ref} ask for?", "criteria": JEV_CRITERIA}


def classify(question):
    """[(question part, asks_for)]. Jev decides one part vs several and the
    label; the local split (GPU) runs only for several parts or when Jev is
    unsure or unreachable."""
    first = jev_ask({"message": question}, {
        "parts": {"type": "choice",
                  "instructions": "How many separate things does the message ask?",
                  "criteria": {
                      "one": "One question, possibly with several conditions "
                             "('photos from 2023 in Bali'); 'total photos and videos' "
                             "is one.",
                      "several": "Two or more questions joined together, e.g. "
                                 "'how many videos, and how many photos', or 'which "
                                 "city ..., and how many ...'."}},
        "kind": label_question(question, "the message"),
    })
    if first:
        (parts_n, p_n), (kind, p_kind) = first["parts"], first["kind"]
        if parts_n == "one" and p_n >= JEV_MIN and p_kind >= JEV_MIN:
            return [(question, kind)]
    parts = split_question(question)
    if len(parts) == 1 and first and first["kind"][1] >= JEV_MIN:
        return [(question, first["kind"][0])]
    return jev_labels(parts)


def jev_labels(parts):
    """Jev's label per part where it is confident, else the local one."""
    answers = jev_ask({"parts": [q for q, _ in parts]},
                      {f"p{i}": label_question(q, f"parts[{i}]") for i, (q, _) in enumerate(parts)})
    if not answers:
        return parts
    return [(q, answers[f"p{i}"][0] if answers[f"p{i}"][1] >= JEV_MIN else local)
            for i, (q, local) in enumerate(parts)]


# Step 2, answer each part with the tool agent, then check the answer.
# Thousands groups as the model writes them (9.358 / 9,358) or a plain run.
NUMBER = re.compile(r"\d{1,3}(?:[.,]\d{3})+(?![.,]?\d)|\d+")
RETRY_UNGROUNDED = (
    "A previous attempt at this question used numbers that appear in no tool "
    "result ({nums}). Call the tools again and copy every number from a tool "
    "result; if a tool does not give it, say you could not find it."
)
RETRY_LONG = (
    "A previous attempt at this question was too long. Answer in one short "
    "sentence, with no lists, tables or extra facts."
)
RETRY_MEDIA = (
    "This question asks for {what} only, but a previous attempt counted photos "
    "and videos together. Call immich_count with group_by \"total\", "
    "media_type \"{media}\" and the question's other filters (album, year, "
    "place, person), and answer with that number."
)
RETRY_SOURCE = (
    "This question asks for {what} only. A previous attempt answered with a "
    "different count, but the {what} count is in a tool result: {call} "
    "returned {value}. Check that call matches the question's filters and "
    "answer from it."
)
RETRY_NO_COUNT = (
    "This question asks how many {what} there are, but a previous attempt "
    "gave no number. Make the tool call that counts it now and answer with "
    "the number."
)
RETRY_ITEMS = (
    "This question asks for photos and videos together (items), but a previous "
    "attempt answered with a photo-only or video-only count. Answer with the "
    "album size from immich_albums or an immich_count without media_type."
)
# An answer past either limit gets a retry: a 2B model that rambles or dumps
# a whole list usually also drifts off the question.
MAX_LINES, MAX_CHARS = 6, 400


def too_long(answer):
    lines = [l for l in answer.splitlines() if l.strip()]
    return len(lines) > MAX_LINES or len(answer) > MAX_CHARS


def numbers(text):
    """Numbers of two or more digits, thousands separators removed."""
    found = (re.sub(r"[.,]", "", m) for m in NUMBER.findall(text))
    return {n.lstrip("0") or "0" for n in found if len(n) >= 2}


def count_sources(calls):
    """Numbers each kind of count result supports, from the agent's own calls:
    {"image": {...}, "video": {...}, "items": {...}} plus the calls behind them."""
    found = {"image": {}, "video": {}, "items": {}}

    def add(kind, value, call):
        if isinstance(value, int) and not isinstance(value, bool):
            found[kind].setdefault(str(value), call)

    for name, args, result in calls:
        try:
            data = json.loads(result)
        except (json.JSONDecodeError, TypeError):
            continue
        if not isinstance(data, dict):
            continue
        call = f"{name} {json.dumps(args, ensure_ascii=False)}"
        if name == "immich_overview":
            add("image", data.get("photos"), call)
            add("video", data.get("videos"), call)
            add("items", data.get("total"), call)
        elif name == "immich_count" and args.get("group_by", "total") == "total":
            add({"image": "image", "video": "video"}.get(args.get("media_type"), "items"),
                data.get("total"), call)
        elif name == "immich_album":
            add("items", data.get("assets"), call)
        elif name == "immich_albums":
            for album in data.get("albums") or []:
                if isinstance(album, dict):
                    add("items", album.get("assets"), call)
    return found


def media_problem(asks_for, calls, answer):
    """The answer's count must come from a result of the asked kind: a photos
    question from a media_type "image" count (or the overview's photo total),
    an items question from album sizes or an unfiltered count. Place rankings
    and other kinds of question are not checked."""
    kind = {"photos": "image", "videos": "video", "items": "items"}.get(asks_for)
    if kind is None:
        return None
    sources = count_sources(calls)
    said = numbers(answer)
    if not said and not re.search(r"\d", answer):
        return RETRY_NO_COUNT.format(what=asks_for)
    if said & set(sources[kind]):
        return None
    counted = any(sources[k] for k in sources)
    if kind == "items":
        if not counted or not said & (set(sources["image"]) | set(sources["video"])):
            return None
        return RETRY_ITEMS
    if sources[kind]:
        value, call = next(iter(sources[kind].items()))
        return RETRY_SOURCE.format(what=asks_for, call=call, value=value)
    if counted:
        return RETRY_MEDIA.format(what=asks_for, media=kind)
    return None


def run_agent(question, prompt, timeout):
    """One local run. Returns (answer, tool_text, calls, error)."""
    args = [ASK, "--mode", "json"]
    if prompt:
        args += ["--append-system-prompt", prompt]
    try:
        proc = subprocess.run(
            args + [question],
            # omp -p reads piped stdin as extra prompt; ours is the JSON-RPC
            # pipe, which never closes, so it would wait forever.
            stdin=subprocess.DEVNULL,
            capture_output=True, text=True, timeout=timeout,
        )
    except subprocess.TimeoutExpired:
        return "", "", [], f"The local photo agent did not answer within {int(timeout)}s."
    answer, tool_text, order, started, results = "", [], [], {}, {}
    for line in proc.stdout.splitlines():
        try:
            event = json.loads(line)
        except json.JSONDecodeError:
            continue
        kind = event.get("type")
        if kind == "tool_execution_start":
            name = str(event.get("toolName", "")).removeprefix("mcp__")
            order.append(event.get("toolCallId"))
            started[event.get("toolCallId")] = (name, event.get("args") or {})
        elif kind == "tool_execution_end":
            text = "".join(
                part.get("text", "") for part in (event.get("result") or {}).get("content") or []
                if isinstance(part, dict) and part.get("type") == "text")
            tool_text.append(text)
            results[event.get("toolCallId")] = text
        elif kind == "message_end":
            msg = event.get("message") or {}
            if msg.get("role") == "assistant":
                text = "".join(
                    p.get("text", "") for p in msg.get("content") or []
                    if isinstance(p, dict) and p.get("type") == "text"
                ).strip()
                if text:
                    answer = text
    # (tool name, args, result text), in call order.
    calls = [started[cid] + (results.get(cid, ""),) for cid in order]
    if not answer:
        return "", "", calls, ("The local photo agent failed (exit %d). It runs on the desktop "
                               "with Ollama and Immich; check it with the immich_status tool." % proc.returncode)
    return answer, "\n".join(tool_text), calls, None


def answer_part(question, asks_for, policy, deadline):
    """Best of at most two runs. Returns (answer, ungrounded, error)."""
    best, notes = None, []
    for _ in range(2):
        left = deadline - time.monotonic()
        if left < 15:
            break
        prompt = "\n\n".join(x for x in [policy] + notes if x)
        answer, tool_text, calls, error = run_agent(question, prompt, min(RUN_CAP, left))
        if error:
            best = best or (None, [], error, None)
            notes = []
            continue
        ungrounded = sorted(numbers(answer) - numbers(tool_text) - numbers(question))
        mixed = media_problem(asks_for, calls, answer)
        rank = (mixed is not None, len(ungrounded), too_long(answer))
        if best is None or best[0] is None or rank < best[3]:
            best = (answer, ungrounded, None, rank)
        if rank == (False, 0, False):
            break
        notes = [n for n in (
            mixed,
            RETRY_UNGROUNDED.format(nums=", ".join(ungrounded)) if ungrounded else None,
            RETRY_LONG if too_long(answer) else None,
        ) if n]
    if best is None:
        return None, [], "The local photo agent ran out of time."
    return best[:3]


def ask_photos(question, local=False):
    """Classify, answer each part, check. `local` (`immich ask`) skips
    the cloud policy and the redaction: the answer stays on this machine."""
    if os.path.exists(GAME_STATE):
        return ("The private photo agent is off: game mode is on and the GPU is "
                "reserved. Ask the user whether to turn it off (game_mode off), then retry.", True)
    deadline = time.monotonic() + BUDGET
    parts = classify(question)
    lines, flagged, failures = [], [], []
    for part, asks_for in parts:
        answer, ungrounded, error = answer_part(part, asks_for, "" if local else POLICY, deadline)
        if answer is None:
            failures.append(error)
            if len(parts) > 1:
                lines.append(f"{part} -> no answer ({error})")
            continue
        lines.append(answer)
        flagged += ungrounded
    if not lines:
        return (failures[0], True)
    out = "\n".join(lines) if local else redact("\n".join(lines))
    if flagged:
        out += ("\n\nWarning: these numbers appear in no tool result and may be "
                "wrong: " + ", ".join(sorted(set(flagged))) + ".")
    if not local:
        out += ("\n\n(Answered by the local Immich agent; names, files, links, "
                "IDs and coordinates are redacted before leaving the machine.)")
    return (out, False)


TOOLS = [
    {
        "name": "ask_photos",
        "description": (
            "Ask the user's private photo library (Immich) a question in plain "
            "language, e.g. how many photos, which albums, what was taken where or "
            "when. A local model on the user's machine looks it up and returns a "
            "short, redacted text answer: no images, people's names, file names, "
            "links or coordinates. Ask exactly one simple thing per call: split a "
            "question with several parts into separate calls (the local model can "
            "drop the second part). Say \"photos\", \"videos\" or \"items\" "
            "explicitly; album sizes are items (photos + videos)."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {"question": {"type": "string", "description": "One question about the photo library."}},
            "required": ["question"],
        },
    },
    {
        "name": "immich_status",
        "description": (
            "Health of the user's Immich on this machine: containers, GPU and game "
            "mode, free disk, job queues with work, the latest folder import and "
            "album-filing proposal counts. Read-only."
        ),
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "check_folder",
        "description": (
            "Crosscheck a local folder (or Google Takeout export) against Immich "
            "without changing anything: hashes every file and reports how many "
            "would upload, how many the server already has, and local duplicates. "
            "Takes about a minute per 15 GB."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {"path": {"type": "string", "description": "Absolute path of the folder."}},
            "required": ["path"],
        },
    },
    {
        "name": "upload_folder",
        "description": (
            "Start uploading a local folder to Immich. Only when the user asked for "
            "this upload. It returns at once: a dialog on the user's desktop shows "
            "the dry-run summary and nothing uploads until the user clicks Yes. "
            "Follow up with immich_status (latest import)."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {"path": {"type": "string", "description": "Absolute path of the folder."}},
            "required": ["path"],
        },
    },
    {
        "name": "check_takeout",
        "description": (
            "Read-only check of a Google Takeout folder that is extracted one zip "
            "part at a time: pairs photos with their JSON sidecars, asks Immich "
            "which photos it already has, and reports how many server assets would "
            "get the sidecar's location and how many local media files could be "
            "deleted to free space (JSON is never deleted). Run it after each "
            "upload_folder of a Takeout part."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {"path": {"type": "string", "description": "Absolute path of the Takeout folder."}},
            "required": ["path"],
        },
    },
    {
        "name": "apply_takeout",
        "description": (
            "Only when the user asked: sets Takeout sidecar locations on Immich "
            "assets that have no GPS and deletes local media files the server "
            "already has, keeping every JSON. It returns at once: a dialog on the "
            "user's desktop shows the plan and nothing changes until the user "
            "clicks Yes. Run check_takeout afterwards to see what is left."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {"path": {"type": "string", "description": "Absolute path of the Takeout folder."}},
            "required": ["path"],
        },
    },
    {
        "name": "propose_albums",
        "description": (
            "Group the user's photos that are in no album into proposals for "
            "existing albums, and return the counts. Nothing changes in Immich: "
            "the user reviews and applies the proposals themselves "
            "(`immich albums review`, then `immich albums apply`)."
        ),
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "game_mode",
        "description": (
            "Game mode frees the GPU for games: on unloads the local models, stops "
            "Immich machine learning and pauses its GPU queues (ask_photos and smart "
            "search stop working); off restores them. Use on/off only when the user "
            "asked; status is read-only."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {"action": {"type": "string", "enum": ["status", "on", "off"]}},
            "required": ["action"],
        },
    },
]

# Folders an import must never point at: the library itself and secrets.
FORBIDDEN = [os.path.realpath(p) for p in (
    "/mnt/nas/immich",
    os.path.expanduser("~/.local/share/immich"),
    os.path.expanduser("~/.config"),
    os.path.expanduser("~/.local/state"),
)]


def run_cmd(argv, timeout):
    """Run one of the owner's scripts; (text, is_error)."""
    if not argv[0]:
        return ("This tool is not set up on this host.", True)
    try:
        proc = subprocess.run(argv, capture_output=True, text=True, timeout=timeout,
                              stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return ("Timed out after %d s. Ask the user to run it in a terminal "
                "with the `immich` command." % timeout, True)
    out = (proc.stdout.strip() + ("\n" + proc.stderr.strip() if proc.stderr.strip() else "")).strip()
    return (out or "(no output)", proc.returncode != 0)


def folder(path):
    """Validated absolute folder path, or (None, error)."""
    path = str(path or "").strip()
    if not path.startswith("/"):
        return None, "path must be an absolute folder path"
    real = os.path.realpath(path)
    if not os.path.isdir(real):
        return None, "not a folder: " + path
    for bad in FORBIDDEN:
        if real == bad or real.startswith(bad + os.sep):
            return None, "that folder is off limits"
    return real, None


def desktop_env():
    """systemd-run --setenv flags so a transient unit can show a dialog."""
    return ["--setenv=" + k + "=" + os.environ[k] for k in
            ("WAYLAND_DISPLAY", "DISPLAY", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS")
            if os.environ.get(k)]


def report_only(text):
    """Keep immich-go's summary tables; drop log paths and progress lines."""
    keep = [line for line in text.splitlines() if not line.startswith("immich import: full log")]
    return "\n".join(keep).strip()


def call_tool(name, args):
    if name == "ask_photos":
        question = str(args.get("question", "")).strip()
        return ask_photos(question) if question else ("question is required", True)
    if name == "immich_status":
        return run_cmd([STATUS_CMD, "status"], 60)
    if name == "check_folder":
        real, err = folder(args.get("path"))
        if err:
            return (err, True)
        text, is_error = run_cmd([IMPORT_CMD, "check", real], 270)
        return (report_only(text), is_error)
    if name == "upload_folder":
        real, err = folder(args.get("path"))
        if err:
            return (err, True)
        if not (os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")):
            return ("No desktop session here, so the confirmation dialog cannot show. "
                    "Ask the user to run `immich import upload` in a terminal.", True)
        unit = "immich-import-%d" % int(time.time())
        text, is_error = run_cmd(["systemd-run", "--user", "--quiet", "--collect", "--unit=" + unit]
                                 + desktop_env() + [IMPORT_CMD, "upload", real], 30)
        if is_error:
            return ("Could not start the upload: " + text, True)
        return ("Started. A dry run is running; then a dialog on the user's desktop asks "
                "to upload. Nothing uploads until the user clicks Yes. Check "
                "immich_status (latest import) for the outcome.", False)
    if name in ("check_takeout", "apply_takeout"):
        real, err = folder(args.get("path"))
        if err:
            return (err, True)
        if name == "check_takeout":
            return run_cmd([TAKEOUT_CMD, "check", real], 270)
        if not (os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")):
            return ("No desktop session here, so the confirmation dialog cannot show. "
                    "Ask the user to run `immich takeout apply` in a terminal.", True)
        text, is_error = run_cmd(["systemd-run", "--user", "--quiet", "--collect",
                                  "--unit=immich-takeout-%d" % int(time.time())]
                                 + desktop_env() + [TAKEOUT_CMD, "apply", "--dialog", real], 30)
        if is_error:
            return ("Could not start: " + text, True)
        return ("Started. It hashes the media, then a dialog on the user's desktop shows "
                "the plan; nothing changes until the user clicks Yes. Run check_takeout "
                "afterwards to see what is left.", False)
    if name == "propose_albums":
        text, is_error = run_cmd([ALBUMS_CMD, "propose"], 270)
        if is_error:
            return (text, True)
        summary = "\n".join(line for line in text.splitlines() if not line.startswith("Next:"))
        return (summary + "\nThe user reviews them with `immich albums review` and "
                "applies with `immich albums apply`; nothing changes until then.", False)
    if name == "game_mode":
        action = str(args.get("action", ""))
        if action not in ("status", "on", "off"):
            return ("action must be status, on or off", True)
        return run_cmd([GAME_CMD, action], 120)
    return None


def reply(msg_id, result=None, error=None):
    out = {"jsonrpc": "2.0", "id": msg_id}
    if error is not None:
        out["error"] = error
    else:
        out["result"] = result
    sys.stdout.write(json.dumps(out) + "\n")
    sys.stdout.flush()


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            continue
        method, msg_id = msg.get("method"), msg.get("id")
        if msg_id is None:
            continue  # notifications (initialized, cancelled) need no reply
        if method == "initialize":
            version = msg.get("params", {}).get("protocolVersion", "2025-06-18")
            reply(msg_id, {
                "protocolVersion": version,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "immich-private", "version": "1.0"},
            })
        elif method == "ping":
            reply(msg_id, {})
        elif method == "tools/list":
            reply(msg_id, {"tools": TOOLS})
        elif method == "tools/call":
            params = msg.get("params", {})
            result = call_tool(params.get("name"), params.get("arguments") or {})
            if result is None:
                reply(msg_id, error={"code": -32602, "message": "unknown tool"})
                continue
            text, is_error = result
            reply(msg_id, {"content": [{"type": "text", "text": text}], "isError": is_error})
        else:
            reply(msg_id, error={"code": -32601, "message": "method not found"})


if __name__ == "__main__":
    if sys.argv[1:2] == ["--ask"]:
        # `immich ask`: the same checked pipeline, answer kept local.
        text, is_error = ask_photos(" ".join(sys.argv[2:]).strip() or sys.exit("usage: immich ask QUESTION"), local=True)
        print(text)
        sys.exit(1 if is_error else 0)
    main()
