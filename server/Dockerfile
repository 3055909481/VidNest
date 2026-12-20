FROM golang:1.25-alpine AS builder
RUN apk add --no-cache git ca-certificates
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/vidnestd ./cmd/vidnestd

FROM alpine:3.20
RUN apk add --no-cache ca-certificates ffmpeg tzdata
WORKDIR /app
COPY --from=builder /out/vidnestd /app/vidnestd
COPY configs/ /app/configs/
EXPOSE 8080
ENTRYPOINT ["/app/vidnestd"]
