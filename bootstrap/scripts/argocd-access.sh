#!/usr/bin/env bash
# Secretos y contrasena de admin de Argo CD. Relanzable; no imprime ningun valor.
#   bootstrap/scripts/argocd-access.sh seed       genera kv/platform/argocd (cliente OIDC y contrasena de admin)
#   bootstrap/scripts/argocd-access.sh password   pone esa contrasena a "admin" y borra la inicial
export PATH="$HOME/.local/bin:$PATH"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=openbao-lib.sh
source "$DIR/openbao-lib.sh"
need kubectl; need jq; need curl
URL=https://argocd.hub.localtest.me

find_pod
case "$(bao_state)" in
  initialized=false*) die "OpenBao no esta inicializado" ;;
  *sealed=true) do_unseal ;;
esac
load_root_token

seed() {
  local rc=0
  bao_tok kv metadata get kv/platform/argocd </dev/null >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0) log "kv/platform/argocd ya existe: no se toca" ;;
    2) log "generando kv/platform/argocd (aleatorio, no se muestra)"
       bao_tok_sh 'r() { tr -dc A-Za-z0-9 </dev/urandom | head -c "$1"; }; printf "{\"oidc-client-secret\":\"%s\",\"admin-password\":\"%s\"}" "$(r 40)" "$(r 32)" | bao kv put -cas=0 kv/platform/argocd - >/dev/null' </dev/null ;;
    *) die "no se pudo consultar kv/platform/argocd (codigo $rc)" ;;
  esac
}

password() {
  local new initial token code   # work es global: lo usa el trap de salida
  work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
  kubectl --context "$KUBE_CONTEXT" -n cert-manager get secret local-ca-root -o jsonpath='{.data.ca\.crt}' | base64 -d > "$work/ca.crt"
  new="$(bao_tok kv get -field=admin-password kv/platform/argocd </dev/null)" || die "falta kv/platform/argocd: ejecuta 'seed'"
  # imprime el token de sesion si la contrasena (por stdin) es valida; nada en caso contrario
  login() { printf '%s' "$1" | jq -Rs '{username: "admin", password: .}' \
    | curl -s --cacert "$work/ca.crt" -H 'Content-Type: application/json' --data-binary @- "$URL/api/v1/session" | jq -r '.token // empty'; }

  if [ -n "$(login "$new")" ]; then
    log "admin ya usa la contrasena de OpenBao"
  else
    initial="$(kubectl --context "$KUBE_CONTEXT" -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)" \
      || die "no hay argocd-initial-admin-secret y la contrasena de OpenBao no vale"
    token="$(login "$initial")"
    [ -n "$token" ] || die "la contrasena inicial ya no vale: admin tiene otra"
    code="$(printf '%s\n%s\n' "$initial" "$new" | jq -Rn '{currentPassword: input, newPassword: input}' \
      | curl -s -o /dev/null -w '%{http_code}' --cacert "$work/ca.crt" -X PUT -H 'Content-Type: application/json' \
          -K <(printf 'header = "Authorization: Bearer %s"\n' "$token") --data-binary @- "$URL/api/v1/account/password")"
    [ "$code" = 200 ] || die "cambio de contrasena rechazado (HTTP $code)"
    [ -n "$(login "$new")" ] || die "la contrasena nueva no funciona"
    [ -z "$(login "$initial")" ] || die "la contrasena inicial sigue valiendo"
    log "contrasena de admin cambiada; la inicial ya no vale"
  fi
  kubectl --context "$KUBE_CONTEXT" -n argocd delete secret argocd-initial-admin-secret --ignore-not-found
}

case "${1:-}" in
  seed) seed ;;
  password) password ;;
  *) die "uso: $0 seed|password" ;;
esac
