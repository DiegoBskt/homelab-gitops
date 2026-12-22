#!/usr/bin/env bash
# Instala (o actualiza) en Windows el agente que envia las lecturas de HWiNFO al cluster. Sin admin.
#   bootstrap/scripts/hw-agent-install.sh
# Requiere HWiNFO abierto con "Enable reporting to Gadget" (docs/runbooks/monitoring.md).
export PATH="$HOME/.local/bin:$PATH"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=openbao-lib.sh
source "$DIR/openbao-lib.sh"
need kubectl; need jq; need powershell.exe

find_pod
load_root_token
local_app="$(cd /mnt/c && cmd.exe /c 'echo %LOCALAPPDATA%' 2>/dev/null | tr -d '\r')"
dest="$(wslpath -u "$local_app")/homelab"
mkdir -p "$dest"
cp "$DIR/../windows/hw-agent.ps1" "$DIR/../windows/install-hw-agent.ps1" "$dest/"
bao_tok kv get -field=api-key kv/platform/otlp </dev/null \
  | (cd /mnt/c && powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$local_app\\homelab\\install-hw-agent.ps1") | tr -d '\r'
