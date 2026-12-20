.PHONY: build-server build-web test vet clean compose-up

build-server:
	cd server && go build -o bin/vidnestd ./cmd/vidnestd

build-web:
	cd apps/web && npm install && npm run build

vet:
	cd server && go vet ./...

compose-up:
	cd deploy && docker compose up -d

clean:
	rm -f server/bin/vidnestd
	rm -rf apps/web/dist
