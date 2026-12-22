#!/usr/bin/env bash
# Guarda en OpenBao las credenciales de la GitHub App que usa Coder (push y PRs del agente). Lo ejecuta una persona.
#   bootstrap/scripts/coder-github-secret.sh
# El client secret no se muestra ni aparece en argv. Relanzable (rotacion).
export PATH="$HOME/.local/bin:$PATH"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=openbao-lib.sh
source "$DIR/openbao-lib.sh"
need kubectl; need jq

: "${GITHUB_KV_PATH:=platform/coder-github}"

find_pod
case "$(bao_state)" in
  initialized=false*) die "OpenBao no esta inicializado" ;;
  *sealed=true) log "desellando"; do_unseal ;;
esac
load_root_token

printf 'Nombre corto de la App (lo que va detras de github.com/apps/): ' >&2
IFS= read -r slug
printf 'Client ID: ' >&2
IFS= read -r client_id
printf 'Client secret (no se ve al pegarlo): ' >&2
IFS= read -rs client_secret
printf '\n' >&2
slug="${slug//[[:space:]]/}"; slug="${slug##*/}"
client_id="${client_id//[[:space:]]/}"
client_secret="${client_secret//[[:space:]]/}"
[ -n "$slug" ] && [ -n "$client_id" ] && [ -n "$client_secret" ] || die "faltan datos"
[ "${#client_secret}" -ge 30 ] || die "el secret parece incompleto (${#client_secret} caracteres)"

printf '%s\n%s\n%s\n' "$slug" "$client_id" "$client_secret" \
  | jq -Rn '{"slug": input, "client-id": input, "client-secret": input}' \
  | bao_tok kv put "kv/$GITHUB_KV_PATH" - >/dev/null || die "no se pudo escribir kv/$GITHUB_KV_PATH"
unset client_secret
log "guardado kv/$GITHUB_KV_PATH"

if [ "$GITHUB_KV_PATH" = platform/coder-github ] \
   && kubectl --context "$KUBE_CONTEXT" -n coder get externalsecret coder-external-auth >/dev/null 2>&1; then
  ck() { kubectl --context "$KUBE_CONTEXT" -n coder "$@"; }
  ck annotate externalsecret coder-external-auth force-sync="$(date +%s)" --overwrite >/dev/null
  sleep 5
  ck wait externalsecret/coder-external-auth --for=condition=Ready --timeout=90s >/dev/null || die "ESO no sincroniza"
  ck rollout restart deploy/coder >/dev/null
  ck rollout status deploy/coder --timeout=300s >/dev/null || die "Coder no arranca (kubectl -n coder logs deploy/coder)"
  log "Coder reiniciado con GitHub activado"
fi
log "listo"
