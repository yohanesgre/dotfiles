"""immich albums: file assets that are in no album into albums that exist.

  propose  group the key owner's unalbumed assets into events and trips and
           suggest, for each group, the existing album that already holds
           photos from the same days
  review   serve a review page on 127.0.0.1: pick the album, write a note for
           the local model (add to an album, split by day, merge, skip),
           confirm what it understood, approve
  apply    add the approved groups to their albums after a y/N confirmation

No album is ever created, renamed or removed: the user decides which albums
exist, this tool only adds assets to them. Grouping is plain rules: the most
common city is home; at home a gap of more than --home-gap hours starts a new
event, away from home shots up to --away-gap hours apart in one country form
a trip. Groups smaller than --min are not proposed (they stay in Timeline).

Everything stays on this machine: the Immich API and Ollama on 127.0.0.1,
state in ~/.local/state/immich-albums (0600). Notes are read by the local
model only, and nothing it says is acted on until the user confirms it on the
page. Stdlib only.
"""

import argparse
import collections
import datetime as dt
import http.server
import json
import os
import re
import secrets
import signal
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

API = os.environ.get("IMMICH_URL", "http://127.0.0.1:2283") + "/api"
OLLAMA = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434")
MODEL = os.environ["IMMICH_ASK_MODEL"]
KEY_FILE = os.environ["IMMICH_KEY_FILE"]
GAME_STATE = os.environ["GAME_MODE_STATE"]
PAGE = os.environ["IMMICH_ALBUMS_PAGE"]
STATE = os.environ.get(
    "IMMICH_ALBUMS_STATE", os.path.expanduser("~/.local/state/immich-albums")
)
FILE = os.path.join(STATE, "proposals.json")
# A running review page owns the proposals in memory and saves them on every
# click; this file (pid and URL) lets propose/apply refuse meanwhile and the
# panel widget find the page.
REVIEW = os.path.join(STATE, "review.json")

STRIP = 8  # thumbnails shown per card before "show all"
NOTE_MAX = 1000
MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()
STRUCTURE = ("none", "split_by_day", "merge_previous", "merge_next")
TARGET = ("unchanged", "album", "no_album")


# --- Immich -----------------------------------------------------------------


def key():
    with open(KEY_FILE) as handle:
        return handle.read().strip()


def immich(method, path, body=None, raw=False, timeout=30):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(API + path, data=data, method=method)
    req.add_header("x-api-key", key())
    if data is not None:
        req.add_header("content-type", "application/json")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return (resp.headers.get("content-type"), resp.read()) if raw else json.load(resp)


def search(query):
    """All assets matching a metadata search, every page."""
    out, page = [], 1
    while page:
        res = immich("POST", "/search/metadata", query | {"size": 1000, "page": page})["assets"]
        out.extend(res["items"])
        page = int(res["nextPage"]) if res.get("nextPage") else None
    return out


def unalbumed():
    """The key owner's timeline assets that are in no album."""
    out = []
    for a in search({"isNotInAlbum": True, "withExif": True}):
        if a.get("visibility", "timeline") != "timeline" or a.get("isTrashed"):
            continue
        exif = a.get("exifInfo") or {}
        out.append(
            {
                "id": a["id"],
                # localDateTime is wall-clock time with a fake Z.
                "t": a["localDateTime"][:19],
                "type": a["type"],
                "city": exif.get("city") or None,
                "country": exif.get("country") or None,
            }
        )
    out.sort(key=lambda a: (a["t"], a["id"]))
    return out


def album_name(text):
    """A safe album name: no slashes (Immich drops them from folder names) or
    control characters, single spaces, at most 100 characters."""
    text = re.sub(r"[/\\\x00-\x1f]", " ", str(text))
    return " ".join(text.split())[:100].strip()


def albums():
    """Existing albums the key owner can see: id -> {id, name, shared}."""
    out = {}
    for album in immich("GET", "/albums"):
        out[album["id"]] = {
            "id": album["id"],
            "name": album["albumName"].strip(),
            # `shared` is true when another account has access; albumUsers is
            # not a reliable signal on its own.
            "shared": bool(album.get("shared")),
        }
    return out


def day_index(known):
    """Calendar day -> Counter(album id) over the assets already in albums."""
    days = collections.defaultdict(collections.Counter)
    for album_id in known:
        for a in search({"albumIds": [album_id]}):
            days[a["localDateTime"][:10]][album_id] += 1
    return days


# --- State ------------------------------------------------------------------


def load():
    try:
        with open(FILE) as handle:
            state = json.load(handle)
    except FileNotFoundError:
        sys.exit("immich albums: no proposals yet; run 'immich albums propose' first.")
    if state.get("version") != 2:
        sys.exit("immich albums: proposals are from the old version; run 'immich albums propose'.")
    return state


def save(state):
    os.makedirs(STATE, mode=0o700, exist_ok=True)
    tmp = FILE + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as handle:
        json.dump(state, handle, ensure_ascii=False, indent=1)
    os.replace(tmp, FILE)


def review_running():
    """The live review page's {pid, url}, or None."""
    try:
        with open(REVIEW) as handle:
            info = json.load(handle)
        os.kill(int(info["pid"]), 0)
        return info
    except (OSError, ValueError, KeyError, TypeError):
        return None


def refuse_while_review(what):
    if review_running():
        sys.exit(
            f"immich albums: a review page is running; stop it (Ctrl-C, or the "
            f"panel's Stop) before {what}, or it would overwrite the result."
        )


