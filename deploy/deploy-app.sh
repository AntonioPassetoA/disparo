#!/usr/bin/env bash
# Sobe o build standalone do Next.js pra VPS via rsync/scp
# Roda LOCALMENTE (na sua máquina), não no servidor.
#
# Uso:
#   bash deploy/deploy-app.sh root@72.62.11.173
#
# Pré-requisito: ter rodado `npm run build` antes

set -euo pipefail

TARGET="${1:-}"
REMOTE_DIR="${REMOTE_DIR:-/var/www/disparo}"
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

[[ -n "$TARGET" ]] || { echo "Uso: $0 usuario@host"; exit 1; }
[[ -d "$PROJECT_ROOT/.next/standalone" ]] || { echo "Não achei .next/standalone — roda 'npm run build' primeiro"; exit 1; }

echo "==> Enviando build pra $TARGET:$REMOTE_DIR"

# A árvore standalone vem com server.js + node_modules essenciais.
# Static assets ficam em .next/static (mantém em paralelo).
# Public files servem direto pelo Next quando colocados em .next/standalone/public.

if command -v rsync >/dev/null 2>&1; then
    echo "Usando rsync..."
    rsync -avz --delete \
        --exclude='node_modules' \
        --exclude='.env*' \
        "$PROJECT_ROOT/.next/standalone/" "$TARGET:$REMOTE_DIR/.next/standalone/"
    rsync -avz --delete \
        "$PROJECT_ROOT/.next/static/" "$TARGET:$REMOTE_DIR/.next/static/"
    rsync -avz --delete \
        "$PROJECT_ROOT/public/" "$TARGET:$REMOTE_DIR/.next/standalone/public/"
else
    echo "Usando scp (sem rsync — mais lento e sem delete)..."
    ssh "$TARGET" "mkdir -p $REMOTE_DIR/.next/standalone $REMOTE_DIR/.next/static"
    scp -r "$PROJECT_ROOT/.next/standalone/." "$TARGET:$REMOTE_DIR/.next/standalone/"
    scp -r "$PROJECT_ROOT/.next/static/."     "$TARGET:$REMOTE_DIR/.next/static/"
    scp -r "$PROJECT_ROOT/public/."           "$TARGET:$REMOTE_DIR/.next/standalone/public/"
fi

echo "==> Ajustando permissões"
ssh "$TARGET" "chown -R disparo:disparo $REMOTE_DIR"

echo "==> Reiniciando serviço (se já estiver ativo)"
ssh "$TARGET" "systemctl is-active disparo > /dev/null && systemctl restart disparo || echo 'disparo.service ainda não foi iniciado — rode systemctl start disparo depois de criar o .env.production'"

echo "==> Deploy completo"
