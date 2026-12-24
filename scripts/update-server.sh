#!/usr/bin/env bash
# VidNest 服务端（Docker）一键更新脚本：备份数据 → 拉取/切换镜像 → 健康检查 → 失败自动回滚
# 保持单容器部署，不引入 Watchtower，也不挂载 Docker socket。
#
# 用法：
#   ./scripts/update-server.sh v1.26.22          # 更新到指定版本
#   ./scripts/update-server.sh latest            # 从更新清单解析最新正式版
#   COMPOSE_FILE=deploy/docker-compose.yml HTTP_PORT=8080 ./scripts/update-server.sh v1.26.22
# 可选环境变量：
#   COMPOSE_FILE（默认 deploy/docker-compose.yml）
#   HTTP_PORT（默认 8080，需与 .env 中 HTTP_PORT 一致）
#   UPDATE_MANIFEST_URL（默认 GitHub latest 清单；可用 CDN 加速地址）
#   HEALTH_TIMEOUT（默认 60 秒）
#   KEEP_BACKUPS（默认 5，仅清理脚本自己生成的备份文件）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="${COMPOSE_FILE:-$ROOT_DIR/deploy/docker-compose.yml}"
HTTP_PORT="${HTTP_PORT:-8080}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-60}"
KEEP_BACKUPS="${KEEP_BACKUPS:-5}"
MANIFEST_URL="${UPDATE_MANIFEST_URL:-https://github.com/3055909481/VidNest/releases/latest/download/update-manifest.json}"
DATA_DIR="$(cd "$(dirname "$COMPOSE_FILE")" && pwd)/data"
BACKUP_DIR="$(cd "$(dirname "$COMPOSE_FILE")" && pwd)/backups"
SERVICE="vidnest"

log()  { printf '\033[36m[update]\033[0m %s\n' "$*"; }
ok()   { printf '\033[32m[ok]\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[warn]\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[31m[error]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}
case "${1:-}" in ""|-h|--help) usage ;; esac
command -v docker >/dev/null 2>&1 || fail "未找到 docker，请先在宿主机安装 Docker"
docker compose version >/dev/null 2>&1 || fail "未找到 docker compose 插件"
[ -f "$COMPOSE_FILE" ] || fail "找不到 compose 文件：$COMPOSE_FILE"

TARGET="${1#v}"
if [ "$1" = "latest" ] || [ "$1" = "vlatest" ]; then
  log "从更新清单解析最新正式版：$MANIFEST_URL"
  tag_json="$(curl -fsSL --max-time 15 "$MANIFEST_URL" || true)"
  # 兼容 python3 / 无 python 时用 sed 兜底
  TARGET="$(printf '%s' "$tag_json" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("platforms",{}).get("docker",{}).get("tag",""))' 2>/dev/null || true)"
  if [ -z "$TARGET" ]; then
    TARGET="$(printf '%s' "$tag_json" | tr -d '\n' | sed -n 's/.*"docker"[^}]*"tag"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
  fi
  [ -n "$TARGET" ] || fail "无法解析最新服务端版本，请手动指定 tag（例如 ./scripts/update-server.sh v1.26.22）"
  TARGET="${TARGET#v}"
fi
case "$TARGET" in
  v[0-9]*) TAG="$TARGET" ;;
  [0-9]*) TAG="v$TARGET" ;;
  *) fail "版本号格式不正确：$1（示例：v1.26.22 或 latest）" ;;
esac
IMAGE="ghcr.io/3055909481/vidnest"

log "目标版本：$TAG（compose: $COMPOSE_FILE）"

# 记录当前运行中的镜像作为回滚点
PREV_TAG=""
CID="$(VIDNEST_VERSION="$TAG" docker compose -f "$COMPOSE_FILE" ps -q "$SERVICE" 2>/dev/null || true)"
if [ -n "$CID" ]; then
  PREV_IMAGE="$(docker inspect --format '{{.Config.Image}}' "$CID" 2>/dev/null || true)"
  case "$PREV_IMAGE" in
    "$IMAGE":*) PREV_TAG="${PREV_IMAGE##*:}" ;;
  esac
  [ -n "$PREV_TAG" ] && [ "$PREV_TAG" != "$TAG" ] && log "当前版本：$PREV_TAG"
fi
if [ -n "$PREV_TAG" ] && [ "$PREV_TAG" = "$TAG" ]; then
  log "当前已运行 $TAG，仍将执行 pull 并重建容器以应用最新镜像"
fi

