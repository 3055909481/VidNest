# VidNest / VidRidge 多端在线更新方案

> 状态：设计稿（待评审后按阶段落地）  
> 基线：`v1.26.21`（`43b0f3f`）  
> 覆盖端：Windows（Tauri 2 / NSIS）、Android 手机（Flutter）、Android TV（Flutter）、Web（服务端内嵌前端）、Docker 服务端

---

## 1. 现状与缺口

| 端 | 当前版本来源 | 当前更新体验 | 缺口 |
|---|---|---|---|
| Windows（Tauri NSIS） | CI 构建前按 tag 改写 `tauri.conf.json / package.json / Cargo.toml`；前端 `VITE_APP_VERSION=tag` | 设置页「检查更新」调用 GitHub `/releases/latest`，只提示「打开发布页」浏览器下载安装包 | 无应用内下载 / 验签 / 安装 / 重启；无更新元数据清单；无签名校验 |
| Android 手机 | `--dart-define=APP_VERSION=<tag>`；versionCode = `MA*10000+MI*100+PA` | 无检查更新，只能手动到 Releases 下载 APK | 无检查 / 下载 / 校验 / 安装；ABI 需手动分辨；versionCode 编码即将溢出（见 §5.2） |
| Android TV | 同上，`applicationId=com.vidnest.vidnest_tv`，universal APK | 无检查更新 | 同上，且需遥控器可操作的更新界面 |
| Web（Docker 内嵌） | 构建时注入 `VITE_APP_VERSION`；Go 直接托管 `web/dist` | 设置页「检查更新」只比对 GitHub tag，刷新页面才会更新（实际需宿主机更新容器） | 缺构建 ID 探测、缺「发现新版本 → 点击刷新」提示、缺服务端版本信息 |
| 服务端 Docker | `ghcr.io/.../vidnest:${VIDNEST_VERSION:-latest}` | 手动 `docker compose pull && up -d` | 无版本化更新脚本、无更新前备份 / 健康检查 / 失败回滚、`/api/health` 不返回版本 |
| 发布流水线 | `.github/workflows/release.yml`：web → docker/windows/mobile → release（中文标签脚本） | 产物上传 GitHub Release；无统一清单 / 无更新签名 | 缺 `update-manifest.json`、`latest.json`、更新包签名产物 |

已有资产：公开仓库 `3055909481/VidNest`；Go 静态托管已对 `/assets/*` 设 `Cache-Control: immutable`、SPA 回退设 `no-cache`（`server/internal/api/web.go`），非常适合前端热刷新。

---

## 2. 设计目标与原则

1. **离线客户端也能更新**：客户端不依赖 VidNest 登录服务即可检查更新（直连 Emby / 网盘是主要使用方式），所以更新源首期用公开的 GitHub Release 稳定直链，不把自建服务端写成硬依赖。
2. **单一事实来源**：一次发布生成一份 `update-manifest.json`，描述所有平台产物（URL / 大小 / SHA-256 / 版本 / 安装参数），客户端只认它，不再解析 Release API。
3. **不破坏现有安装**：下载完成且校验通过前不安装；安装失败 / 中断保留旧版；配置、播放进度、媒体库缓存跨版本保留（不要改 `identifier` / `applicationId` / 应用私有目录）。
4. **可验证的信任链**：Windows 用 Tauri updater 内置 minisign 验签 + SHA-256；Android 用 APK 签名证书指纹 + SHA-256；Docker 用镜像 digest + 可选 cosign；清单本身 HTTPS 传输，后续可加 Ed25519 清单签名。
5. **可控发布**：支持下架（yanked）、灰度百分比、最低支持版本（强制更新）、beta 通道（P2）。
6. **服务端单容器原则**：Docker 更新由宿主机脚本 / systemd timer 完成，不默认引入 Watchtower 等额外常驻容器，也不为容器挂载 Docker socket。

### 非目标（本期不做）
- 增量差分更新（APK / NSIS 差分包）；首期全量包即可（APK 最大 ~53 MB，Windows ~40 MB）。
- 应用商店（Google Play / Microsoft Store）渠道；当前全部侧载 / 直装。
- iOS 客户端。

---

## 3. 总体架构

```mermaid
flowchart LR
  subgraph CI["GitHub Actions release.yml (tag v*)"]
    W["web job<br/>build + version.json"] --> M["manifest job<br/>update-manifest.json + latest.json"]
    D["docker job<br/>GHCR 镜像 digest"] --> M
    N["windows job<br/>NSIS + updater .sig"] --> M
    A["mobile job<br/>Android / TV APK"] --> M
    M --> R["release job<br/>先传产物，再传清单"]
  end

  R --> GH["GitHub Release 固定资产<br/>releases/latest/download/..."]
  R --> SRV["Docker 宿主机更新脚本<br/>pull + 备份 + 健康检查 + 回滚"]

  GH --> WIN["Windows Tauri updater<br/>minisign 验签 → NSIS 安装重启"]
  GH --> AND["Android 手机更新模块<br/>下载 → SHA-256 + 证书指纹 → 安装器"]
  GH --> TV["Android TV 更新模块<br/>遥控器可操作弹窗 → 安装器"]
  GH --> WEB["Web 轮询 /version.json<br/>提示点击刷新（不打断播放）"]
  WIN & AND & TV --> GH
```