def game_mode():
    return os.path.exists(GAME_STATE)


# --- Grouping ---------------------------------------------------------------


def when(a):
    return dt.datetime.fromisoformat(a["t"])


def group(assets, home, home_gap, away_gap):
    groups, cur = [], None
    for a in assets:
        away = a["city"] is not None and a["city"] not in home
        if cur is not None:
            mode = cur["away"] if a["city"] is None else away
            hours = (when(a) - when(cur["items"][-1])).total_seconds() / 3600
            new = mode != cur["away"] or hours > (away_gap if cur["away"] else home_gap)
            if cur["away"] and a["country"] and cur["country"] and a["country"] != cur["country"]:
                new = True
            if not new:
                cur["items"].append(a)
                cur["country"] = cur["country"] or a["country"]
                continue
            away = mode
        cur = {"away": away, "country": a["country"], "items": [a]}
        groups.append(cur)
    return groups


def place(items):
    cities = collections.Counter(a["city"] for a in items if a["city"])
    countries = collections.Counter(a["country"] for a in items if a["country"])
    if cities:
        city, n = cities.most_common(1)[0]
        if n >= 0.6 * sum(cities.values()):
            return city
    if countries:
        return countries.most_common(1)[0][0]
    return "Unknown place"


def date_label(start, end):
    m1, m2 = MONTHS[start.month - 1], MONTHS[end.month - 1]
    if start.date() == end.date():
        return f"{start.day} {m1} {start.year}"
    if (start.year, start.month) == (end.year, end.month):
        return f"{start.day}-{end.day} {m1} {start.year}"
    if start.year == end.year:
        return f"{start.day} {m1} - {end.day} {m2} {start.year}"
    return f"{start.day} {m1} {start.year} - {end.day} {m2} {end.year}"


def describe(p, days=None):
    """Recompute the derived fields of a proposal from its assets."""
    items = p["assets"]
    p["place"] = place(items)
    p["start"], p["end"] = items[0]["t"], items[-1]["t"]
    p["dates"] = date_label(when(items[0]), when(items[-1]))
    p["count"] = len(items)
    p["videos"] = sum(a["type"] == "VIDEO" for a in items)
    p["days"] = len({a["t"][:10] for a in items})
    if days is not None:
        votes = collections.Counter()
        for day in {a["t"][:10] for a in items}:
            votes.update(days.get(day, {}))
        # Every album with photos from these days is a candidate; the one
        # with the most is the suggestion that pre-fills the pick.
        p["candidates"] = [{"album": i, "matches": n} for i, n in votes.most_common(5)]
        p["suggestion"] = p["candidates"][0] if p["candidates"] else None
    return p


def fresh(assets, away, days, **keep):
    p = {
        "key": assets[0]["id"],
        "away": away,
        "assets": assets,
        "status": "pending",
        "target": None,
        "note": "",
        "plan": None,
        "pinned": False,
        "excluded": [],
    }
    describe(p, days)
    p.update(keep)
    ids = {a["id"] for a in assets}
    p["excluded"] = [i for i in p["excluded"] if i in ids]
    if p["target"] is None and p.get("suggestion"):
        p["target"] = p["suggestion"]["album"]
    return p


def samples(items, n):
    pool = [a for a in items if a["type"] == "IMAGE"] or items
    if len(pool) <= n:
        return [a["id"] for a in pool]
    step = (len(pool) - 1) / (n - 1)
    return [pool[round(i * step)]["id"] for i in range(n)]


def prune(state, days):
    """Drop items that left "no album" since `propose` (filed by hand, an
    import that added them to an album, trashed): the page shows only what
    `apply` would still add. Empty groups go; the rest are re-described.
    Returns how many items were dropped."""
    free = {a["id"] for a in unalbumed()}
    dropped, groups = 0, []
    for p in state["groups"]:
        keep = [a for a in p["assets"] if a["id"] in free]
        if len(keep) != len(p["assets"]):
            dropped += len(p["assets"]) - len(keep)
            p["excluded"] = [i for i in p.get("excluded", []) if i in free]
            if not keep:
                continue
            p["assets"] = keep
            describe(p, days)
        groups.append(p)
    state["groups"] = groups
    return dropped


def visible(state):
    return [
        p for p in state["groups"]
        if p["count"] >= state["min"] or p.get("pinned") or p.get("batch")
    ]


def batch_small(groups, minimum, days, old):
    """Join runs of neighbouring groups under `minimum` items that fall in the
    same calendar month into one "loose photos" proposal, so leftovers reach
    the review page without hundreds of tiny cards. Groups with returned
    (left-out) photos keep their own card. A batch whose assets are exactly
    the same as last time keeps its note, album and status."""
    out, run = [], []

    def flush():
        if not run:
            return
        prev = old.get(run[0]["key"])
        assets = [a for p in run for a in p["assets"]]
        keep = {
            "note": "\n".join(p["note"] for p in run if p.get("note")),
            "target": next((p["target"] for p in run if p.get("target")), None),
            "excluded": [i for p in run for i in p.get("excluded", [])],
        }
        if prev and [a["id"] for a in prev["assets"]] == [a["id"] for a in assets]:
            keep |= {
                "note": prev.get("note", ""),
                "target": prev.get("target"),
                "status": prev.get("status", "pending"),
            }
        out.append(fresh(assets, any(p["away"] for p in run), days, batch=True, **keep))
        run.clear()

    for p in groups:
        small = p["count"] < minimum and not p.get("pinned")
        if small and run and run[0]["start"][:7] != p["start"][:7]:
            flush()
        if small:
            run.append(p)
        else:
            flush()
            out.append(p)
    flush()
    return out


