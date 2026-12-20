# VidNest

自托管个人媒体中心：多源聚合（本地 / WebDAV / SMB / 网盘）、元数据刮削、全格式播放、多端进度同步。

> 本项目是 VidHub 类产品的开源实现，仅提供媒体管理与播放技术架构，不内置任何片源。

## 状态

- [x] 私有仓库初始化
- [x] P0 地基：Go server 骨架 + 本地源扫描 + 海报墙 API
- [x] P1 核心闭环：TMDB 刮削 + Range 直连/HLS 转码 + Web 播放器 + 进度续播
- [x] 单元测试：覆盖 parse/source/scanner/config/model/metadata/media/search/api
- [x] P2 多源：WebDAV/SMB/Alist + 剧集整理 + Meilisearch 搜索
- [x] P3 高级播放：字幕（外挂/内封/VTT）/HDR→SDR/音轨/章节跳过片头/下一集/截图
- [x] P4 服务端：JWT 认证/用户隔离 + 多端同步（pull/push 幂等、设备、WS 推送）+ Web 端登录与同步接入
- [ ] P4 客户端壳：Tauri 桌面 + Flutter 移动（需本机 Rust / Flutter 工具链）
- [ ] P3 高级播放：字幕/HDR/音轨/跳过片头/下一集
- [ ] P4 多端同步：桌面 Tauri + 移动 Flutter
- [ ] P5 打磨：TV 端 + 权限 + 部署

## 技术栈

| 层 | 选型 |
|---|---|
| 媒体服务器 | Go 1.22+ / Gin / GORM |
| 数据库 | PostgreSQL 16 + Redis 7 |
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
docker compose up -d
# API: http://localhost:8080/api/health
```

## License

TBD
