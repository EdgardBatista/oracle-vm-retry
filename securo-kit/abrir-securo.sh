#!/usr/bin/env bash
# Depois que o admin existe: abre o site para todos e bloqueia a criacao de admin para sempre.
set -euo pipefail
F="$HOME/caddy/Caddyfile"
N=$(~/bin/securo-compose.sh exec -T db psql -U postgres securo -tAc "select count(*) from users")
[ "$N" -ge 1 ] || { echo "Ainda nao ha admin; nada mudou."; exit 1; }
python3 - "$F" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"  @setup_externo \{.*?\n  \}\n  respond @setup_externo 403\n",
           "  # Criacao de admin bloqueada para sempre (o admin ja existe)\n  respond /api/setup/create-admin* 403\n", s, flags=re.S)
s = re.sub(r"  # MODO_INSTALACAO.*?\n  @fora .*?\n  respond @fora .*?\n", "", s, flags=re.S)
open(p, "w").write(s)
PY
sudo docker run --rm -v "$HOME/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" docker.io/library/caddy:2 caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 || { echo "CADDYFILE_INVALIDO"; exit 1; }
sudo docker exec caddy caddy reload --config /etc/caddy/Caddyfile >/dev/null 2>&1 || sudo docker restart caddy >/dev/null
echo "== SITE_ABERTO (create-admin bloqueado)"; grep -n "respond\|remote_ip" "$F" || true
