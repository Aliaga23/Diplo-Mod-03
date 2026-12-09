# syntax=docker/dockerfile:1
# orders · imagen en tres etapas.
#   build:       publica la app y genera el bundle de migraciones de EF Core (efbundle).
#   healthcheck: binario mínimo en Go, porque la imagen final no tiene curl ni wget.
#   runtime:     ASP.NET chiseled (Ubuntu). No tiene shell ni gestor de paquetes y corre con el
#                usuario app, sin privilegios.
# El servicio orders-migraciones del compose arranca la misma imagen con "/app/efbundle".

FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY Orders.csproj dotnet-tools.json ./
RUN --mount=type=cache,target=/root/.nuget/packages \
    dotnet restore && dotnet tool restore
COPY . .
# Para armar el bundle, EF arranca Program y lee la configuración. Los valores de abajo son de
# relleno y solo existen en este paso; al ejecutarse, el bundle usa las variables reales del
# contenedor.
RUN --mount=type=cache,target=/root/.nuget/packages \
    dotnet publish -c Release -o /out --no-restore -p:UseAppHost=false \
 && DATABASE_URL=postgresql://build:build@localhost:5432/build \
    JWT_SECRET=solo-para-generar-el-bundle-0123456789 JWT_ISSUER=build INTERNAL_API_TOKEN=build \
    EVENTS_URL=http://localhost PAYMENTS_URL=http://localhost \
    TICKETS_URL=http://localhost NOTIFICATIONS_URL=http://localhost \
    dotnet ef migrations bundle --configuration Release --force -o /out/efbundle

FROM golang:1.26 AS healthcheck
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
RUN cd /healthcheck && go mod init healthcheck \
 && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/healthcheck .

FROM mcr.microsoft.com/dotnet/aspnet:10.0-noble-chiseled
WORKDIR /app
COPY --from=build /out/ ./
COPY --from=healthcheck /out/healthcheck ./healthcheck
ENV DOTNET_BUNDLE_EXTRACT_BASE_DIR=/tmp
EXPOSE 4003
ENTRYPOINT ["dotnet", "Orders.dll"]
