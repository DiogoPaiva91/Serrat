#!/bin/bash
# Deploy do Serrat para a VPS, sem causar ban no fail2ban.
#
# Uso:
#   ./deploy/deploy.sh
#
# Requisitos:
#   - Chave SSH com acesso root na VPS (padrao: ~/.ssh/foqus_vps)
#   - Permissao so do dono na chave
#
# O que faz:
#   1. Envia arquivos via rsync (1 conexao SSH)
#   2. Build + deploy via docker stack (1 conexao SSH)
#   Total: 2 conexoes SSH, longe do limite de 3 do fail2ban
#
# Onde o Serrat roda (conferido em 30/12/2026): VPS Hostinger 2.25.149.178,
# a mesma do CONTPIX e do FOQUS, stack "serrat", servico "serrat_serrat",
# fonte em /opt/stacks/serrat/src. A VPS antiga (5.78.90.166) esta morta:
# nao responde ping, 80 nem 443. Apontar para ela nao faz nada.

set -euo pipefail

# --- Configuracao ---
VPS_HOST="${SERRAT_VPS_HOST:-2.25.149.178}"
VPS_USER="root"
SSH_KEY="${SERRAT_SSH_KEY:-$HOME/.ssh/foqus_vps}"
SSH_OPTS="-o StrictHostKeyChecking=no -o ConnectTimeout=10 -o IdentitiesOnly=yes"
REMOTE_DIR="/opt/stacks/serrat/src"
STACK_NAME="serrat"

# --- Validacoes ---
if [ ! -f "$SSH_KEY" ]; then
  echo "ERRO: chave SSH nao encontrada em: $SSH_KEY"
  echo "Defina SERRAT_SSH_KEY com o caminho correto."
  exit 1
fi

chmod 600 "$SSH_KEY" 2>/dev/null || true

# Diretorio raiz do projeto
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# O build do Vite inlina as VITE_* na hora do build, entao o web/.env vai
# junto no rsync. Confira o que tem nele antes: tudo que estiver ali sai
# legivel no bundle publico.
if [ ! -f "$PROJECT_DIR/web/.env" ]; then
  echo "ERRO: web/.env nao existe. Sem ele o app sobe e mostra tudo zerado."
  exit 1
fi

echo "=== Serrat Deploy ==="
echo "Projeto: $PROJECT_DIR"
echo "VPS: $VPS_USER@$VPS_HOST:$REMOTE_DIR"
echo ""

# --- 1. Enviar arquivos (1 conexao SSH) ---
echo "[1/2] Enviando arquivos..."
rsync -avz --delete \
  --exclude='node_modules' \
  --exclude='.git' \
  --exclude='dist' \
  --exclude='mobile/node_modules' \
  --exclude='senhasupabase.md' \
  -e "ssh -i '$SSH_KEY' $SSH_OPTS" \
  "$PROJECT_DIR/" \
  "$VPS_USER@$VPS_HOST:$REMOTE_DIR/"

echo ""

# --- 2. Build + Deploy (1 conexao SSH) ---
echo "[2/2] Build e deploy na VPS..."
ssh -i "$SSH_KEY" $SSH_OPTS "$VPS_USER@$VPS_HOST" bash -s <<'REMOTE_SCRIPT'
  set -euo pipefail
  cd /opt/stacks/serrat/src

  echo "  -> Docker build..."
  docker build --no-cache -f deploy/Dockerfile -t serrat-web:latest . 2>&1 | tail -3

  echo "  -> Docker stack deploy..."
  docker stack deploy -c deploy/docker-stack.yml serrat

  echo "  -> Aguardando container atualizar..."
  sleep 5
  docker service update --force --update-parallelism 1 --update-delay 5s serrat_serrat 2>&1 | tail -3

  echo ""
  echo "  -> Status:"
  docker service ls | grep serrat
REMOTE_SCRIPT

echo ""
echo "  -> Conferindo o site..."
curl -sS -o /dev/null -w "     https://serrat.operation.app.br/ http=%{http_code}\n" --max-time 25 https://serrat.operation.app.br/ || true

echo ""
echo "=== Deploy concluido ==="
echo "URL: https://serrat.operation.app.br"
