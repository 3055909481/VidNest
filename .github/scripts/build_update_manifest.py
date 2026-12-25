#!/usr/bin/env python3
"""从 Release 产物生成多端统一更新清单（update-manifest.json）与 Tauri updater 清单（latest.json）。

用法（CI manifest job 调用）：
  python3 .github/scripts/build_update_manifest.py \
      --tag v1.26.21 --assets-dir artifacts --out-dir dist \
      [--cdn-base https://cdn.example.com/vidnest] [--docker-digest sha256:...]

设计要点：
- 资产未产出（如 Windows / mobile job 失败，continue-on-error）时不写入对应平台条目，仅置 partial=true；
- CDN 加速：配置 --cdn-base 后，清单内资产主地址改为 <cdn>/<tag>/<filename>，GitHub 直链进入 mirrors 作为回退；
  CDN 侧按 `<tag>/<filename>` 反代 `https://github.com/<repo>/releases/download/<tag>/<filename>` 即可。
- Android versionCode 新编码：major*1_000_000 + minor*1_000 + patch（旧 *10000/*100 在 patch>=100 时会冲突）。
- Tauri updater 的签名从 `*.nsis.zip.sig` 读取，写入 latest.json.platforms["windows-x86_64"].signature。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
from datetime import datetime, timezone
from pathlib import Path

REPO = "3055909481/VidNest"
GH = f"https://github.com/{REPO}"
IMAGE = "ghcr.io/3055909481/vidnest"
MOBILE_PACKAGE = "com.vidnest.vidnest_mobile"
TV_PACKAGE = "com.vidnest.vidnest_tv"
ANDROID_ABIS = ("arm64-v8a", "armeabi-v7a", "x86_64")


def version_code(version: str) -> int:
    """Android versionCode：MA*1_000_000 + MI*1_000 + PA（patch 上限 999，保证与 1.27.x 等不冲突）。"""
    v = version.strip().lstrip("vV").split("-")[0].split("+")[0]
    parts = (v.split(".") + ["0", "0", "0"])[:3]
    nums = [int(re.sub(r"\D", "", p) or "0") for p in parts]
    return nums[0] * 1_000_000 + nums[1] * 1_000 + nums[2]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def make_url(filename: str, tag: str, cdn_base: str = "") -> tuple[str, list[str]]:
    """返回 (主下载地址, mirrors)。配置 CDN 时主地址走 CDN，GitHub 直链作为回退。"""
    gh = f"{GH}/releases/download/{tag}/{filename}"
    base = (cdn_base or "").strip().rstrip("/")
    if not base:
        return gh, []
    return f"{base}/{tag}/{filename}", [gh]


def _load_signers(assets_dir: Path, tag: str = "") -> dict[str, str]:
    """读取 APK 签名指纹：优先带版本号的 mobile-signers-<tag>.json，兼容旧的 mobile-signers.json。"""
    candidates = [assets_dir / f"mobile-signers-{tag}.json"] if tag else []
    candidates.append(assets_dir / "mobile-signers.json")
    for p in candidates:
        if not p.is_file():
            continue
        try:
            data = json.loads(p.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return {str(k): str(v).strip().lower() for k, v in data.items() if str(v).strip()}
        except (ValueError, OSError):
            continue
    return {}


def _find_sig(assets_dir: Path, zip_name: str) -> Path | None:
    for cand in (assets_dir / f"{zip_name}.sig", assets_dir / (zip_name + ".sig")):
        if cand.is_file():
            return cand
    return None


def build_manifest(
    tag: str,
    assets_dir: Path,
    *,
    cdn_base: str = "",
    notes: str = "",
    min_supported_version: str = "1.20.0",
    published_at: str = "",
    rollout_percent: int = 100,
    channel: str = "stable",
    docker_digest: str = "",
) -> tuple[dict, dict | None]:
    """核心构建函数（纯函数式读取目录），返回 (manifest, latest_json_or_None)。"""
    tag = tag.strip()
    if not tag:
        raise ValueError("tag 不能为空")
    version = tag.lstrip("vV")
    vcode = version_code(version)
    assets_dir = Path(assets_dir)
    files = {p.name: p for p in assets_dir.iterdir() if p.is_file()} if assets_dir.is_dir() else {}
    signers = _load_signers(assets_dir, tag)
    pub = published_at.strip() or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    platforms: dict[str, dict] = {}

    # ---- Windows（NSIS 安装包 + 可选 Tauri updater 产物 *.nsis.zip + .sig） ----
    exe_name = f"VidNest-Windows-Setup-{tag}.exe"
    exe_path = files.get(exe_name)
    # Tauri v2 NSIS 产物：安装包本体 + <installer>.sig；旧版/兼容分支也接受 *.nsis.zip + .sig
    updater_path: Path | None = None
    updater_sig = ""
    if exe_path is not None:
        exe_sig = files.get(exe_name + ".sig")
        if exe_sig is not None:
            updater_path = exe_path
            updater_sig = exe_sig.read_text(encoding="utf-8").strip()
    if updater_path is None:
        zip_candidates = sorted(n for n in files if n.endswith(".nsis.zip"))
        if zip_candidates:
            z = files[zip_candidates[0]]
            sig_path = _find_sig(assets_dir, z.name)
            if sig_path is not None:
                updater_path = z
                updater_sig = sig_path.read_text(encoding="utf-8").strip()
    latest = None
    if exe_path is not None:
        exe_url, exe_mirrors = make_url(exe_name, tag, cdn_base)
        win_entry: dict = {
            "kind": "nsis",
            "url": exe_url,
            "size": exe_path.stat().st_size,
            "sha256": sha256_file(exe_path),
        }
        if exe_mirrors:
            win_entry["mirrors"] = exe_mirrors
        if updater_path is not None and updater_sig:
            up_url, up_mirrors = make_url(updater_path.name, tag, cdn_base)
            win_entry.update({
                "updater_url": up_url,
                "signature": updater_sig,
                "updater_sha256": sha256_file(updater_path),
            })
            if up_mirrors:
                win_entry["updater_mirrors"] = up_mirrors
            latest = {
                "version": version,
                "notes": notes,
                "pub_date": pub,
                "platforms": {
                    "windows-x86_64": {
                        "signature": updater_sig,
                        "url": up_url,
                    }
                },
            }
        platforms["windows-x86_64"] = win_entry

    # ---- Android 手机（按 ABI 分包） ----
    mobile_count = 0
    for abi in ANDROID_ABIS:
        name = f"vidnest-mobile-{tag}-{abi}-release.apk"
        apk = files.get(name)
        if apk is None:
            continue
        url, mirrors = make_url(name, tag, cdn_base)
        entry: dict = {
            "kind": "apk",
            "package": MOBILE_PACKAGE,
            "url": url,
            "size": apk.stat().st_size,
            "sha256": sha256_file(apk),
            "version_code": vcode,
        }
        if mirrors:
            entry["mirrors"] = mirrors
        if name in signers:
            entry["signer_sha256"] = signers[name]
        platforms[f"android-{abi}"] = entry
        mobile_count += 1

    # ---- Android TV（universal APK） ----
    tv_name = f"vidnest-tv-{tag}-release.apk"
    tv = files.get(tv_name)
    if tv is not None:
        url, mirrors = make_url(tv_name, tag, cdn_base)
        entry = {
            "kind": "apk",
            "package": TV_PACKAGE,
            "url": url,
            "size": tv.stat().st_size,
            "sha256": sha256_file(tv),
            "version_code": vcode,
        }
        if mirrors:
            entry["mirrors"] = mirrors
        if tv_name in signers:
            entry["signer_sha256"] = signers[tv_name]
        platforms["android-tv"] = entry

    # ---- Web（内嵌 /version.json 探测） ----
    platforms["web"] = {"build_id": tag, "version": version, "version_url": "/version.json"}

    # ---- Docker 服务端 ----
    docker: dict = {"image": IMAGE, "tag": tag}
    if docker_digest.strip():
        docker["digest"] = docker_digest.strip()
    platforms["docker"] = docker

    partial = not (exe_path is not None and latest is not None and mobile_count > 0 and tv is not None)
    manifest = {
        "schema": 1,
        "channel": channel,
        "tag": tag,
        "version": version,
        "published_at": pub,
        "notes": notes,
        "notes_url": f"{GH}/releases/tag/{tag}",
        "min_supported_version": min_supported_version,
        "rollout": {"percent": max(0, min(100, int(rollout_percent))), "salt": ""},
        "partial": partial,
        "platforms": platforms,
    }
    return manifest, latest


def write_outputs(out_dir: Path, manifest: dict, latest: dict | None) -> list[Path]:
    """写出固定名协议入口 + 带版本号归档副本（两者内容一致）。

    - update-manifest.json / latest.json 是客户端在线更新固定读取的入口，不能改名；
    - update-manifest-<tag>.json / latest-<tag>.json 让 Release 里每份产物文件名都带版本号，便于归档辨认。
    """
    out_dir.mkdir(parents=True, exist_ok=True)
    written = []
    tag = str(manifest.get("tag", "")).strip()
    manifest_text = json.dumps(manifest, ensure_ascii=False, indent=2) + "\n"
    for name in ("update-manifest.json", f"update-manifest-{tag}.json"):
        mp = out_dir / name
        mp.write_text(manifest_text, encoding="utf-8")
        written.append(mp)
    if latest is not None:
        latest_text = json.dumps(latest, ensure_ascii=False, indent=2) + "\n"
        for name in ("latest.json", f"latest-{tag}.json"):
            lp = out_dir / name
            lp.write_text(latest_text, encoding="utf-8")
            written.append(lp)
    return written


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Build VidNest multi-platform update manifest")
    ap.add_argument("--tag", required=True)
    ap.add_argument("--assets-dir", required=True)
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--cdn-base", default="", help="CDN 前缀，如 https://cdn.example.com/vidnest")
    ap.add_argument("--notes-file", default="")
    ap.add_argument("--notes", default="")
    ap.add_argument("--min-supported", default="1.20.0")
    ap.add_argument("--published-at", default="")
    ap.add_argument("--rollout", type=int, default=100)
    ap.add_argument("--channel", default="stable")
    ap.add_argument("--docker-digest", default="")
    args = ap.parse_args(argv)

    notes = args.notes
    if args.notes_file:
        p = Path(args.notes_file)
        if p.is_file():
            notes = p.read_text(encoding="utf-8").strip()
    notes = notes[:2000]

    manifest, latest = build_manifest(
        args.tag,
        Path(args.assets_dir),
        cdn_base=args.cdn_base,
        notes=notes,
        min_supported_version=args.min_supported,
        published_at=args.published_at,
        rollout_percent=args.rollout,
        channel=args.channel,
        docker_digest=args.docker_digest,
    )
    files = write_outputs(Path(args.out_dir), manifest, latest)
    print("wrote:", ", ".join(str(f) for f in files))
    print("platforms:", ", ".join(manifest["platforms"].keys()), "| partial:", manifest["partial"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