### 3.1 托管与稳定地址

| 清单 / 产物 | 稳定地址 | 说明 |
|---|---|---|
| 统一清单（stable） | `https://github.com/3055909481/VidNest/releases/latest/download/update-manifest.json` | GitHub 静态下载，不消耗 API Rate Limit；`latest` 自动跳过 prerelease |
| Tauri updater 清单（stable） | `https://github.com/3055909481/VidNest/releases/latest/download/latest.json` | Tauri v2 标准格式；`latest.json` 内写具体版本资产 URL |
| Windows 安装包 | `.../releases/download/<tag>/VidNest-Windows-Setup-<tag>.exe`（或 updater zip） | 保持现有命名，另出 updater 产物 |
| Android 手机 / TV | `.../releases/download/<tag>/vidnest-mobile-<tag>-<abi>-release.apk`、`vidnest-tv-<tag>-release.apk` | 文件名带版本号 |
| 服务端镜像 | `ghcr.io/3055909481/vidnest:<tag>` / `:latest` | 清单内记录 `digest` |

- 仓库仍为公开。**CDN 加速已配置（v1.27.0 起生效）**：仓库 Actions Variable `UPDATE_CDN_BASE` = `https://gh-proxy.com/https://github.com/3055909481/VidNest/releases/download`（GitHub Release 加速代理，清单按 `<UPDATE_CDN_BASE>/<tag>/<filename>` 生成主地址，等价于 `https://gh-proxy.com/https://github.com/3055909481/VidNest/releases/download/<tag>/<filename>`）；CI 生成清单时把资产主地址改写为 CDN 代理地址，GitHub 直链自动写入 `mirrors` 供客户端回退。更换 CDN 只需修改该变量，无需改代码。未设置该变量时全部走 GitHub Release。
- 镜像下载的内容仍要过签名 / SHA-256，镜像不可信也不影响安全。
- 可选服务端代理：给 Go 服务端加 `GET /api/updates/manifest`（缓存 GitHub 清单 5 分钟）+ `GET /api/updates/download/:platform`（302 到对应资产或对象存储）。客户端仅在配置了镜像时使用，不作为默认依赖。

---

## 4. 统一更新清单 `update-manifest.json`

### 4.1 示例（v1.26.21）

```json
{
  "schema": 1,
  "channel": "stable",
  "tag": "v1.26.21",
  "version": "1.26.21",
  "published_at": "2026-12-24T12:00:00Z",
  "notes": "…中文更新说明（≤ 1200 字）…",
  "notes_url": "https://github.com/3055909481/VidNest/releases/tag/v1.26.21",
  "min_supported_version": "1.20.0",
  "rollout": { "percent": 100, "salt": "" },
  "platforms": {
    "windows-x86_64": {
      "kind": "nsis",
      "url": "https://github.com/3055909481/VidNest/releases/download/v1.26.21/VidNest-Windows-Setup-v1.26.21.exe",
      "mirrors": ["…CDN 回退时 GitHub 直链…"],
      "size": 39550489,
      "sha256": "…",
      "updater_url": "https://…/VidNest-Windows-Setup-v1.26.21.exe",
      "signature": "…VidNest-Windows-Setup-v1.26.21.exe.sig 内容（minisign）…",
      "updater_sha256": "…"
    },
    "android-arm64-v8a": {
      "kind": "apk",
      "package": "com.vidnest.vidnest_mobile",
      "url": "https://github.com/3055909481/VidNest/releases/download/v1.26.21/vidnest-mobile-v1.26.21-arm64-v8a-release.apk",
      "size": 19731740,
      "sha256": "…",
      "version_code": 1026021,
      "min_sdk": 23,
      "signer_sha256": "…发布 keystore 证书指纹…"
    },
    "android-armeabi-v7a": { "…": "同上结构" },
    "android-x86_64": { "…": "同上结构" },
    "android-tv": {
      "kind": "apk",
      "package": "com.vidnest.vidnest_tv",
      "url": "https://github.com/3055909481/VidNest/releases/download/v1.26.21/vidnest-tv-v1.26.21-release.apk",
      "size": 53866006,
      "sha256": "…",
      "version_code": 1026021,
      "signer_sha256": "…"
    },
    "web": {
      "build_id": "v1.26.21",
      "version_url": "/version.json"
    },
    "docker": {
      "image": "ghcr.io/3055909481/vidnest",
      "tag": "v1.26.21",
      "digest": "sha256:…",
      "compose_min_version": "1.20.0"
    }
  }
}
```

