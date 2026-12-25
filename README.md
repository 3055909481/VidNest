# VidNest

客户端直连的个人影音库：按 VidHub 3.0 / 网易爆米花的成熟交互逻辑组织媒体库。**无需登录即可完整使用**；需要跨设备同步配置与进度时再选择性登录。

> 服务端**只负责认证与跨设备配置同步**；实际的 NAS / 网盘 / Emby·Jellyfin 等媒体服务器全部由客户端直连，服务端不扫描、不刮削、不代理媒体流。本项目不内置任何片源。

## 状态

- [x] 私有仓库初始化
- [x] P0 地基：Go server 骨架 + 本地源扫描 + 海报墙 API
- [x] P1 核心闭环：TMDB 刮削 + Range 直连/HLS 转码 + Web 播放器 + 进度续播
- [x] 单元测试：覆盖 parse/source/scanner/config/model/metadata/media/search/api
- [x] P2 多源：WebDAV/SMB/Alist + 剧集整理 + Meilisearch 搜索
- [x] P3 高级播放：字幕（外挂/内封/VTT）/HDR→SDR/音轨/章节跳过片头/下一集/截图
- [x] P4 服务端：JWT 认证/用户隔离 + 多端同步（pull/push 幂等、设备、WS 推送）+ Web 端登录与同步接入
- [x] P4 客户端：Tauri 2 桌面壳（复用 Web 构建）+ Flutter 3 移动端（登录/媒体库/video_player 播放/进度同步）
- [x] P5 打磨：RBAC 权限 + 硬件编码器探测与回退 + Flutter TV 端 + 部署编排（nginx/compose）
- [x] 代码审核两轮：修复认证/同步/扫描/索引/转码/媒体源等缺陷并补回归测试（193 项 Go 测试）
- [x] P6 打磨：短时媒体令牌 + HLS 鉴权 + 转码清理；logout/refresh 轮换/设备吊销；远程源回环源桥 + 探测/截图缓存 + Alist 302 + 远程字幕；定时任务 + fsnotify 实时监控；Redis 可选缓存；Web 多源表单/剧集详情/继续观看；CI 工作流
- [x] P6-5 可选增强：OpenSubtitles 在线字幕（搜索/下载/GBK→VTT）、TMDB 海报/背景图本地缓存、Trickplay 拖动预览雪碧图、服务端离线下载（Range 下载/取消/清理）
- [x] 客户端身份统一：VidHub 身份的 Emby/Jellyfin 源 + 全量出站请求 UA/Client 伪装（规避共享库风控）
- [x] Windows 便携启动：零配置 sqlite + 随机密钥持久化、日志落盘、启动失败弹窗、无黑框 GUI 版 + 内置 Web 托管；Release 附加 Android/TV APK
- [x] 界面与架构重做：VidHub 3.0 动线（轮播首页/主题色/分类行/详情页/影视服务器 Tab/同步开关）+ 客户端直连层 + 瘦同步中枢

## 架构定位

| 角色 | 职责 |
|---|---|
| 客户端（Web / Tauri 桌面 / Flutter 移动·TV） | 直连 WebDAV·AList·SMB·网盘·Emby·Jellyfin；目录浏览与勾选文件夹；按文件名刮削（TMDB）；海报墙、详情页、解码播放；本地保存配置与进度 |
| 服务端（瘦同步中枢） | 账号与 JWT 认证、设备/会话吊销、`/api/config/*` 用户级配置同步（乐观锁 + `sync_changes` 游标 + WebSocket 广播）、同步开关；**不接触媒体文件** |
| 浏览器连接桥（同源按需转发） | Web 客户端受 CORS 限制时代为转发目录/登录小请求、为 WebDAV 直链签发短时令牌并转发 Range 流；不保存源配置、不扫描、不索引，桌面/移动端不经过 |
| 可选「服务端辅助模式」 | 旧版扫描/刮削/HLS 转码/图片缓存/离线下载等 API 仍保留，供桌面端或特殊场景接入，但不是默认链路 |

当前发布范围：服务端仅 Docker 镜像；客户端 Windows / Android / Android TV（Web 界面随镜像内置）。

