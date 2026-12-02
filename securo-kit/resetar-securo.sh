#!/usr/bin/env bash
# Apaga o banco e as chaves do Securo e sobe limpo, com o site liberado so para MEU_IP
# ate o admin ser criado. Uso: bash resetar-securo.sh <MEU_IP>
set -euo pipefail
MEU_IP="${1:?informe o IP}"
CFG="$HOME/.securo-instalador"; . "$CFG"
DOMAIN="${DUCK_SUB}.duckdns.org"; URL="https://${DOMAIN}"
cd "$HOME/securo"

echo "== Parando e APAGANDO banco/volumes do Securo..."
"$HOME/bin/securo-compose.sh" down -v --remove-orphans
rm -f .env "$HOME"/securo-backups/*.dump

echo "== Gerando chaves novas..."
(umask 077; cat > .env <<EOF
# Gerado em $(date '+%Y-%m-%d %H:%M'). GUARDE UMA COPIA FORA DO SERVIDOR.
SECRET_KEY=$(openssl rand -hex 32)
REQUIRE_SECRET_KEY=true
AGENTS_MCP_JWT_SECRET=$(openssl rand -hex 32)
POSTGRES_PASSWORD=$(openssl rand -hex 24)

REGISTRATION_ENABLED=false
FRONTEND_URL=${URL}
PLUGGY_OAUTH_REDIRECT_URI=${URL}/oauth/callback
PLUGGY_REQUIRE_WORKSPACE_CREDENTIALS=true
FRONTEND_PORT=127.0.0.1:3000
TRUSTED_PROXY_HOPS=2
EOF
)

echo "== Caddy: site so para ${MEU_IP} ate o admin ser criado..."
cat > "$HOME/caddy/Caddyfile" <<EOF
{
  email ${LE_EMAIL}
}
${DOMAIN} {
  encode gzip
  header {
    Strict-Transport-Security "max-age=31536000"
    X-Content-Type-Options nosniff
    Referrer-Policy strict-origin-when-cross-origin
    -Server
  }
  # Criacao do primeiro admin: nunca pela internet aberta
  @setup_externo {
    path /api/setup/create-admin*
    not remote_ip ${MEU_IP}
  }
  respond @setup_externo 403
  # MODO_INSTALACAO: enquanto houver esta regra, so ${MEU_IP} acessa o site
  @fora not remote_ip ${MEU_IP}
  respond @fora "Em manutencao" 503
  reverse_proxy 127.0.0.1:3000
}
EOF
chmod 644 "$HOME/caddy/Caddyfile"

REGISTRATION_ENABLED=false "$HOME/bin/securo-compose.sh" up -d
sudo docker start caddy >/dev/null
sudo docker run --rm -v "$HOME/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" docker.io/library/caddy:2 caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 || { echo "CADDYFILE_INVALIDO"; exit 1; }
sudo docker exec caddy caddy reload --config /etc/caddy/Caddyfile >/dev/null 2>&1 || sudo docker restart caddy >/dev/null
echo "== PRONTO_RESET: banco novo, site liberado so para ${MEU_IP}"
