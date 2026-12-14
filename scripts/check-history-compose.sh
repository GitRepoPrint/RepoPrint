#!/usr/bin/env sh
# Confere que o MongoDB do histórico de análises está ligado como deve ser: sem porta exposta, com autenticação, com palavras-passe
# obrigatórias (sem valores por omissão) e um utilizador próprio para a aplicação, em vez do administrador.
# Uso: scripts/check-history-compose.sh   (a partir de qualquer pasta)
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
compose="$root/docker-compose.yml"
env_example="$root/.env.example"
failed=0

# as linhas de um serviço do docker-compose.yml (do nome até ao serviço seguinte)
block() {
  awk -v name="$1" '
    $0 ~ "^  " name ":" { on = 1; print; next }
    on && /^  [A-Za-z0-9_-]+:/ { on = 0 }
    on && /^[A-Za-z]/ { on = 0 }
    on { print }
  ' "$compose"
}

check() {
  description="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "ok    $description"
  else
    echo "FALHA $description" >&2
    failed=1
  fi
}

mongo_has() { block mongo | grep -Eq -- "$1"; }
backend_has() { block backend | grep -Eq -- "$1"; }
mongo_lacks_ports() { ! block mongo | grep -q 'ports:'; }
env_empty() { grep -Eq "^$1=$" "$env_example"; }

check "há um serviço mongo" mongo_has 'image:'
check "a imagem do mongo tem versão fixa (não é :latest)" mongo_has 'image: mongo:[0-9]'
check "o mongo não publica nenhuma porta no anfitrião" mongo_lacks_ports
check "a palavra-passe do administrador é obrigatória" mongo_has 'MONGO_INITDB_ROOT_PASSWORD: \$\{MONGO_ROOT_PASSWORD:\?'
check "a palavra-passe da aplicação é obrigatória" mongo_has 'MONGO_APP_PASSWORD: \$\{MONGO_APP_PASSWORD:\?'
check "o mongo cria o utilizador da aplicação ao arrancar" mongo_has 'mongo/init-app-user.js:/docker-entrypoint-initdb.d/init-app-user.js:ro'
check "o script que cria o utilizador existe" test -f "$root/mongo/init-app-user.js"
check "os dados do mongo ficam num volume" mongo_has 'repoprint-mongo:/data/db'
check "o volume do mongo está declarado" grep -q '^  repoprint-mongo:' "$compose"
check "o mongo tem verificação de saúde" mongo_has 'healthcheck:'
check "o backend liga-se ao mongo com o utilizador da aplicação" backend_has 'MONGO_URL: mongodb://\$\{MONGO_APP_USER'
check "o backend não usa o administrador do mongo" sh -c "! sed -n '/^  backend:/,/^  frontend:/p' '$compose' | grep -q MONGO_ROOT"
check "o backend recebe as chaves do histórico" backend_has 'HISTORY_MASTER_KEYS: \$\{HISTORY_MASTER_KEYS'
check "o backend sabe qual é a chave ativa" backend_has 'HISTORY_ACTIVE_KEY_ID: \$\{HISTORY_ACTIVE_KEY_ID'
check "o backend espera que o mongo esteja pronto" sh -c "block() { :; }; sed -n '/^  backend:/,/^  frontend:/p' '$compose' | grep -A1 'mongo:' | grep -q service_healthy"
for name in MONGO_ROOT_PASSWORD MONGO_APP_PASSWORD HISTORY_MASTER_KEYS HISTORY_ACTIVE_KEY_ID; do
  check ".env.example tem $name, sem valor" env_empty "$name"
done
check ".env.example tem o nome da base de dados e o utilizador" sh -c "grep -q '^MONGO_APP_USER=' '$env_example' && grep -q '^MONGO_DB=' '$env_example'"
check "o NOTICE.md refere o MongoDB" grep -q 'MongoDB' "$root/NOTICE.md"
check "os .env ficam fora do git" grep -q '^\.env' "$root/.gitignore"

if [ "$failed" -ne 0 ]; then
  echo "Há verificações do MongoDB que falharam." >&2
  exit 1
fi
echo "MongoDB do histórico em ordem"