配置 key：`file_sources`、`media_servers`、`library_index`、`preferences`、`playback`；每项的云端同步开关由用户决定（关闭后仅本机可见，不进入同步流）。

## 界面逻辑（对齐 VidHub 3.0 / 网易爆米花）

- **4 个 Tab**：媒体库 / 文件源 / 影视服务器 / 设置；底部悬浮胶囊导航栏，顶部账号/服务器胶囊 + 搜索 + 「···」菜单，对齐 VidHub 3.x 手机端（`apps/web/src/vidhub.css` 为 1:1 视觉层）。首页顶部大幅轮播海报（居中标题 + 评分/年份/简介 + 圆点）+「继续观看」横滑大卡 +「我的媒体」等分类行。
- **媒体库**：`最近添加 / 电影 / 电视剧 / 未观看 / 动画 / 纪录片 / 综艺` 分类行 +「查看全部」；类目可在设置里显示/隐藏/排序；搜索页含历史记录、推荐观看、聚合搜索可开关指定影视服务器。
- **详情页**：海报 + 背景毛玻璃、评分/年份/归类、剧情简介弹窗、演职人员、文件路径/名称/大小、播放按钮、剧集快速选择（季 Tab + 集网格）。
- **文件源**：空状态引导「添加」；卡片显示来源与影片数；长按/右键菜单含重新扫描、重命名、禁用、删除、云端同步开关。
- **添加媒体库向导**：按「添加存储」面板分组选类型（本地存储：本地目录；网络存储：SMB/NAS、WebDAV/AList；云盘存储：AList 网盘、网盘直连）→ 填主流字段（地址/端口/共享名/令牌/账号密码/起始路径，每项带示例与「怎么配置」说明）→ 测试连接 → 浏览目录树并勾选文件夹 → 自动扫描刮削生成海报墙。SMB/本地目录/网盘授权等原生协议在 Web 端只登记配置；Windows 客户端（Tauri）另提供 `list_native_dir` / `connect_smb` 原生命令，本地目录与 SMB/NAS 共享（`net use` 建立会话、UNC 直读）可直接测试连接、浏览目录、扫描并用 `asset` 协议播放。网盘默认走客户端扫码 / 账号授权（或 AList 挂载），不需要手填 Cookie；只有「手动填写凭据（高级）」才展开 Cookie / Refresh Token 字段。
- **影视服务器**：独立 Tab，**只是添加 / 展示 / 配置 / 选择服务器列表**（对齐 VidHub 官方的 Media Servers 说明）。支持 Emby / Jellyfin / Plex（及飞牛·绿联·极空间兼容类型）；选择类型自动填入默认端口与协议（Emby/Jellyfin 8096·HTTP，Plex 32400），可粘贴完整地址自动拆解 `scheme/host/port/path`，可用账号密码或 API 密钥，Plex 用 `X-Plex-Token`。添加或「刷新媒体库」后，把服务器自带媒体库的条目（含海报、评分、简介）导入**统一媒体库** `library_index`，与 NAS / 网盘文件源一起在主页海报墙展示，从主页详情/播放观看；卡片提供编辑、首页显示开关、云端同步开关、聚合搜索开关与删除（删除会清理已导入影片）。
- **统一媒体库**：官方文档定义 Media Library 的所有影片来自文件源，添加文件夹后自动 search/scrape/add；本项目把影视服务器条目也汇入同一张表，`sourceId = server:<id>` 区分来源，停用的服务器只隐藏其影片，海报/分类/详情/搜索/播放全部走同一条链路。
- **命名规则**：电影「片名.年份」、剧集「剧名.S01E01」、特别篇 S00E01；支持 `[tmdbid=27205]` 优先识别；TMDB API Key 在设置中填写。

## 技术栈

| 层 | 选型 |
|---|---|
| 同步服务 | Go 1.26 / Gin / GORM（瘦中枢：认证 + 配置同步） |
| 数据库 | 默认 sqlite（`data/vidnest.db`）；旧版 PostgreSQL / Redis / Meilisearch API 仍保留为可选辅助模式 |
| 流媒体 | FFmpeg 6/7 |
| Web | React 18 + TypeScript + Vite + hls.js |
| 桌面 | Tauri 2 (Rust) + mpv sidecar |
| 移动 | Flutter 3 + media_kit (libmpv) |

