# 以仓库根目录为 build context：docker build -f server/Dockerfile .
# 单镜像内含 Go 服务端 + Web 客户端静态页，服务端直接托管 SPA，无需 nginx。
FROM node:22-alpine AS web
WORKDIR /web
# 版本随发布 tag 注入：前端 /version.json 与 APP_VERSION 均来自此变量
ARG VITE_APP_VERSION=dev
ENV VITE_APP_VERSION=$VITE_APP_VERSION
COPY apps/web/package.json apps/web/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY apps/web/ ./
RUN npm run build

FROM golang:1.26-alpine AS builder
ARG VIDNEST_VERSION=dev
RUN apk add --no-cache git ca-certificates
WORKDIR /src/server
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w -X github.com/3055909481/VidNest/server/internal/api.BuildVersion=${VIDNEST_VERSION}" -o /out/vidnestd ./cmd/vidnestd

FROM alpine:3.20
RUN apk add --no-cache ca-certificates ffmpeg tzdata
WORKDIR /app
COPY --from=builder /out/vidnestd /app/vidnestd
COPY --from=web /web/dist /app/web
# 瘦同步中枢：本地 sqlite + 随机密钥持久化 + 内置 Web；无需 PostgreSQL/Redis/Meilisearch
ENV VIDNEST_SERVER_HOST=0.0.0.0 \
    VIDNEST_SERVER_PORT=8080 \
    VIDNEST_SERVER_WEB_DIR=/app/web \
    VIDNEST_DATABASE_DRIVER=sqlite \
    VIDNEST_DATABASE_SQLITE_PATH=/app/data/vidnest.db \
    VIDNEST_STORAGE_TRANSCODE_DIR=/app/data/transcode \
    VIDNEST_STORAGE_IMAGE_DIR=/app/data/images \
    VIDNEST_STORAGE_TRICKPLAY_DIR=/app/data/trickplay \
    VIDNEST_STORAGE_DOWNLOAD_DIR=/app/data/downloads
VOLUME ["/app/data"]
EXPOSE 8080
EXPOSE 41234/udp
ENTRYPOINT ["/app/vidnestd"]
