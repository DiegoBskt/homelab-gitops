# Coder y Coder Agents

URL: `https://coder.hub.localtest.me`. Login con GitHub (Dex). Edicion Community: hasta 5 agentes a la vez.

## Puesta en marcha
1. `bootstrap/scripts/coder-setup.sh seed`
2. Argo CD despliega `cnpg` y `coder`.
3. `bootstrap/scripts/ollama-install.sh mimo-v2.6:9b-q4_K_M` (servicio de usuario en WSL; crea `mimo-agent`).
4. `bootstrap/scripts/coder-setup.sh configure <email de GitHub>`
5. GitHub App (contents y pull requests: escritura) y `bootstrap/scripts/coder-github-secret.sh`.
   Instalarla solo en los repos necesarios; **nunca en homelab-gitops** (un push a `main` cambia el cluster).

## Notas
- Acceso de emergencia: `admin@hub.localtest.me`, contrasena en `kv/platform/coder`.
- El modelo ocupa VRAM mientras esta cargado y se descarga a los 5 min sin uso (`ollama stop <modelo>` lo fuerza).
- Los workspaces solo llegan a DNS, Coder e internet (`apps/coder/base/networkpolicy.yaml`).
- Logs del modelo: `journalctl --user -u ollama`.
