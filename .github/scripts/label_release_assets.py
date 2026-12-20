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
    ("客户端 / Client（直连 NAS、网盘、Emby/Jellyfin）", "client"),
    ("部署与校验", "deploy"),
]

SERVER_HINT = (
    "`vidnestd` = VidNest Daemon，即**服务端程序**。客户端（Web/手机/TV）都通过它登录并同步配置；"
    "它不存放、不转存你的媒体文件，实际视频由客户端直连 NAS/网盘/影视服务器读取。"
    "默认监听 `http://127.0.0.1:8080`，零配置启动（sqlite + 随机 JWT 密钥持久化到 `data/`）。"
)


def label_for(name: str, tag: str) -> tuple[str, str, str]:
    """返回 (分组, 中文标签, 简短说明)。未知产物归入 deploy 分组并保留原名。"""
    server = {
        "vidnestd_linux_amd64": ("【服务端】Linux x86_64", "服务器/NAS 常用，命令行运行"),
        "vidnestd_linux_arm64": ("【服务端】Linux ARM64", "ARM 服务器/软路由，命令行运行"),
        "vidnestd_darwin_amd64": ("【服务端】macOS Intel", "命令行运行"),
        "vidnestd_darwin_arm64": ("【服务端】macOS Apple Silicon", "命令行运行"),
        "vidnestd_windows_amd64.exe": ("【服务端】Windows x86_64 控制台版", "有控制台窗口，便于看日志"),
        "vidnestd-gui.exe": ("【服务端】Windows 无黑框 GUI 版", "双击启动、自动打开浏览器"),
        "vidnest-windows-amd64.zip": ("【服务端 + 内置 Web】Windows 便携包（推荐）", "解压双击 VidNest.exe 即用"),
    }
    client = {
        f"vidnest-web-{tag}.tar.gz": ("【Web 客户端】静态网页包", "解压到静态服务器或由服务端 web_dir 托管"),
        "vidnest-mobile-app-arm64-v8a-release.apk": ("【手机客户端】Android arm64", "绝大多数现代手机"),
        "vidnest-mobile-app-armeabi-v7a-release.apk": ("【手机客户端】Android 32 位", "老旧手机"),
        "vidnest-mobile-app-x86_64-release.apk": ("【手机客户端】Android x86_64", "模拟器 / x86 设备"),
        "vidnest-tv-release.apk": ("【TV 客户端】Android TV", "电视/盒子，遥控器方向键导航"),
    }
    deploy = {
        f"vidnest-deploy-{tag}.tar.gz": ("【部署包】Docker Compose / nginx / 配置样例", "自建服务部署参考"),
        "SHA256SUMS": ("【校验】全部产物 SHA256 校验和", "下载后用 sha256sum -c 校验"),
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
        "> **哪个是 server？** 所有 `vidnestd_*` / `vidnestd-gui.exe` 以及 `vidnest-windows-amd64.zip`"
        " 里的 `VidNest.exe` 都是服务端；`*.apk` 是手机/TV 客户端，`vidnest-web-*.tar.gz` 是网页客户端。",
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
        "### 快速上手（服务端）",
        "",
        "```bash",
        "# Linux / macOS",
        "chmod +x vidnestd_linux_amd64 && ./vidnestd_linux_amd64",
        "# 浏览器打开 http://127.0.0.1:8080 ，首次注册的第一个用户为 admin",
        "```",
        "",
        "Windows 直接下载 `vidnest-windows-amd64.zip` 解压后双击 `VidNest.exe`；"
        "手机/TV 客户端安装后在设置里填入服务端地址（如 `http://192.168.1.10:8080`）。",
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
        print("\n[dry-run] 未发起写请求")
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
        "vidnestd_linux_amd64", "vidnestd_linux_arm64", "vidnestd_darwin_amd64",
        "vidnestd_darwin_arm64", "vidnestd_windows_amd64.exe", "vidnestd-gui.exe",
        "vidnest-windows-amd64.zip", f"vidnest-web-{tag}.tar.gz",
        "vidnest-mobile-app-arm64-v8a-release.apk", "vidnest-mobile-app-armeabi-v7a-release.apk",
        "vidnest-mobile-app-x86_64-release.apk", "vidnest-tv-release.apk",
        f"vidnest-deploy-{tag}.tar.gz", "SHA256SUMS",
    ]


if __name__ == "__main__":
    raise SystemExit(main())
