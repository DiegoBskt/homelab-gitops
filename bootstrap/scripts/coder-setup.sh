#!/usr/bin/env bash
# Puesta en marcha de Coder por API (idempotente).
#   coder-setup.sh seed                secretos aleatorios en OpenBao (antes de desplegar)
#   coder-setup.sh configure [EMAIL]   proveedor y modelo local, plantilla; con EMAIL, el usuario de GitHub
# No imprime contrasenas ni tokens.
export PATH="$HOME/.local/bin:$PATH"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=openbao-lib.sh
source "$DIR/openbao-lib.sh"
need kubectl; need jq; need curl
URL=https://coder.hub.localtest.me
MODEL="${CODER_MODEL:-mimo-agent}"
CONTEXT="${CODER_MODEL_CONTEXT:-32768}"

find_pod 2>/dev/null; load_root_token

if [ "${1:-}" = seed ]; then
  rc=0; bao_tok kv metadata get kv/platform/coder </dev/null >/dev/null 2>&1 || rc=$?
  if [ "$rc" = 0 ]; then log "kv/platform/coder ya existe"; exit 0; fi
  [ "$rc" = 2 ] || die "no se pudo consultar kv/platform/coder"
  rnd='tr -dc A-Za-z0-9 </dev/urandom | head -c'
  bao_tok_sh "printf '{\"oidc-client-secret\":\"%s\",\"admin-password\":\"Aa1-%s\"}' \"\$($rnd 40)\" \"\$($rnd 28)\" | bao kv put -cas=0 kv/platform/coder - >/dev/null" </dev/null
  log "generado kv/platform/coder"; exit 0
fi
[ "${1:-}" = configure ] || die "uso: coder-setup.sh seed | configure [EMAIL]"
EMAIL="${2:-}"

work="$(umask 077; mktemp -d)"; trap 'rm -rf "$work"' EXIT
kubectl --context "$KUBE_CONTEXT" -n cert-manager get secret local-ca-root -o jsonpath='{.data.ca\.crt}' | base64 -d > "$work/ca.crt"
cat /etc/ssl/certs/ca-certificates.crt "$work/ca.crt" > "$work/bundle.crt"
export SSL_CERT_FILE="$work/bundle.crt" CURL_CA_BUNDLE="$work/bundle.crt"

pass="$(bao_tok kv get -field=admin-password kv/platform/coder </dev/null)" || die "falta kv/platform/coder (ejecuta: seed)"
if [ "$(curl -s -o /dev/null -w '%{http_code}' $URL/api/v2/users/first)" = 404 ]; then
  printf '%s' "$pass" | jq -Rs '{email:"admin@hub.localtest.me",username:"admin",name:"Admin local",password:.,trial:false}' \
    | curl -fsS -o /dev/null -H 'Content-Type: application/json' --data-binary @- $URL/api/v2/users/first || die "no se pudo crear el primer usuario"
  log "creado el usuario local de emergencia admin@hub.localtest.me (contrasena en kv/platform/coder)"
fi
token="$(printf '%s' "$pass" | jq -Rs '{email:"admin@hub.localtest.me",password:.}' \
  | curl -fsS -H 'Content-Type: application/json' --data-binary @- $URL/api/v2/users/login | jq -er .session_token)" || die "login fallido"
unset pass
printf 'header = "Coder-Session-Token: %s"\n' "$token" > "$work/curlrc"
api() { # METODO RUTA [json por stdin con -d]
  local m="$1" p="$2"; shift 2
  curl -sS --fail-with-body -K "$work/curlrc" -X "$m" -H 'Content-Type: application/json' "$URL$p" "$@"
}
org="$(api GET /api/v2/organizations | jq -er '.[0].id')"

if [ -n "$EMAIL" ]; then
  if ! api GET /api/v2/users/diegobskt >/dev/null 2>&1; then
    jq -n --arg e "$EMAIL" --arg o "$org" '{email:$e,username:"diegobskt",login_type:"oidc",organization_ids:[$o]}' \
      | api POST /api/v2/users -d @- >/dev/null || die "no se pudo crear diegobskt"
    log "creado el usuario diegobskt (login con GitHub)"
  fi
  api PUT /api/v2/users/diegobskt/roles -d '{"roles":["owner"]}' >/dev/null && log "diegobskt es owner"
fi

gw="$(docker network inspect kind -f '{{range .IPAM.Config}}{{.Gateway}} {{end}}' | tr ' ' '\n' | grep -E '^[0-9]+\.' | head -1)"
pid="$(api GET /api/v2/ai/providers | jq -r '.[] | select(.name=="ollama-local") | .id')"
if [ -z "$pid" ]; then
  pid="$(jq -n --arg u "http://$gw:11434/v1" '{type:"openai-compat",name:"ollama-local",display_name:"Ollama local",base_url:$u,api_keys:["ollama"],enabled:true}' \
    | api POST /api/v2/ai/providers -d @- | jq -er .id)" || die "no se pudo crear el proveedor"
  log "proveedor ollama-local creado"
fi
log "organizacion=$org proveedor=$pid modelo=$MODEL contexto=$CONTEXT"
# El modelo se crea con la API de modelos de la organizacion.
models="/api/v2/organizations/$org/chats/models"
if ! api GET "$models" 2>/dev/null | jq -e --arg m "$MODEL" '..|objects|select(.model? == $m)' >/dev/null; then
  jq -n --arg p "$pid" --arg m "$MODEL" --argjson c "$CONTEXT" \
    '{ai_provider_id:$p,model:$m,display_name:"MiMo 9B (local)",context_limit:$c,compression_threshold:70,enabled:true,is_default:true}' \
    | api POST "$models" -d @- >/dev/null || die "no se pudo crear el modelo"
  log "modelo creado"
fi

# Plantilla
if ! command -v coder >/dev/null; then
  v="$(curl -fsS $URL/api/v2/buildinfo | jq -r .version | sed 's/^v//; s/+.*//')"
  rel="https://github.com/coder/coder/releases/download/v$v"; pkg="coder_${v}_linux_amd64.tar.gz"
  curl -fsSLo "$work/$pkg" "$rel/$pkg"
  curl -fsSL "$rel/coder_${v}_checksums.txt" | grep " $pkg\$" | (cd "$work" && sha256sum -c -) >/dev/null || die "checksum del CLI de coder no coincide"
  tar -xzf "$work/$pkg" -C "$work" ./coder
  install -m 755 "$work/coder" "$HOME/.local/bin/coder"
fi
export CODER_URL=$URL CODER_SESSION_TOKEN="$token"
coder templates push k8s-dev -d "$DIR/../../coder-templates/k8s-dev" --yes >"$work/push.log" 2>&1 || { tail -30 "$work/push.log"; die "fallo al subir la plantilla"; }
coder templates edit k8s-dev --display-name "Desarrollo (Kubernetes)" \
  --description "Workspace Linux con git y gh para escribir, ejecutar y probar codigo y abrir PRs en GitHub." -y >/dev/null || die "no se pudo describir la plantilla"
log "plantilla k8s-dev publicada"