## 目录结构

```
vidnest/
├── server/          # Go 媒体服务器
├── packages/shared/ # 前后端共享类型 / OpenAPI 生成物
├── apps/
│   ├── web/         # React 网页 + 管理后台
│   ├── desktop/     # Tauri 桌面端
│   ├── mobile/      # Flutter 移动端
│   └── tv/          # Flutter TV 端
└── deploy/          # Docker Compose 编排
```

## 快速启动

服务端只需 Docker（单容器、无需源码与数据库）：

```bash
cd deploy
cp .env.example .env          # 可选：VIDNEST_VERSION / HTTP_PORT / JWT_SECRET / BRIDGE_ALLOW_LOOPBACK
docker compose up -d
# Web + API：http://<服务器IP>:8080/  （镜像内置 SPA，服务端直接托管）
# 健康检查：http://<服务器IP>:8080/api/health
# 无需登录即可添加媒体库、直连播放；如需跨设备同步，在「设置 → 账号与同步」注册（第 1 个用户为 admin）
```

从 Release 的部署包启动：解压 `vidnest-deploy-<tag>.tar.gz` 后同样是 `cp .env.example .env && docker compose up -d`。
`JWT_SECRET` 留空时首次启动自动生成强随机值写入 `data/jwt_secret`，重启不变；数据在 `deploy/data/`。

**服务端更新（保留数据，失败自动回滚）**：`./scripts/update-server.sh v1.26.22`（或 `latest` 从更新清单解析最新版）；脚本先备份 `deploy/data/`，拉取固定版本镜像并重建容器，再校验 `/api/health` 的 `version`；不通过自动回滚镜像与数据。
**多端在线更新**：Windows 客户端应用内检查/下载/验签/安装（启动 15 秒后自动检查，也可在「设置 → 关于与更新」手动检查）；Android 手机「设置 → 检查更新」下载并校验 APK 后调起系统安装器；Android TV 启动后自动检查、下载并调起安装器；Web 端通过 `/version.json` 探测新构建并提示点击刷新。发布流水线会生成 `update-manifest.json` / `latest.json` 随 Release 发布，详见 [docs/online-update.md](docs/online-update.md)。已配置仓库 Actions Variable `UPDATE_CDN_BASE` = `https://gh-proxy.com/https://github.com/3055909481/VidNest/releases/download`（GitHub Release 加速代理，按 `<CDN>/<tag>/<filename>` 拼接），清单内安装包主地址自动走 CDN 加速、GitHub 直链写入 `mirrors` 回退；更换 CDN 只需修改该变量。

客户端在设置里填服务端地址（如 `http://192.168.1.10:8080`）即可登录并同步配置；媒体文件由客户端直连，不经过服务端。

**权限**：admin 可管理媒体源/扫描/刮削/重建索引/任务；member 只能浏览、播放、保存进度与同步。
**硬解**：转码自动探测 `h264_nvenc` → `h264_qsv` → `h264_videotoolbox` → `libx264`，可用 `GET /api/system/capabilities` 查看；也支持 `video_encoder` 显式指定。
**媒体令牌**：`<video>/<track>/<img>` 与 HLS 不再接受长效 access token；先调 `POST /api/media/token` 换取短时 `mt`（scope+item 绑定）。HLS 由 `/api/stream/:id/hls/index.m3u8` 与 `/api/stream/:id/hls/:seg` 受控输出，m3u8 分片行自动追加 `mt`；原来的 `/data/transcode` 静态目录已移除。
**会话**：`POST /api/auth/logout` 吊销当前会话族并拉黑 access token；refresh 轮换 + 重放检测（旧 refresh 重放会吊销整族）；`DELETE /api/sync/devices/:id` 吊销设备（该设备重新用密码登录即恢复）。
**后台任务**：`GET /api/tasks`、`POST /api/tasks/:name/run`（admin）。内置 `scan-all`（间隔 `scan.interval_minutes`）、`clean-transcode`（转码目录 24h/缩略图 7 天）、`purge-tokens`、`watch-reconcile`；`scan.watch=true` 时本地源使用 fsnotify 实时增量扫描（远程源不监控，避免风控）。
**远程源**：探测/章节/截图/转码经仅监听 `127.0.0.1` 的回环源桥按 Range 读取，不再整文件下载；探测结果缓存到 `item.metadata.media_probe`（按 size+mtime 失效），截图缓存 7 天；远程源支持同目录外挂字幕与 GBK→UTF-8 转码纠错；AList 源可配 `config.mode=auto|redirect`，预检后仅公网可达且无凭据的直链才 302，否则回退代理。
**缓存**：`redis.addr` 为空使用进程内内存；配置 Redis 后用于 access 黑名单/登录限流（Redis 故障自动降级为内存，重启从 DB 重载黑名单）。

