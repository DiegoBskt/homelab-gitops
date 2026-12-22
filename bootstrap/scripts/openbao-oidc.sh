#!/usr/bin/env bash
# Login con GitHub en OpenBao (auth "oidc" contra el Dex de la plataforma). Relanzable; no imprime secretos.
#   bootstrap/scripts/openbao-oidc.sh
# Requiere OpenBao desellado, kv/platform/sso (openbao-configure.sh) y Dex en marcha con el cliente "openbao".
# Solo DiegoBskt obtiene token, con la policy "admin". El root token sigue siendo la via de emergencia.
export PATH="$HOME/.local/bin:$PATH"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=openbao-lib.sh
source "$DIR/openbao-lib.sh"
need kubectl; need jq

find_pod
case "$(bao_state)" in *sealed=false) ;; *) die "OpenBao sellado o sin inicializar: ejecuta openbao-unseal.sh" ;; esac
load_root_token

ca="$(mktemp)"; trap 'rm -f "$ca"' EXIT
kubectl --context "$KUBE_CONTEXT" -n cert-manager get secret local-ca-root -o jsonpath='{.data.ca\.crt}' | base64 -d > "$ca"

bao_tok auth list -format=json </dev/null | jq -e 'has("oidc/")' >/dev/null \
  || { log "habilitando auth/oidc"; bao_tok auth enable oidc </dev/null >/dev/null; }

log "policy admin"
bao_tok policy write admin - >/dev/null <<'EOF'
path "*" {
  capabilities = ["create", "read", "update", "delete", "list", "patch", "sudo"]
}
EOF

log "auth/oidc/config (emisor https://dex.hub.localtest.me)"
secret="$(bao_tok kv get -field=openbao-client-secret kv/platform/sso </dev/null)" || die "falta kv/platform/sso: ejecuta openbao-configure.sh"
printf '%s' "$secret" | jq -Rs --rawfile ca "$ca" '{oidc_discovery_url: "https://dex.hub.localtest.me",
    oidc_discovery_ca_pem: $ca, oidc_client_id: "openbao", oidc_client_secret: ., default_role: "admin"}' \
  | bao_tok write auth/oidc/config - >/dev/null || die "OpenBao no acepta la configuracion (¿llega a Dex?)"
unset secret

log "auth/oidc/role/admin (solo DiegoBskt)"
jq -n '{role_type: "oidc", user_claim: "preferred_username", bound_claims: {preferred_username: "DiegoBskt"},
    oidc_scopes: ["profile"], token_policies: ["admin"], token_ttl: "8h", token_max_ttl: "8h",
    allowed_redirect_uris: ["https://openbao.hub.localtest.me/ui/vault/auth/oidc/oidc/callback", "http://localhost:8250/oidc/callback"]}' \
  | bao_tok write auth/oidc/role/admin - >/dev/null

# que la pantalla de login de la UI ofrezca OIDC sin autenticarse antes
bao_tok auth tune -listing-visibility=unauth oidc/ </dev/null >/dev/null
log "listo"
