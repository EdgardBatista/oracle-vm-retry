#!/usr/bin/env bash
# Instala o Securo numa VM Ubuntu (Oracle Cloud Free Tier, ARM ou x86) usando a
# VERSAO PROPRIA: Securo oficial + patch "credenciais Pluggy por workspace".
# - Constroi as imagens nesta maquina a partir do codigo oficial + patch
# - Caddy com HTTPS automatico (Let's Encrypt) + DuckDNS
# - Segredos gerados NA VM; cadastro publico desligado; so portas 22/80/443
# - Cada workspace usa a propria conta Pluggy (PLUGGY_REQUIRE_WORKSPACE_CREDENTIALS)
# - Backup diario; atualizacoes de seguranca automaticas do Ubuntu
# Rodar de novo e seguro: mantem o .env existente.
# Requer: ~/securo-custom/pluggy-workspace.patch ja copiado para a VM.
set -euo pipefail

DIR="$HOME/securo"
CUSTOM="$HOME/securo-custom"
c_info() { printf '\033[36m[..]\033[0m %s\n' "$*"; }
c_ok()   { printf '\033[32m[ok]\033[0m %s\n' "$*"; }
c_warn() { printf '\033[33m[!!]\033[0m %s\n' "$*"; }
c_fail() { printf '\033[31m[XX]\033[0m %s\n' "$*"; exit 1; }

[ "$(id -u)" -eq 0 ] && c_fail "Rode como o usuario ubuntu (sem sudo na frente)."
[ -f "$CUSTOM/pluggy-workspace.patch" ] || c_fail "Falta $CUSTOM/pluggy-workspace.patch (envie o patch antes de rodar)."
echo
echo "=== Securo no servidor (versao propria) ==="
echo

# 0. Dados ---------------------------------------------------------------------
CFG="$HOME/.securo-instalador"
if [ -f "$CFG" ]; then
  # shellcheck disable=SC1090
  . "$CFG"
fi
if [ -z "${DUCK_SUB:-}" ]; then
  read -rp "Subdominio DuckDNS (so o nome, ex.: securo-edgard): " DUCK_SUB
  read -rsp "Token do DuckDNS (nao aparece ao digitar): " DUCK_TOKEN; echo
  read -rp "Seu e-mail (avisos do certificado HTTPS): " LE_EMAIL
  (umask 077; printf 'DUCK_SUB=%q\nDUCK_TOKEN=%q\nLE_EMAIL=%q\n' "$DUCK_SUB" "$DUCK_TOKEN" "$LE_EMAIL" > "$CFG")
fi
DOMAIN="${DUCK_SUB}.duckdns.org"
URL="https://${DOMAIN}"

# 1. Sistema -------------------------------------------------------------------
c_info "Atualizando o sistema e ligando atualizacoes de seguranca automaticas..."
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git curl openssl python3 unattended-upgrades iptables-persistent
sudo dpkg-reconfigure -f noninteractive unattended-upgrades
c_ok "Sistema atualizado"

# Swap: o build das imagens precisa de memoria folgada numa VM pequena.
if ! swapon --show | grep -q .; then
  c_info "Criando 4 GB de swap para o build..."
  sudo fallocate -l 4G /swapfile && sudo chmod 600 /swapfile
  sudo mkswap /swapfile >/dev/null && sudo swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi

# 2. Firewall da VM (as imagens Ubuntu da Oracle bloqueiam 80/443 por padrao) --
c_info "Liberando portas 80 e 443 no firewall da VM..."
for p in 80 443; do
  if ! sudo iptables -C INPUT -p tcp --dport $p -m state --state NEW -j ACCEPT 2>/dev/null; then
    # insere antes da regra REJECT da Oracle; sem ela, adiciona no fim
    N=$(sudo iptables -L INPUT --line-numbers -n | awk '$2=="REJECT"{print $1; exit}')
    if [ -n "$N" ]; then
      sudo iptables -I INPUT "$N" -p tcp --dport $p -m state --state NEW -j ACCEPT
    else
      sudo iptables -A INPUT -p tcp --dport $p -m state --state NEW -j ACCEPT
    fi
  fi
done
sudo netfilter-persistent save >/dev/null
c_ok "Portas liberadas"

# 3. DuckDNS ---------------------------------------------------------------------
c_info "Apontando ${DOMAIN} para este servidor..."
R=$(curl -fsS "https://www.duckdns.org/update?domains=${DUCK_SUB}&token=${DUCK_TOKEN}&ip=")
[ "$R" = "OK" ] || c_fail "DuckDNS recusou (resposta: $R). Confira subdominio e token, apague $CFG e rode de novo."
mkdir -p "$HOME/bin"
cat > "$HOME/bin/duckdns.sh" <<EOF
#!/bin/sh
. "$CFG"
curl -fsS "https://www.duckdns.org/update?domains=\${DUCK_SUB}&token=\${DUCK_TOKEN}&ip=" >/dev/null
EOF
chmod 700 "$HOME/bin/duckdns.sh"
c_ok "DuckDNS ok"

