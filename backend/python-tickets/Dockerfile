# syntax=docker/dockerfile:1
# tickets · imagen en dos etapas.
#   build:   uv crea el entorno virtual con las dependencias de producción y ruff revisa el código.
#   runtime: python slim con solo el entorno virtual y el código. Corre con un usuario sin privilegios.
# Los PDF se guardan en /var/lib/entradasya/tickets, que en el compose es un volumen.
# La misma imagen aplica las migraciones (servicio tickets-migraciones del compose).

FROM python:3.14-slim AS build
COPY --from=ghcr.io/astral-sh/uv:0.13 /uv /uvx /usr/local/bin/
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=0
WORKDIR /app
COPY pyproject.toml uv.lock ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-dev --no-install-project
COPY alembic.ini ./
COPY migrations ./migrations
COPY app ./app
RUN --mount=type=cache,target=/root/.cache/uv \
    uvx ruff check .

FROM python:3.14-slim
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app \
 && mkdir -p /var/lib/entradasya/tickets \
 && chown app:app /var/lib/entradasya/tickets
WORKDIR /app
COPY --from=build /app/.venv ./.venv
COPY --from=build /app/alembic.ini ./
COPY --from=build /app/migrations ./migrations
COPY --from=build /app/app ./app
ENV PATH=/app/.venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    TICKETS_DIR=/var/lib/entradasya/tickets
USER 10001:10001
EXPOSE 4005
CMD ["python", "-m", "app"]
