#!/usr/bin/env bash
# Sobe a stack e confirma que está tudo ligado: espera que cada serviço fique saudável (o do backend é o /health/ready, que testa o
# PostgreSQL, o Keycloak e o MongoDB) e depois pergunta ao backend o estado de cada dependência.
#   ./scripts/check-stack.sh            sobe (se for preciso) e verifica
#   ./scripts/check-stack.sh --build    reconstrói as imagens antes
set -uo pipefail
cd "$(dirname "$0")/.."

echo "A subir a stack e a esperar que fique saudável..."
if ! docker compose up -d --wait "$@"; then
  echo
  echo "FALHOU: algum serviço não ficou saudável."
  docker compose ps --format 'table {{.Service}}\t{{.Status}}'
  echo
  echo "Para ver porquê:  docker compose logs <serviço>"
  exit 1
fi

backend_port="${BACKEND_PORT:-8000}"
ready="$(curl -s -m 10 "http://localhost:${backend_port}/health/ready")" || ready=""

echo
printf '%-12s %s\n' "SERVIÇO" "ESTADO"
docker compose ps --format '{{.Service}} {{.Health}}' | while read -r service health; do
  printf '%-12s %s\n' "$service" "${health:-sem healthcheck}"
done

echo
echo "Dependências vistas pelo backend: ${ready:-sem resposta}"
