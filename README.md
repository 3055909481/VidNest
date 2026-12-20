# VidNest

客户端直连的个人影音库：按 VidHub 3.0 / 网易爆米花的成熟交互逻辑组织媒体库，登录同一账号即可跨设备同步配置与进度。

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
| 可选「服务端辅助模式」 | 旧版扫描/刮削/HLS 转码/图片缓存/离线下载等 API 仍保留，供桌面端或特殊场景接入，但不是默认链路 |

配置 key：`file_sources`、`media_servers`、`library_index`、`preferences`、`playback`；每项的云端同步开关由用户决定（关闭后仅本机可见，不进入同步流）。

## 界面逻辑（对齐 VidHub 3.0 / 网易爆米花）

- **4 个 Tab**：媒体库 / 文件源 / 影视服务器 / 设置；首页顶部大幅轮播海报 + 毛玻璃背景，强调色跟随轮播图切换。
- **媒体库**：`最近添加 / 电影 / 电视剧 / 未观看 / 动画 / 纪录片 / 综艺` 分类行 +「查看全部」；类目可在设置里显示/隐藏/排序；搜索页含历史记录、推荐观看、聚合搜索可开关指定影视服务器。
- **详情页**：海报 + 背景毛玻璃、评分/年份/归类、剧情简介弹窗、演职人员、文件路径/名称/大小、播放按钮、剧集快速选择（季 Tab + 集网格）。
- **文件源**：空状态引导「添加」；卡片显示来源与影片数；长按/右键菜单含重新扫描、重命名、禁用、删除、云端同步开关。
- **添加媒体库向导**：分组选类型（本地/网络/云盘）→ 填连接信息 → 测试并浏览目录树 → 勾选文件夹（只选文件夹）→ 命名 → 自动扫描刮削生成海报墙。
- **影视服务器**：独立 Tab，列表显示地址、线路、当前服务器标识；通过 VidHub 客户端身份登录（`/Users/AuthenticateByName`），进入后使用服务器自带自定义媒体库与元数据，播放由客户端解码。
- **命名规则**：电影「片名.年份」、剧集「剧名.S01E01」、特别篇 S00E01；支持 `[tmdbid=27205]` 优先识别；TMDB API Key 在设置中填写。

## 技术栈

| 层 | 选型 |
|---|---|
| 同步服务 | Go 1.26 / Gin / GORM（瘦中枢：认证 + 配置同步） |
| 数据库 | PostgreSQL 16 + Redis 7（或便携 sqlite + 内存缓存） |
| 搜索 | Meilisearch |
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

```bash
cd deploy
cp .env.example .env          # 必填 JWT_SECRET（>=16 位随机值，openssl rand -hex 32）；按需改 MEDIA_ROOT / TMDB_API_KEY
cd .. && (cd apps/web && npm run build)   # 生成 Web 静态资源供 nginx 托管
cd deploy && docker compose up -d --build
# Web: http://localhost (nginx: 托管前端 + 反代 /api /ws /data)
# API: http://localhost:8080/api/health
# 首次打开 Web 注册，第 1 个用户自动成为 admin，后续为 member
```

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

## 发布

推送 `v*` tag（或手动触发 `release` workflow）后，GitHub Actions 会：
- 交叉编译 Go 服务端 5 个平台（linux/amd64、linux/arm64、windows/amd64、darwin/amd64、darwin/arm64，CGO 关闭），并额外构建 Windows 无黑框 GUI 版 `vidnestd-gui.exe`
- 构建 Web 静态包 `vidnest-web-<tag>.tar.gz` 与部署包 `vidnest-deploy-<tag>.tar.gz`（compose/nginx/env 示例/配置/Dockerfile）
- 构建 **Android 手机 APK**（split-per-abi）与 **Android TV APK**，直接附加到 Release
- 组装 **Windows 便携包** `vidnest-windows-amd64.zip`（`VidNest.exe` GUI 版 + Console 版 + `web/` + 便携 `configs/config.yaml` + 使用说明）
- 汇总 `SHA256SUMS` 并创建 GitHub Release；发布后自动给每个产物打中文用途标签（`label`），并在 Release 正文写入分组说明

