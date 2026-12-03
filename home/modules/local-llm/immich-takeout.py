#!/usr/bin/env python3
"""`immich takeout check|apply DIR`: work through a Google Takeout that is
extracted one part at a time into the same folder, on a disk with little
free space.

Google splits a Takeout into zip parts, and a photo's JSON sidecar often
lands in a different part from the photo. immich-go applies a sidecar only
when it uploads the photo; for a photo the server already has it only fixes
albums. So a photo uploaded before its sidecar arrived never gets the
sidecar's location. This command closes that gap and frees the space:

  check   read-only. Pairs every media file with its sidecar, hashes the
          media, asks Immich which it already has, and reports what `apply`
          would do.
  apply   1. sets the sidecar's location on server assets that have none
             (never overrides GPS the server already has);
          2. deletes media files the server already has (same SHA-1), after
             recording path -> asset id in
             ~/.local/state/immich-takeout/deleted.json, so a sidecar that
             arrives in a later part still finds its asset. Files whose
             asset is in the Immich trash are deleted too: their SHA-1,
             name and folder go to trashed.json there instead, a lasting
             list of what the owner threw away (the trash empties after
             30 days).
          JSON files are never deleted. Asks y/N on a terminal, or in a
          desktop dialog with --dialog.

Sidecars whose media is neither here nor in the record are matched by the
JSON title against the server's original file names, accepted only when one
asset with that name was taken within 14 h of the sidecar's time.

Owner-only: it reads the shared key itself. Cloud agents reach it only
through the immich-private MCP tools check_takeout and apply_takeout.
"""
import argparse
import base64
import collections
import contextlib
import datetime
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.request

API = os.environ.get("IMMICH_URL", "http://127.0.0.1:2283") + "/api"
KEY_FILE = os.environ.get(
    "IMMICH_KEY_FILE", os.path.expanduser("~/.config/immich/api.key")
)
STATE = os.environ.get(
    "IMMICH_TAKEOUT_STATE", os.path.expanduser("~/.local/state/immich-takeout")
)
MEDIA_EXT = {
    ".jpg", ".jpeg", ".heic", ".heif", ".png", ".gif", ".webp", ".bmp", ".tif",
    ".tiff", ".dng", ".raw", ".cr2", ".cr3", ".nef", ".arw", ".orf", ".rw2",
    ".raf", ".avif", ".jxl", ".mp4", ".mov", ".m4v", ".3gp", ".avi", ".mkv",
    ".webm", ".mts", ".m2ts", ".mpg", ".mpeg", ".wmv",
}
SUPPLEMENTAL = ".supplemental-metadata"
EDITED = re.compile(r"-(edited|bearbeitet|modifié|editado|modificato|編集済み)$", re.I)
# What `immich import` bans for a Takeout (--ban-file in immich-import.sh;
# keep the two in step): Google's Bin, screenshots and screen recordings.
# Such files never upload, so `apply` deletes them too.
EXCLUDED = re.compile(r"(^|/)(bin|trash)/|screenshot|screen shot|screen_recording", re.I)
NAME_WINDOW = 14 * 3600
# Google cuts sidecar names near 51 characters (46 + ".json" seen too).
TRUNCATED = 46
BATCH = 500
FORBIDDEN = (
    "/mnt/nas",
    os.path.expanduser("~/.local/share/immich"),
    os.path.expanduser("~/.config"),
    os.path.expanduser("~/.local/state"),
)


def die(msg):
    sys.exit("immich takeout: " + msg)


# ---------------------------------------------------------------- pairing


