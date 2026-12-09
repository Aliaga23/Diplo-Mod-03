# syntax=docker/dockerfile:1
# payments · imagen en dos etapas.
#   build:   go vet y tres binarios estáticos: el servicio, goose (migraciones, solo con el driver de
#            Postgres) y un healthcheck mínimo, porque la imagen final no tiene curl ni wget.
#   runtime: distroless static. No tiene shell ni libc y corre con el usuario nonroot.
# goose lee GOOSE_DRIVER, GOOSE_DBSTRING y GOOSE_MIGRATION_DIR del entorno; el servicio
# payments-migraciones del compose lo arranca con "/app/goose up".

FROM golang:1.26 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY . .
ENV CGO_ENABLED=0
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
    go vet ./... \
 && go build -trimpath -ldflags="-s -w" -o /out/payments ./cmd/payments \
 && go build -trimpath -ldflags="-s -w" \
      -tags="no_clickhouse no_libsql no_mssql no_mysql no_sqlite3 no_vertica no_ydb no_starrocks" \
      -o /out/goose github.com/pressly/goose/v3/cmd/goose
COPY <<'EOF' /healthcheck/main.go
// Pide la URL que recibe como argumento y sale con 0 solo si responde 200.
package main

import (
	"net/http"
	"os"
	"time"
)

func main() {
	c := http.Client{Timeout: 2 * time.Second}
	r, err := c.Get(os.Args[1])
	if err != nil || r.StatusCode != http.StatusOK {
		os.Exit(1)
	}
}
EOF
RUN cd /healthcheck && go mod init healthcheck && go build -trimpath -ldflags="-s -w" -o /out/healthcheck .

FROM gcr.io/distroless/static-debian13:nonroot
WORKDIR /app
COPY --from=build /out/ ./
COPY migrations ./migrations
ENV GOOSE_DRIVER=postgres \
    GOOSE_MIGRATION_DIR=/app/migrations
EXPOSE 4004
ENTRYPOINT ["/app/payments"]
