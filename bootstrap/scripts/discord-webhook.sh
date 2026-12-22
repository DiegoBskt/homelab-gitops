#!/usr/bin/env bash
# Guarda el webhook de Discord para las alertas de Grafana y envia un mensaje de prueba. Lo ejecuta una persona.
#   bootstrap/scripts/discord-webhook.sh
# El webhook no se muestra al pegarlo ni aparece en argv: va por stdin a OpenBao (kv/platform/discord).
export PATH="$HOME/.local/bin:$PATH"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=openbao-lib.sh
source "$DIR/openbao-lib.sh"
need kubectl; need jq; need curl

find_pod
load_root_token

printf 'URL del webhook de Discord (no se ve al pegarla): ' >&2
IFS= read -rs url
printf '\n' >&2
url="${url//[[:space:]]/}"
case "$url" in https://discord.com/api/webhooks/*|https://discordapp.com/api/webhooks/*) ;; *) die "eso no parece un webhook de Discord" ;; esac

code="$(printf 'url = "%s"\n' "$url" | curl -s -o /dev/null -w '%{http_code}' -K - -H 'Content-Type: application/json' \
  -d '{"content":"Homelab: webhook conectado. Aqui llegaran las alertas de Grafana."}')"
[ "$code" = 204 ] || die "Discord rechaza el webhook (HTTP $code)"
log "mensaje de prueba enviado"

printf '%s' "$url" | jq -Rs '{"webhook-url": .}' | bao_tok kv put kv/platform/discord - >/dev/null || die "no se pudo guardar"
unset url
gk() { kubectl --context "$KUBE_CONTEXT" -n observability "$@"; }
gk annotate externalsecret grafana-discord force-sync="$(date +%s)" --overwrite >/dev/null
sleep 8
gk rollout restart deploy/grafana >/dev/null
gk rollout status deploy/grafana --timeout=300s >/dev/null || die "Grafana no arranca"
log "listo: Grafana reiniciado con el webhook"