约定：
- `version` 不带 `v`；比较用语义化版本（忽略 `v` 前缀与预发布后缀），复用现有 `compareSemver`。
- `version_code` 用新编码方案（见 §5.2），Android 端同时校验 `versionCode > 已安装 versionCode`。
- `rollout.percent` < 100 时，客户端用 `hash(deviceId + salt) % 100 < percent` 决定是否提示（设备 ID 取本地持久化匿名 ID，`deviceId()` / Flutter `storage.deviceId`）。
- `min_supported_version`：低于此版本的客户端显示不可跳过的强制更新提示（仅提示 + 阻止继续进入更新检查弹窗，不阻断本地播放）。
- 下架：从 `platforms` 删除该平台条目，或把 `rollout.percent` 置 0 并更新清单；已下载未安装的客户端在安装前重新 GET 清单校验 `tag` 仍然有效（弱校验）。
- `signature` 对 Windows 为 Tauri updater 产物 `.sig` 的内容；Android 依赖 APK 自身签名 + `signer_sha256` 固定值校验；P2 可再对整个清单做 Ed25519 签名（`signature` 顶层字段），客户端内置公钥，防 HTTPS 被中间人 / 镜像劫持。

### 4.2 Tauri 专用 `latest.json`

CI 同时生成 Tauri v2 updater 需要的格式（供 `plugins.updater.endpoints` 直接读取）：

```json
{
  "version": "1.26.21",
  "notes": "…",
  "pub_date": "2026-12-24T12:00:00Z",
  "platforms": {
    "windows-x86_64": {
      "signature": "<VidNest-Windows-Setup-v1.26.21.exe.sig 内容（minisign）>",
      "url": "https://github.com/3055909481/VidNest/releases/download/v1.26.21/VidNest-Windows-Setup-v1.26.21.exe"
    }
  }
}
```

> Tauri updater 不解析 `update-manifest.json`，自己读取 `latest.json` 并用内置公钥验证 `signature`。统一清单中的 Windows 条目与 `latest.json` 指向同一产物，避免两处漂移。

---

## 5. 各端设计

### 5.1 Windows（Tauri 2 / NSIS）

**目标流程**：启动 15 秒后静默检查（每 6 小时最多一次）→ 设置页/顶栏提示「发现新版本」→ 用户点击「下载并安装」→ Tauri updater 下载、验签 → 运行 NSIS 安装（passive 进度）→ 自动重启；也可设置页手动检查。

**接入**
- Rust：`tauri-plugin-updater = "2"`，`lib.rs` 注册 `.plugin(tauri_plugin_updater::Builder::new().build())`。
- 前端：`@tauri-apps/plugin-updater`（只在 `isNative` 时动态 import），capability 增加 `"updater:default"`。
- `tauri.conf.json`：
  ```json
  {
    "bundle": { "createUpdaterArtifacts": true },
    "plugins": {
      "updater": {
        "pubkey": "<minisign 公钥>",
        "endpoints": [
          "https://github.com/3055909481/VidNest/releases/latest/download/latest.json"
        ],
        "windows": { "installMode": "passive" }
      }
    }
  }
  ```
- 密钥：`npx tauri signer generate -w vidnest-updater.key`；公钥写入 `tauri.conf.json`（明文内容，不是路径），私钥存 GitHub Secrets `TAURI_SIGNING_PRIVATE_KEY`（密码可选 `TAURI_SIGNING_PRIVATE_KEY_PASSWORD`）。**不做 Authenticode / 证书签名**（已确认），但 Tauri updater 的 minisign 更新签名不可关闭，属于更新机制本身。
- CI 收集 NSIS 安装包 `VidNest-Windows-Setup-<tag>.exe` 与其签名 `VidNest-Windows-Setup-<tag>.exe.sig`（Tauri v2 对 NSIS 的 updater 产物命名；同时兼容旧版 `*.nsis.zip` + `.sig`）。若 `TAURI_SIGNING_PRIVATE_KEY` 未配置，CI 会以 `createUpdaterArtifacts:false` 降级构建仅手动安装包，不写入 `latest.json`。
- `APP_VERSION` 来自前端构建；Tauri 侧 `getVersion()` 与清单 `version` 比较；开发版（无 tag / `0.1.0`）不自动检查，只在设置页显示「开发版」。

**风险点（必须 E2E 验证）**
- 现有 `apps/desktop/src-tauri/hooks.nsh` 的 `NSIS_HOOK_PREINSTALL` 会 `taskkill /F /IM vidnest-desktop.exe /T` 和 `mpv.exe`。Tauri updater 在 Windows 可能是在自身进程内等待 NSIS 安装完成再重启；若 quiet/passive 安装触发 hook 杀掉当前进程，更新可能中断。落地时需：
  1. 用真实旧版 → 新版跑一次被动更新；
  2. 若冲突，改为 updater 启动 NSIS 前先关闭播放器并释放 mpv，hook 仅清理残留进程（按 updater 传入参数 / 进程名区分），或让 updater 走「下载校验完成后退出，NSIS `/UPDATE` 接管并重启」流程。
- 安装失败 / 被杀软拦截：保留旧版；下次启动重新检查。设置页提供「打开发布页」兜底手动下载。
- 不修改 `identifier: com.vidnest.desktop`；WebView2 用户数据目录不变，配置 / IndexedDB 缓存自然保留。
- 建议（P2）：为 NSIS 安装包追加 Authenticode 代码签名，降低 SmartScreen 拦截；发布密钥离线保管，不进仓库。

