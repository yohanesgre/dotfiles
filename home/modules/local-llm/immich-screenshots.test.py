#!/usr/bin/env python3
"""Offline checks for the screenshot detection rules. No network, no Immich.

    python3 home/modules/local-llm/immich-screenshots.test.py
"""
import importlib.util
import os
import pathlib
import sys

os.environ.setdefault("IMMICH_KEY_FILE", "/dev/null")
path = pathlib.Path(__file__).with_name("immich-screenshots.py")
spec = importlib.util.spec_from_file_location("immich_screenshots", path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def asset(name, **kw):
    exif = kw.pop("exif", {})
    base = {
        "id": "1",
        "type": "IMAGE",
        "originalFileName": name,
        "visibility": "timeline",
        "isTrashed": False,
        "exifInfo": exif,
    }
    base.update(kw)
    return base


CASES = [
    ("Screenshot_2024-01-01-10-00-00-123_com.app.png", {}, "name"),
    ("Screen Shot 2024-01-01 at 10.00.00.png", {}, "name"),
    ("screen-shot.png", {}, "name"),
    ("screen_shot.png", {}, "name"),
    ("IMG_1234.PNG", {}, "png"),
    ("IMG_1234.HEIC", {}, None),
    ("IMG_1234.PNG", {"exif": {"make": "Apple", "model": "iPhone 15"}}, None),
    ("photo.png", {"exif": {"make": None}}, "png"),
    ("Screenshot.png", {"type": "VIDEO"}, None),
    ("Screenshot.png", {"isTrashed": True}, None),
    ("Screenshot.png", {"visibility": "archive"}, None),
    ("notascreenshot.png", {}, "png"),
    ("notascreenshot.jpg", {}, None),
]

failed = 0
for name, kw, want in CASES:
    got = module.screenshot_reason(asset(name, **kw))
    status = "ok  " if got == want else "FAIL"
    print(f"{status} {name:48} -> {got!r} (want {want!r})")
    failed += got != want

got = module.screenshot_reason(asset("IMG_1234.PNG"), names_only=True)
status = "ok  " if got is None else "FAIL"
print(f"{status} {'IMG_1234.PNG, --names-only':48} -> {got!r} (want None)")
failed += got is not None

checks = len(CASES) + 1


def check(label, got, want):
    global failed, checks
    checks += 1
    status = "ok  " if got == want else "FAIL"
    print(f"{status} {label:48} -> {got!r} (want {want!r})")
    failed += got != want


# Pagination: every page is read until nextPage is empty.
pages = {1: (["a", "b"], "2"), 2: (["c"], None)}
module.immich = lambda method, path, body=None, timeout=60: {
    "assets": {
        "items": pages[body["page"]][0],
        "nextPage": pages[body["page"]][1],
    }
}
check("search reads every page", module.search({}), ["a", "b", "c"])

# add(): per-item results, a refused batch, and ids Immich did not answer for.
module.BATCH = 2
items = [{"id": str(i)} for i in range(6)]


def fake_put(method, path, body=None, timeout=60):
    ids = body["ids"]
    if ids == ["0", "1"]:
        return [
            {"id": "0", "success": True},
            {"id": "1", "success": False, "error": "duplicate"},
        ]
    if ids == ["2", "3"]:
        raise module.urllib.error.HTTPError(path, 500, "boom", {}, None)
    return [{"id": "4", "success": True}]  # "5" missing from the reply


module.immich = fake_put
check("add counts added/already/failed", module.add({"id": "x"}, items), (2, 1, 3))


def fake_down(method, path, body=None, timeout=60):
    raise TimeoutError("timed out")


module.immich = fake_down
check("add survives timeouts", module.add({"id": "x"}, items[:3]), (0, 0, 3))

# --album is required: without it nothing runs.
sys.argv = ["immich-screenshots"]
try:
    module.main()
    code = 0
except SystemExit as exit_:
    code = exit_.code
check("no --album exits before any call", code, 2)

if failed:
    sys.exit(f"{failed} check(s) failed")
print(f"{checks} checks passed")