### Release 产物对照表：哪个是 server

**服务端 = 所有 `vidnestd*` 文件**（`vidnestd` = VidNest Daemon），以及便携包里的 `VidNest.exe` / `VidNest-Console.exe`。它只负责账号认证与跨设备配置同步，不存放、不转存媒体文件；视频由客户端直连 NAS/网盘/Emby/Jellyfin 读取。Release 页面上每个产物名旁都带 `【服务端】`/`【Web 客户端】` 等标签。

| 产物 | 角色 | 说明 |
| --- | --- | --- |
| `vidnest-windows-amd64.zip` | **服务端 + 内置 Web（推荐）** | 解压双击 `VidNest.exe`，自动打开 `http://127.0.0.1:8080` |
| `vidnestd-gui.exe` | **服务端** | Windows 无黑框 GUI 版，双击启动并自动开浏览器 |
| `vidnestd_windows_amd64.exe` | **服务端** | Windows 控制台版（有黑框，便于看日志） |
| `vidnestd_linux_amd64` / `vidnestd_linux_arm64` | **服务端** | Linux x86_64 / ARM64，服务器、NAS、软路由 |
| `vidnestd_darwin_amd64` / `vidnestd_darwin_arm64` | **服务端** | macOS Intel / Apple Silicon |
| `vidnest-web-<tag>.tar.gz` | Web 客户端 | 静态 SPA，可交给 nginx 或由服务端 `web_dir` 托管 |
| `vidnest-mobile-app-*-release.apk` | 手机客户端 | Android 分 ABI 包（arm64 / 32 位 / x86_64） |
| `vidnest-tv-release.apk` | TV 客户端 | Android TV，遥控器方向键导航 |
| `vidnest-deploy-<tag>.tar.gz` | 部署包 | compose / nginx / env 示例 / config / Dockerfile |
| `SHA256SUMS` | 校验 | `sha256sum -c SHA256SUMS` |

服务端零配置启动：`chmod +x vidnestd_linux_amd64 && ./vidnestd_linux_amd64`，浏览器打开 `http://127.0.0.1:8080`，首次注册的第一个用户为 admin；手机/TV 客户端在设置里填服务端地址（如 `http://192.168.1.10:8080`）。

### Windows 便携版（解决双击黑框闪退）

裸 `vidnestd_windows_amd64.exe` 双击时若没有 `configs/config.yaml`，旧版会尝试连 PostgreSQL 失败并立即退出，控制台黑框一闪而过。现在：

1. **零配置可运行**：无配置文件时自动使用本地 sqlite（`./data/vidnest.db`）、本机监听、随机 JWT 密钥持久化到 `data/jwt_secret`（重启不变）、VidHub 客户端身份。
2. **无黑框 GUI 版**：`vidnestd-gui.exe`（Windows GUI 子系统，构建参数 `-H=windowsgui`）不创建控制台窗口，启动后自动打开 `http://127.0.0.1:8080`；服务端口可用 `VIDNEST_SERVER_PORT` 覆盖，自动化冒烟可用 `VIDNEST_NO_BROWSER=1`。
3. **内置 Web 托管**：`server.web_dir` 指向含 `index.html` 的目录时，服务端直接托管 SPA 并提供 SPA 回退（无需 nginx）；便携包已内置 `web/`。
4. **失败可见**：启动/运行错误写入 `data/vidnestd.log`，Windows 下弹消息框说明原因（如端口占用），不再静默退出。
5. `VidNest-Console.exe` 供需要看控制台输出时使用；结束服务在任务管理器结束 `VidNest.exe`。

```bash
git tag -a v1.0.0 -m "VidNest v1.0.0" && git push origin v1.0.0
```

## 已知限制

- Android 手机/TV APK 由 `release.yml` 在打 tag 时构建并附加到 Release（默认 debug 签名，可安装；正式上架签名仍需配置 keystore）；iOS 仅 `.github/workflows/mobile-build.yml` 手动 `--no-codesign` 编译验证（macOS runner 需账号额度）
- 桌面端（Tauri 2）仅复用 Web 前端，未实现本地文件直读 / mpv sidecar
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