### 5.2 Android 手机（Flutter）

**共享模块**：在 `apps/flutter_core` 新增 `update_service.dart`，手机端与 TV 端共用检查 / 下载 / 校验逻辑，UI 各端自行实现。

**依赖与权限**
- Dart：`http`（已有）；新增 `path_provider`（缓存目录）、`dart:ffi`（`Abi.current()` 选 ABI，无需插件）；`package_info_plus` 可选（读已安装 versionCode），也可由 CI `--dart-define=APP_VERSION_CODE=$BUILD_NUMBER` 注入。
- Android Manifest（`apps/mobile/android/app/src/main/AndroidManifest.xml`）新增：
  - `<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>`
  - FileProvider（`androidx.core.content.FileProvider`）+ `res/xml/file_paths.xml`（只暴露 `cache/apk/`），用于把安装包 URI 安全交给系统安装器。
- MethodChannel（`com.vidnest/update`）：`getInstalledVersionCode`、`getAvailableStorage`、`verifyApkSigner(path, expectedSha256)`（`PackageManager.getPackageArchiveInfo(path, GET_SIGNING_CERTIFICATES)` 读取归档签名证书 SHA-256）、`installApk(path)`（`Intent.ACTION_VIEW` + `application/vnd.android.package-archive` + `FLAG_GRANT_READ_URI_PERMISSION | FLAG_ACTIVITY_NEW_TASK`）；若 `canRequestPackageInstalls()` 为 false，先跳 `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` 并等待用户返回。

**版本号编码（先修，再上在线更新）**
- 现状 CI：`versionCode = MA*10000 + MI*100 + PA`。按当前发布频率（两天内 v1.23 → v1.26.21）patch 很快到 100，届时 `1.26.100`（=12700）与 `1.27.0` 冲突，之后 `1.26.101`(12701) 会大于 `1.27.0`，Android 会拒绝安装旧语义的「新版本」。
- 建议**立即切换**为 `MA*1_000_000 + MI*1_000 + PA`（`v1.26.21` → `1,026,021`，远大于当前已安装的 `12,621`，可无缝升级；patch 支持到 999）。
- CI 增加 `versionCode` 单调性检查：对比上一个正式 tag 的新旧编码结果，不满足直接 fail。

**更新流程**
1. 触发：启动后 10 秒静默检查（24h 限一次）+ 设置页「检查更新」手动检查。
2. `GET update-manifest.json`（带 `If-None-Match` 支持 ETag；`cache: no-store` 手动检查时禁用缓存），挑选 `platforms["android-<abi>"]`：
   - ABI 从 `Abi.current()` 映射：`arm64 → android-arm64-v8a`，`arm → android-armeabi-v7a`，`x64 → android-x86_64`，`ia32` 不支持则给出提示。
   - 校验 `package == com.vidnest.vidnest_mobile`、`version > 当前 APP_VERSION`、`version_code > 当前 versionCode`。
3. 用户确认（非强制更新可取消），下载到 `getTemporaryDirectory()/apk/<tag>-<abi>.apk`：
   - 支持 Range 断点续传与取消；进度回调；校验 `Content-Length` 与清单 `size`；
   - 计算 SHA-256 与清单比对，不一致删除并提示重试；
   - 默认仅 Wi-Fi 下载（移动网络时提示，P2 加 `connectivity_plus`）；下载前检查剩余空间 ≥ `2 × size`。
4. 调 MethodChannel `verifyApkSigner` 校验签名证书指纹 == 清单 `signer_sha256`；再校验包名 / `version_code` 与清单一致。
5. 调 `installApk` 拉起系统安装器；用户确认安装后应用进程会被系统结束并升级，**应用私有数据、SharedPreferences（服务器配置 / 缓存）保留**。
6. 失败/取消：删除临时文件并保留当前版本；下次可重试。

**安全**
- APK 已用固定 release keystore 签名（CI 已强制要求 `ANDROID_KEYSTORE_BASE64`，缺失直接失败）。应用内置该证书 SHA-256，下载后比对；防止被替换为同包名调试签名 APK。
- 下载 URL 仅允许 `https://github.com/3055909481/VidNest/` 与配置的可信镜像域。

### 5.3 Android TV（Flutter）

- 复用同一 `update_service.dart`，包名固定 `com.vidnest.vidnest_tv`；清单条目 `android-tv`（当前 universal APK，含 arm64-v8a / armeabi-v7a；体积约 53 MB）。
- 入口：设置「关于」中的「检查更新」接受遥控器方向键焦点；发现新版本时显示全屏对话框（标题、当前版本 → 新版本、更新说明、包大小、Wi-Fi 提示），按钮依次聚焦，默认焦点在「稍后」以防误触，长按/OK 确认。
- 下载中显示遥控器可取消的进度条；下载完成后提示「按 OK 安装」拉起系统安装器；若未授予「安装未知应用」权限，对话框引导用户到设置页（`ACTION_MANAGE_UNKNOWN_APP_SOURCES`）。
- 注意：TV 上不要自动下载，必须用户确认；不要请求与手机互斥的包名；安装器占用界面期间应用进入后台属正常现象。
- `applicationId`、签名、versionCode 规则与手机端一致；ABI 由 universal 包覆盖，不需要客户端选 ABI。
- **交互（已确认）**：TV 不做更新确认弹窗——启动检查到新版本后自动下载、校验并调起系统安装器，仅以底部进度卡片反馈；系统安装器自身的确认界面无法绕过，需要一次遥控器确认。下载/校验失败显示错误卡片可重试。

