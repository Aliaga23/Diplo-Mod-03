# syntax=docker/dockerfile:1
# web · imagen en dos etapas.
#   build:   compila la SPA con Vite (tsc + vite build).
#   runtime: Nginx sin privilegios. Sirve dist/ y es la única puerta de entrada: reenvía /api/<servicio>/
#            a cada contenedor por la red interna del compose (ver nginx.conf).

FROM node:24-slim AS build
WORKDIR /app
RUN corepack enable
COPY package.json pnpm-lock.yaml ./
RUN --mount=type=cache,id=pnpm-store,target=/root/.local/share/pnpm/store \
    pnpm install --frozen-lockfile
COPY . .
# La moneda se incrusta en el build (VITE_CURRENCY).
ARG VITE_CURRENCY=BOB
ENV VITE_CURRENCY=${VITE_CURRENCY}
RUN pnpm build

FROM nginxinc/nginx-unprivileged:1.30-alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 8080
