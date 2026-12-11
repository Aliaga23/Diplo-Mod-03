# Contenedores: imágenes firmadas, Docker Compose y Falco

EntradasYa corre en contenedores. Este documento explica las tres piezas:

1. **Imágenes firmadas.** Cada pipeline construye la imagen, la sube a GHCR y la firma con cosign.
   Antes de usar una imagen, se verifica su firma.
2. **Docker Compose.** Los 8 servicios, PostgreSQL y Mailpit se levantan con un solo `compose.yaml`.
3. **Falco.** Vigila los contenedores en ejecución y avisa cuando uno hace algo que no debería.

## 1. Levantar todo en local

Requisitos: Docker Desktop (o Docker Engine con el plugin compose) y `bash`, `curl` y `jq` para la prueba.

```bash
docker compose up -d --build                                   # construye las 8 imágenes y levanta todo
docker compose run --rm auth-migraciones src/scripts/seed.ts   # cuentas de demostración (una sola vez)
BASE=http://localhost:8080 bash scripts/e2e.sh                 # prueba de punta a punta
```

| Dirección | Qué es |
|---|---|
| <http://localhost:8080> | Web: la única puerta de entrada (Nginx dentro del contenedor web) |
| <http://localhost:8025> | Bandeja de Mailpit (correos de prueba) |

Ningún otro puerto se publica. Los servicios y PostgreSQL solo existen en la red `interna`.

Comandos del día a día:

```bash
docker compose ps                        # estado y salud de cada contenedor
docker compose logs -f orders            # logs de un servicio
docker compose up -d --build tickets     # reconstruir y reiniciar un solo servicio
docker compose stop notifications        # criterio 3: la compra sigue funcionando
docker compose down                      # baja todo; los datos quedan en los volúmenes
docker compose down -v                   # baja todo y borra las bases y los PDF
```

## 2. Las imágenes

Todas se construyen en varias etapas: la etapa de build compila y verifica, y la imagen final lleva solo lo
necesario para correr. Ninguna corre como root.

| Servicio | Imagen final | Tamaño | Usuario | Verificación en el build |
|---|---|---|---|---|
| auth | `distroless/nodejs24-debian13` | 180 MB | 65532 (nonroot) | `tsc` |
| notifications | `distroless/nodejs24-debian13` | 166 MB | 65532 (nonroot) | `tsc` |
| events | `python:3.14-slim` + venv de uv | 274 MB | 10001 (app) | `ruff` |
| tickets | `python:3.14-slim` + venv de uv | 330 MB | 10001 (app) | `ruff` |
| orders | `dotnet/aspnet:10.0-noble-chiseled` | 174 MB | 1654 (app) | compilación |
| payments | `distroless/static-debian13` | 31 MB | 65532 (nonroot) | `go vet` |
| checkin | `distroless/static-debian13` | 32 MB | 65532 (nonroot) | `go vet` |
| web | `nginx-unprivileged:1.30-alpine` | 62 MB | 101 (nginx) | `tsc` + `vite build` |

Las imágenes distroless y chiseled no tienen shell ni gestor de paquetes. Como tampoco traen `curl`, las de Go
y .NET llevan un binario `healthcheck` de unos pocos KB, compilado en el mismo Dockerfile, que usa el
healthcheck del compose.

Cada imagen trae también su herramienta de migraciones: drizzle (auth), alembic (events y tickets), el bundle
de EF Core (orders) y goose (payments y checkin).

## 3. El compose

`compose.yaml`, en la raíz del repositorio, aplica todo lo visto en clase:

- **`build` e `image`.** En local, `--build` construye cada imagen desde su carpeta. En el servidor no se
  construye nada: se descarga la imagen firmada de GHCR. La variable `<SERVICIO>_IMAGEN` fija el digest exacto
  que verificó el pipeline.
- **`healthcheck`.** Cada servicio consulta su propio `/health/ready`, que también comprueba sus
  dependencias, como la base de datos. Corre cada 5 s, con 3 s de timeout y 5 reintentos.
- **`depends_on` con `service_healthy`.** orders espera a events, payments y tickets. checkin espera a
  tickets, y la web espera a los 5 servicios públicos. notifications se arranca antes de orders, pero no se
  exige que esté sano: si cae, la compra sigue (criterio 3).
- **Migraciones como contenedores de una sola vez.** `auth-migraciones`, `events-migraciones` y las demás
  usan la misma imagen que su servicio, con otro comando. El servicio arranca solo cuando sus migraciones
  terminan bien (`service_completed_successfully`). Es el mismo patrón que los *init containers* de
  Kubernetes.
- **`restart: unless-stopped`.** Si un contenedor se cae, se reinicia; si lo detenemos a mano, se queda
  detenido. Las migraciones usan `restart: "no"`.
- **Endurecimiento en todos los contenedores de la aplicación:**
  - `read_only: true`, con `/tmp` en memoria.
  - `cap_drop: [ALL]`.
  - `no-new-privileges`.