### 5.4 Web（Docker 内嵌前端）

**目标**：新版本发布并更新容器后，已打开的页面不打断播放，提示用户点击刷新即可升级到新前端。

1. 构建时生成版本文件：`apps/web/vite.config.ts` 增加小插件或构建后脚本，输出 `dist/version.json`：
   ```json
   { "version": "v1.26.21", "build_id": "v1.26.21", "built_at": "2026-12-24T11:40:00Z" }
   ```
   同时 `define: { __BUILD_ID__: "v1.26.21" }`（优先使用 `VITE_APP_VERSION`，为 dev 时用构建时间戳）。
2. Go 静态托管（`server/internal/api/web.go`）对 `/version.json` 明确 `Cache-Control: no-store`（目前只对 `/assets/*` 设 immutable，普通文件走默认，需显式补上）。
3. 前端更新检测（新增 `apps/web/src/webUpdate.ts`）：
   - 页面可见时（`visibilitychange`、`focus`）及每 30 分钟 `fetch('/version.json', { cache: 'no-store' })`；
   - 与当前 `__BUILD_ID__` 不同 → 顶部非侵入 banner / toast「发现新版本，点击刷新」，不自动 reload；
   - 正在播放（`player` 状态非空）时只记录，待关闭播放器后提示；
   - 用户点击后 `location.reload()`（hash 路由与本地配置保留）。
4. 服务端 `GET /api/health` 增加 `version`（Dockerfile 构建时 `ldflags -X main.version=$TAG` 注入），设置页可显示「服务端版本 / 前端版本」，与清单 `tag` 对比，提示「宿主机执行更新脚本」。
5. 不引入 Service Worker：现有 hash 文件名 + `/assets` immutable + `index.html no-cache` 已经足够；SW 反而增加缓存陈旧与调试成本。
6. 兼容性约束：API 保持 N/N-1 兼容（至少 2 个小版本）；新前端不得调用旧后端不存在的接口；删除接口需跨 2 个版本，避免未刷新页面报错。

### 5.5 Docker 服务端（宿主机侧更新）

保持单容器，不引入 Watchtower 等常驻容器，不挂载 `/var/run/docker.sock`。提供 `scripts/update-server.sh`：

```
./scripts/update-server.sh v1.26.21     # 指定版本
./scripts/update-server.sh latest       # 可选：最新正式版（解析 latest 清单后的版本）
```

步骤：
1. 读取当前 `VIDNEST_VERSION` / 当前镜像 digest 作为回滚点。
2. 备份数据：先 `docker compose exec vidnest ...` 或停服拷贝 `./data`（至少 `vidnest.db` + `data/jwt_secret`）到 `backups/<旧tag>-<时间>.tar.gz`；SQLite 可用 `VACUUM INTO` / `sqlite3 .backup` 保证一致性（容器内是否带 sqlite3 需确认，可 `docker run --rm -v data:/data alpine` 或用宿主机）。
3. `VIDNEST_VERSION=<target> docker compose pull`（可选 `cosign verify` / 校验清单 `digest`）。
4. `VIDNEST_VERSION=<target> docker compose up -d`。
5. 健康检查：轮询 `http://127.0.0.1:${HTTP_PORT}/api/health` 返回 `status=ok` 且 `version=<target>`，超时（如 60s）则：
   - 记录容器日志尾部；
   - `VIDNEST_VERSION=<old> docker compose up -d` 回滚镜像；
   - 若本次伴随数据库迁移失败，恢复第 2 步备份；本方案假定迁移向后兼容并有版本门控（见 §8）。
6. 成功：清理临时文件，打印新旧版本 / digest / 访问地址。

可选：
- `deploy/docker-compose.yml` 保持 `:${VIDNEST_VERSION:-latest}`；README 建议生产固定版本号。
- systemd timer / cron 每月只做「检查并通知」，自动执行更新需显式开启（避免无人值守升级打断正在观看）。
- 服务端 `version` 注入：`server/cmd/vidnestd` 构建时 `-ldflags "-s -w -X main.version=$TAG"`，`/api/health` 返回 `{"status":"ok","service":"vidnest","version":"v1.26.21","ts":...}`；`/version.json` 由 Web 构建提供。

---

## 6. CI/CD 改造（`.github/workflows/release.yml`）

### 6.1 新增 `manifest` job

依赖：`[docker, windows, mobile]`（`continue-on-error: true` 的 job 失败时也能生成部分清单）。