def sidecar_parts(name):
    """(stem, n) of a sidecar file name, or None for album metadata.

    IMG_1.JPG.supplemental-metadata.json      -> ("IMG_1.JPG", 0)
    IMG_1.JPG.supplemental-metadata(1).json   -> ("IMG_1.JPG", 1)
    IMG_1.JPG.supplemental-me.json            -> ("IMG_1.JPG", 0) (truncated)
    IMG_1.JPG(1).json                         -> ("IMG_1.JPG", 1) (older Takeouts)
    """
    if not name.lower().endswith(".json"):
        return None
    base = name[:-5]
    n = 0
    m = re.search(r"\((\d+)\)$", base)
    if m:
        n, base = int(m.group(1)), base[: m.start()]
    for i in range(len(SUPPLEMENTAL), 1, -1):
        if base.endswith(SUPPLEMENTAL[:i]):
            base = base[:-i]
            break
    else:
        if base.lower() in ("metadata", "print-subscriptions", "shared_album_comments",
                            "user-generated-memory-titles"):
            return None
    if not base:
        return None
    return base, n


def media_parts(name):
    """(base, n): IMG_1(1).JPG -> ("IMG_1.JPG", 1); -edited is dropped."""
    root, ext = os.path.splitext(name)
    n = 0
    m = re.search(r"\((\d+)\)$", root)
    if m:
        n, root = int(m.group(1)), root[: m.start()]
    root = EDITED.sub("", root)
    return root + ext, n


def pair(media_names, sidecar_names):
    """Map media name -> sidecar name within one folder.

    A sidecar's stem is the media name, possibly cut short (Google limits
    the sidecar name to 51 characters). Longest stem wins. A live photo's
    video (IMG_1.MP4) has no sidecar of its own and takes the photo's
    (IMG_1.HEIC.supplemental-metadata.json) when that root is unique.
    """
    parsed = [(s, *p) for s in sidecar_names if (p := sidecar_parts(s))]
    out = {}

    def fits(low, side, stem):
        # Exact, or the stem lacks the extension, or the sidecar name was cut
        # at Google's limit (so IMG_1.json never claims IMG_10.JPG).
        rest = low[len(stem):]
        return rest == "" or rest.startswith(".") or len(side) >= TRUNCATED

    for name in media_names:
        base, n = media_parts(name)
        low = base.lower()
        best = None
        for side, stem, sn in parsed:
            if (sn == n and low.startswith(stem.lower()) and fits(low, side, stem)
                    and (best is None or len(stem) > len(best[1]))):
                best = (side, stem)
        if best is None:
            root = os.path.splitext(low)[0]
            roots = [
                side for side, stem, sn in parsed
                if sn == n and os.path.splitext(stem.lower())[0] == root
            ]
            if len(roots) == 1:
                best = (roots[0], "")
        if best:
            out[name] = best[0]
    return out


def geo(meta):
    for field in ("geoData", "geoDataExif"):
        g = meta.get(field) or {}
        lat, lon = g.get("latitude") or 0, g.get("longitude") or 0
        if lat or lon:
            return float(lat), float(lon)
    return None


def taken(meta):
    ts = (meta.get("photoTakenTime") or {}).get("timestamp")
    try:
        return int(ts)
    except (TypeError, ValueError):
        return None


def scan(root):
    """Walk the Takeout: per folder, media files and sidecars."""
    folders = collections.defaultdict(lambda: ([], []))
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if not d.startswith(".")]
        for f in filenames:
            ext = os.path.splitext(f)[1].lower()
            if ext == ".json":
                folders[dirpath][1].append(f)
            elif ext in MEDIA_EXT:
                folders[dirpath][0].append(f)
    return folders


def sha1(path):
    h = hashlib.sha1()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


# ---------------------------------------------------------------- Immich


def key():
    try:
        with open(KEY_FILE) as fh:
            text = fh.read().strip()
    except OSError as err:
        die(f"cannot read {KEY_FILE}: {err.strerror}")
    if not text:
        die(f"{KEY_FILE} is empty")
    return text