# --- propose ----------------------------------------------------------------


def cmd_propose(args):
    refuse_while_review("propose")
    old, applied, home, prev_delete = {}, [], args.home, []
    try:
        with open(FILE) as handle:
            prev = json.load(handle)
        if prev.get("version") == 2:
            old = {p["key"]: p for p in prev["groups"]}
            applied = prev.get("applied", [])
            prev_delete = prev.get("delete", [])
        home = args.home or prev.get("home")
    except FileNotFoundError:
        pass

    print("Reading assets in no album and the albums you have ...", flush=True)
    assets = unalbumed()
    if not assets:
        print("Every asset is already in an album.")
        return
    known = albums()
    days = day_index(known)
    if not home:
        top = collections.Counter(a["city"] for a in assets if a["city"]).most_common(1)
        home = [top[0][0]] if top else []

    # Left-out items stay left out across re-runs, whichever group they
    # land in; once their group is applied they come back for review.
    left_out = {i for p in old.values() for i in p.get("excluded", [])}
    # Items left out of a group that was then applied are owed a review:
    # any group holding one is shown, however small.
    returned = {i for p in applied for i in p.get("excluded", [])}
    groups = []
    for g in group(assets, set(home), args.home_gap, args.away_gap):
        keep = {"excluded": [a["id"] for a in g["items"] if a["id"] in left_out]}
        prev = old.get(g["items"][0]["id"])
        if prev:
            # The note and the chosen album survive a re-run; an approval
            # survives only while the group has exactly the same assets.
            same = [a["id"] for a in prev["assets"]] == [a["id"] for a in g["items"]]
            keep |= {"note": prev.get("note", ""), "target": prev.get("target")}
            if keep["target"] not in known:
                keep["target"] = None
            if same:
                keep["status"] = prev.get("status", "pending")
        if any(a["id"] in returned for a in g["items"]):
            keep["pinned"] = True
        groups.append(fresh(g["items"], g["away"], days, **keep))
    if args.batch:
        groups = batch_small(groups, args.min, days, old)

    # Delete marks live on the state, not on a group, so applying, merging,
    # splitting or regrouping never drops one; only assets still in no album
    # keep theirs.
    free = {a["id"] for a in assets}
    marked = [i for i in prev_delete if i in free]
    state = {
        "version": 2,
        "delete": marked,
        "created": dt.datetime.now().isoformat(timespec="seconds"),
        "min": args.min,
        "home": home,
        "home_gap": args.home_gap,
        "away_gap": args.away_gap,
        "groups": groups,
        "applied": applied,
    }
    save(state)
    shown = visible(state)
    print(
        f"{len(shown)} proposals ({sum(p['count'] for p in shown)} of {len(assets)} items), "
        f"{sum(1 for p in shown if p.get('suggestion'))} with a suggested album, "
        f"{sum(1 for p in shown if p.get('batch'))} of them monthly batches of small groups"
        + (f"; {len(groups) - len(shown)} smaller groups stay in Timeline." if len(groups) > len(shown) else ".")
    )
    print("Next: immich albums review")


# --- Restructuring ----------------------------------------------------------


def index_of(state, key):
    return next((n for n, p in enumerate(state["groups"]) if p["key"] == key), None)


def neighbour(state, i, step):
    groups, shown = state["groups"], {p["key"] for p in visible(state)}
    j = i + step
    while 0 <= j < len(groups):
        if groups[j]["key"] in shown:
            return j
        j += step
    return None


def merge(state, key, step, days):
    """Join a proposal with the next (step 1) or previous (step -1) one, and
    any small groups between them. Returns the merged key or an error."""
    i = index_of(state, key)
    if i is None:
        return None, "unknown proposal"
    j = neighbour(state, i, step)
    if j is None:
        return None, "no proposal " + ("after" if step > 0 else "before") + " this one"
    lo, hi = min(i, j), max(i, j)
    parts = state["groups"][lo : hi + 1]
    notes = [p["note"] for p in parts if p.get("note")]
    merged = fresh(
        [a for p in parts for a in p["assets"]],
        any(p["away"] for p in parts),
        days,
        target=next((p["target"] for p in parts if p.get("target")), None),
        note="\n".join(notes),
        pinned=any(p.get("pinned") for p in parts),
        batch=any(p.get("batch") for p in parts),
        excluded=[i for p in parts for i in p.get("excluded", [])],
    )
    state["groups"][lo : hi + 1] = [merged]
    return merged["key"], None


def split(state, key, days):
    """One proposal per calendar day. Returns the new keys or an error."""
    i = index_of(state, key)
    if i is None:
        return None, "unknown proposal"
    p = state["groups"][i]
    by_day = collections.defaultdict(list)
    for a in p["assets"]:
        by_day[a["t"][:10]].append(a)
    if len(by_day) < 2:
        return None, "all items are from one day"
    pieces = [
        fresh(by_day[d], p["away"], days, target=p.get("target"), pinned=True,
              excluded=p.get("excluded", []))
        for d in sorted(by_day)
    ]
    state["groups"][i : i + 1] = pieces
    return [q["key"] for q in pieces], None


# --- Notes and the local model ----------------------------------------------

