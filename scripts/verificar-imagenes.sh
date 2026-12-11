#!/usr/bin/env bash
# EntradasYa · Verifica con cosign.pub la firma de las 8 imágenes en GHCR y fija cada una a su digest.
#
# Por cada imagen imprime una línea <SERVICIO>_IMAGEN=ghcr.io/...@sha256:..., que es la variable que lee
# compose.yaml. Así docker compose solo usa imágenes cuya firma ya se verificó:
#
#   bash scripts/verificar-imagenes.sh > imagenes.env
#   set -a; . ./imagenes.env; set +a
#   docker compose up -d --no-build --wait
#
# Si una firma falta o no es válida, el script termina con error y compose no llega a correr.
# Un argumento servicio@sha256:... fija ese servicio a un digest concreto: el pipeline lo usa con la
# imagen que acaba de construir. Sin argumento, cada servicio usa lo que apunta su etiqueta latest.
#
# Variables opcionales: REGISTRO=ghcr.io/aliaga23  LLAVE=cosign.pub  COSIGN=cosign
# Requiere: bash, cosign y jq.
set -euo pipefail

REGISTRO="${REGISTRO:-ghcr.io/aliaga23}"
LLAVE="${LLAVE:-cosign.pub}"
COSIGN="${COSIGN:-cosign}"
SERVICIOS=(auth events orders payments tickets notifications checkin web)

declare -A FIJADOS=()
for arg in "$@"; do
  FIJADOS["${arg%%@*}"]="${arg#*@}"
done

for svc in "${SERVICIOS[@]}"; do
  repo="$REGISTRO/entradasya-$svc"
  if [ -n "${FIJADOS[$svc]:-}" ]; then ref="$repo@${FIJADOS[$svc]}"; else ref="$repo:latest"; fi

  # Otro pipeline pudo subir su imagen hace segundos y estar por firmarla: se reintenta antes de rechazarla.
  for intento in 1 2 3 4 5 6; do
    if salida="$("$COSIGN" verify --key "$LLAVE" "$ref" 2>/dev/null)"; then break; fi
    if [ "$intento" -eq 6 ]; then
      echo "✘ firma ausente o inválida: $ref" >&2
      exit 1
    fi
    sleep 10
  done

  # cosign devuelve el digest que verificó: compose usará exactamente esa imagen, aunque latest cambie.
  digest="$(jq -r '.[0].critical.image."docker-manifest-digest"' <<<"$salida")"
  echo "✔ firma válida: $repo@$digest" >&2
  echo "${svc^^}_IMAGEN=$repo@$digest"
done
