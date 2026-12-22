# Login con GitHub (Headlamp y kubectl)

Cadena: GitHub (OAuth App) -> Dex (`https://dex.hub.localtest.me`, OIDC) -> kube-apiserver.
El usuario es `github:<login>`; solo `github:DiegoBskt` tiene RBAC (`cluster-admin`, `apps/dex/base/rbac.yaml`).
Cualquier otra cuenta de GitHub puede autenticarse pero no tiene permisos.

## Puesta en marcha
1. OAuth App en GitHub: homepage `https://dex.hub.localtest.me`, callback `https://dex.hub.localtest.me/callback`.
2. `bootstrap/scripts/dex-github-secret.sh` (pide Client ID y secret; los guarda en OpenBao).
3. `bootstrap/scripts/apiserver-oidc.sh` (el API server confia en Dex).
4. `bootstrap/scripts/kubectl-github-login.sh` (contexto `hub-github`).

Los pasos 3 y 4 hay que repetirlos si se recrea el cluster.

## Uso
- Headlamp: `https://headlamp.hub.localtest.me` -> "Sign in".
- kubectl: `kubectl --context hub-github get nodes`; abrir en el navegador la URL que imprime.

- Argo CD: `https://argocd.hub.localtest.me` -> "Log in via GitHub". CLI:
  `argocd login argocd.hub.localtest.me --sso --grpc-web`. Solo `DiegoBskt` tiene rol (`apps/argocd/base/rbac.yaml`).
  Emergencia: usuario `admin`, contrasena en OpenBao `kv/platform/argocd` (`bootstrap/scripts/argocd-access.sh`).

- Grafana: `https://grafana.hub.localtest.me` -> "Sign in with GitHub". Emergencia: `admin` (OpenBao `kv/platform/grafana`).
- OpenBao: `https://openbao.hub.localtest.me` -> metodo "OIDC", rol vacio, "Sign in with OIDC Provider" (abre una
  ventana emergente). CLI: `bao login -method=oidc`. Se configura con `bootstrap/scripts/openbao-oidc.sh`.
  Emergencia: root token. Ojo: quien pueda cambiar Dex (push a `main`) puede acabar entrando como admin.

- Hubble UI: `https://hubble.hub.localtest.me` redirige a GitHub (solo HTTPS). Salir: `/logout`.
  No tiene cuenta de emergencia: sin Dex, usar `kubectl -n kube-system port-forward svc/hubble-ui 8081:80`.

Los tokens duran 8 h.

## Si falla
- Acceso de emergencia: contexto `kind-hub` (certificado) o token de ServiceAccount (`headlamp-access.md`).
- Deshacer el cambio del API server: `bootstrap/scripts/apiserver-oidc.sh --rollback`.