# 4. Docker --------------------------------------------------------------------
if ! command -v docker >/dev/null; then
  c_info "Instalando Docker (script oficial)..."
  curl -fsSL https://get.docker.com | sudo sh
fi
c_ok "Docker pronto"

# 5. Codigo + build da versao propria -------------------------------------------
cat > "$CUSTOM/docker-compose.custom.yml" <<'EOF'
# Usa as imagens construidas nesta maquina (oficial + patch) em vez das do ghcr.io
services:
  migrate: {image: "securo-backend:custom", pull_policy: never}
  backend: {image: "securo-backend:custom", pull_policy: never}
  celery-worker: {image: "securo-backend:custom", pull_policy: never}
  celery-beat: {image: "securo-backend:custom", pull_policy: never}
  mcp-server: {image: "securo-backend:custom", pull_policy: never}
  plugins-runner: {image: "securo-backend:custom", pull_policy: never}
  plugins-egress: {image: "securo-backend:custom", pull_policy: never}
  frontend: {image: "securo-frontend:custom", pull_policy: never}
EOF

cat > "$HOME/bin/securo-compose.sh" <<'EOF'
#!/bin/sh
# docker compose do Securo com a versao propria. Ex.: securo-compose.sh ps
cd "$HOME/securo" && exec sudo docker compose -f docker-compose.prod.yml -f "$HOME/securo-custom/docker-compose.custom.yml" "$@"
EOF

cat > "$HOME/bin/build-securo-custom.sh" <<'EOF'
#!/usr/bin/env bash
# Pega o Securo oficial mais recente, aplica o patch e constroi as imagens.
# Se o patch nao encaixar ou as migracoes conflitarem, nao troca nada.
set -euo pipefail
DIR="$HOME/securo"; CUSTOM="$HOME/securo-custom"
cd "$DIR"
git am --abort >/dev/null 2>&1 || true
rm -rf .git/rebase-apply
git fetch -q origin main
PREV=$(git rev-parse HEAD)
git checkout -q -f -B custom-next origin/main
if ! git -c user.name=securo -c user.email=securo@localhost am -q --3way "$CUSTOM/pluggy-workspace.patch"; then
  git am --abort >/dev/null 2>&1 || true
  git checkout -q -f "$PREV"
  echo "PATCH_CONFLITO: o Securo oficial mudou e o patch nao encaixa mais. Nada foi alterado."
  exit 2
fi
if ! python3 backend/scripts/check_migration_chain.py > /tmp/securo-chain.txt 2>&1; then
  cat /tmp/securo-chain.txt
  git checkout -q -f "$PREV"
  echo "MIGRACAO_CONFLITO: o oficial criou uma migracao com o mesmo numero. Nada foi alterado."
  exit 3
fi
VER="$(git describe --tags --always origin/main 2>/dev/null || echo custom)+pluggy-ws"
echo "Construindo backend..."
sudo docker build -q -t securo-backend:custom-next backend >/dev/null
echo "Construindo frontend..."
sudo docker build -q -t securo-frontend:custom-next --build-arg VITE_APP_VERSION="$VER" frontend >/dev/null
sudo docker tag securo-backend:custom-next securo-backend:custom
sudo docker tag securo-frontend:custom-next securo-frontend:custom
git branch -q -f custom HEAD
git checkout -q custom
echo "BUILD_OK $VER"
EOF
chmod 700 "$HOME/bin/securo-compose.sh" "$HOME/bin/build-securo-custom.sh"

if [ ! -d "$DIR/.git" ]; then
  c_info "Baixando o Securo do GitHub oficial..."
  git clone -q https://github.com/securo-finance/securo.git "$DIR"
fi
cd "$DIR"

if [ -f .env ]; then
  c_ok ".env ja existe, mantendo as chaves"
else
  (umask 077; cat > .env <<EOF
# Gerado em $(date '+%Y-%m-%d %H:%M'). GUARDE UMA COPIA FORA DO SERVIDOR.
# Sem a SECRET_KEY os backups nao abrem as credenciais salvas.
SECRET_KEY=$(openssl rand -hex 32)
REQUIRE_SECRET_KEY=true
AGENTS_MCP_JWT_SECRET=$(openssl rand -hex 32)
POSTGRES_PASSWORD=$(openssl rand -hex 24)

REGISTRATION_ENABLED=false
FRONTEND_URL=${URL}
PLUGGY_OAUTH_REDIRECT_URI=${URL}/oauth/callback
# Cada workspace usa a propria conta Pluggy (Configuracoes do workspace);
# ninguem usa a conta Pluggy de outra pessoa por engano.
PLUGGY_REQUIRE_WORKSPACE_CREDENTIALS=true
# So o Caddy (HTTPS) fala com o app; nada exposto direto
FRONTEND_PORT=127.0.0.1:3000
# Caddy -> nginx do frontend -> backend: 2 saltos (rate limit por IP real)
TRUSTED_PROXY_HOPS=2
EOF
  )
  c_ok ".env criado (permissao so do seu usuario)"
