#!/usr/bin/env bash
# Guarda en OpenBao las credenciales de la OAuth App de GitHub que usa Dex. Lo ejecuta una persona.
#   bootstrap/scripts/dex-github-secret.sh
# Pide el Client ID y el Client secret (el secret no se muestra al escribir) y los envia por stdin al pod:
# no aparecen en argv, en el historial de la shell ni en la salida. Relanzable (sirve para rotar el secret).
# Tambien genera, solo si no existe, el secreto interno Dex <-> Headlamp (kv/platform/dex).
# Requiere: kubectl, jq y el fichero de claves de OpenBao (ver openbao-lib.sh).
export PATH="$HOME/.local/bin:$PATH"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=openbao-lib.sh
source "$DIR/openbao-lib.sh"
need kubectl; need jq

: "${GITHUB_KV_PATH:=platform/github-oauth}"

find_pod
case "$(bao_state)" in
  initialized=false*) die "OpenBao no esta inicializado" ;;
  *sealed=true) log "desellando"; do_unseal ;;
esac
load_root_token

printf 'GitHub Client ID: ' >&2
IFS= read -r client_id
printf 'GitHub Client secret (no se ve al pegarlo): ' >&2
IFS= read -rs client_secret
printf '\n' >&2
client_id="${client_id//[[:space:]]/}"
client_secret="${client_secret//[[:space:]]/}"
[ -n "$client_id" ] && [ -n "$client_secret" ] || die "Client ID o secret vacios"
[ "${#client_secret}" -ge 30 ] || die "el secret parece incompleto (${#client_secret} caracteres)"

printf '%s\n%s\n' "$client_id" "$client_secret" \
  | jq -Rn '{"client-id": input, "client-secret": input}' \
  | bao_tok kv put "kv/$GITHUB_KV_PATH" - >/dev/null || die "no se pudo escribir kv/$GITHUB_KV_PATH"
unset client_secret
log "guardado kv/$GITHUB_KV_PATH"

rc=0; bao_tok kv metadata get kv/platform/dex </dev/null >/dev/null 2>&1 || rc=$?
case "$rc" in
  0) log "kv/platform/dex ya existe: no se toca" ;;
  2) log "generando kv/platform/dex (aleatorio, no se muestra)"
     bao_tok_sh "printf '{\"headlamp-client-secret\":\"%s\"}' \"\$(tr -dc A-Za-z0-9 </dev/urandom | head -c 40)\" | bao kv put -cas=0 kv/platform/dex - >/dev/null" </dev/null ;;
  *) die "no se pudo consultar kv/platform/dex (codigo $rc)" ;;
esac

# Que ESO y Dex recojan las credenciales sin esperar al refresco (15 min).
if [ "$GITHUB_KV_PATH" = platform/github-oauth ]; then
  dk() { kubectl --context "$KUBE_CONTEXT" -n dex "$@"; }
  dk annotate externalsecret dex-env force-sync="$(date +%s)" --overwrite >/dev/null
  sleep 5
  dk wait externalsecret/dex-env --for=condition=Ready --timeout=90s >/dev/null || die "ESO no sincroniza dex-env"
  dk rollout restart deploy/dex >/dev/null
  dk rollout status deploy/dex --timeout=180s >/dev/null || die "Dex no arranca (kubectl -n dex logs deploy/dex)"
  log "Dex reiniciado con las nuevas credenciales"
fi
log "listo"