## 客户端身份与 Emby 风控

部分共享 Emby/Jellyfin 库会按客户端名（`Client` / `User-Agent` / `X-Application`）做白名单，陌生软件连接会触发封号。VidNest 的**所有出站请求统一使用 VidHub 客户端身份**，不暴露自身名称：

| 层面 | 行为 |
|---|---|
| 通用出站 | WebDAV / Alist / AList 302 预检 / 网盘直链 / TMDB 图片 / TMDB API / 在线字幕 请求统一 `User-Agent: VidHub/1.0.0`（覆盖 Go 默认的 `Go-http-client/1.1`），并带 `X-Application: VidHub/1.0.0` |
| Emby/Jellyfin 源 | `kind: emby` / `jellyfin`，`X-Emby-Authorization: MediaBrowser Client="VidHub", Device="VidHub", DeviceId="<稳定ID>", Version="1.0.0", Token="..."`，同时带 `X-Emby-Token` 与 Jellyfin 的 `Authorization: MediaBrowser Token="..."`；`/Items` 分页列库，`/Videos/{id}/stream?Static=true` 支持 Range 直串流 |
| 设备稳定 | `identity.device_id` 留空时自动生成并持久化到 `data/device_id`，重启后仍是同一台设备，不会被风控当成新设备 |
| 可覆盖 | `identity.client / version / user_agent / device / device_id`，或环境变量 `VIDNEST_IDENTITY_*`。目标库若校验精确版本/UA，按真实 VidHub 抓包结果覆盖配置即可，无需改代码 |

Web「媒体源」页可直接添加 Emby/Jellyfin 源（填 `url` + `api_key`，可选 `user_id`），用「测试连接」验证身份是否被接受后再扫描入库。
**在线字幕**：配置 `opensubtitles.api_key` 后可用；`POST /api/stream/:id/subtitles/search` 按标题/IMDb（`imdb_id`）、语言（默认 `zh-cn,zh-tw,en`）检索 OpenSubtitles；选中后经 `/api/stream/:id/subtitles/online/:fileid?mt=` 下载（scope=subtitle 媒体令牌）、自动识别 UTF-8/GBK 并转 VTT，结果磁盘缓存 30 天。
**图片缓存**：刮削命中后把 TMDB 海报/背景图下载到 `storage.image_dir`（仅允许 `image.tmdb.org`，≤10MB，SHA-1 命名），metadata 写入 `poster_local`/`backdrop_local`，经公开端点 `GET /api/images/:name` 提供（`Cache-Control: 86400`）；Web 海报墙优先用本地缓存并在失败时回退外链。
**Trickplay**：`POST /api/stream/:id/trickplay`（可带 `interval/width/cols/rows/force`）异步用 ffmpeg 生成 `tile_NNN.jpg` 雪碧图与 `trickplay.json`（间隔默认 10s、单帧 160 宽、5×5 网格）；`GET /api/stream/:id/trickplay` 查状态/元数据；雪碧图经 `/api/stream/:id/trickplay/:file?mt=`（scope=trickplay）访问；30 天未访问自动清理。
**离线下载**：`POST /api/downloads {item_id}` 流式复制源文件到 `storage.download_dir/{item_id}/{name}`（进度、取消/删除、重启恢复标记中断）；`GET /api/downloads` 列表；`DELETE /api/downloads/:id` 取消并清理；文件经 `/api/stream/:id/download?mt=`（scope=download）带 `Content-Disposition` 与 Range 下载；Web 播放器提供“离线下载”按钮。