PROMPT = """You read a note that the owner of a photo library wrote about one
group of photos, and say what it asks for. The note may be in English or
Indonesian.

The group: {count} photos and videos, {dates}, taken in {place}, {days} day(s).
The owner's existing albums:
{albums}

Fill in, in this order:
- question: true if the note asks something (for example "are these in an
  album yet?", "which album has photos from these days?"), false if it only
  gives instructions. A note can do both.
- album_in_note: the album name the note talks about, copied exactly as the
  note writes it; "" if the note names no album.
- structure: "split_by_day" if the note asks to split the group (per day,
  separate days); "merge_previous" or "merge_next" if it asks to join it with
  the group before or after; otherwise "none".
- target: "album" if the note says the photos belong in or go to an album,
  or the note is just an album name; "no_album" if it says to skip them,
  leave them out, or keep them out of albums; otherwise "unchanged".
- new_album: true if the note asks to make or create a new album.
- other_request: true if the note also asks for anything else (for example
  to create, rename or delete an album, or to move single photos). A
  question is not an other_request.

Examples (album names here are made up):
- "this belongs to Holiday 2024" -> album_in_note "Holiday 2024", structure
  none, target album, other_request false
- "masuk album School" -> album_in_note "School", structure none, target album
- "pisah per hari" -> album_in_note "", structure split_by_day, target unchanged
- "skip, random photos" -> album_in_note "", structure none, target no_album
- "gabung dengan yang sebelumnya, masuk Garden" -> album_in_note "Garden",
  structure merge_previous, target album
- "make a new album called Trips" -> album_in_note "Trips", structure none,
  target unchanged, other_request true
- "foto ini sudah ada albumnya belum?" -> question true, album_in_note "",
  structure none, target unchanged, other_request false

The note:
{note}"""


ANSWER = """The owner of a photo library asked a question in a note about one
group of photos. Answer it in one or two short sentences, in the language of
the note (English or Indonesian). Use only the facts below; if they do not
answer the question, say so. Do not guess, and write no other numbers than
the ones in the facts.

Facts:
{facts}

The note:
{note}"""


def facts(p, known, days):
    """What the code knows for sure about a group, for answering questions."""
    votes = collections.Counter()
    for day in {a["t"][:10] for a in p["assets"]}:
        votes.update(days.get(day, {}))
    lines = [
        f"None of the {p['count']} items in this group is in any album yet; "
        "that is why the group is listed here.",
        f"They are {p['count'] - p['videos']} photos and {p['videos']} videos, taken "
        f"{p['dates']} in {p['place']}, over {p['days']} day(s), "
        + ("away from home." if p["away"] else "at home."),
    ]
    if p.get("excluded"):
        lines.append(
            f"The owner left out {len(p['excluded'])} of them; those stay in no album "
            "and come back in the next review."
        )
    if p.get("delete"):
        lines.append(
            f"The owner marked {len(p['delete'])} of them to be moved to the trash "
            "when apply runs."
        )
    target = known.get(p.get("target"))
    if target:
        lines.append(
            f"The album picked for it on the page is {target['name']}"
            + (", a shared album (the other account sees what is added)." if target["shared"] else ".")
            + (" It is approved." if p["status"] == "approved" else " It is not approved yet.")
        )
    else:
        lines.append("No album is picked for it yet.")
    near = [(known[i]["name"], n) for i, n in votes.most_common(3) if i in known]
    if near:
        lines.append(
            "Albums that already hold other photos from these same days: "
            + "; ".join(f"{name} ({n} items)" for name, n in near) + "."
        )
    else:
        lines.append("No album holds photos from these days.")
    lines.append("Nothing is added to an album until the owner approves and runs apply.")
    return lines


def answer(p, known, days):
    """The local model answers a question in the note from the facts only.
    An answer with a number that is not in the facts is replaced by them."""
    lines = facts(p, known, days)
    text = "\n".join("- " + line for line in lines)
    res = ollama(
        "/api/chat",
        {
            "model": MODEL,
            "stream": False,
            "think": False,
            "keep_alive": "10m",
            "options": {"temperature": 0},
            "messages": [
                {"role": "user", "content": ANSWER.format(facts=text, note=p["note"])}
            ],
        },
    )
    reply = " ".join(res["message"]["content"].split())[:600]
    allowed = set(re.findall(r"\d+", text + " " + p["note"]))
    if not reply or not set(re.findall(r"\d+", reply)) <= allowed:
        return " ".join(lines)
    return reply


