#!/bin/bash
# Demonstra a escalabilidade do Serviço de Notificações.
# Publica N eventos e conta quantos cada instância processou.
# Corre na raiz do projeto, com o docker compose já a funcionar.

# Número de eventos a publicar (por omissão, 20)
N=${1:-20}

# Escolhe o comando de Python que existir
if command -v py >/dev/null 2>&1; then
  PY=py
elif command -v python3 >/dev/null 2>&1; then
  PY=python3
else
  PY=python
fi

# Guarda a hora de início para contar só os logs desta demonstração
INICIO=$(date -u +%Y-%m-%dT%H:%M:%SZ)

echo "A publicar $N eventos..."
for i in $(seq 1 "$N"); do
  # Cada evento usa um incidente diferente (1001, 1002, ...)
  $PY scripts/teste_rabbitmq/publicar.py INCIDENT_CREATED $((1000 + i)) > /dev/null
done

# Dá tempo às instâncias para processarem tudo
sleep 3

# Conta as notificações guardadas por cada instância
A=$(docker compose logs --since "$INICIO" notifications-service | grep -c "guardada:")
B=$(docker compose logs --since "$INICIO" notifications-service-2 | grep -c "guardada:")

echo ""
echo "Instância 1 (porta 2103): $A eventos"
echo "Instância 2 (porta 2104): $B eventos"
echo "Total: $((A + B)) de $N"