输入：各 job 上传的 artifacts（`windows-installer`、`mobile-apks`、`deploy-bundle` 等）与 `TAG`。
输出（上传为 `release-meta` artifact，由 `release` job 一并发布）：
- `update-manifest.json`（§4.1）
- `latest.json`（§4.2，仅当 Windows 产出 updater 包与 `.sig` 时生成）
- `UPDATE_MANIFEST.sha256` / 清单签名（P2）

生成脚本（新增 `.github/scripts/build_update_manifest.py`，纯 Python，可单测）：
- 扫描 artifacts 目录，按固定文件名映射平台；`sha256` 与 `size` 现场计算；
- `version_code` 使用新公式 `MA*1_000_000+MI*1_000+PA`；`latest.json` 的 `signature` 从 `*.nsis.zip.sig` 读取，缺失则跳过 Windows 自动更新条目并在清单中标记 `partial: true`；
- `notes` 取 `git tag` 注释或 `.github/release-notes/<tag>.md`（可选），`min_supported_version` 从仓库文件 `deploy/update-policy.json` 读取（可随发布手改）；
- CI 内用 `python -m unittest discover -s .github/scripts` 校验 schema、必填字段、URL 与资产名一致性、versionCode 单调性（对比上一个 tag）；
- `release` job 的 `needs` 增加 `manifest`，并下载 `release-meta` 一起用 `softprops/action-gh-release` 上传；`label_release_assets.py` 为 `update-manifest.json` / `latest.json` 增加中文标签条目（否则会归到「其他」）。
- 发布顺序：所有二进制先上传（或同一 action 内原子上传），清单最后上传；客户端读取到旧清单只会晚一个发布周期提示，不会下载到不存在文件（清单 URL 使用完整版本化地址）。

### 6.2 Windows job 修改
- 同步版本步骤后追加 updater 配置检查（`pubkey` 非空、`createUpdaterArtifacts: true`）。
- 构建命令带环境变量 `TAURI_SIGNING_PRIVATE_KEY` / `TAURI_SIGNING_PRIVATE_KEY_PASSWORD`；产出的 `.nsis.zip` 与 `.sig` 一并复制进 `dist/` 上传。
- 可选 Authenticode 签名步骤（P2）。

### 6.3 mobile job 修改
- versionCode 新公式；`--dart-define=APP_VERSION_CODE="$BUILD_NUMBER"` 同时传给 mobile 与 tv。
- 把 release keystore 证书 SHA-256 指纹输出到环境（`keytool -list -v -keystore ...` 解析 `SHA256:`）供 manifest 脚本写入 `signer_sha256`；或把指纹固定为仓库常量（更简单，但轮换 keystore 时要同步改客户端）。

### 6.4 web job 修改
- 构建后生成 `dist/version.json`，确保 `VITE_APP_VERSION` 被写入。
- 同步提供给 Docker 镜像的 `/app/web`。

---

## 7. 安全设计

| 风险 | 防护 |
|---|---|
| 清单被篡改 / 中间人 | HTTPS；Windows 用 minisign 验证更新包（内嵌公钥）；Android 下载后校验 SHA-256 + APK 签名证书指纹；P2 对清单加 Ed25519 签名 |
| 镜像源 / 代理投毒 | 所有下载内容都过签名 / 哈希；不因镜像失败降级到无校验安装 |
| 降级攻击 / 旧版漏洞 | 版本号严格大于当前；`version_code` 单调；清单 `min_supported_version` 强制升级提示 |
| 伪造 APK | release keystore 签名 + 固定证书指纹；CI 缺失 keystore 已直接失败 |
| Windows SmartScreen / 杀软 | 建议 Authenticode 签名（P2）；更新失败保留旧版并回退手动下载 |
| 供应链 | GitHub Actions 使用最小 `permissions`（已具备）；签名密钥仅存 GitHub Secrets，不进仓库；tag 保护 / 仅维护者可推 |
| 服务端镜像被替换 | compose 固定版本 tag；发布清单写 digest；可选 `cosign verify` |
| 更新接口滥用 | 静态 GitHub Release 下载；自建代理时只允许白名单资产名，不做开放代理 |

---

## 8. 发布策略、灰度与回滚

- **顺序**：同一 tag 的 web / docker / windows / mobile 构建 → 清单（`manifest` job）→ Release。Windows / Android 若某个 job 失败（`continue-on-error`），该平台不出现在清单中且 `partial=true`；客户端「检查更新」提示「当前平台暂无更新包」，不报错。
- **语义版本 / versionCode**：Android 先切 §5.2 的编码；清单生成时检查大于上一 tag，失败则 CI 失败。
- **灰度（P2）**：`rollout.percent` 由 `deploy/update-policy.json` 或环境变量控制；客户端按 `hash(deviceId+salt)%100` 决策；先在 5% 观察崩溃/安装失败日志（可选匿名上报）再放大。
- **强制更新**：`min_supported_version` 高于当前版本时，客户端弹不可关闭的升级提示；只用于协议/安全不兼容。
- **下架**：重新发布清单（改 `latest.json`/`update-manifest.json`，可手工重传资产到同一 Release）设 `rollout.percent=0` 或移除平台条目；Android 下载完成后安装前可再取一次清单确认 tag 未下架（网络失败时按已下载校验结果处理）。
- **回滚**：服务器回滚镜像；客户端不回滚（已安装新版的用户等下一版前滚修复）。Windows 失败安装保留旧版本，旧安装包仍在 Release 可手动重装。
- **数据兼容**：
  - SQLite 迁移必须单调向前且兼容旧版本回滚（新增列先 nullable / 默认值；先兼容读后删列），更新脚本始终先备份；
  - 客户端配置 / 本地缓存（IndexedDB、SharedPreferences）字段只增不删，读取时容忍缺失字段；禁止更改包名 / identifier / 应用私有目录。

