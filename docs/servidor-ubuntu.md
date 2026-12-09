# Servidor Ubuntu: Docker y pipeline

EntradasYa corre en **un** servidor Ubuntu con Docker. Los 8 servicios, PostgreSQL, Mailpit y Falco
se levantan con el `compose.yaml` del repositorio. El servidor no compila nada: cada pipeline sube a
GHCR una imagen firmada, y en la VM se verifica la firma antes de usarla (ver [contenedores.md](contenedores.md)).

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

## 3. Usuario que despliega [VM]

```bash
sudo useradd --create-home --shell /bin/bash deploy
sudo usermod -aG docker deploy
sudo install -d -o root -g deploy -m 750 /etc/entradasya
```

> Estar en el grupo `docker` equivale a tener root en la máquina. Por eso `deploy` no tiene contraseña ni se
> usa para nada más que el runner.

## 4. Variables y secretos [VM]

```bash
git clone https://github.com/Aliaga23/Diplo-Mod-03.git ~/entradasya
cd ~/entradasya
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

sudo chown root:deploy /etc/entradasya/entradasya.env && sudo chmod 640 /etc/entradasya/entradasya.env
```

Las líneas agregadas al final reemplazan a las de desarrollo, porque compose se queda con el último valor.

## 5. Infraestructura: PostgreSQL, Mailpit y Falco [VM]

```bash
cd ~/entradasya
export COMPOSE_ENV_FILES=/etc/entradasya/entradasya.env
sudo -E docker compose up -d postgres mailpit falco

# crear-bases.sql crea los usuarios con contraseñas de desarrollo; aquí se cambian por las reales
set -a; . /etc/entradasya/entradasya.env; set +a
for s in auth events orders payments tickets checkin; do
  v="${s^^}_DB_PASSWORD"
  sudo -E docker compose exec -T postgres psql -U postgres -qc "ALTER ROLE ${s}_user PASSWORD '${!v}';"
done
```

PostgreSQL no publica ningún puerto: solo lo alcanzan los contenedores de la red `interna`.

## 6. Runner self-hosted de GitHub Actions [VM]

El runner vive **dentro** de la VM y es él quien se conecta a GitHub. Por eso no hace falta abrir el puerto SSH
a Internet.

1. Entra en GitHub → repositorio → *Settings → Actions → Runners → New self-hosted runner → Linux*.
2. Como usuario `deploy`, ejecuta los comandos que muestra GitHub. Cuando pida etiquetas, agrega `entradasya`:

```bash
sudo -iu deploy
mkdir actions-runner && cd actions-runner
# curl … && tar xzf …     (copiar de la página de GitHub)
./config.sh --url https://github.com/Aliaga23/Diplo-Mod-03 --token <TOKEN> --labels entradasya --unattended
exit
cd /home/deploy/actions-runner && sudo ./svc.sh install deploy && sudo ./svc.sh start
```

Los secrets `COSIGN_PRIVATE_KEY` y `COSIGN_PASSWORD` ya están cargados en el repositorio. La VM solo necesita
`cosign.pub`, que viene en el código.

## 7. Primer despliegue y verificación

En GitHub → *Actions*, ejecuta a mano (*Run workflow*) cada workflow una vez, empezando por `web` al final.
Cada uno construye, firma y verifica su imagen; luego, en la VM, vuelve a verificar la firma, corre las
migraciones y levanta el contenedor. A partir de ahí, **cada push a `main` que toque la carpeta de un servicio
despliega solo ese servicio** (criterio 4).

**[VM]** — crea las cuentas de demostración, después del primer despliegue de auth:

```bash
cd ~/entradasya && sudo -E docker compose run --rm auth-migraciones src/scripts/seed.ts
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
