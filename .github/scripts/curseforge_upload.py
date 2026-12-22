#!/usr/bin/env python3
"""Uploads a built Midas zip to CurseForge.

    python .github/scripts/curseforge_upload.py dist/Midas-1.4.10.zip [--dry-run]

Needs the secret CF_API_KEY in the environment (an API token of the CurseForge author account).
The game versions come from "## Interface:" of Midas.toc, the changelog is Midas/CHANGELOG.md.
--dry-run looks up the game versions and prints what would be sent, without uploading.
"""
import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HOST = "https://wow.curseforge.com"
PROJECT = 1565652
AGENT = "midas-release"


def interface_version(number):
    """11509 -> 1.15.9"""
    n = int(number)
    return "%d.%d.%d" % (n // 10000, n // 100 % 100, n % 100)


def request(path, token, body=None, ctype=None):
    req = urllib.request.Request(HOST + path, data=body)
    req.add_header("X-Api-Token", token)
    req.add_header("User-Agent", AGENT)
    if ctype:
        req.add_header("Content-Type", ctype)
    try:
        with urllib.request.urlopen(req, timeout=180) as r:
            return json.loads(r.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        raise SystemExit("CurseForge answered %d: %s" % (e.code, e.read().decode("utf-8", "replace")[:500]))


def game_version_ids(names, known):
    """Exactly the versions of the .toc; an unknown one stops the upload."""
    ids = []
    for name in names:
        hits = [v["id"] for v in known if v.get("name") == name]
        if not hits:
            raise SystemExit("CurseForge knows no game version " + name)
        ids += hits
    return sorted(set(ids))


def multipart(metadata, path):
    mark = uuid.uuid4().hex
    head = ('--%s\r\nContent-Disposition: form-data; name="metadata"\r\n'
            "Content-Type: application/json\r\n\r\n%s\r\n"
            '--%s\r\nContent-Disposition: form-data; name="file"; filename="%s"\r\n'
            "Content-Type: application/zip\r\n\r\n") % (mark, json.dumps(metadata), mark, path.name)
    return head.encode("utf-8") + path.read_bytes() + ("\r\n--%s--\r\n" % mark).encode(), \
        "multipart/form-data; boundary=" + mark


def main():
    ap = argparse.ArgumentParser(description="upload a Midas zip to CurseForge")
    ap.add_argument("zip", type=Path)
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    token = os.environ.get("CF_API_KEY", "").strip()
    if not token:
        raise SystemExit("the secret CF_API_KEY is not set")
    toc = (ROOT / "Midas" / "Midas.toc").read_text(encoding="utf-8")
    numbers = re.search(r"^## Interface:\s*(.+)$", toc, re.M).group(1).split(",")
    names = [interface_version(n) for n in numbers]
    ids = game_version_ids(names, request("/api/game/versions", token))
    metadata = {
        "changelog": (ROOT / "Midas" / "CHANGELOG.md").read_text(encoding="utf-8"),
        "changelogType": "markdown",
        "displayName": a.zip.name,
        "gameVersions": ids,
        "releaseType": "release",
    }
    print("%s for %s (ids %s)" % (a.zip.name, ", ".join(names), ids))
    if a.dry_run:
        print("dry run: nothing uploaded")
        return 0
    body, ctype = multipart(metadata, a.zip)
    answer = request("/api/projects/%d/upload-file" % PROJECT, token, body, ctype)
    print("uploaded, CurseForge file id %s" % answer.get("id"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