---

## 9. 分阶段落地计划

| 阶段 | 内容 | 交付物 | 预估 |
|---|---|---|---|
| **P0 基础** | 同步仓库；确定清单 schema；`build_update_manifest.py` + CI `manifest` job；Web `/version.json` 生成；Settings 检查更新改用统一清单（Web 只提示刷新 / Docker 更新） | `update-manifest.json`、`latest.json` 随 Release 发布；Web banner | 0.5–1 天 |
| **P1 Windows + Docker** | Tauri updater 插件、签名密钥、`latest.json`、设置页一键更新；`scripts/update-server.sh` + 备份 / 健康检查 / 回滚；`/api/health.version`；Android versionCode 公式切换与守卫 | Windows 应用内更新；宿主机更新脚本；CI 安全校验 | 2–3 天 |
| **P2 Android 手机 + TV** | `flutter_core/update_service.dart`；下载进度 / 断点 / Wi-Fi 策略；SHA-256 + 证书指纹校验；安装器拉起；手机设置页 + TV 遥控器更新弹窗 | 手机 / TV 应用内更新 | 3–4 天 |
| **P3 增强（可选）** | 清单 Ed25519 签名；灰度 / 下架 / beta 通道；镜像加速（对象存储 / 服务端代理）；Authenticode；cosign；匿名升级成功率指标 | 发布控制台能力 | 2–3 天 |

---

## 10. 验收清单

- **清单 / CI**：每个 tag 发布后 `releases/latest/download/update-manifest.json` 与 `latest.json` 可匿名访问；`sha256` / `size` 与实际资产一致；Windows 失败时清单仍能生成且不含虚假 Windows 条目；`versionCode` 守卫拦截不单调版本。
- **Windows**：旧版 → 新版应用内下载、验签、安装、自动重启成功；关闭播放器 / mpv 场景安装不被占用；断网、篡改安装包（改 1 字节）均拒绝安装且旧版可用；用户配置与缓存保留。
- **Android 手机**：覆盖 arm64 / armeabi-v7a；未知来源权限引导、取消安装、下载中断重试、SHA-256 不匹配拒绝、错误签名 APK 拒绝；升级后服务器配置 / 播放进度保留；`versionCode` 递增。
- **Android TV**：仅遥控器完成检查 → 下载 → 安装；默认焦点安全；包名 `com.vidnest.vidnest_tv` 不被手机包覆盖。
- **Web**：旧页面在服务端升级后 30 分钟内出现「发现新版本」提示，播放中不打断，点击刷新加载新前端且本地配置不丢。
- **Docker**：`update-server.sh` 成功升级并显示新 version；人为制造健康检查失败能自动回滚镜像并恢复备份；旧版本容器可读新库。
- **单测**：版本比较、清单解析、ABI 选择、灰度分桶、分片下载哈希校验、manifest 生成脚本 schema 与版本码守卫。

---

## 11. 待确认决策

1. **更新主源**：首期只走 GitHub Release 固定直链（推荐）还是同时搭建自有镜像 / 对象存储？若目标用户在国内且 GitHub 下载不稳定，建议 P1 后加可配置镜像。
2. **Android versionCode 迁移**：是否现在就切到 `MA*1_000_000 + MI*1_000 + PA`（推荐，避免 patch ≥ 100 后版本冲突）？
3. **Windows Authenticode**：是否有代码签名证书？没有则先只做 Tauri minisign，SmartScreen 提示属预期。
4. **TV 下载策略**：仅 Wi-Fi 默认 + 用户确认（推荐）；是否允许移动网络 / 仅缓存不足时提示？
5. **Beta 通道**：是否需要 prerelease 通道（如 `v1.27.0-beta.1`）？需要时补一个固定 beta 清单地址（分支文件或服务端代理）。

---

## 12. 决策结论与落地状态（v1.27.0 基线）