## 多端构建

工作区自带便携工具链（`scripts/toolchain-env.sh`，仅当前 shell 生效，不入库）：

```bash
# Git Bash：启用工作区本地 Rust(GNU)+MinGW+Flutter
source scripts/toolchain-env.sh

# 桌面端（Tauri 2，复用 apps/web/dist；需要本机 WebView2 运行时）
cd apps/web && npm run build
cd ../desktop/src-tauri && cargo build          # 或 npx tauri build（需安装 @tauri-apps/cli）

# 移动端（Flutter 3；Android/iOS 需对应 SDK）
cd apps/mobile && flutter pub get
flutter analyze && flutter test
flutter build web                                # 无 SDK 时的编译验证
# flutter build apk / flutter build ios          # 需 Android SDK / macOS Xcode

# TV 端（Flutter 3；遥控器方向键焦点导航 + 确定键播放）
cd apps/tv && flutter pub get
flutter analyze && flutter test && flutter build web
# flutter build apk                              # 需 Android SDK（Android TV）
```

> 桌面端通过 `http://127.0.0.1:8080` 访问本机服务端；移动端登录页可配置服务器地址（Android 模拟器默认 `http://10.0.2.2:8080`）。

## 发布（服务端 = Docker；客户端 = Windows / Android / Android TV）

推送 `v*` tag（或手动触发 `release` workflow）后，GitHub Actions 的 5 个 job：

| Job | 产物 |
| --- | --- |
| `web client` | 编译 Web SPA（`npm test` + `npm run build`），供 Docker 镜像与 Windows 客户端内置 |
| `docker image + deploy bundle` | 构建并推送 `ghcr.io/3055909481/vidnest:<tag>` 与 `:latest`；打包 `vidnest-deploy-<tag>.tar.gz` |
| `windows client (nsis)` | `VidNest-Windows-Setup-<tag>.exe`（Tauri 2 安装包） |
| `android + tv apks` | 3 个分 ABI 手机 APK + TV APK（文件名均带版本号，如 `vidnest-mobile-v1.27.23-arm64-v8a-release.apk`、`vidnest-tv-v1.27.23-release.apk`） |
| `publish GitHub release` | `SHA256SUMS-<tag>` + 创建 Release + 逐产物中文用途标签与分组说明正文 |

### 产物对照表：哪个是 server

**服务端只有一个 Docker 镜像** `ghcr.io/3055909481/vidnest:<tag>`，由 CI 推送到 GHCR，不再发布 5 平台二进制 / Windows 便携包 / GUI exe。Release 里 `vidnest-deploy-*.tar.gz` 是它的部署配置，其余全是客户端安装包：

| 产物 | 角色 | 说明 |
| --- | --- | --- |
| `ghcr.io/3055909481/vidnest:<tag>` | **服务端（Docker 镜像）** | 认证 + 跨设备配置/进度同步；内置 sqlite、随机密钥持久化、内置 Web 页 |
| `vidnest-deploy-<tag>.tar.gz` | **服务端部署包** | `docker-compose.yml` / `.env.example` / `nginx.conf`（可选反代）/ README |
| `VidNest-Windows-Setup-<tag>.exe` | Windows 客户端 | Tauri 2 NSIS 安装包，内含 Web 界面 |
| `vidnest-mobile-<tag>-*-release.apk` | Android 客户端 | 分 ABI：arm64 / 32 位 / x86_64，文件名带版本号 |
| `vidnest-tv-<tag>-release.apk` | Android TV 客户端 | 遥控器方向键导航，文件名带版本号 |
| `SHA256SUMS-<tag>` | 校验 | `sha256sum -c SHA256SUMS-<tag>` |

