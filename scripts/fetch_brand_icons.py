#!/usr/bin/env python3
"""Fetch real official app icons (App Store artwork, 1024px) for every brand key.

Sources:
  1. Apple iTunes Search API -> official 512/1024 px artwork (primary for apps)
  2. simple-icons (CC0) -> for open-source / non-App-Store brands (alist)
Outputs: apps/web/public/brands/<key>.png and apps/flutter_core/assets/brands/<key>.png
"""
import json, os, subprocess, sys, urllib.parse, urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
WEB_DIR = os.path.join(ROOT, "apps", "web", "public", "brands")
FLUTTER_DIR = os.path.join(ROOT, "apps", "flutter_core", "assets", "brands")
RAW_DIR = os.path.join(ROOT, ".work", "brands_raw")

# key -> (term, country, matcher)
APPS = {
    "emby": ("Emby", "us", lambda n: n == "Emby"),
    "jellyfin": ("Jellyfin", "us", lambda n: n.startswith("Jellyfin")),
    "plex": ("Plex", "us", lambda n: n.startswith("Plex:")),
    "fnos": ("飞牛播放器", "cn", lambda n: n.startswith("飞牛")),
    "ugnas": ("绿联云", "cn", lambda n: n == "绿联云"),
    "zspace": ("极空间", "cn", lambda n: n == "极空间"),
    "aliyun": ("阿里云盘", "cn", lambda n: n == "阿里云盘"),
    "baidu": ("百度网盘", "cn", lambda n: n == "百度网盘"),
    "quark": ("夸克网盘", "cn", lambda n: n.startswith("夸克网盘")),
    "115": ("115生活", "cn", lambda n: n == "115生活"),
    "tianyi": ("天翼云盘", "cn", lambda n: n.startswith("天翼云盘")),
    "china_mobile": ("中国移动云盘", "cn", lambda n: n.startswith("中国移动云盘")),
    "unicom": ("联通云盘", "cn", lambda n: n.startswith("联通云盘")),
    "guangya": ("光鸭云盘", "cn", lambda n: n == "光鸭云盘"),
    "123pan": ("123云盘", "cn", lambda n: n.startswith("123云盘")),
    "pikpak": ("PikPak", "cn", lambda n: n.startswith("PikPak")),
    "onedrive": ("OneDrive", "us", lambda n: "OneDrive" in n),
    "google_drive": ("Google Drive", "us", lambda n: n.startswith("Google Drive")),
    "dropbox": ("Dropbox", "us", lambda n: n.startswith("Dropbox")),
    "synology": ("Synology Drive", "us", lambda n: n == "Synology Drive"),
}

# key -> (svg url, brand color)
SIMPLE_ICONS = {
    "alist": ("https://cdn.jsdelivr.net/npm/simple-icons@latest/icons/alist.svg", "#12aa8c"),
}


def get(url: str, timeout: int = 25) -> bytes:
    req = urllib.request.Request(url, headers={
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36",
        "Accept": "*/*",
    })
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def fetch_app(key: str, term: str, country: str, match) -> dict:
    u = "https://itunes.apple.com/search?" + urllib.parse.urlencode(
        {"term": term, "entity": "software", "country": country, "limit": 12}
    )
    data = json.loads(get(u))
    for r in data.get("results", []):
        name = r.get("trackName", "")
        if not match(name):
            continue
        art = r["artworkUrl512"].replace("512x512bb", "1024x1024bb")
        try:
            raw = get(art)
        except Exception:
            raw = get(r["artworkUrl512"])
        dst = os.path.join(RAW_DIR, key + ".jpg")
        with open(dst, "wb") as f:
            f.write(raw)
        return {"key": key, "name": name, "seller": r.get("sellerName"), "artwork": r["artworkUrl512"], "raw": dst}
    return {"key": key, "error": "no match for term " + term}


def main():
    for d in (WEB_DIR, FLUTTER_DIR, RAW_DIR):
        os.makedirs(d, exist_ok=True)
    manifest = {}
    for key, (term, country, match) in APPS.items():
        try:
            info = fetch_app(key, term, country, match)
        except Exception as e:
            info = {"key": key, "error": repr(e)}
        manifest[key] = info
        print(key, "->", info.get("name") or info.get("error"), "|", info.get("seller", ""))
    for key, (svg_url, color) in SIMPLE_ICONS.items():
        try:
            svg = get(svg_url).decode("utf-8")
            svg = svg.replace("<svg ", f'<svg fill="{color}" ', 1)
            svg_path = os.path.join(RAW_DIR, key + ".svg")
            with open(svg_path, "w", encoding="utf-8") as f:
                f.write(svg)
            manifest[key] = {"key": key, "name": "AList", "svg": svg_url, "raw": svg_path, "svg_mode": True}
            print(key, "-> simple-icons svg")
        except Exception as e:
            manifest[key] = {"key": key, "error": repr(e)}
            print(key, "ERR", e)

    for key, info in manifest.items():
        if info.get("error"):
            continue
        src = info["raw"]
        out = os.path.join(WEB_DIR, key + ".png")
        if info.get("svg_mode"):
            # render black glyph SVG onto white rounded-free square, 256px
            cmd = ["magick", "-background", "white", "-density", "600", src,
                   "-resize", "180x180", "-gravity", "center", "-extent", "256x256",
                   "-strip", "-define", "png:compression-level=9", out]
        else:
            cmd = ["magick", src, "-resize", "256x256", "-strip",
                   "-define", "png:compression-level=9", out]
        subprocess.run(cmd, check=True)
        with open(out, "rb") as f:
            blob = f.read()
        for target in (os.path.join(FLUTTER_DIR, key + ".png"),):
            with open(target, "wb") as f:
                f.write(blob)
    with open(os.path.join(RAW_DIR, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
    ok = [k for k, v in manifest.items() if not v.get("error")]
    bad = [k for k, v in manifest.items() if v.get("error")]
    print("OK:", len(ok), "FAILED:", bad)


if __name__ == "__main__":
    main()
