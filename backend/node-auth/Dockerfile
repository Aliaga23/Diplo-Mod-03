# syntax=docker/dockerfile:1
# auth · imagen en dos etapas.
#   build:   instala todo, verifica tipos y deja solo las dependencias de producción.
#   runtime: distroless con Node 24. No tiene shell ni gestor de paquetes y corre sin root.
# La misma imagen aplica las migraciones: el servicio auth-migraciones del compose la arranca con
# el comando "src/scripts/migrate.ts".

FROM node:24-slim AS build
WORKDIR /app
RUN corepack enable
# Primero los manifiestos: mientras no cambien, Docker reutiliza la capa con las dependencias.
COPY package.json pnpm-lock.yaml ./
RUN --mount=type=cache,id=pnpm-store,target=/root/.local/share/pnpm/store \
    pnpm install --frozen-lockfile
COPY tsconfig.json ./
COPY drizzle ./drizzle
COPY src ./src
RUN pnpm typecheck && CI=true pnpm prune --prod

FROM gcr.io/distroless/nodejs24-debian13:nonroot
WORKDIR /app
ENV NODE_ENV=production
COPY --from=build /app/package.json ./
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/drizzle ./drizzle
COPY --from=build /app/src ./src
EXPOSE 4001
# El ENTRYPOINT de la imagen base ya es node.
CMD ["src/server.ts"]
