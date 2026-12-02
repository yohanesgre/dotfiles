#!/usr/bin/env python3
"""`immich screenshots --album NAME`: stage the owner's unalbumed screenshots
in one existing album so they can be cleaned up by hand. Dry run unless
--apply; without --album it does nothing.

Owner-only. immich-guard refuses this command (and every immich-*) for cloud
agents; it reads the shared key itself and never prints it. It never creates
an album: the owner decides which albums exist, as with `immich albums`.
Screenshots are recognized from metadata, not by a model: filenames that
start with Screenshot / Screen Shot, plus PNG images with no camera EXIF
(iOS and Android screenshots are PNG). That second rule also catches PNG
memes and downloads, which is acceptable for a staging album the owner
sorts by hand.
"""
import argparse
import collections
import json
import os
import re
import sys
import urllib.error
import urllib.request

API = os.environ.get("IMMICH_URL", "http://127.0.0.1:2283") + "/api"
KEY_FILE = os.environ.get(
    "IMMICH_KEY_FILE", os.path.expanduser("~/.config/immich/api.key")
)
NAME_RE = re.compile(r"^screen[ _-]?shot", re.IGNORECASE)
CAMERA = ("make", "model", "lensModel", "fNumber", "exposureTime", "focalLength")
BATCH = 250


def key():
    try:
        with open(KEY_FILE) as handle:
            text = handle.read().strip()
    except OSError as err:
        sys.exit(f"immich screenshots: cannot read {KEY_FILE}: {err.strerror}")
    if not text:
        sys.exit(f"immich screenshots: {KEY_FILE} is empty")
    return text


def immich(method, path, body=None, timeout=60):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(API + path, data=data, method=method)
    req.add_header("x-api-key", key())
    if data is not None:
        req.add_header("content-type", "application/json")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)


def search(query):
    """Every asset matching a metadata search, all pages."""
    out, page = [], 1
    while page:
        res = immich(
            "POST",
            "/search/metadata",
            dict(query, size=1000, page=page),
            timeout=120,
        )["assets"]
        out.extend(res["items"])
        page = int(res["nextPage"]) if res.get("nextPage") else None
    return out


def find_album(name):
    hits = [
        a
        for a in immich("GET", "/albums")
        if (a.get("albumName") or "").strip().casefold() == name.casefold()
    ]
    if not hits:
        sys.exit(
            f'immich screenshots: no album "{name}" — create it in Immich first'
        )
    if len(hits) > 1:
        sys.exit(f'immich screenshots: {len(hits)} albums are called "{name}"')
    return hits[0]


def screenshot_reason(asset, names_only=False):
    if asset.get("type") != "IMAGE" or asset.get("isTrashed"):
        return None
    if asset.get("visibility", "timeline") != "timeline":
        return None
    name = (asset.get("originalFileName") or "").rsplit("/", 1)[-1]
    if NAME_RE.match(name):
        return "name"
    if names_only:
        return None
    exif = asset.get("exifInfo") or {}
    if any(exif.get(k) for k in CAMERA):
        return None
    if not name.lower().endswith(".png"):
        return None
    return "png"


def add(album, assets):
    """Add in batches. A batch Immich refuses, or ids it does not answer for,
    count as failed and the next batch still runs, so the totals cover
    everything already added."""
    added = already = failed = 0
    for start in range(0, len(assets), BATCH):
        ids = [a["id"] for a in assets[start : start + BATCH]]
        batch = start // BATCH + 1
        try:
            results = immich(
                "PUT", f"/albums/{album['id']}/assets", {"ids": ids}, timeout=120
            )
        except urllib.error.HTTPError as err:
            print(f"batch {batch}: Immich refused (HTTP {err.code})")
            failed += len(ids)
            continue
        except OSError as err:  # URLError, timeouts, resets
            print(f"batch {batch}: Immich did not answer ({err})")
            failed += len(ids)
            continue
        seen = set()
        for res in results:
            seen.add(res.get("id"))
            if res.get("success"):
                added += 1
            elif res.get("error") == "duplicate":
                already += 1
            else:
                failed += 1
        failed += sum(1 for i in ids if i not in seen)
    return added, already, failed


def main():
    parser = argparse.ArgumentParser(
        prog="immich screenshots",
        description=(
            "Stage unalbumed screenshots in an existing album to clean them "
            "up by hand. Dry run unless --apply."
        ),
    )
    parser.add_argument(
        "--album", required=True, help="existing album to add them to"
    )
    parser.add_argument("--apply", action="store_true", help="add them for real")
    parser.add_argument(
        "--names-only",
        action="store_true",
        help="only filenames starting with Screenshot / Screen Shot",
    )
    args = parser.parse_args()

    try:
        album = find_album(args.album)
        assets = search({"isNotInAlbum": True, "withExif": True})
    except urllib.error.HTTPError as err:
        sys.exit(f"immich screenshots: Immich refused (HTTP {err.code})")
    except OSError as err:  # URLError, timeouts, resets
        sys.exit(f"immich screenshots: Immich did not answer ({err})")

    candidates, reasons = [], collections.Counter()
    for asset in assets:
        reason = screenshot_reason(asset, args.names_only)
        if reason:
            candidates.append(asset)
            reasons[reason] += 1
    candidates.sort(key=lambda a: (a.get("localDateTime") or "", a["id"]))

    print(
        f'{len(assets)} unalbumed items; {len(candidates)} look like screenshots '
        f'(name {reasons["name"]}, png {reasons["png"]})'
    )
    print(f'album: {album["albumName"]}')
    for asset in candidates[:10]:
        print(
            f'  {(asset.get("localDateTime") or "")[:16]}  '
            f'{asset.get("originalFileName") or "?"}'
        )
    if len(candidates) > 10:
        print(f"  ... {len(candidates) - 10} more")

    if not args.apply:
        print("dry run: nothing changed. Add --apply to add them.")
        return
    if not candidates:
        print("nothing to add")
        return
    added, already, failed = add(album, candidates)
    print(f'added {added}, already there {already}, failed {failed}')
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()
