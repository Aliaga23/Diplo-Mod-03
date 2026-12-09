# syntax=docker/dockerfile:1
# notifications · imagen en dos etapas.
#   build:   instala todo, verifica tipos y deja solo las dependencias de producción.
#   runtime: distroless con Node 24. No tiene shell ni gestor de paquetes y corre sin root.

FROM node:24-slim AS build
WORKDIR /app
RUN corepack enable
COPY package.json pnpm-lock.yaml ./
RUN --mount=type=cache,id=pnpm-store,target=/root/.local/share/pnpm/store \
    pnpm install --frozen-lockfile
COPY tsconfig.json ./
COPY src ./src
RUN pnpm typecheck && CI=true pnpm prune --prod

FROM gcr.io/distroless/nodejs24-debian13:nonroot
WORKDIR /app
ENV NODE_ENV=production
COPY --from=build /app/package.json ./
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/src ./src
EXPOSE 4006
CMD ["src/server.ts"]