# 1) 备份数据（sqlite + jwt_secret + 上传/转码数据）
BACKUP_FILE=""
if [ -d "$DATA_DIR" ] && [ -n "$(ls -A "$DATA_DIR" 2>/dev/null || true)" ]; then
  mkdir -p "$BACKUP_DIR"
  STAMP="$(date +%Y%m%d-%H%M%S)"
  BACKUP_FILE="$BACKUP_DIR/vidnest-data-${PREV_TAG:-unknown}-to-${TAG}-${STAMP}.tar.gz"
  log "备份数据目录 $DATA_DIR → $BACKUP_FILE"
  tar -czf "$BACKUP_FILE" -C "$DATA_DIR" .
  ok "备份完成（$(du -h "$BACKUP_FILE" | awk '{print $1}')）"
  # 仅清理本脚本生成的旧备份，保留最近 KEEP_BACKUPS 个
  mapfile -t old_backups < <(ls -1t "$BACKUP_DIR"/vidnest-data-*.tar.gz 2>/dev/null | tail -n +"$((KEEP_BACKUPS + 1))" || true)
  for f in "${old_backups[@]:-}"; do [ -n "$f" ] && [ -f "$f" ] && rm -f -- "$f"; done
else
  warn "数据目录为空或不存在（$DATA_DIR），跳过备份"
fi

rollback() {
  warn "更新未通过健康检查，开始回滚…"
  VIDNEST_VERSION="$TAG" docker compose -f "$COMPOSE_FILE" logs --tail=80 "$SERVICE" 2>/dev/null || true
  if [ -z "$PREV_TAG" ]; then
    fail "没有可回滚的旧版本记录；请手动修复后重新部署（备份：${BACKUP_FILE:-无}）"
  fi
  log "停止新版本容器并回滚到 $PREV_TAG"
  VIDNEST_VERSION="$TAG" docker compose -f "$COMPOSE_FILE" stop "$SERVICE" >/dev/null 2>&1 || true
  if [ -n "$BACKUP_FILE" ] && [ -f "$BACKUP_FILE" ]; then
    log "恢复数据备份 $BACKUP_FILE"
    find "$DATA_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null || true
    tar -xzf "$BACKUP_FILE" -C "$DATA_DIR"
  fi
  if VIDNEST_VERSION="$PREV_TAG" docker compose -f "$COMPOSE_FILE" up -d "$SERVICE"; then
    fail "已回滚到 $PREV_TAG（数据已恢复）；请检查日志后重试。备份保留在：${BACKUP_FILE:-无}"
  else
    fail "回滚到 $PREV_TAG 也失败了，请手动处理。备份在：${BACKUP_FILE:-无}"
  fi
}

# 2) 拉取目标镜像（固定版本标签，避免 latest 漂移）
log "拉取镜像 ${IMAGE}:${TAG}"
VIDNEST_VERSION="$TAG" docker compose -f "$COMPOSE_FILE" pull "$SERVICE" || fail "镜像拉取失败，未改动现有容器"

# 3) 重建并启动目标版本
log "启动 ${SERVICE}（${TAG}）"
VIDNEST_VERSION="$TAG" docker compose -f "$COMPOSE_FILE" up -d "$SERVICE" || rollback

# 4) 健康检查：/api/health 返回 status=ok 且 version 与目标版本一致
log "等待健康检查：http://127.0.0.1:${HTTP_PORT}/api/health（最长 ${HEALTH_TIMEOUT}s）"
HEALTHY=0
DEADLINE=$(( $(date +%s) + HEALTH_TIMEOUT ))
while [ "$(date +%s)" -le "$DEADLINE" ]; do
  BODY="$(curl -fsS --max-time 3 "http://127.0.0.1:${HTTP_PORT}/api/health" 2>/dev/null || true)"
  if [ -n "$BODY" ] && printf '%s' "$BODY" | grep -q '"status":"ok"'; then
    VER="$(printf '%s' "$BODY" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("version",""))' 2>/dev/null || true)"
    if [ -z "$VER" ]; then
      VER="$(printf '%s' "$BODY" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
    fi
    if [ "$VER" = "$TAG" ] || [ "$VER" = "${TAG#v}" ]; then
      HEALTHY=1
      ok "健康检查通过：version=$VER"
      break
    fi
    warn "健康检查通过但版本为「${VER:-未知}」，等待容器应用新镜像…"
  fi
  sleep 2
done
if [ "$HEALTHY" != "1" ]; then
  rollback
fi

ok "服务端已更新到 $TAG"
log "访问：http://127.0.0.1:${HTTP_PORT}  ·  备份：${BACKUP_FILE:-无}"
log "回滚命令（手动）：VIDNEST_VERSION=${PREV_TAG:-<旧版本>} docker compose -f \"$COMPOSE_FILE\" up -d $SERVICE"