def ollama(path, body, timeout=180):
    req = urllib.request.Request(
        OLLAMA + path,
        data=json.dumps(body).encode(),
        headers={"content-type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)


def fold(text):
    return " ".join(str(text).casefold().split())


def match_album(named, note, known):
    """The existing album the note means. An album name written word for word
    in the note wins, the longest one that agrees with what the model read
    (a 2B model shortens names, and the short form can be another album's
    name); otherwise the model's reading must name or fit exactly one album.
    None when nothing fits."""
    by_name = {fold(a["name"]): a["id"] for a in known.values()}
    want, text = fold(named), fold(note)
    in_note = [
        n for n in by_name
        if len(n) >= 2 and re.search(r"(?<!\w)" + re.escape(n) + r"(?!\w)", text)
    ]
    agree = [n for n in in_note if not want or want in n or n in want]
    if agree:
        return by_name[max(agree, key=len)]
    if want in by_name:
        return by_name[want]
    if len(want) >= 3:
        hits = [n for n in by_name if want in n]
        if len(hits) == 1:
            return by_name[hits[0]]
    return None


def interpret(state, p, known, days):
    """The local model says what the note asks for; code checks the album
    against the real list. Returns a plan for the user to confirm."""
    names = sorted({a["name"] for a in known.values()}, key=str.casefold)
    prompt = PROMPT.format(
        count=p["count"], dates=p["dates"], place=p["place"], days=p["days"],
        albums="\n".join(f"- {n}" for n in names) or "- (none)",
        note=p["note"],
    )
    schema = {
        "type": "object",
        "properties": {
            "question": {"type": "boolean"},
            "album_in_note": {"type": "string"},
            "structure": {"type": "string", "enum": list(STRUCTURE)},
            "target": {"type": "string", "enum": list(TARGET)},
            "new_album": {"type": "boolean"},
            "other_request": {"type": "boolean"},
        },
        "required": ["question", "album_in_note", "structure", "target", "new_album", "other_request"],
    }
    res = ollama(
        "/api/chat",
        {
            "model": MODEL,
            "stream": False,
            "think": False,
            "keep_alive": "10m",
            "format": schema,
            "options": {"temperature": 0},
            "messages": [{"role": "user", "content": prompt}],
        },
    )
    out = json.loads(res["message"]["content"])
    plan = {
        "structure": out.get("structure") if out.get("structure") in STRUCTURE else "none",
        "target": out.get("target") if out.get("target") in TARGET else "unchanged",
        "album": None,
        "understood": not out.get("other_request"),
        "unknown_album": None,
        "answer": None,
        "new_album": None,
    }
    named = str(out.get("album_in_note") or "").strip()
    # Notes never create albums; a request for one is handed to the page's
    # New album button, with the name the note gave (if any) filled in.
    wants_new = bool(out.get("new_album")) or bool(
        re.search(r"\b(new|create|make|buat|bikin)\b.*\balbum", p["note"], re.I)
    )
    if wants_new:
        plan["new_album"] = album_name(named) if named and not match_album(named, "", known) else ""
        plan["understood"] = False
        plan["target"], plan["album"] = "unchanged", None
        named = ""
    # A model that names the album but forgets the target still means it;
    # an album it names must exist, or the plan is not understood.
    album = match_album(named, p["note"], known) if plan["target"] != "no_album" else None
    if album and plan["target"] != "no_album" and plan["understood"]:
        plan["target"], plan["album"] = "album", album
    elif named and not album and plan["target"] != "no_album":
        plan["understood"], plan["unknown_album"] = False, named[:100]
        if plan["target"] == "album":
            plan["target"] = "unchanged"
    elif plan["target"] == "album":
        plan["target"], plan["understood"] = "unchanged", False
    if plan["structure"] == "split_by_day" and p["days"] < 2:
        plan["structure"], plan["understood"] = "none", False
    # A "?" marks a question whatever the model says; a note that is only
    # questions (nothing after its last "?") asks for no action.
    note = p["note"].strip()
    asks = bool(out.get("question")) or "?" in note
    if note.endswith("?"):
        plan["structure"], plan["target"], plan["album"] = "none", "unchanged", None
        plan["unknown_album"] = None
    acts = plan["structure"] != "none" or plan["target"] != "unchanged"
    if asks:
        plan["answer"] = answer(p, known, days)
        # A pure question is answered, not misread: nothing to confirm.
        if not acts and not plan["unknown_album"] and not out.get("other_request"):
            plan["understood"] = True
    elif not acts:
        plan["understood"] = False
    return plan


def carry_out(state, key, plan, days):
    """Run a confirmed plan: restructure first, then set the album."""
    keys = [key]
    if plan["structure"] == "split_by_day":
        keys, err = split(state, key, days)
    elif plan["structure"] in ("merge_previous", "merge_next"):
        merged, err = merge(state, key, 1 if plan["structure"] == "merge_next" else -1, days)
        keys = [merged] if merged else None
    else:
        err = None
    if err:
        return err
    for k in keys:
        p = state["groups"][index_of(state, k)]
        p["plan"] = None
        if plan["target"] == "album":
            p["target"], p["status"] = plan["album"], "approved"
        elif plan["target"] == "no_album":
            p["target"], p["status"] = None, "skipped"
    return None


def unload():
    try:
        ollama("/api/generate", {"model": MODEL, "keep_alive": 0}, timeout=30)
    except Exception:
        pass


# --- review -----------------------------------------------------------------


def public(state, known):
    out, marked = [], set(state.get("delete", []))
    for p in visible(state):
        p["delete"] = [a["id"] for a in p["assets"] if a["id"] in marked]
        out.append(
            {
                k: p.get(k)
                for k in (
                    "key", "away", "place", "start", "end", "dates", "count", "videos",
                    "days", "status", "target", "suggestion", "candidates", "note", "plan", "batch",
                    "pinned", "excluded", "delete",
                )
            }
            | {
                "strip": samples(p["assets"], STRIP),
                "all": [a["id"] for a in p["assets"]],
                "video": [a["id"] for a in p["assets"] if a["type"] == "VIDEO"],
                "times": [a["t"] for a in p["assets"]],
            }
        )
    return {
        "proposals": out,
        "albums": sorted(known.values(), key=lambda a: a["name"].casefold()),
        "small": len(state["groups"]) - len(out),
        "delete_total": len(marked),
        "game_mode": game_mode(),
    }


class Review(http.server.BaseHTTPRequestHandler):
    token = ""
    state = None
    known = {}
    days = {}
    assets = set()

    def log_message(self, *_):
        pass

    def allowed(self):
        query = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
        host = (self.headers.get("host") or "").split(":")[0]
        ok = host in ("127.0.0.1", "localhost") and secrets.compare_digest(
            (query.get("t") or [""])[0], self.token
        )
        if not ok:
            self.send_error(403)
        return ok

    def send(self, code, ctype, body, cache=False):
        self.send_response(code)
        self.send_header("content-type", ctype)
        self.send_header("content-length", str(len(body)))
        self.send_header("cache-control", "private, max-age=3600" if cache else "no-store")
        self.send_header("referrer-policy", "no-referrer")
        self.end_headers()
        self.wfile.write(body)

    def json(self, obj, code=200):
        self.send(code, "application/json", json.dumps(obj, ensure_ascii=False).encode())

    def do_GET(self):
        if not self.allowed():
            return
        path = urllib.parse.urlsplit(self.path).path
        if path == "/":
            with open(PAGE, encoding="utf-8") as handle:
                self.send(200, "text/html; charset=utf-8", handle.read().encode())
        elif path == "/data":
            self.json(public(self.state, self.known))
        elif path.startswith(("/thumb/", "/preview/")):
            # Small thumbnails for the strip, Immich's large preview for the
            # full-screen viewer; only assets in a proposal are served.
            kind, asset_id = path[1:].split("/", 1)
            if asset_id not in self.assets:
                return self.send_error(404)
            size = "thumbnail" if kind == "thumb" else "preview"
            try:
                ctype, data = immich("GET", f"/assets/{asset_id}/thumbnail?size={size}", raw=True)
            except urllib.error.URLError:
                return self.send_error(502)
            self.send(200, ctype or "image/webp", data, cache=True)
        else:
            self.send_error(404)

    def reload(self):
        """Re-read the album list and day overlaps, e.g. after albums were made
        or removed in Immich, and drop items that are in an album now."""
        try:
            Review.known = albums()
            Review.days = day_index(Review.known)
            prune(self.state, Review.days)
        except urllib.error.URLError as e:
            return self.json({"error": f"Immich did not answer ({e.reason})"}, 502)
        for p in self.state["groups"]:
            describe(p, Review.days)
            if p.get("target") and p["target"] not in Review.known:
                p["target"], p["status"] = None, "pending"
        save(self.state)
        self.json(public(self.state, Review.known))

    def create_album(self, body):
        """The one place an album is created: the owner typed the name and
        confirmed it on the page. It starts empty; photos go in at apply."""
        name = album_name(body.get("name", ""))
        if not name:
            return self.json({"error": "the album needs a name"}, 400)
        try:
            Review.known = albums()
        except urllib.error.URLError as e:
            return self.json({"error": f"Immich did not answer ({e.reason})"}, 502)
        if any(a["name"].casefold() == name.casefold() for a in Review.known.values()):
            return self.json({"error": f'an album called "{name}" already exists; pick it instead'}, 400)
        try:
            album = immich("POST", "/albums", {"albumName": name})
        except urllib.error.HTTPError as e:
            return self.json({"error": f"Immich refused (HTTP {e.code})"}, 502)
        Review.known[album["id"]] = {"id": album["id"], "name": name, "shared": False}
        i = index_of(self.state, body.get("key"))
        if i is not None:
            p = self.state["groups"][i]
            p["target"], p["plan"] = album["id"], None
            if p["status"] == "approved":
                p["status"] = "pending"
        save(self.state)
        data = public(self.state, Review.known)
        data["created"] = {"id": album["id"], "name": name}
        self.json(data)

    def do_POST(self):
        if not self.allowed():
            return
        if self.headers.get("content-type", "").split(";")[0] != "application/json":
            return self.send_error(415)
        length = int(self.headers.get("content-length") or 0)
        try:
            body = json.loads(self.rfile.read(min(length, 65536)) or b"{}")
        except ValueError:
            return self.send_error(400)
        state = self.state
        path = urllib.parse.urlsplit(self.path).path
        if path == "/reload":
            return self.reload()
        if path == "/album":
            return self.create_album(body)
        i = index_of(state, body.get("key"))
        if i is None:
            return self.json({"error": "unknown proposal"}, 404)
        p = state["groups"][i]
        err = None
        if path == "/update":
            if "target" in body:
                if body["target"] is not None and body["target"] not in self.known:
                    return self.json({"error": "not an existing album"}, 400)
                p["target"] = body["target"]
                if p["target"] is None and p["status"] == "approved":
                    p["status"] = "pending"
            if body.get("status") in ("pending", "approved", "skipped"):
                if body["status"] == "approved" and not p["target"]:
                    return self.json({"error": "pick an album first"}, 400)
                gone = set(p.get("excluded", [])) | set(state.get("delete", []))
                if body["status"] == "approved" and all(a["id"] in gone for a in p["assets"]):
                    return self.json({"error": "every item is left out or marked to delete"}, 400)
                p["status"] = body["status"]
        elif path == "/exclude":
            # Excluded items stay in no album; they are regrouped and come
            # back in the next review after this group is applied.
            ids = {a["id"] for a in p["assets"]}
            chosen = [i for i in body.get("ids", []) if i in ids]
            now = set(p.get("excluded", []))
            now = now | set(chosen) if body.get("exclude", True) else now - set(chosen)
            p["excluded"] = [a["id"] for a in p["assets"] if a["id"] in now]
            if body.get("exclude", True):
                state["delete"] = [i for i in state.get("delete", []) if i not in chosen]
            if len(p.get("excluded", [])) >= p["count"] and p["status"] == "approved":
                p["status"] = "pending"
        elif path == "/delete":
            # A mark only: the assets go to the Immich trash when `apply`
            # runs and the owner answers its separate y/N.
            ids = {a["id"] for a in p["assets"]}
            chosen = {i for i in body.get("ids", []) if i in ids}
            marked = set(state.get("delete", []))
            marked = marked | chosen if body.get("delete", True) else marked - chosen
            state["delete"] = sorted(marked)
            if body.get("delete", True):
                p["excluded"] = [i for i in p.get("excluded", []) if i not in chosen]
            gone = set(p.get("excluded", [])) | set(state["delete"])
            if all(a["id"] in gone for a in p["assets"]) and p["status"] == "approved":
                p["status"] = "pending"
        elif path == "/note":
            p["note"] = str(body.get("note", ""))[:NOTE_MAX].strip()
            p["plan"] = None
            if p["note"]:
                if game_mode():
                    err = "game mode is on: the local model is off. Pick the album yourself, or turn game mode off."
                else:
                    try:
                        p["plan"] = interpret(state, p, self.known, self.days)
                    except (urllib.error.URLError, TimeoutError, ValueError, KeyError) as e:
                        err = f"the local model did not answer ({type(e).__name__})"
        elif path == "/confirm":
            if not p.get("plan"):
                return self.json({"error": "nothing to confirm"}, 400)
            err = carry_out(state, p["key"], p["plan"], self.days)
        elif path == "/discard":
            p["plan"] = None
        elif path == "/merge":
            _, err = merge(state, p["key"], -1 if body.get("dir") == "prev" else 1, self.days)
        elif path == "/split":
            _, err = split(state, p["key"], self.days)
        else:
            return self.send_error(404)
        save(state)
        data = public(state, self.known)
        if err:
            data["error"] = err
        self.json(data, 400 if err and path != "/note" else 200)


def cmd_review(args):
    if review_running():
        sys.exit("immich albums: a review page is already running: " + review_running()["url"])
    state = load()
    print("Reading your albums ...", flush=True)
    Review.known = albums()
    Review.days = day_index(Review.known)
    print("Dropping items that are in an album now ...", flush=True)
    dropped = prune(state, Review.days)
    if dropped:
        save(state)
        print(f"  {dropped} items left 'no album' since propose; not shown")
    Review.state = state
    Review.token = secrets.token_urlsafe(18)
    Review.assets = {a["id"] for p in state["groups"] for a in p["assets"]}
    server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), Review)
    url = f"http://127.0.0.1:{server.server_address[1]}/?t={Review.token}"
    print(f"Review page (this machine only): {url}")
    print("Changes save as you go. Ctrl-C to stop, then: immich albums apply", flush=True)
    fd = os.open(REVIEW, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as handle:
        json.dump({"pid": os.getpid(), "url": url}, handle)
    # `systemctl --user stop` sends SIGTERM; end the same way as Ctrl-C.
    signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt))
    if not args.no_open:
        subprocess.Popen(
            ["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
        )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print()
    finally:
        try:
            os.remove(REVIEW)
        except OSError:
            pass
        unload()


# --- status (for the panel widget) ------------------------------------------


def cmd_status(args):
    """Counts only, as JSON; reads local files, never Immich."""
    out = {"proposals": 0, "pending": 0, "approved": 0, "skipped": 0,
           "left_out": 0, "delete": 0, "created": None, "review": review_running()}
    try:
        with open(FILE) as handle:
            state = json.load(handle)
    except (OSError, ValueError):
        state = None
    if state and state.get("version") == 2:
        shown = visible(state)
        out["proposals"] = len(shown)
        for p in shown:
            out[p.get("status", "pending")] = out.get(p.get("status", "pending"), 0) + 1
            out["left_out"] += len(p.get("excluded", []))
        out["delete"] = len(state.get("delete", []))
        out["created"] = state.get("created")
    print(json.dumps(out))


# --- apply ------------------------------------------------------------------


def cmd_apply(args):
    refuse_while_review("apply")
    state = load()
    marked = set(state.get("delete", []))
    todo = [p for p in visible(state) if p["status"] == "approved" and p.get("target")]
    if not todo and not marked:
        print("Nothing approved or marked to delete. Use 'immich albums review' first.")
        return
    known = albums()
    free = {a["id"] for a in unalbumed()}
    if todo:
        add_to_albums(state, todo, known, free, marked)
    else:
        print("No approved groups to add to albums.")
    if marked:
        move_to_trash(state, marked, free)


def add_to_albums(state, todo, known, free, marked):
    plan = collections.defaultdict(list)
    for p in todo:
        out = set(p.get("excluded", [])) | marked
        ids = [a["id"] for a in p["assets"] if a["id"] in free and a["id"] not in out]
        if p["target"] not in known:
            print(f"skip  {p['dates']}: its album no longer exists; pick another")
        elif not ids:
            print(f"skip  {p['dates']}: all its items are in albums now")
        else:
            plan[p["target"]].append((p, ids))
    if not plan:
        return
    print()
    for album_id, parts in sorted(plan.items(), key=lambda kv: known[kv[0]]["name"].casefold()):
        album = known[album_id]
        total = sum(len(ids) for _, ids in parts)
        shared = "  (shared: the other account will see these)" if album["shared"] else ""
        print(f"  {album['name']}  +{total} items from {len(parts)} group(s){shared}")
        for p, ids in parts:
            left = len(p.get("excluded", []))
            doomed = sum(a["id"] in marked for a in p["assets"])
            gone = p["count"] - left - doomed - len(ids)
            extra = f", {gone} now elsewhere" if gone else ""
            extra += f", {left} left out (back next review)" if left else ""
            extra += f", {doomed} marked to delete (asked next)" if doomed else ""
            print(f"      {p['dates']}, {p['place']}: {len(ids)}{extra}")
    print(
        "\nAdd these items to the albums above? They are your existing albums; "
        "no new album is made.\n"
        "Files move to Albums/<album>/ on disk at the next storage migration (nightly 03:30)."
    )
    if input("[y/N] ").strip().lower() not in ("y", "yes"):
        print("No album changed.")
        return
    added, returned, days = 0, 0, None
    for album_id, parts in plan.items():
        name = known[album_id]["name"]
        ids = [i for _, part in parts for i in part]
        try:
            res = immich("PUT", f"/albums/{album_id}/assets", {"ids": ids}, timeout=120)
        except urllib.error.HTTPError as err:
            print(f"failed  {name}: HTTP {err.code}")
            continue
        ok = {r["id"] for r in res if r.get("success") or r.get("error") == "duplicate"}
        now = dt.datetime.now().isoformat(timespec="seconds")
        for p, _ in parts:
            p["applied"] = now
            # Left-out items come straight back as their own group to review,
            # in the same place, instead of waiting for a `propose` re-run.
            out = set(p.get("excluded", []))
            back = [a for a in p["assets"] if a["id"] in out and a["id"] in free]
            i = state["groups"].index(p)
            if back:
                if days is None:
                    days = day_index(known)
                state["groups"][i] = fresh(back, p["away"], days, pinned=True)
                returned += len(back)
            else:
                state["groups"].pop(i)
            state["applied"].append(p)
        save(state)
        added += len(ok)
        missed = len(ids) - len(ok)
        print(f"added  {name}: {len(ok)}" + (f" ({missed} failed)" if missed else ""))
    print(f"\n{added} items added. Files move at 03:30, or start Storage Template "
          "Migration now under Administration > Jobs.")
    if returned:
        print(f"{returned} left-out items are back on the review page as their own groups.")


def move_to_trash(state, marked, free):
    """Move the marked assets to the Immich trash after their own y/N. Only
    assets still in no album are touched; the trash keeps them 30 days."""
    where = collections.Counter()
    when_place = {}
    for p in state["groups"] + state.get("applied", []):
        for a in p["assets"]:
            if a["id"] in marked and a["id"] not in when_place:
                when_place[a["id"]] = f"{p['dates']}, {p['place']}"
    ids = [i for i in sorted(marked) if i in free]
    skipped = len(marked) - len(ids)
    for i in ids:
        where[when_place.get(i, "elsewhere")] += 1
    if not ids:
        print("\nThe photos marked to delete are no longer in no album; nothing to delete.")
        state["delete"] = []
        save(state)
        return
    print(f"\n  Move {len(ids)} photos and videos to the Immich trash:")
    for label, n in sorted(where.items()):
        print(f"      {label}: {n}")
    if skipped:
        print(f"      ({skipped} marked ones are no longer in no album; they are not touched)")
    print(
        "\nThey can be restored from Trash in Immich for 30 days; after that Immich "
        "deletes them for good. This library has no other copy."
    )
    if input("Move them to the trash? [y/N] ").strip().lower() not in ("y", "yes"):
        print("Nothing deleted; the marks stay for next time.")
        return
    try:
        immich("DELETE", "/assets", {"ids": ids, "force": False}, raw=True, timeout=120)
    except urllib.error.HTTPError as err:
        print(f"failed: HTTP {err.code}; nothing was marked done")
        return
    done = set(ids)
    state["delete"] = []
    for p in list(state["groups"]):
        p["assets"] = [a for a in p["assets"] if a["id"] not in done]
        p["excluded"] = [i for i in p.get("excluded", []) if i not in done]
        if not p["assets"]:
            state["groups"].remove(p)
            continue
        if p["key"] in done:
            p["key"] = p["assets"][0]["id"]
        describe(p)
    save(state)
    print(f"{len(ids)} moved to the trash (restore under Trash in Immich within 30 days).")


def main():
    parser = argparse.ArgumentParser(prog="immich albums", description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="cmd", required=True)
    pr = sub.add_parser("propose", help="group unalbumed assets and suggest albums")
    pr.add_argument("--min", type=int, default=10, help="smallest group to propose (10)")
    pr.add_argument("--home-gap", type=float, default=6, help="hours between events at home (6)")
    pr.add_argument("--away-gap", type=float, default=48, help="hours that end a trip (48)")
    pr.add_argument("--home", action="append", metavar="CITY",
                    help="home city, repeatable (default: most common city; remembered)")
    pr.add_argument("--no-batch", dest="batch", action="store_false",
                    help="keep groups under --min hidden instead of batching them by month")
    rv = sub.add_parser("review", help="serve the review page on 127.0.0.1")
    rv.add_argument("--port", type=int, default=0, help="port (default: any free)")
    rv.add_argument("--no-open", action="store_true", help="do not open a browser")
    sub.add_parser("apply", help="add approved groups to their albums after confirmation")
    sub.add_parser("status", help="counts and review-page state as JSON (for the panel)")
    args = parser.parse_args()
    try:
        {
            "propose": cmd_propose, "review": cmd_review, "apply": cmd_apply,
            "status": cmd_status,
        }[args.cmd](args)
    except urllib.error.URLError as err:
        sys.exit(f"immich albums: cannot reach Immich or Ollama ({err.reason})")


if __name__ == "__main__":
    main()
