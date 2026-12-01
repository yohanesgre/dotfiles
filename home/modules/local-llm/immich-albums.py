"""immich-albums: reviewed album proposals for assets that are in no album.

  propose  group the key owner's unalbumed assets into events and trips, give
           each group a rule name and (unless --no-model) a title suggested by
           the local vision model from a few thumbnails
  review   serve a review page on 127.0.0.1: approve, rename, merge, skip
  apply    create the approved albums after a y/N confirmation

Grouping is plain rules, no model: the most common city is home; at home a
gap of more than --home-gap hours starts a new event, away from home a run of
shots with gaps up to --away-gap hours in one country is one trip. Groups
smaller than --min are kept in the file but not proposed (Timeline stays).

Everything stays on this machine: the Immich API on 127.0.0.1, Ollama on
127.0.0.1, state in ~/.local/state/immich-albums (0600). Albums the user made
are never read or changed beyond a name-collision check. Stdlib only.
"""

import argparse
import base64
import collections
import datetime as dt
import http.server
import json
import os
import re
import secrets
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

SHEET = 4  # thumbnails the model sees per group
STRIP = 8  # thumbnails shown per card before "show all"
NAME_MAX = 100
MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()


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


def unalbumed():
    """The key owner's timeline assets that are in no album."""
    out, page = [], 1
    while page:
        res = immich(
            "POST",
            "/search/metadata",
            {"isNotInAlbum": True, "withExif": True, "size": 1000, "page": page},
        )["assets"]
        for a in res["items"]:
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
        page = int(res["nextPage"]) if res.get("nextPage") else None
    out.sort(key=lambda a: (a["t"], a["id"]))
    return out


def album_names():
    names = set()
    for shared in ("false", "true"):
        for album in immich("GET", "/albums?shared=" + shared):
            names.add(album["albumName"].strip().casefold())
    return names


# --- State ------------------------------------------------------------------


def load():
    try:
        with open(FILE) as handle:
            return json.load(handle)
    except FileNotFoundError:
        sys.exit("immich-albums: no proposals yet; run 'immich-albums propose' first.")


def save(state):
    os.makedirs(STATE, mode=0o700, exist_ok=True)
    tmp = FILE + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as handle:
        json.dump(state, handle, ensure_ascii=False, indent=1)
    os.replace(tmp, FILE)


def game_mode():
    return os.path.exists(GAME_STATE)


# --- Grouping and names -----------------------------------------------------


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


def date_label(start, end, day):
    m1, m2 = MONTHS[start.month - 1], MONTHS[end.month - 1]
    if day:
        if start.date() == end.date():
            return f"{start.day} {m1} {start.year}"
        if (start.year, start.month) == (end.year, end.month):
            return f"{start.day}-{end.day} {m1} {start.year}"
    if (start.year, start.month) == (end.year, end.month):
        return f"{m1} {start.year}"
    if start.year == end.year:
        return f"{m1}-{m2} {start.year}"
    return f"{m1} {start.year} - {m2} {end.year}"


def clean_name(name):
    name = re.sub(r"[/\\\x00-\x1f]", " ", str(name))
    return re.sub(r"\s+", " ", name).strip()[:NAME_MAX].strip()


def describe(p):
    """Recompute the derived fields of a proposal from its assets."""
    items = p["assets"]
    start, end = when(items[0]), when(items[-1])
    p["place"] = place(items)
    p["start"], p["end"] = items[0]["t"], items[-1]["t"]
    p["dates"] = date_label(start, end, day=not p["away"])
    p["count"] = len(items)
    p["videos"] = sum(a["type"] == "VIDEO" for a in items)
    p["rule_name"] = clean_name(f"{p['place']} - {p['dates']}")
    p["model_name"] = (
        clean_name(f"{p['place']} - {p['title']}, {p['dates']}") if p.get("title") else None
    )
    return p


