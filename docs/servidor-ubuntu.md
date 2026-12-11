# Servidor Ubuntu con Docker (opcional)

El práctico no pide un servidor: los pipelines ya verifican las firmas y levantan el compose en un runner de
GitHub (ver [contenedores.md](contenedores.md)). Esta guía sirve para tener EntradasYa corriendo en una VM
propia con las mismas imágenes firmadas de GHCR. El servidor no compila nada y solo usa imágenes cuya firma
verificó antes.

Esta guía va en orden. Cada bloque indica dónde se ejecuta: **[PC]** es PowerShell en Windows y **[VM]** es la
terminal de la VM.

| En la VM | Contenido |
|---|---|
| `~/entradasya` | Clon del repositorio. Se usa para levantar la infraestructura la primera vez |
| `/etc/entradasya/entradasya.env` | Variables y secretos del compose (no se versiona) |
| Volúmenes `entradasya_pgdata` y `entradasya_tickets-pdf` | Bases de datos y PDF de las entradas |

## 1. Crear la VM [PC]

```powershell
winget install --exact --id Canonical.Multipass
multipass launch 24.04 --name entradasya --cpus 2 --memory 4G --disk 20G
multipass info entradasya            # anota la IPv4 (ej. 172.x.x.x)
multipass shell entradasya           # entra a la VM
```

## 2. Docker y cosign [VM]

```bash
sudo apt-get update && sudo apt-get upgrade -y
sudo apt-get install -y ca-certificates curl git jq

# Docker Engine + plugin compose (script oficial de Docker)
curl -fsSL https://get.docker.com | sudo sh

# cosign: verifica la firma de cada imagen antes de usarla
curl -fsSLo /tmp/cosign https://github.com/sigstore/cosign/releases/download/v3.1.6/cosign-linux-amd64
sudo install -m 755 /tmp/cosign /usr/local/bin/cosign
```

Verifica: `docker version && docker compose version && cosign version`.

## 3. Variables y secretos [VM]

```bash
git clone https://github.com/Aliaga23/Diplo-Mod-03.git ~/entradasya
cd ~/entradasya
sudo install -d -m 700 /etc/entradasya
sudo cp .env.example /etc/entradasya/entradasya.env

# Valores reales: secretos comunes y una contraseña por base de datos
{
  echo "WEB_PORT=80"
  echo "WEB_BASE_URL=http://$(hostname -I | awk '{print $1}')"
  echo "JWT_SECRET=$(openssl rand -hex 32)"
  echo "INTERNAL_API_TOKEN=$(openssl rand -hex 32)"
  echo "POSTGRES_PASSWORD=$(openssl rand -hex 16)"
  for s in AUTH EVENTS ORDERS PAYMENTS TICKETS CHECKIN; do echo "${s}_DB_PASSWORD=$(openssl rand -hex 16)"; done
} | sudo tee -a /etc/entradasya/entradasya.env >/dev/null

sudo chmod 600 /etc/entradasya/entradasya.env
```

Las líneas agregadas al final reemplazan a las de desarrollo, porque compose se queda con el último valor.

## 4. Infraestructura: PostgreSQL, Mailpit y Falco [VM]

```bash
cd ~/entradasya
export COMPOSE_ENV_FILES=/etc/entradasya/entradasya.env
sudo -E docker compose up -d postgres mailpit falco

# crear-bases.sql crea los usuarios con contraseñas de desarrollo; aquí se cambian por las reales
set -a; source <(sudo cat /etc/entradasya/entradasya.env); set +a
for s in auth events orders payments tickets checkin; do
  v="${s^^}_DB_PASSWORD"
  sudo -E docker compose exec -T postgres psql -U postgres -qc "ALTER ROLE ${s}_user PASSWORD '${!v}';"
done
```

PostgreSQL no publica ningún puerto: solo lo alcanzan los contenedores de la red `interna`.

## 5. Levantar los servicios con imágenes verificadas [VM]

`verificar-imagenes.sh` comprueba con `cosign.pub` la firma de las 8 imágenes y las fija a su digest. Si una
firma no es válida, termina con error y no se levanta nada.

```bash
cd ~/entradasya && git pull
export COMPOSE_ENV_FILES=/etc/entradasya/entradasya.env
bash scripts/verificar-imagenes.sh > /tmp/imagenes.env
set -a; . /tmp/imagenes.env; set +a
sudo -E docker compose up -d --no-build --wait
```

Para actualizar después de un push, se repiten los mismos comandos: el pipeline ya dejó firmadas las nuevas
imágenes `latest`, y compose recrea solo los contenedores cuya imagen cambió.

La primera vez, crea las cuentas de demostración:

```bash
sudo -E docker compose run --rm auth-migraciones src/scripts/seed.ts
```

**[PC]** — prueba de punta a punta, contra el servidor:

```bash
BASE=http://<IP-de-la-VM> MAILPIT=http://<IP-de-la-VM>:8025 bash scripts/e2e.sh
```

Para el día a día, desde `~/entradasya` y con `COMPOSE_ENV_FILES` exportada:

| Para | Comando |
|---|---|
| Ver estado | `sudo -E docker compose ps` |
| Ver logs | `sudo -E docker compose logs -f orders` |
| Ver alertas de Falco | `sudo -E docker compose logs -f falco` |
| Verificar a mano la imagen que corre | `cosign verify --key cosign.pub ghcr.io/aliaga23/entradasya-orders:latest` |
