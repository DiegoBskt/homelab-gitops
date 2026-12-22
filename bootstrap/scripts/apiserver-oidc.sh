#!/usr/bin/env bash
# Hace que el kube-apiserver del kind "hub" acepte los tokens de Dex (AuthenticationConfiguration).
#   bootstrap/scripts/apiserver-oidc.sh              aplica (idempotente; reinicia el API server la 1.a vez)
#   bootstrap/scripts/apiserver-oidc.sh --rollback   restaura el manifiesto anterior
# Relanzar tras recrear el cluster o si cambia la CA local. El acceso por certificado (kind-hub) no depende de esto.
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
NODE="${NODE:-hub-control-plane}"
CTX="${KUBE_CONTEXT:-kind-hub}"
MANIFEST=/etc/kubernetes/manifests/kube-apiserver.yaml
BACKUP=/etc/kubernetes/kube-apiserver.yaml.pre-oidc
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
log() { printf '[apiserver-oidc] %s\n' "$*"; }
apiserver_id() { docker exec "$NODE" crictl ps --name kube-apiserver -q 2>/dev/null | head -1; }
wait_restart() { # $1 = id del contenedor anterior
  local i id
  for i in $(seq 1 60); do
    id="$(apiserver_id)"
    if [ -n "$id" ] && [ "$id" != "$1" ] && kubectl --context "$CTX" get --raw /readyz >/dev/null 2>&1; then return 0; fi
    sleep 3
  done
  return 1
}

if [ "${1:-}" = "--rollback" ]; then
  old="$(apiserver_id)"
  docker exec "$NODE" cp "$BACKUP" "$MANIFEST"
  wait_restart "$old" && log "restaurado" || { log "ERROR: el API server no vuelve"; exit 1; }
  exit 0
fi

ca="$(kubectl --context "$CTX" -n cert-manager get secret local-ca-root -o jsonpath='{.data.ca\.crt}' | base64 -d)"
[ -n "$ca" ] || { log "ERROR: no encuentro la CA local"; exit 1; }
{
  cat <<'EOF'
apiVersion: apiserver.config.k8s.io/v1
kind: AuthenticationConfiguration
jwt:
  - issuer:
      url: https://dex.hub.localtest.me
      audiences: [headlamp, kubernetes]
      audienceMatchPolicy: MatchAny
      certificateAuthority: |
EOF
  printf '%s\n' "$ca" | sed 's/^/        /'
  cat <<'EOF'
    claimMappings:
      username:
        claim: preferred_username
        prefix: "github:"
EOF
} > "$TMP/authn.yaml"
docker exec "$NODE" mkdir -p /etc/kubernetes/authn
docker exec -i "$NODE" tee /etc/kubernetes/authn/authn.yaml >/dev/null < "$TMP/authn.yaml"

if docker exec "$NODE" grep -q -- '--authentication-config=' "$MANIFEST"; then
  log "el API server ya usa la configuracion (se recarga sola)"; exit 0
fi
docker exec "$NODE" cp "$MANIFEST" "$BACKUP"
docker exec "$NODE" cat "$MANIFEST" | yq '
  .spec.containers[0].command += ["--authentication-config=/etc/kubernetes/authn/authn.yaml"] |
  .spec.containers[0].volumeMounts += [{"name": "authn", "mountPath": "/etc/kubernetes/authn", "readOnly": true}] |
  .spec.volumes += [{"name": "authn", "hostPath": {"path": "/etc/kubernetes/authn", "type": "DirectoryOrCreate"}}]
' > "$TMP/kube-apiserver.yaml"
old="$(apiserver_id)"
log "reiniciando el API server"
docker exec -i "$NODE" tee "$MANIFEST" >/dev/null < "$TMP/kube-apiserver.yaml"
if wait_restart "$old"; then
  log "API server listo"
else
  log "ERROR: no arranca; restaurando"
  docker exec "$NODE" cp "$BACKUP" "$MANIFEST"
  exit 1
fi