fi

c_info "Construindo a versao propria do Securo (15-40 min na primeira vez numa VM pequena)..."
"$HOME/bin/build-securo-custom.sh" || c_fail "Nao foi possivel construir a versao propria (veja a mensagem acima)."

c_info "Subindo o Securo..."
sudo docker compose -f docker-compose.prod.yml pull -q redis db
REGISTRATION_ENABLED=false "$HOME/bin/securo-compose.sh" up -d
c_ok "Containers no ar"

# 6. Caddy (HTTPS) -----------------------------------------------------------------
c_info "Configurando HTTPS com Caddy..."
mkdir -p "$HOME/caddy"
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
  reverse_proxy 127.0.0.1:3000
}
EOF
chmod 644 "$HOME/caddy/Caddyfile"
sudo docker rm -f caddy >/dev/null 2>&1 || true
sudo docker run -d --name caddy --restart unless-stopped --network host \
  -v "$HOME/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" -v caddy_data:/data -v caddy_config:/config \
  docker.io/library/caddy:2 >/dev/null
c_ok "Caddy rodando"

# 7. Backup, atualizacao e tarefas agendadas -----------------------------------
cat > "$HOME/bin/backup-securo.sh" <<'EOF'
#!/bin/sh
# Backup diario do banco; mantem os 14 mais recentes em ~/securo-backups
set -e
B="$HOME/securo-backups"; mkdir -p "$B"; chmod 700 "$B"
F="$B/securo-$(date +%Y-%m-%d_%H%M).dump"
"$HOME/bin/securo-compose.sh" exec -T db pg_dump -U postgres -Fc securo > "$F"
chmod 600 "$F"
ls -1t "$B"/securo-*.dump | tail -n +15 | xargs -r rm -f
EOF
cat > "$HOME/bin/atualizar-securo.sh" <<'EOF'
#!/bin/sh
# Backup -> Securo oficial mais recente + patch -> reconstroi -> reinicia.
# Se o patch nao encaixar, continua rodando a versao atual.
set -e
"$HOME/bin/backup-securo.sh"
if "$HOME/bin/build-securo-custom.sh"; then
  REGISTRATION_ENABLED=false "$HOME/bin/securo-compose.sh" up -d
  sudo docker pull -q docker.io/library/caddy:2 >/dev/null && sudo docker restart caddy >/dev/null
  sudo docker image prune -f >/dev/null
  echo "Securo atualizado."
else
  echo "ATENCAO: atualizacao nao aplicada; o Securo continua na versao atual. Mostre a mensagem acima ao Claude."
  exit 1
fi
EOF
chmod 700 "$HOME/bin/backup-securo.sh" "$HOME/bin/atualizar-securo.sh"
{ { crontab -l 2>/dev/null || true; } | { grep -v -e duckdns.sh -e backup-securo.sh || true; }
  echo "*/5 * * * * $HOME/bin/duckdns.sh"
  echo "30 3 * * * $HOME/bin/backup-securo.sh >/dev/null 2>&1"; } | crontab -
c_ok "Backup diario (03:30) e DuckDNS agendados"

# 8. Teste -----------------------------------------------------------------------
c_info "Esperando o app responder em ${URL} (certificado HTTPS pode levar 1-2 min)..."
for _ in $(seq 1 60); do
  if curl -fsS -o /dev/null "$URL"; then
    echo; c_ok "Securo no ar: ${URL}"
    echo
    echo "Proximos passos:"
    echo "  1. Abra ${URL} e crie sua conta de administrador"
    echo "  2. Ative o 2FA em Configuracoes > Seguranca"
    echo "  3. Configuracoes do workspace > Pluggy: cole o Client ID e o Client Secret da SUA conta Pluggy"
    echo "  4. Copie o arquivo ~/securo/.env para um gerenciador de senhas:  cat ~/securo/.env"
    exit 0
  fi
  sleep 5
done
c_warn "Ainda nao respondeu por HTTPS. Confira se as portas 80 e 443 estao liberadas na Security List da Oracle."
echo "Logs do Caddy:   sudo docker logs caddy --tail 30"
echo "Logs do Securo:  ~/bin/securo-compose.sh logs --tail 30"
