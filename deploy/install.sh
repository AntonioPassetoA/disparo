#!/usr/bin/env bash
# Disparo VPS installer — Ubuntu/Debian
# Idempotent: safe to re-run.
#
# Run with sudo:
#   sudo bash install.sh

set -euo pipefail

# -----------------------------------------------------------------------------
# Config (override via env vars if you want)
# -----------------------------------------------------------------------------
DOMAIN="${DOMAIN:-disparo.airesults.cloud}"
APP_DIR="${APP_DIR:-/var/www/disparo}"
DB_NAME="${DB_NAME:-disparo_db}"
PG_VERSION="${PG_VERSION:-16}"
POSTGREST_VERSION="${POSTGREST_VERSION:-v14.12}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------
log() { printf "\n\033[1;32m==> %s\033[0m\n" "$*"; }
warn() { printf "\n\033[1;33m!! %s\033[0m\n" "$*"; }
die() { printf "\n\033[1;31mERRO: %s\033[0m\n" "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Rode com sudo (precisa de root pra instalar pacotes / criar usuários)"

# -----------------------------------------------------------------------------
# 1. Pacotes do sistema
# -----------------------------------------------------------------------------
log "[1/9] Instalando pacotes (postgres, nginx, certbot, curl, xz-utils)"

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y \
    "postgresql-${PG_VERSION}" "postgresql-contrib-${PG_VERSION}" \
    nginx certbot python3-certbot-nginx \
    curl xz-utils ca-certificates gnupg

# Node 22 (se não tiver)
if ! command -v node >/dev/null || [[ "$(node -v | sed 's/v\([0-9]*\).*/\1/')" -lt 22 ]]; then
    log "Instalando Node 22"
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
    apt-get install -y nodejs
fi

# -----------------------------------------------------------------------------
# 2. PostgREST binário
# -----------------------------------------------------------------------------
if ! command -v postgrest >/dev/null; then
    log "[2/9] Baixando PostgREST $POSTGREST_VERSION"
    TMP_TAR=$(mktemp --suffix=.tar.xz)
    curl -fsSL -o "$TMP_TAR" \
        "https://github.com/PostgREST/postgrest/releases/download/${POSTGREST_VERSION}/postgrest-${POSTGREST_VERSION}-linux-static-x86-64.tar.xz"
    tar -xJf "$TMP_TAR" -C /usr/local/bin/
    rm "$TMP_TAR"
    chmod +x /usr/local/bin/postgrest
else
    log "[2/9] PostgREST já instalado, pulando"
fi

# -----------------------------------------------------------------------------
# 3. Usuários do sistema
# -----------------------------------------------------------------------------
log "[3/9] Criando usuários do sistema"
id -u disparo  >/dev/null 2>&1 || useradd --system --shell /usr/sbin/nologin --home-dir "$APP_DIR" disparo
id -u postgrest >/dev/null 2>&1 || useradd --system --shell /usr/sbin/nologin --no-create-home postgrest

mkdir -p "$APP_DIR"
chown disparo:disparo "$APP_DIR"

# -----------------------------------------------------------------------------
# 4. Gerar chaves JWT + senha do Postgres
# -----------------------------------------------------------------------------
log "[4/9] Gerando JWT secret e tokens"
KEYS=$(bash "$SCRIPT_DIR/generate-keys.sh")
JWT_SECRET=$(echo "$KEYS"          | sed -n 's/^JWT_SECRET=//p')
ANON_KEY=$(echo "$KEYS"            | sed -n 's/^ANON_KEY=//p')
SERVICE_KEY=$(echo "$KEYS"         | sed -n 's/^SERVICE_KEY=//p')
POSTGREST_PASSWORD=$(echo "$KEYS"  | sed -n 's/^POSTGREST_PASSWORD=//p')

[[ -n "$JWT_SECRET" && -n "$ANON_KEY" && -n "$SERVICE_KEY" && -n "$POSTGREST_PASSWORD" ]] \
    || die "Falha ao gerar chaves"

# -----------------------------------------------------------------------------
# 5. Postgres: criar DB, schema, roles
# -----------------------------------------------------------------------------
log "[5/9] Configurando Postgres"
systemctl enable --now postgresql

# Cria DB se não existir
if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='$DB_NAME'" | grep -q 1; then
    sudo -u postgres createdb "$DB_NAME"
fi

# Aplica schema (idempotente)
sudo -u postgres psql -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$SCRIPT_DIR/schema.sql"

# Seta senha do authenticator
sudo -u postgres psql -d "$DB_NAME" -v ON_ERROR_STOP=1 -c \
    "ALTER ROLE authenticator WITH PASSWORD '$POSTGREST_PASSWORD';"

# Configura pg_hba pra permitir login local com senha
PG_HBA="/etc/postgresql/${PG_VERSION}/main/pg_hba.conf"
if ! grep -q "^# disparo authenticator" "$PG_HBA"; then
    cat >> "$PG_HBA" <<EOF

# disparo authenticator (added by install.sh)
host    $DB_NAME    authenticator    127.0.0.1/32    scram-sha-256
host    $DB_NAME    authenticator    ::1/128         scram-sha-256
EOF
    systemctl reload postgresql
fi

# -----------------------------------------------------------------------------
# 6. PostgREST config + systemd
# -----------------------------------------------------------------------------
log "[6/9] Configurando PostgREST"
mkdir -p /etc/postgrest
sed \
    -e "s|__POSTGREST_PASSWORD__|$POSTGREST_PASSWORD|g" \
    -e "s|__JWT_SECRET__|$JWT_SECRET|g" \
    "$SCRIPT_DIR/postgrest.conf.template" > /etc/postgrest/disparo.conf
chown postgrest:postgrest /etc/postgrest/disparo.conf
chmod 600 /etc/postgrest/disparo.conf

cp "$SCRIPT_DIR/postgrest-disparo.service" /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now postgrest-disparo

# -----------------------------------------------------------------------------
# 7. systemd unit do app (Next.js)
# -----------------------------------------------------------------------------
log "[7/9] Instalando systemd unit do app"
cp "$SCRIPT_DIR/disparo.service" /etc/systemd/system/
systemctl daemon-reload
# Não iniciamos ainda — o .env.production precisa ser preenchido primeiro,
# e o build precisa ter sido enviado via deploy-app.sh

# -----------------------------------------------------------------------------
# 8. nginx (HTTP only, certbot adiciona HTTPS depois)
# -----------------------------------------------------------------------------
log "[8/9] Configurando nginx"
cp "$SCRIPT_DIR/nginx-disparo.conf" /etc/nginx/sites-available/disparo
ln -sf /etc/nginx/sites-available/disparo /etc/nginx/sites-enabled/disparo
nginx -t
systemctl reload nginx

# -----------------------------------------------------------------------------
# 9. Resumo + próximos passos
# -----------------------------------------------------------------------------
log "[9/9] Setup base completo!"

cat <<EOF

================================================================================
TUDO PRONTO. Agora você precisa:

1) Criar o .env.production em $APP_DIR/.env.production
   Template em: $SCRIPT_DIR/.env.production.example

   Cole estes valores (gerados acima):

       NEXT_PUBLIC_SUPABASE_ANON_KEY=$ANON_KEY
       SUPABASE_SERVICE_ROLE_KEY=$SERVICE_KEY
       DATABASE_URL=postgres://authenticator:$POSTGREST_PASSWORD@localhost:5432/$DB_NAME

   Mais o que vem de fora (Meta, Upstash, OpenAI).
   Depois: sudo chown disparo:disparo $APP_DIR/.env.production && sudo chmod 600 $APP_DIR/.env.production

2) Subir o build do Next.js (rode no seu micro):
       npm run build
       bash deploy/deploy-app.sh root@$(hostname -I | awk '{print $1}')

3) Iniciar o app:
       sudo systemctl enable --now disparo
       sudo systemctl status disparo

4) Gerar SSL:
       sudo certbot --nginx -d $DOMAIN

5) Webhook na Meta:
       URL: https://$DOMAIN/api/webhook
       Verify token: igual ao WHATSAPP_VERIFY_TOKEN do .env.production
================================================================================

EOF