def immich(method, path, body=None, timeout=120):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(API + path, data=data, method=method)
    req.add_header("x-api-key", key())
    if data is not None:
        req.add_header("content-type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read()
    except urllib.error.HTTPError as err:
        # Name the endpoint (ids masked) and Immich's own message.
        try:
            why = json.loads(err.read()).get("message")
        except (OSError, ValueError, AttributeError):
            why = None
        where = re.sub(r"[0-9a-f-]{36}", "{id}", path)
        err.msg = f"{err.msg} on {method} {where}" + (f": {why}" if why else "")
        raise
    return json.loads(raw) if raw else None


def server_ids(checksums):
    """sha1 hex -> (asset id, trashed) for the ones the server has."""
    out, items = {}, list(checksums)
    for i in range(0, len(items), BATCH):
        chunk = items[i : i + BATCH]
        res = immich("POST", "/assets/bulk-upload-check",
                     {"assets": [{"id": c, "checksum": c} for c in chunk]})
        for r in res.get("results", []):
            if r.get("reason") == "duplicate" and r.get("assetId"):
                out[r["id"]] = (r["assetId"], bool(r.get("isTrashed")))
    return out


def has_gps(asset_id, cache={}):
    """True/False, or None when the asset is gone (deleted for good since a
    record named it: Immich answers 400 "Not found")."""
    if asset_id not in cache:
        try:
            a = immich("GET", f"/assets/{asset_id}")
        except urllib.error.HTTPError as err:
            if err.code not in (400, 404):
                raise
            cache[asset_id] = None
        else:
            exif = a.get("exifInfo") or {}
            cache[asset_id] = (None if a.get("isTrashed") else
                               bool(exif.get("latitude") or exif.get("longitude")))
    return cache[asset_id]


def by_name(title, when):
    """The one live asset called `title`, taken within NAME_WINDOW of `when`."""
    if not title or when is None:
        return None
    res = immich("POST", "/search/metadata",
                 {"originalFileName": title, "withExif": True, "size": 50})
    hits = []
    for a in res["assets"]["items"]:
        if (a.get("originalFileName") or "").casefold() != title.casefold() or a.get("isTrashed"):
            continue
        stamp = (a.get("exifInfo") or {}).get("dateTimeOriginal") or a.get("fileCreatedAt")
        try:
            t = datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()
        except (AttributeError, ValueError):
            continue
        if abs(t - when) <= NAME_WINDOW:
            hits.append(a["id"])
    return hits[0] if len(hits) == 1 else None


# ---------------------------------------------------------------- record


def record_path(name="deleted.json"):
    return os.path.join(STATE, name)


def load_record(name="deleted.json"):
    try:
        with open(record_path(name)) as fh:
            return json.load(fh)
    except FileNotFoundError:
        return {}
    except (OSError, ValueError) as err:
        die(f"cannot read {record_path(name)}: {err}")


def save_record(rec, name="deleted.json"):
    os.makedirs(STATE, mode=0o700, exist_ok=True)
    os.chmod(STATE, 0o700)
    tmp = record_path(name) + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as fh:
        json.dump(rec, fh)
    os.replace(tmp, record_path(name))


# ---------------------------------------------------------------- plan


def plan(root, rec):
    """Everything `apply` would do, without changing anything."""
    folders = scan(root)
    if not any(sidecar_parts(s) for _, sides in folders.values() for s in sides):
        die("no Takeout sidecars (*.supplemental-metadata.json) under " + root)
    # sidecar path -> [("here", media path) | ("record", asset id)]: one
    # sidecar serves the original, its -edited copy and a live photo video.
    # The record is keyed by absolute folder, so any root over it works.
    media, targets, paired = {}, collections.defaultdict(list), 0
    for d, (names, sides) in folders.items():
        rel_dir = d
        recorded = rec.get(rel_dir, {})
        rec_names = [n for n in recorded if n not in names]
        for name, side in pair(names + rec_names, sides).items():
            if name in recorded and name not in names:
                targets[os.path.join(d, side)].append(("record", recorded[name]))
            else:
                targets[os.path.join(d, side)].append(("here", os.path.join(d, name)))
                paired += 1
        for name in names:
            media[os.path.join(d, name)] = (rel_dir, name)
    sides_all = [os.path.join(d, s) for d, (_, sides) in folders.items()
                 for s in sides if sidecar_parts(s)]

    print(f"hashing {len(media)} media files ...", file=sys.stderr)
    sums = {p: sha1(p) for p in media}
    on_server = server_ids(set(sums.values()))

    p = collections.Counter()
    fix, delete, holds = {}, [], collections.Counter()

    meta_cache = {}

    def meta(side):
        if side not in meta_cache:
            try:
                with open(side) as fh:
                    meta_cache[side] = json.load(fh)
            except (OSError, ValueError):
                meta_cache[side] = {}
        return meta_cache[side]

    # 1. locations
    for side in sides_all:
        m = meta(side)
        loc = geo(m)
        refs = targets.get(side) or [("name", None)]
        p["sidecars"] += 1
        p["sidecars " + {"here": "with their media here", "record": "with deleted media (record)",
                         "name": "with no media here (looked up by file name)"}[refs[0][0]]] += 1
        if not loc:
            continue
        p["sidecars with a location"] += 1
        assets = set()
        for how, ref in refs:
            if how == "here":
                hit = on_server.get(sums[ref])
                if hit and not hit[1]:
                    assets.add(hit[0])
            elif how == "record":
                assets.add(ref)
            elif (a := by_name(m.get("title"), taken(m))):
                assets.add(a)
        if not assets:
            p["  location: photo not on the server yet"] += 1
            continue
        for asset in assets:
            if asset in fix:
                continue
            gps = has_gps(asset)
            if gps is None:
                p["  location: asset deleted or trashed in Immich since"] += 1
            elif gps:
                p["  location: server already has GPS"] += 1
            else:
                fix[asset] = loc
                p["  location: will be set"] += 1

    # 2. deletions: (path, folder, name, asset to record, SHA-1 if trashed)
    for path, (rel_dir, name) in media.items():
        hit = on_server.get(sums[path])
        trashed = sums[path] if hit and hit[1] else None
        if (not hit or trashed) and EXCLUDED.search(os.path.relpath(path, root)):
            # Never uploaded by the import, or already thrown away in Immich.
            delete.append((path, rel_dir, name, None, trashed))
            p["media skipped by the import (Bin, screenshots), will be deleted"] += 1
            continue
        if not hit:
            holds["not on the server"] += 1
            continue
        if trashed:
            # Thrown away in Immich: keep only the checksum, not the file.
            delete.append((path, rel_dir, name, None, trashed))
            p["media in the Immich trash, will be deleted (checksum kept)"] += 1
            continue
        delete.append((path, rel_dir, name, hit[0], None))
    p["media files"] = len(media)
    p["media without a sidecar here"] = len(media) - paired
    return p, fix, delete, holds


def report(p, fix, delete, holds):
    for k in sorted(p, key=lambda k: (not k.startswith("media"), k)):
        print(f"{p[k]:6}  {k}")
    size = sum(os.path.getsize(d[0]) for d in delete)
    print(f"{len(fix):6}  server assets that get a location")
    print(f"{len(delete):6}  media files to delete ({size / 1e9:.1f} GB): "
          "on the server already (trashed ones by checksum), or skipped by the import")
    for k, v in holds.items():
        print(f"{v:6}  media files kept: {k}")
    print("JSON sidecars are never deleted.")


def confirm(text, dialog):
    if dialog:
        if not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")) or not shutil.which("kdialog"):
            die("--dialog needs a desktop session with kdialog")
        return subprocess.run(["kdialog", "--title", "Immich Takeout", "--yesno", text]).returncode == 0
    if not sys.stdin.isatty():
        die("apply asks y/N; run it in a terminal or pass --dialog")
    return input(text + "\nProceed? [y/N] ").strip().lower() == "y"


def apply(root, rec, fix, delete, dialog, summary):
    if not fix and not delete:
        print("nothing to do")
        return 0
    if not confirm(f"Takeout folder:\n{root}\n\n{summary}", dialog):
        print("cancelled; nothing changed")
        return 1
    failed = set()
    ok = 0
    for asset, (lat, lon) in fix.items():
        try:
            immich("PUT", f"/assets/{asset}", {"latitude": lat, "longitude": lon})
            ok += 1
        except (urllib.error.URLError, OSError) as err:
            failed.add(asset)
            print(f"location failed for one asset: {err}", file=sys.stderr)
    print(f"locations set: {ok}, failed: {len(failed)}")
    # Keep the file when its location failed: the next run retries it.
    delete = [d for d in delete if d[3] not in failed]
    trash = load_record("trashed.json")
    now = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
    for _, folder, name, asset, trashed in delete:
        if asset:  # files the import skips have no asset to record
            rec.setdefault(folder, {})[name] = asset
        if trashed:
            trash.setdefault(trashed, {"folder": folder, "name": name, "recorded": now})
    # Both before any file goes, so no deleted file is unrecorded.
    save_record(rec)
    save_record(trash, "trashed.json")
    gone = freed = 0
    for path, *_ in delete:
        try:
            size = os.path.getsize(path)
            os.remove(path)
        except OSError as err:
            print(f"could not delete one file: {err.strerror}", file=sys.stderr)
            continue
        gone += 1
        freed += size
    print(f"media deleted: {gone} ({freed / 1e9:.1f} GB freed); "
          f"record: {record_path()}")
    return 1 if failed else 0


def upload_problem(root):
    """Why `apply` must wait, or None when the latest import of this folder
    finished. immich-go adds photos the server already has to the albums of
    their Takeout folders; deleting before it got to them loses that."""
    last = os.path.join(os.path.dirname(STATE), "immich-import", "last.txt")
    try:
        with open(last) as fh:
            lines = fh.read().splitlines()
    except OSError:
        return "no import recorded; run `immich import upload` on this folder first"
    if len(lines) < 2:
        return "the latest import record is unreadable"
    folder = os.path.realpath(lines[1])
    if not (root == folder or root.startswith(folder + os.sep)):
        return f"the latest import was another folder ({lines[1]}); upload this one first"
    if not lines[0].endswith("upload: upload done"):
        return "the latest import of this folder is not a finished upload: " + lines[0]
    pending = re.search(r"^\s*Pending:\s*(\d+)", "\n".join(lines), re.M)
    errors = re.search(r"^\s*Errors:\s*(\d+)", "\n".join(lines), re.M)
    if not pending or int(pending.group(1)):
        return "the latest upload left assets pending; run `immich import upload` again"
    if errors and int(errors.group(1)):
        return (f"the latest upload had {errors.group(1)} errors; run `immich import "
                "upload` again (pass --force to apply anyway)")
    return None


def main():
    ap = argparse.ArgumentParser(prog="immich takeout")
    ap.add_argument("mode", choices=("check", "apply"))
    ap.add_argument("dir")
    ap.add_argument("--dialog", action="store_true",
                    help="confirm in a desktop dialog instead of the terminal")
    ap.add_argument("--force", action="store_true",
                    help="apply even though the latest upload had errors")
    args = ap.parse_args()
    root = os.path.realpath(args.dir)
    if not os.path.isdir(root):
        die("not a folder: " + args.dir)
    for bad in FORBIDDEN:
        if root == bad or root.startswith(bad + os.sep):
            die("that folder is off limits")
    problem = upload_problem(root)
    if args.mode == "apply" and problem and not (args.force and "errors" in problem):
        die("not applying: " + problem)
    rec = load_record()
    try:
        p, fix, delete, holds = plan(root, rec)
    except urllib.error.URLError as err:
        die(f"Immich API: {err}")
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        report(p, fix, delete, holds)
    summary = buf.getvalue()
    print(summary, end="")
    if args.mode == "check":
        if problem:
            print("apply would refuse: " + problem)
        return 0
    return apply(root, rec, fix, delete, args.dialog, summary)


if __name__ == "__main__":
    sys.exit(main())
