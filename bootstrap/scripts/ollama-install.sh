#!/usr/bin/env bash
# Instala Ollama sin root (en ~/.local) como servicio de usuario y lo publica solo en la red Docker de kind.
#   bootstrap/scripts/ollama-install.sh [modelo ...]
# Ademas crea "mimo-agent": mimo-v2.6 9B sin el proyector de vision, para que quepa entero en 8 GB de VRAM
# con 32k de contexto (con vision, un 19 % iba a CPU y leer el prompt era unas diez veces mas lento).
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"
VERSION="${OLLAMA_VERSION:-v0.40.25}"
PREFIX="$HOME/.local/ollama"
BIND="$(docker network inspect kind -f '{{range .IPAM.Config}}{{.Gateway}} {{end}}' | tr ' ' '\n' | grep -E '^[0-9]+\.' | head -1)"
[ -n "$BIND" ] || { echo "no encuentro la red 'kind'"; exit 1; }

if [ "$("$PREFIX/bin/ollama" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)" != "${VERSION#v}" ]; then
  tmp="$(mktemp -d -p "$HOME")"; trap 'rm -rf "$tmp"' EXIT
  url="https://github.com/ollama/ollama/releases/download/$VERSION"
  curl -fsSL -o "$tmp/ollama.tar.zst" "$url/ollama-linux-amd64.tar.zst"
  curl -fsSL -o "$tmp/sums" "$url/sha256sum.txt"
  echo "$(awk '/ollama-linux-amd64.tar.zst$/{print $1}' "$tmp/sums")  $tmp/ollama.tar.zst" | sha256sum -c -
  rm -rf "$PREFIX"; mkdir -p "$PREFIX" "$HOME/.local/bin"
  python3 -c 'import sys,tarfile; tarfile.open(sys.argv[1],"r:zst").extractall(sys.argv[2], filter="tar")' "$tmp/ollama.tar.zst" "$PREFIX"
  ln -sf "$PREFIX/bin/ollama" "$HOME/.local/bin/ollama"
fi

mkdir -p "$HOME/.config/systemd/user"
cat > "$HOME/.config/systemd/user/ollama.service" <<EOF
[Unit]
Description=Ollama (modelo local para Coder Agents)

[Service]
ExecStart=$PREFIX/bin/ollama serve
Environment=OLLAMA_HOST=$BIND:11434
Environment=OLLAMA_CONTEXT_LENGTH=32768
Environment=OLLAMA_FLASH_ATTENTION=1
Environment=OLLAMA_KV_CACHE_TYPE=q8_0
Environment=OLLAMA_NUM_PARALLEL=1
Environment=OLLAMA_MAX_LOADED_MODELS=1
Environment=OLLAMA_KEEP_ALIVE=5m
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
EOF
systemctl --user daemon-reload
systemctl --user enable -q ollama
systemctl --user restart ollama
for _ in $(seq 1 30); do curl -fsS "http://$BIND:11434/api/version" >/dev/null 2>&1 && break; sleep 2; done
curl -fsS "http://$BIND:11434/api/version"; echo
for m in "$@"; do OLLAMA_HOST="$BIND:11434" "$PREFIX/bin/ollama" pull "$m" >/dev/null 2>&1 && echo "pull ok: $m"; done

base=mimo-v2.6:9b-q4_K_M
export OLLAMA_HOST="$BIND:11434"
if "$PREFIX/bin/ollama" show "$base" >/dev/null 2>&1; then
  mf="$(mktemp)"
  # conserva plantilla y parametros; quita el segundo FROM (proyector) y la licencia
  "$PREFIX/bin/ollama" show --modelfile "$base" | awk '/^LICENSE/{exit} /^FROM /{n++; if(n>1) next} {print}' > "$mf"
  "$PREFIX/bin/ollama" create mimo-agent -f "$mf" >/dev/null 2>&1 && echo "modelo mimo-agent listo"
  rm -f "$mf"
fi
