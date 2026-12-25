#!/usr/bin/env python3
"""给 GitHub Release 产物打中文用途标签，并写入分组说明正文。

用法：
  python .github/scripts/label_release_assets.py --repo OWNER/REPO --tag v1.1.0 --token TOKEN
  python .github/scripts/label_release_assets.py --repo OWNER/REPO --tag v1.1.0 --dry-run

在 GitHub Actions 中传入 secrets.GITHUB_TOKEN 即可（需要 contents: write）。
只使用标准库；--dry-run 不发起写请求，便于本地验证映射覆盖。
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request

API = "https://api.github.com"

# 分组顺序决定 Release 正文的展示顺序
GROUPS = [
    ("服务端 / Server（只做认证与跨设备配置同步）", "server"),
    ("客户端 / Client（直连 NAS、网盘、Emby/Jellyfin/Plex）", "client"),
    ("部署与校验", "deploy"),
]

SERVER_HINT = (
    "**服务端只有一个 Docker 镜像**：`ghcr.io/3055909481/vidnest:<tag>`（同时推送 `:latest`），"
    "不在 Release 附件里重复提供各平台二进制；部署用 `vidnest-deploy-*.tar.gz` 里的 compose 文件即可。"
    "服务端只做账号认证与跨设备配置/进度同步（内置 sqlite + 自动持久化 JWT 密钥 + 内置 Web 页），"
    "不存放、不转存媒体文件，视频由客户端直连 NAS/网盘/Emby/Jellyfin/Plex 读取。"
)


def label_for(name: str, tag: str) -> tuple[str, str, str]:
    """返回 (分组, 中文标签, 简短说明)。未知产物归入 deploy 分组并保留原名。"""
    server = {
        f"vidnest-deploy-{tag}.tar.gz": ("【服务端】Docker 部署包", "compose / .env 示例 / nginx 反代 / README"),
    }
    client = {
        f"VidNest-Windows-Setup-{tag}.exe": ("【Windows 客户端】安装包 (NSIS)", "双击安装，内含 Web 界面"),
        f"VidNest-Windows-Setup-{tag}.exe.sig": ("【Windows 客户端】安装包签名", "Tauri updater minisign 签名"),
        f"vidnest-mobile-{tag}-arm64-v8a-release.apk": ("【手机客户端】Android arm64", "绝大多数现代手机"),
        f"vidnest-mobile-{tag}-armeabi-v7a-release.apk": ("【手机客户端】Android 32 位", "老旧手机"),
        f"vidnest-mobile-{tag}-x86_64-release.apk": ("【手机客户端】Android x86_64", "模拟器 / x86 设备"),
        f"vidnest-tv-{tag}-release.apk": ("【TV 客户端】Android TV", "电视/盒子，遥控器方向键导航"),
    }
    deploy = {
        "update-manifest.json": ("【更新·固定入口】多端统一更新清单", "客户端在线更新固定读取地址（勿改名）；内容与带版本副本一致"),
        f"update-manifest-{tag}.json": ("【更新·版本归档】多端统一更新清单", "Windows / Android / TV / Web / Docker 版本与下载地址 + 校验值"),
        "latest.json": ("【更新·固定入口】Windows 应用内更新清单", "Tauri updater 固定读取地址（勿改名，含 minisign 签名）"),
        f"latest-{tag}.json": ("【更新·版本归档】Windows 应用内更新清单", "与 latest.json 内容一致，文件名带版本便于归档"),
        f"mobile-signers-{tag}.json": ("【更新】Android APK 签名证书指纹", "供在线更新校验 APK 来源"),
        "mobile-signers.json": ("【更新】Android APK 签名证书指纹", "旧命名兼容"),
        f"SHA256SUMS-{tag}": ("【校验】全部产物 SHA256 校验和", f"下载后用 sha256sum -c SHA256SUMS-{tag} 校验"),
        "SHA256SUMS": ("【校验】全部产物 SHA256 校验和", "旧命名兼容"),
    }
    for group, table in (("server", server), ("client", client), ("deploy", deploy)):
        if name in table:
            title, desc = table[name]
            return group, f"{title} · {name}", desc
    return "deploy", f"【其他】{name}", "附加产物"


def request(method: str, url: str, token: str, payload: dict | None = None):
    data = json.dumps(payload, ensure_ascii=False).encode("utf-8") if payload is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "vidnest-release-labeler",
            **({"Content-Type": "application/json"} if data else {}),
        },
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def build_body(tag: str, assets: list[dict], old_body: str) -> str:
    by_group: dict[str, list[tuple[str, str, str]]] = {g: [] for _, g in GROUPS}
    for a in assets:
        group, label, desc = label_for(a["name"], tag)
        by_group[group].append((a["name"], label, desc))

    lines = [
        "## 产物用途说明",
        "",
        "> **哪个是 server？** 服务端只以 Docker 镜像发布：`ghcr.io/3055909481/vidnest:" + tag + "`；"
        " Release 里 `vidnest-deploy-*.tar.gz` 是它的部署配置，其余均为客户端安装包（Windows / Android / Android TV）。",
        "",
        SERVER_HINT,
        "",
    ]
    for title, key in GROUPS:
        items = by_group[key]
        if not items:
            continue
        lines += [f"### {title}", "", "| 产物 | 说明 |", "| --- | --- |"]
        for name, _, desc in items:
            lines.append(f"| `{name}` | {desc} |")
        lines.append("")

    lines += [
        "### 快速上手",
        "",
        "```bash",
        "mkdir vidnest && cd vidnest",
        "tar -xzf vidnest-deploy-" + tag + ".tar.gz",
        "cp .env.example .env      # 可选：指定 VIDNEST_VERSION / HTTP_PORT / JWT_SECRET",
        "docker compose up -d",
        "# 浏览器打开 http://<服务器IP>:8080 ，首次注册的第一个用户为 admin",
        "```",
        "",
        "镜像已由 CI 推送到 GHCR，无需本地源码构建；也可直接 "
        "`docker run -d -p 8080:8080 -v ./data:/app/data ghcr.io/3055909481/vidnest:" + tag + "`。",
        "Windows 客户端安装后在设置里填服务端地址（如 `http://192.168.1.10:8080`），"
        "Android / Android TV 客户端同理；媒体文件由客户端直连，不经服务端。",
        "",
    ]
    # 保留 GitHub 自动生成的更新记录（PR 列表 + Full Changelog 链接）
    old_lines = (old_body or "").splitlines()
    start = next((i for i, l in enumerate(old_lines) if "**What's Changed**" in l), None)
    if start is not None:
        changelog = [l for l in old_lines[start:]]
    else:
        changelog = [l for l in old_lines if "Full Changelog" in l]
    if changelog:
        lines += ["## 更新记录", ""] + changelog + [""]
    return "\n".join(lines)


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", ""))
    p.add_argument("--tag", required=True)
    p.add_argument("--token", default=os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or "")
    p.add_argument("--dry-run", action="store_true")
    p.add_argument("--json", action="store_true", help="以 JSON 输出将要做的变更")
    args = p.parse_args()
    if not args.repo:
        print("需要 --repo 或 GITHUB_REPOSITORY", file=sys.stderr)
        return 2
    if not args.dry_run and not args.token:
        print("需要 --token 或 GH_TOKEN", file=sys.stderr)
        return 2

    base = f"{API}/repos/{args.repo}/releases/tags/{args.tag}"
    if args.dry_run:
        # 本地无 token 时用已知清单演示；有 token 则读取真实产物
        assets = [{"name": n, "id": 0} for n in DEMO_ASSETS(args.tag)]
        if args.token:
            try:
                assets = request("GET", base, args.token)["assets"]
            except (urllib.error.URLError, KeyError, ValueError):
                pass
        old_body = ""
    else:
        rel = request("GET", base, args.token)
        assets = rel["assets"]
        old_body = rel.get("body") or ""

    body = build_body(args.tag, assets, old_body)
    labels = [(a["id"], a["name"], label_for(a["name"], args.tag)[1]) for a in assets]

    if args.json:
        print(json.dumps({"body": body, "labels": labels}, ensure_ascii=False, indent=2))
    else:
        print(body)
        print("=== labels ===")
        for _, name, label in labels:
            print(f"  {name} -> {label}")

    if args.dry_run:
        print("[dry-run] 未发起写请求", file=sys.stderr)
        return 0

    request("PATCH", f"{API}/repos/{args.repo}/releases/{rel['id']}", args.token, {"body": body})
    for asset_id, name, label in labels:
        request(
            "PATCH",
            f"{API}/repos/{args.repo}/releases/assets/{asset_id}",
            args.token,
            {"label": label},
        )
        print(f"labeled: {name}", file=sys.stderr)
    print(f"done: {len(labels)} assets labeled, body updated", file=sys.stderr)
    return 0


def DEMO_ASSETS(tag: str) -> list[str]:
    return [
        f"vidnest-deploy-{tag}.tar.gz", f"VidNest-Windows-Setup-{tag}.exe", f"VidNest-Windows-Setup-{tag}.exe.sig",
        f"vidnest-mobile-{tag}-arm64-v8a-release.apk", f"vidnest-mobile-{tag}-armeabi-v7a-release.apk",
        f"vidnest-mobile-{tag}-x86_64-release.apk", f"vidnest-tv-{tag}-release.apk",
        "update-manifest.json", f"update-manifest-{tag}.json",
        "latest.json", f"latest-{tag}.json",
        f"mobile-signers-{tag}.json", f"SHA256SUMS-{tag}",
    ]


if __name__ == "__main__":
    raise SystemExit(main())