| 决策项 | 结论 | 落地情况 |
|---|---|---|
| ① 更新源 | **走 CDN 加速** | CI 读取 Actions Variable `UPDATE_CDN_BASE` 改写清单资产主地址，GitHub 直链自动写入 `mirrors` 回退；**已配置为 `https://gh-proxy.com/https://github.com/3055909481/VidNest/releases/download`**，v1.27.0 Release 清单与 `latest.json` 已切换为 CDN 主地址 + GitHub 镜像（实测全部 URL 206 可达） |
| ② Android versionCode | **立即迁移** | CI 改为 `MA*1_000_000 + MI*1_000 + PA`（`v1.26.21 → 1,026,021`，大于旧编码 `12,621`，可无缝覆盖安装）；`patch > 999` 直接构建失败；清单与单测校验 |
| ③ Windows 签名 | **不用 Authenticode** | 不配置代码签名证书；保留 Tauri updater 必需的 minisign 更新签名（密钥已生成并写入 GitHub Secrets，公钥内嵌 `tauri.conf.json`） |
| ④ TV 下载/安装 | **不用确认** | TV `isTv=true` 时自动检查 → 下载 → SHA-256/证书指纹校验 → 调起系统安装器，仅显示进度卡片（系统安装器确认由 Android 系统强制） |
| ⑤ Beta 通道 | **暂时不用** | 仅 stable 通道；预留清单 `channel` 字段与 `UPDATE_MANIFEST_URL` 覆盖入口，后续可加 |

### 已实现清单
- **发布流水线**（`.github/workflows/release.yml`）
  - 新增 `manifest` job：`build_update_manifest.py` 汇总 Windows / 手机三 ABI / TV / Web / Docker digest，生成 `update-manifest.json` 与 `latest.json`（含 minisign 签名与 SHA-256），发布到 Release。
  - Docker 镜像构建注入 `VITE_APP_VERSION` 与 `VIDNEST_VERSION`（`/api/health` 返回 `version`）。
  - Windows 签名构建 + `.exe.sig` 产物收集；缺少 secret 时降级为手动安装包。
  - Android 构建使用新 versionCode 并注入 `APP_VERSION_CODE`；`apksigner` 提取证书指纹写入 `mobile-signers-<tag>.json`。
- **Web**：`/version.json` + `__VN_BUILD_ID__`；`webUpdate.ts` 轮询并显示「发现新版本 → 立即刷新/稍后」横幅（播放中不显示、不自动 reload）；设置页「检查更新」改读统一清单。
- **Windows**：`tauri-plugin-updater`（`latest.json` + minisign + NSIS passive）；启动 15 秒后静默检查；顶栏更新提示条与设置页一键更新；`hooks.nsh` 静默安装完成后自动拉起新客户端。
- **Android 手机**：`flutter_core/update_service.dart` 统一清单检查、ABI 分包选择、CDN/镜像回退下载、SHA-256 校验；Kotlin 通道校验包名/版本/签名证书指纹并通过 FileProvider 拉起系统安装器；设置页「检查更新」。
- **Android TV**：复用核心更新模块，启动自动检查、自动下载安装，遥控器可操作底部进度/错误卡片；设置页也可手动触发。
- **服务端 Docker**：`scripts/update-server.sh`（备份数据 → 固定 tag pull → up → 健康检查 `version` → 失败自动回滚镜像与数据备份）；`web.go` 对 `/version.json` 设置 `no-store`。
- **验证**：CI 脚本 19 项单测 + Web 131 项 + Flutter core 47 / mobile 8 / TV 6 项全部通过；`go build ./...`、`flutter analyze`、Web 构建通过。

### 使用前置（当前均已就绪）
1. **CDN（已配置）**：仓库 Actions Variable `UPDATE_CDN_BASE` = `https://gh-proxy.com/https://github.com/3055909481/VidNest/releases/download`（GitHub 代理加速，非自建对象存储；无需额外回源配置）。清单内资产主地址为 `<UPDATE_CDN_BASE>/<tag>/<filename>`，GitHub 直链保留在 `mirrors` / `updater_mirrors` 作为回退。
   - 实测（2026-12-24）：Windows exe、Android 手机三 ABI、TV APK、`update-manifest.json`、`latest.json` 经 gh-proxy 全部返回 200/206（支持 Range 断点续传），耗时 0.5–1.8s。
   - **更换 CDN**：在 `Settings → Secrets and variables → Actions → Variables` 修改 `UPDATE_CDN_BASE` 即可（若换为自建 CDN，回源规则为 `/<tag>/<filename>` → `https://github.com/3055909481/VidNest/releases/download/<tag>/<filename>`）。下次发布会使用新地址；也可用 `actions/variables` API 直接更新。
   - 已发布版本（v1.27.0）的 `update-manifest.json` / `latest.json` 也已同步改写为 CDN 地址并覆盖上传；GitHub 资产边缘缓存需数分钟刷新。
2. **TAURI_SIGNING_PRIVATE_KEY**：已写入 Actions Secrets；无需 Authenticode 证书。
3. 发布新 tag 后，Release 会包含固定协议入口 `update-manifest.json`、`latest.json`（客户端固定读取，勿改名）、对应带版本归档副本 `update-manifest-<tag>.json`、`latest-<tag>.json`、`VidNest-Windows-Setup-<tag>.exe.sig`、`mobile-signers-<tag>.json`、`SHA256SUMS-<tag>`；所有安装包/侧车文件名均带版本号，后续客户端据清单检查更新。