- **Dos redes.**
  - `interna` es `internal: true`: los servicios no tienen salida a internet.
  - `publica` solo la usan la web y la bandeja de Mailpit.

Los valores por defecto del compose son de desarrollo. En el servidor se pasan los reales con un archivo de
variables; las variables posibles están en [`.env.example`](../.env.example).

## 4. Imágenes firmadas con cosign

### Las llaves

Se usa un par de llaves generado con `cosign generate-key-pair`:

| Archivo | Dónde está |
|---|---|
| `cosign.pub` | En la raíz del repositorio. Cualquiera puede verificar con ella |
| `cosign.key` | **Nunca en el repo.** Va en el secret `COSIGN_PRIVATE_KEY` del repositorio en GitHub |
| contraseña de la llave | Secret `COSIGN_PASSWORD` |

### El pipeline

Hay un workflow por servicio (`.github/workflows/<servicio>.yml`) y cada uno tiene dos jobs.

**`imagen`**, en un runner de GitHub:

1. Construye la imagen y la sube a `ghcr.io/aliaga23/entradasya-<servicio>`, con la etiqueta del commit y
   `latest`.
2. La **firma** con `cosign sign --key env://COSIGN_PRIVATE_KEY <imagen>@<digest>`. Se firma el *digest* y
   no la etiqueta, porque una etiqueta puede apuntar a otra imagen mañana y un digest no.
3. **Verifica** la firma con `cosign verify --key cosign.pub`.

**`compose`**, en otro runner de GitHub, limpio:

1. **Vuelve a verificar las firmas** con `cosign.pub` antes de usar las imágenes, con
   [`scripts/verificar-imagenes.sh`](../scripts/verificar-imagenes.sh). La imagen recién construida se verifica
   por su digest; las otras siete, por su `latest`. El script devuelve cada imagen fijada al digest que
   verificó (`<SERVICIO>_IMAGEN=...@sha256:...`). Si alguien cambió una imagen en el registry después de
   firmarla, la verificación falla y el job se corta antes de correr nada.
2. Levanta los 8 servicios con `docker compose up -d --no-build --wait`, usando solo esos digests.
3. Crea las cuentas de demostración y corre la prueba de punta a punta (`scripts/e2e.sh`) contra la web.

El mismo script sirve para levantar el compose en cualquier máquina usando solo imágenes verificadas:

```bash
bash scripts/verificar-imagenes.sh > imagenes.env    # falla si alguna firma no es válida
set -a; . ./imagenes.env; set +a
docker compose up -d --no-build --wait
```

### Verificar a mano

```bash
cosign verify --key cosign.pub ghcr.io/aliaga23/entradasya-orders:latest
```

Tres casos, probados contra un registry local:

| Caso | Resultado |
|---|---|
| Imagen firmada, verificada con `cosign.pub` | `The cosign claims were validated` |
| La misma imagen, verificada con otra llave pública | `accepted signatures do not match threshold` |
| Etiqueta que ahora apunta a otra imagen (imagen alterada) | `no signatures found` |

## 5. Falco

Falco observa las llamadas al sistema del kernel con el driver `modern_ebpf`. Viene como un servicio más del
compose, con privilegios y acceso al socket de Docker para saber a qué contenedor pertenece cada evento.
Además de sus reglas por defecto, carga las de [`infra/falco/reglas-entradasya.yaml`](../infra/falco/reglas-entradasya.yaml):

| Regla | Prioridad | Cuándo salta |
|---|---|---|
| Shell en un contenedor de EntradasYa | WARNING | Se abre `sh`, `bash` o similar dentro de un contenedor de la app |
| Gestor de paquetes en un contenedor de EntradasYa | ERROR | `apt`, `apk`, `pip`, `npm`… dentro de un contenedor en ejecución |
| Escritura en directorios del sistema en EntradasYa | ERROR | Se abre para escritura algo bajo `/etc`, `/usr`, `/bin` o `/app` |
| Conexión fuera de la red interna desde EntradasYa | CRITICAL | Un servicio se conecta a una IP pública (posible exfiltración) |

Probarlo:

```bash
docker compose exec tickets sh -c 'id'       # dispara "Shell en un contenedor de EntradasYa"
docker compose exec tickets pip --version    # dispara "Gestor de paquetes…"
docker compose exec auth sh                  # falla: la imagen distroless no tiene shell
docker compose logs falco | grep EntradasYa
```

Ejemplo de alerta:

```
Warning Shell en un contenedor de EntradasYa (contenedor=entradasya-tickets-1
imagen=ghcr.io/aliaga23/entradasya-tickets:latest usuario=<NA> uid=10001 comando="sh -c id" padre=containerd-shim)
```

En Docker Desktop (WSL2), Falco avisa al arrancar que no puede activar la mitigación TOCTOU de algunas
llamadas, porque faltan esos tracepoints. La detección funciona igual.