def samples(items, n):
    pool = [a for a in items if a["type"] == "IMAGE"] or items
    if len(pool) <= n:
        return [a["id"] for a in pool]
    step = (len(pool) - 1) / (n - 1)
    return [pool[round(i * step)]["id"] for i in range(n)]


# --- Local model ------------------------------------------------------------


def ollama(path, body, timeout=180):
    req = urllib.request.Request(
        OLLAMA + path,
        data=json.dumps(body).encode(),
        headers={"content-type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)


def suggest_title(p):
    images = []
    for asset_id in samples(p["assets"], SHEET):
        _, data = immich("GET", f"/assets/{asset_id}/thumbnail?size=thumbnail", raw=True)
        images.append(base64.b64encode(data).decode())
    kind = "a trip" if p["away"] else "one event"
    prompt = (
        f"These {len(images)} photos are samples from {kind}: {p['count']} photos "
        f"and videos taken in {p['place']}, {p['dates']}. Suggest a short album "
        "title of 2 to 5 words that says what the photos show: the occasion, "
        "activity or subject (for example: Beach day, Birthday party, Mountain "
        "hike, Family dinner). Do not use people's names. Do not include the "
        "place or the date. Reply as JSON."
    )
    res = ollama(
        "/api/chat",
        {
            "model": MODEL,
            "stream": False,
            "think": False,
            "keep_alive": "5m",
            "format": {
                "type": "object",
                "properties": {"title": {"type": "string"}},
                "required": ["title"],
            },
            "options": {"temperature": 0.2},
            "messages": [{"role": "user", "content": prompt, "images": images}],
        },
    )
    title = clean_name(json.loads(res["message"]["content"]).get("title", ""))
    title = title.strip("\"'. ")[:48]
    return title[:1].upper() + title[1:] if title else None


def unload():
    try:
        ollama("/api/generate", {"model": MODEL, "keep_alive": 0}, timeout=30)
    except Exception:
        pass


# --- propose ----------------------------------------------------------------


def cmd_propose(args):
    old, applied = {}, []
    try:
        with open(FILE) as handle:
            prev = json.load(handle)
        old = {p["key"]: p for p in prev["groups"]}
        applied = prev.get("applied", [])
        home = args.home or prev.get("home")
    except FileNotFoundError:
        home = args.home

    print("Reading assets in no album ...", flush=True)
    assets = unalbumed()
    if not assets:
        print("Every asset is already in an album.")
        return
    if not home:
        top = collections.Counter(a["city"] for a in assets if a["city"]).most_common(1)
        home = [top[0][0]] if top else []

    groups = []
    for g in group(assets, set(home), args.home_gap, args.away_gap):
        p = {"key": g["items"][0]["id"], "away": g["away"], "assets": g["items"]}
        prev = old.get(p["key"])
        if prev:
            # Keep the review where the group is unchanged; a changed group
            # keeps its typed name and model title but needs a new approval.
            same = [a["id"] for a in prev["assets"]] == [a["id"] for a in g["items"]]
            p["title"] = prev.get("title")
            p["name"] = prev.get("name")
            p["status"] = prev.get("status", "pending") if same else "pending"
        describe(p)
        p.setdefault("status", "pending")
        if not p.get("name"):
            p["name"] = p["rule_name"]
        groups.append(p)

    shown = [p for p in groups if p["count"] >= args.min]
    state = {
        "created": dt.datetime.now().isoformat(timespec="seconds"),
        "min": args.min,
        "home": home,
        "home_gap": args.home_gap,
        "away_gap": args.away_gap,
        "groups": groups,
        "applied": applied,
    }
    save(state)
    print(
        f"{len(shown)} proposals ({sum(p['count'] for p in shown)} of {len(assets)} "
        f"items); {len(groups) - len(shown)} smaller groups stay in Timeline."
    )

    todo = [p for p in shown if not p.get("title")]
    if args.no_model or not todo:
        print("Next: immich-albums review")
        return
    if game_mode():
        print("Game mode is on: skipped model titles (rule names only). "
              "Run 'game-mode off' and 'immich-albums propose' again for titles.")
        return
    print(f"Asking the local model for {len(todo)} titles (Ctrl-C keeps what is done) ...")
    try:
        for i, p in enumerate(todo, 1):
            if game_mode():
                print("Game mode turned on; stopping.")
                break
            try:
                p["title"] = suggest_title(p)
            except (urllib.error.URLError, ValueError, KeyError, TimeoutError) as err:
                print(f"  {i}/{len(todo)}: no title ({type(err).__name__})")
                continue
            describe(p)
            save(state)
            print(f"  {i}/{len(todo)}", flush=True)
    except KeyboardInterrupt:
        print("\nStopped; titles so far are saved.")
    finally:
        unload()
    print("Next: immich-albums review")


# --- review -----------------------------------------------------------------


def visible(state):
    return [p for p in state["groups"] if p["count"] >= state["min"]]


def public(state, existing):
    out = []
    for p in visible(state):
        out.append(
            {
                k: p.get(k)
                for k in (
                    "key", "away", "place", "start", "end", "dates", "count",
                    "videos", "rule_name", "model_name", "name", "status",
                )
            }
            | {
                "strip": samples(p["assets"], STRIP),
                "all": [a["id"] for a in p["assets"]],
                "exists": clean_name(p["name"]).casefold() in existing,
            }
        )
    return {
        "proposals": out,
        "existing": sorted(existing),
        "applied": len(state.get("applied", [])),
        "small": len(state["groups"]) - len(out),
    }


def merge_next(state, key):
    groups, minimum = state["groups"], state["min"]
    i = next((n for n, p in enumerate(groups) if p["key"] == key), None)
    if i is None:
        return "unknown proposal"
    j = next((n for n in range(i + 1, len(groups)) if groups[n]["count"] >= minimum), None)
    if j is None:
        return "nothing after this proposal"
    first = groups[i]
    edited = first["name"] != first["rule_name"] and first["name"] != first.get("model_name")
    merged = {
        "key": first["key"],
        "away": any(p["away"] for p in groups[i : j + 1]),
        "assets": [a for p in groups[i : j + 1] for a in p["assets"]],
        "title": first.get("title") or groups[j].get("title"),
        "status": "pending",
    }
    describe(merged)
    merged["name"] = first["name"] if edited else merged["rule_name"]
    groups[i : j + 1] = [merged]
    return None


class Review(http.server.BaseHTTPRequestHandler):
    token = ""
    state = None
    existing = set()
    known = set()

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
            self.json(public(self.state, self.existing))
        elif path.startswith("/thumb/"):
            asset_id = path[len("/thumb/"):]
            if asset_id not in self.known:
                return self.send_error(404)
            try:
                ctype, data = immich("GET", f"/assets/{asset_id}/thumbnail?size=thumbnail", raw=True)
            except urllib.error.URLError:
                return self.send_error(502)
            self.send(200, ctype or "image/webp", data, cache=True)
        else:
            self.send_error(404)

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
        path = urllib.parse.urlsplit(self.path).path
        groups = {p["key"]: p for p in self.state["groups"]}
        p = groups.get(body.get("key"))
        if p is None:
            return self.json({"error": "unknown proposal"}, 404)
        if path == "/update":
            if "name" in body:
                name = clean_name(body["name"])
                if not name:
                    return self.json({"error": "name is empty"}, 400)
                p["name"] = name
            if body.get("status") in ("pending", "approved", "skipped"):
                p["status"] = body["status"]
        elif path == "/merge":
            err = merge_next(self.state, p["key"])
            if err:
                return self.json({"error": err}, 400)
        else:
            return self.send_error(404)
        save(self.state)
        self.json(public(self.state, self.existing))


def cmd_review(args):
    state = load()
    Review.state = state
    Review.token = secrets.token_urlsafe(18)
    Review.known = {a["id"] for p in state["groups"] for a in p["assets"]}
    try:
        Review.existing = album_names()
    except urllib.error.URLError:
        Review.existing = set()
    server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), Review)
    url = f"http://127.0.0.1:{server.server_address[1]}/?t={Review.token}"
    print(f"Review page (this machine only): {url}")
    print("Changes save as you go. Ctrl-C to stop, then: immich-albums apply", flush=True)
    if not args.no_open:
        subprocess.Popen(
            ["xdg-open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
        )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print()


# --- apply ------------------------------------------------------------------


def cmd_apply(args):
    state = load()
    todo = [p for p in visible(state) if p["status"] == "approved"]
    if not todo:
        print("No approved proposals. Approve some with 'immich-albums review'.")
        return
    existing = album_names()
    free = {a["id"] for a in unalbumed()}
    seen, ready, problems = set(), [], []
    for p in todo:
        name = clean_name(p["name"])
        ids = [a["id"] for a in p["assets"] if a["id"] in free]
        if name.casefold() in existing:
            problems.append(f"'{name}': an album with this name exists; rename it")
        elif name.casefold() in seen:
            problems.append(f"'{name}': two approved proposals share this name")
        elif not ids:
            problems.append(f"'{name}': all its items are in albums now")
        else:
            ready.append((p, name, ids))
        seen.add(name.casefold())
    for line in problems:
        print("skip  " + line)
    if not ready:
        return
    print()
    for p, name, ids in ready:
        gone = p["count"] - len(ids)
        extra = f" ({gone} now elsewhere)" if gone else ""
        print(f"  {name}  [{len(ids)} items{extra}]")
    print(
        f"\nCreate {'this album' if len(ready) == 1 else f'these {len(ready)} albums'}? Their files move to Albums/<name>/ on "
        "disk at the next storage migration (nightly 03:30)."
    )
    if input("[y/N] ").strip().lower() not in ("y", "yes"):
        print("Nothing created.")
        return
    created = 0
    for p, name, ids in ready:
        try:
            album = immich("POST", "/albums", {"albumName": name, "assetIds": ids}, timeout=120)
        except urllib.error.HTTPError as err:
            print(f"failed  '{name}': HTTP {err.code}")
            continue
        p["album_id"] = album["id"]
        p["applied"] = dt.datetime.now().isoformat(timespec="seconds")
        state["groups"].remove(p)
        state.setdefault("applied", []).append(p)
        save(state)
        created += 1
        print(f"created  '{name}'")
    print(f"\n{created} albums created. Files move at 03:30, or start Storage "
          "Template Migration now under Administration > Jobs.")


def main():
    parser = argparse.ArgumentParser(prog="immich-albums", description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="cmd", required=True)
    pr = sub.add_parser("propose", help="group unalbumed assets into proposals")
    pr.add_argument("--min", type=int, default=10, help="smallest group to propose (10)")
    pr.add_argument("--home-gap", type=float, default=6, help="hours between events at home (6)")
    pr.add_argument("--away-gap", type=float, default=48, help="hours that end a trip (48)")
    pr.add_argument("--home", action="append", metavar="CITY",
                    help="home city, repeatable (default: most common city; remembered)")
    pr.add_argument("--no-model", action="store_true", help="rule names only")
    rv = sub.add_parser("review", help="serve the review page on 127.0.0.1")
    rv.add_argument("--port", type=int, default=0, help="port (default: any free)")
    rv.add_argument("--no-open", action="store_true", help="do not open a browser")
    sub.add_parser("apply", help="create the approved albums after confirmation")
    args = parser.parse_args()
    try:
        {"propose": cmd_propose, "review": cmd_review, "apply": cmd_apply}[args.cmd](args)
    except urllib.error.URLError as err:
        sys.exit(f"immich-albums: cannot reach Immich or Ollama ({err.reason})")


if __name__ == "__main__":
    main()