镜像自带 Web 客户端，服务端 `web_dir` 直接托管 SPA 并提供 SPA 回退，无需 nginx / PostgreSQL / Redis / Meilisearch。所有出站请求统一使用 VidHub 客户端身份。

### 浏览器连接桥

Web 客户端直连第三方存储会被 CORS 与「`<video>` 不能携带 Authorization 头」限制，因此提供**按需、同源、不落盘**的转发通道（桌面端 / 移动端用原生网络栈，完全不经过桥）：

- `POST /api/bridge/http`：转发 PROPFIND / GET / POST 目录与登录请求（请求体 1MB、响应 4MB、15s 超时上限，无需登录）
- `POST /api/bridge/sign`：把 WebDAV 直链与 Basic 凭据加密进 2 小时自包含令牌，避免在 URL 暴露凭据（无需登录）
- `GET /api/bridge/stream?t=`：用令牌转发 Range 媒体流，供 `<video src>` 播放
- 安全：桥端点不要求 JWT（未登录可用），也不读写任何用户数据；仅 http/https；请求头白名单；禁止回环 / 链路本地 / 云元数据地址（防 SSRF，含 DNS rebinding 与重定向校验）；`VIDNEST_BRIDGE_ALLOW_LOOPBACK=true` 才允许同机源
- 播放优先走上游直链（AList `raw_url`、Emby `api_key`、Plex `X-Plex-Token`），只有需要 Basic 认证的 WebDAV 才经过桥

### 媒体库导入诊断与本地缓存

- 导入前先探测免鉴权端点（`/System/Info/Public`，Plex `/identity`），自动尝试 `https:443` / `http:8096` / `https:8920` / `http:80` / `http:32400` 及反代根路径等候选地址；命中后自动回写 `scheme/port/path`，修复「https 域名被旧版本存成 http:8096」这类历史配置。
- 每个请求都有硬超时（直连/桥 9 秒、探测 5 秒），不会无限挂起；首页空状态持续显示导入进度、失败原因、连接诊断（可复制）、本地存储占用，以及「刷新服务器媒体库 / 清理本地缓存」。
- 配置写入分级降级（原始 → 精简索引 → 更小索引 → 仅源与偏好），`localStorage` 配额满时不再中断导入；内存态始终是完整配置的唯一事实来源，云端拉取不会覆盖本机刚导入的索引。

### 并行刷新、增量上屏与缓存

- **缓存**：媒体库索引与「上次刷新时间 / 地址 / 影片数」保存在本地（独立小键 `vidnest-server-sync`）。缓存新鲜（6 小时）时启动**零网络请求**、直接显示海报墙；过期才在后台静默刷新，不阻塞界面、不跳转页面。
- **并行**：地址候选最多 4 路并发探测，媒体库板块最多 4 路并发读取；上次已验证的地址直接命中，跳过候选探测。
- **边刷边显示**：每个板块读完立即把该批影片合并进主页媒体库（批次不推云端，刷新结束统一推一次），首页实时显示「已显示 N 部 · 板块名」。
- **桌面界面**：左侧竖栏支持收起/展开（记住状态），顶部搜索条，主区全宽轮播 + 继续观看 + 分类快捷入口 + 大尺寸海报墙；手机端样式不受影响。

```bash
git tag -a v1.4.0 -m "VidNest v1.4.0" && git push origin v1.4.0
```

### 参考项目与借鉴（Apple 风界面 + 键位）

