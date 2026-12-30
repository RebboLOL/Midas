#!/usr/bin/env python3
"""Checks the addon folders of this repository and builds Midas-<version>.zip.

    python .github/scripts/midas_build.py                     check only
    python .github/scripts/midas_build.py --out dist          check, then write the zip
    python .github/scripts/midas_build.py --tag v1.4.10 ...   the tag must name the version

Checked: one version in every .toc, Core.lua, Link.lua and at the top of the changelog; every
file a .toc lists exists and every Lua file is listed; every Lua file compiles as Lua 5.1
(LuaJIT, needs "pip install lupa"); the placeholder of Prices.lua; no stray files.
"""
import argparse
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FOLDERS = ["Midas", "Midas_UI", "Midas_Ledger", "Midas_Crafting", "Midas_Snipe", "Midas_Shop",
           "Midas_Map"]
LINKED = ["Midas_UI", "Midas_Ledger", "Midas_Crafting"]
SUFFIXES = {".lua", ".toc", ".md", ".txt", ".ttf", ".tga", ".blp", ".ogg", ".mp3", ".wav"}
PRICES = b"MidasUplinkPrices = nil\n"
STAMP = (2020, 1, 1, 0, 0, 0)


def text(path):
    return path.read_bytes().decode("utf-8")


def toc_version(toc):
    m = re.search(r"^## Version:\s*(\S+)\s*$", text(toc), re.M)
    return m.group(1) if m else None


def toc_files(toc):
    lines = (ln.strip() for ln in text(toc).splitlines())
    return [ln.replace("\\", "/") for ln in lines if ln and not ln.startswith("#")]


def check(root, tag=None):
    """-> (version, problems)"""
    bad = []
    core = root / "Midas" / "Core.lua"
    m = re.search(r'^M\.version = "([^"]+)"', text(core), re.M) if core.is_file() else None
    version = m.group(1) if m else None
    if not version:
        return None, ['Midas/Core.lua: no line M.version = "x.y.z"']
    if tag and tag != "v" + version:
        bad.append("tag %s does not match version %s" % (tag, version))
    m = re.search(r"^## (\S+)", text(root / "Midas" / "CHANGELOG.md"), re.M)
    if not m or m.group(1) != version:
        bad.append("Midas/CHANGELOG.md: the first block is %s, not %s" % (m and m.group(1), version))
    if (root / "Midas" / "Prices.lua").read_bytes() != PRICES:
        bad.append("Midas/Prices.lua: must stay the one-line placeholder")

    try:
        from lupa import luajit21
        lua = luajit21.LuaRuntime()
    except ImportError:
        lua = None
        bad.append("lupa is missing: pip install lupa")

    for folder in FOLDERS:
        base = root / folder
        toc = base / (folder + ".toc")
        if not toc.is_file():
            bad.append("%s/%s.toc is missing" % (folder, folder))
            continue
        if toc_version(toc) != version:
            bad.append("%s: version %s, expected %s" % (toc.name, toc_version(toc), version))
        listed = toc_files(toc)
        for name in listed:
            if not (base / name).is_file():
                bad.append("%s lists %s, which does not exist" % (toc.name, name))
        for path in sorted(p for p in base.rglob("*") if p.is_file()):
            rel = path.relative_to(base).as_posix()
            where = folder + "/" + rel
            if path.suffix.lower() not in SUFFIXES and path.name != "LICENSE":
                bad.append(where + ": this kind of file does not belong into the addon")
            if path.suffix.lower() != ".lua":
                continue
            if rel not in listed:
                bad.append("%s is not listed in %s" % (where, toc.name))
            if lua:
                try:
                    lua.compile(text(path))
                except Exception as e:  # noqa: BLE001 - syntax error or bad encoding
                    bad.append("%s: %s" % (where, str(e).splitlines()[0]))
        if folder in LINKED:
            link = base / "Link.lua"
            if not link.is_file() or 'Midas_Link(ADDON, "%s")' % version not in text(link):
                bad.append("%s/Link.lua does not name version %s" % (folder, version))
    return version, bad


def build(root, version, out):
    """The same commit always gives the same zip: fixed order and time stamps."""
    out.mkdir(parents=True, exist_ok=True)
    target = out / ("Midas-%s.zip" % version)
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
        for folder in FOLDERS:
            for path in sorted(p for p in (root / folder).rglob("*") if p.is_file()):
                info = zipfile.ZipInfo(path.relative_to(root).as_posix(), STAMP)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = 0o644 << 16
                z.writestr(info, path.read_bytes())
    return target


def main():
    ap = argparse.ArgumentParser(description="check the addon and build its zip")
    ap.add_argument("--out", type=Path)
    ap.add_argument("--tag")
    a = ap.parse_args()
    version, bad = check(ROOT, a.tag)
    if bad:
        print("%d problem(s):" % len(bad))
        for b in bad:
            print("  - " + b)
        return 1
    print("Midas %s: all checks passed" % version)
    if a.out:
        target = build(ROOT, version, a.out)
        print("%s, %d bytes" % (target.name, target.stat().st_size))
    return 0


if __name__ == "__main__":
    sys.exit(main())
