#!/usr/bin/env bash
# Anade el contexto "hub-github": kubectl autenticado con GitHub a traves de Dex (plugin kubelogin).
# No cambia el contexto actual; "kind-hub" (certificado) queda como acceso de emergencia.
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
VERSION=v1.36.5
CA="$HOME/.config/homelab/local-ca.crt"
if ! command -v kubectl-oidc_login >/dev/null; then
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  url="https://github.com/int128/kubelogin/releases/download/$VERSION"
  curl -fsSLo "$tmp/kubelogin_linux_amd64.zip" "$url/kubelogin_linux_amd64.zip"
  curl -fsSLo "$tmp/sum" "$url/kubelogin_linux_amd64.zip.sha256"
  echo "$(awk '{print $1}' "$tmp/sum")  $tmp/kubelogin_linux_amd64.zip" | sha256sum -c - >/dev/null
  python3 -m zipfile -e "$tmp/kubelogin_linux_amd64.zip" "$tmp/x"
  install -m 755 "$tmp/x/kubelogin" "$HOME/.local/bin/kubectl-oidc_login"
fi
( umask 077; mkdir -p "$(dirname "$CA")" )
kubectl --context kind-hub -n cert-manager get secret local-ca-root -o jsonpath='{.data.ca\.crt}' | base64 -d > "$CA"
kubectl config set-credentials github \
  --exec-api-version=client.authentication.k8s.io/v1 \
  --exec-interactive-mode=IfAvailable \
  --exec-command=kubectl \
  --exec-arg=oidc-login --exec-arg=get-token \
  --exec-arg=--oidc-issuer-url=https://dex.hub.localtest.me \
  --exec-arg=--oidc-client-id=kubernetes \
  --exec-arg=--oidc-extra-scope=profile \
  --exec-arg=--certificate-authority="$CA" \
  --exec-arg=--skip-open-browser >/dev/null
kubectl config set-context hub-github --cluster=kind-hub --user=github >/dev/null
echo "listo: kubectl --context hub-github get nodes"