对比 [NipaPlay-Reload](https://github.com/AimesSoft/NipaPlay-Reload) 与 [LinPlayer](https://github.com/zzzwannasleep/LinPlayer) 后，落地了以下能力：

| 能力 | 来源 | 实现 |
| --- | --- | --- |
| Apple 风格设计系统 | NipaPlay 毛玻璃 / LinPlayer 克制扁平 | `apple.css`：SF 字体栈、毛玻璃顶栏/侧栏/菜单、系统蓝强调、分段控件、大标题、卡片悬浮抬升与按压缩放、`focus-visible` 焦点框、`prefers-reduced-motion`、完整浅色主题 |
| 播放页键盘 + 遥控器操控 | LinPlayer 全键盘 / NipaPlay 自定义快捷键 | `shortcuts.ts`：空格/K 播放暂停、←→/J/L 10s、Shift+←→ 60s、↑↓ 音量、M 静音、F 全屏、P 画中画、S 截图、`[ ]` 倍速、`, .` 字幕延时、N/B 切换版本、Esc 逐层返回；兼容 `MediaPlayPause` 等 Android/TV 媒体键；`?`/H 打开快捷键提示层 |
| 发现页与聚合视图 | LinPlayer 发现页/跨服聚合、NipaPlay 番剧管理 | `discover.ts` + 发现 Tab：今日推荐（当天稳定）、高分、收藏、观看历史、继续观看、类型分组、媒体库统计；全部基于本地数据，不依赖外部榜单 |
| 打开视频链接 | NipaPlay 在线 URL 播放 | 文件源菜单「打开视频链接」→ Apple 风弹窗 → 直接进自绘播放器 |
| 平台按键习惯 | Android/TV 惯例 | 手机端底部 5 Tab、≥44px 触摸目标、无 hover 依赖；桌面端 hover/键盘/右键；`Ctrl/⌘+K` 或 `/` 全局搜索，Esc 逐层关闭 |

### 阶段 B / C：弹幕、字幕增强、检查更新、本机视频

| 能力 | 说明 |
| --- | --- |
| 本地弹幕（B1） | 播放器右侧面板新增「弹幕」：加载 B 站 XML 或通用 JSON（`[{ time, text, mode, color }]`），滚动/顶部/底部三种模式；字号、透明度、滚动时长、屏蔽词可调，`D` 键开关；轨道稳定不跳行。在线弹幕源（弹弹play 等）需原生客户端/代理，UI 中已注明。 |
| ASS/SSA 字幕（B3） | 字幕弹窗/面板支持加载 `.ass/.ssa`：自动转换为 WebVTT（保留时间轴、换行、基础顶部/底部对齐，去掉绘制与特效标签）；SRT/VTT 照旧。 |
| 检查更新（B2） | 设置页「关于与更新」与列表「检查更新」：查询统一 `update-manifest.json` 比较版本；Windows 走 Tauri updater 应用内下载、minisign 验签、NSIS 被动安装并自动重启；Android 手机/TV 下载 APK，校验 SHA-256 / 证书指纹 / 包名后调起系统安装器（TV 无需确认自动执行）；Web 通过 `/version.json` 提示点击刷新；支持 CDN 主地址与 GitHub 镜像回退。 |
| 本机视频（C1） | Windows 客户端「文件源 → 打开本地视频」：Tauri `list_native_dir` 列本机目录 / SMB UNC（修复为返回完整路径），浏览文件夹并点击视频用 `asset` 协议直接播放；Web 端说明改用「打开视频链接」或 WebDAV/AList。 |
| 下载管理（B4） | 播放器「··· → 下载当前影片」加入队列（最多 2 路并发，fetch 流式读取 + 进度 + 取消/重试/删除），完成后触发浏览器/客户端保存到本机；设置 → 下载 显示「正在下载 / 已下载」；流地址（含 api_key）不写入本地记录。 |
| 章节跳转（B7） | Emby/Jellyfin 导入时保留 `MediaSources[0].Chapters`（ticks → 秒），播放器「··· → 章节」列出章节并点击跳转。 |
| 服务器字幕轨（B8） | 导入时保留 `MediaStreams` 中的字幕轨（Index / 语言 / 外挂标记）；播放器字幕弹窗列出服务器字幕，点击经直连/桥读取 `Stream.vtt` 加载。 |
| 移动端手势（B11） | 左半屏上下滑调音量、右半屏上下滑调亮度（0.4–1.6）、横向滑动快退/快进（最多 180 秒）、双击左右半屏 ±10 秒，带居中 HUD；与 Windows 键盘/鼠标操作并存。 |

### 影视服务器协议适配（P0 / P1 / P2）

| 阶段 | 内容 |
| --- | --- |
| P0 标准协议 | `serverProtocol.ts` 统一识别 Emby / Jellyfin / Plex（`/System/Info/Public` 的 `ProductName/Version`、Plex `MediaContainer`）；Jellyfin 10.9+ 使用带 `Client/Device/DeviceId/Version/Token` 的完整 `Authorization`（同时保留 `X-Emby-Token`）；429/503 按服务器记录冷却并提示剩余秒数（带 `Retry-After` 解析）；Emby `/Items` 分页读取（每页 500，最多 2000 条）；`serverTest` 与导入结果回传协议描述（如「Jellyfin Server 10.9.1（兼容模式）」）；无法识别协议时按品牌给出私有协议引导。 |
| P1 私有品牌 | 飞牛 / 绿联 / 极空间 / KinoFlow 会依次尝试兼容路径（`/System/Info/Public`、`/emby/...`、`/jellyfin/...`），兼容模式可直连；原生私有接口未公开文档，不做猜测实现，界面给出对应操作路径（绿联媒体服务器开关与 9443、飞牛兼容层、极空间 SMB/WebDAV）并推荐改用文件层或自定义适配器。 |
| P2 自定义适配器 | 新增「自定义适配器（高级）」类型：用 JSON 声明登录、库列表、条目、播放地址、海报地址模板（`{{username}} {{password}} {{token}} {{libraryId}} {{itemId}} {{base}}`，`|url` 编码），纯声明式 HTTP 映射、不执行脚本；带校验、示例模板、表单编辑与测试连接；随账号配置同步。 |

**暂不实现（需要额外原生扩展或第三方服务，浏览器端硬做就是假功能）**：补帧与 Anime4K 超分、ASS 图形字幕特效、弹弹play 聚合弹幕、Bangumi 同步/新番日历、JS 插件沙盒、多线程下载与分段预取。后续阶段 B/C 将优先做能在当前架构真实落地的部分（本地 XML/JSON 弹幕渲染、下载管理 UI、应用内更新检查、外挂字幕增强等）。


## 已知限制

- Android 手机/TV APK 由 `release.yml` 在打 tag 时构建并附加到 Release（默认 debug 签名，可安装；正式上架签名仍需配置 keystore）；当前不发布 iOS / macOS / Linux 客户端与服务端裸二进制
- 桌面端（Tauri 2）复用 Web 前端并内置 mpv sidecar（Windows 原生内核，安装包内含 mpv.exe）；Android 手机 / Android TV 使用 media_kit（libmpv）内核（支持 MKV / HEVC / AC3 / DTS 等格式，替代此前 video_player/ExoPlayer 内核）
- HLS 媒体令牌 2 小时（直连 15 分钟）过期后播放器未自动续期：长时间暂停后需重新播放（重新换取令牌）
- 多实例部署需共享 Redis；内存缓存模式下 access 黑名单与登录限流仅对单实例有效（refresh 吊销/重放检测走数据库，多实例一致）
- 远程源回环源桥依赖 ffmpeg/ffprobe 与 server 同机/同容器可访问 `127.0.0.1`；源桥不可用时回退为整文件下载到转码目录（无大小上限）
- 图片缓存仅接受 `image.tmdb.org` 且不做过期淘汰（仅随数据卷增长）；未接入 MinIO/对象存储（已从编排移除）
- Trickplay 仅服务端生成 + API 访问，Web/TV 播放器进度条拖动预览尚未渲染雪碧图（客户端可按 `meta` 自行定位：`index=floor(t/interval)`、`tile=index/(cols*rows)`）；`/api/stream/:id/trickplay` 状态需手动触发或自行调度
- 离线下载为服务端本地存储复制（不做转码/分片），占用服务端磁盘；大文件下载令牌 2 小时过期（客户端可重新换取 mt）
- OpenSubtitles 需自备 API Key 且受其配额限制；字幕匹配按标题/IMDb 自动选择首条文件，未做多版本人工确认；磁盘缓存按 30 天清理
- 多音轨选择仍不做持久化；`POST /api/stream/:id/trickplay` 与下载任务为单实例内存状态（重启后已完成的雪碧图/文件可从磁盘恢复，运行中的任务标记失败/中断）
## License

TBD
