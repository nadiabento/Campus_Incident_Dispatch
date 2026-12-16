# Campus Incident Dispatch

Sistema distribuído de notificação de incidentes e envio de intervenções de manutenção, desenvolvido para a unidade curricular de Sistemas Distribuídos (Licenciatura em Engenharia Informática Aplicada, 2026/2027).

## Serviços

| Serviço                                | Função                                                                                                  |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| Utilizadores (`users-service`)         | Regista e consulta utilizadores e os seus papéis                                                        |
| Incidentes (`incidents-service`)       | Gere o ciclo de vida dos incidentes e publica eventos no broker                                         |
| Notificações (`notifications-service`) | Consome os eventos, guarda o histórico de notificações e expõe-no por REST (executa em duas instâncias) |

Os serviços comunicam por REST e por mensagens assíncronas através do RabbitMQ. Cada serviço tem a sua própria base de dados PostgreSQL.

## Tecnologias

- Python 3.12 e FastAPI
- SQLAlchemy e PostgreSQL 16
- RabbitMQ 3 (com consola de gestão) e a biblioteca `pika`
- Docker e Docker Compose

## Portas

| Componente                            | Porta no PC | Porta no contentor |
| ------------------------------------- | ----------- | ------------------ |
| Serviço de Utilizadores               | 2101        | 8000               |
| Serviço de Incidentes                 | 2102        | 8000               |
| Serviço de Notificações (instância 1) | 2103        | 8000               |
| Serviço de Notificações (instância 2) | 2104        | 8000               |
| RabbitMQ (mensagens)                  | 2201        | 5672               |
| RabbitMQ (consola web)                | 2202        | 15672              |
| Base de dados de utilizadores         | 2301        | 5432               |
| Base de dados de incidentes           | 2302        | 5432               |
| Base de dados de notificações         | 2303        | 5432               |

## Variáveis de configuração

Ver `.env.example` e o `docker-compose.yml`. Principais variáveis:

| Serviço      | Variável                             | Descrição                                     |
| ------------ | ------------------------------------ | --------------------------------------------- |
| Todos        | `DATABASE_URL`                       | Ligação do serviço à sua base de dados        |
| Incidentes   | `USERS_SERVICE_URL`                  | Endereço do Serviço de Utilizadores           |
| Incidentes   | `RABBITMQ_URL`                       | Ligação ao RabbitMQ                           |
| Notificações | `RABBITMQ_HOST`, `RABBITMQ_PORT`     | Endereço do RabbitMQ                          |
| Notificações | `RABBITMQ_USER`, `RABBITMQ_PASSWORD` | Credenciais do RabbitMQ (por omissão `guest`) |

Variáveis opcionais do Serviço de Incidentes:

| Variável                | Por omissão        | Descrição                                    |
| ----------------------- | ------------------ | -------------------------------------------- |
| `EVENTS_EXCHANGE`       | `incidents.events` | Exchange dos eventos                         |
| `USERS_TIMEOUT`         | 2 s                | Timeout por tentativa                        |
| `USERS_RETRIES`         | 3                  | Número de tentativas                         |
| `USERS_BACKOFF`         | 0,3 s              | Espera base entre tentativas                 |
| `USERS_TOTAL_BUDGET`    | 5 s                | Tempo a partir do qual não se tenta de novo  |
| `USERS_BREAKER_SECONDS` | 15 s               | Pausa do circuit breaker                     |
| `USERS_CACHE_TTL`       | 600 s              | Validade da cache de utilizadores            |
| `PUBLISH_MAX_BACKOFF`   | 30 s               | Espera máxima entre tentativas de publicação |

## Ordem de arranque

O Docker Compose arranca por esta ordem:

1. RabbitMQ e bases de dados, com verificação de estado (`healthcheck`).
2. Cada serviço, apenas depois de a sua base de dados estar pronta. O Serviço de Incidentes espera também que o RabbitMQ esteja pronto e que o Serviço de Utilizadores tenha arrancado.

O Serviço de Notificações volta a tentar ligar-se ao RabbitMQ de 5 em 5 segundos enquanto este não estiver disponível.

## Como executar

Pré-requisitos: Docker Desktop em execução e as portas acima livres.

```bash
docker compose up --build
```

Depois de arrancar:

- Utilizadores: http://localhost:2101/docs
- Incidentes: http://localhost:2102/docs
- Notificações: http://localhost:2103/docs e http://localhost:2104/docs
- Consola do RabbitMQ: http://localhost:2202 (utilizador `guest`, palavra-passe `guest`)

Para parar:

```bash
docker compose down        # mantém os dados das bases de dados
docker compose down -v     # apaga também os dados
```

## Primeiros passos

Com a base de dados vazia, criar os utilizadores por esta ordem (pedidos prontos em `examples/requests.http`):

1. Ana, `CAMPUS_USER` (id 1)
2. Rui, `TECHNICIAN` (id 2)
3. Eva, `ADMIN` (id 3)
4. Tó, `TECHNICIAN` (id 4)

Depois, o fluxo completo: criar um incidente, atribuí-lo, atualizar o estado e encerrá-lo, e consultar as notificações geradas em `GET /notifications?incidentId=1`.

## APIs

| Serviço      | Método | Caminho                          | Descrição                                                         |
| ------------ | ------ | -------------------------------- | ----------------------------------------------------------------- |
| Utilizadores | POST   | `/users`                         | Cria um utilizador (papéis: `CAMPUS_USER`, `TECHNICIAN`, `ADMIN`) |
| Utilizadores | GET    | `/users`                         | Lista os utilizadores                                             |
| Utilizadores | GET    | `/users/{id}`                    | Devolve um utilizador                                             |
| Incidentes   | POST   | `/incidents`                     | Cria um incidente                                                 |
| Incidentes   | GET    | `/incidents`                     | Lista incidentes (filtros `status`, `priority`, `assignedTo`)     |
| Incidentes   | GET    | `/incidents/{id}`                | Detalhe de um incidente                                           |
| Incidentes   | PUT    | `/incidents/{id}/assign`         | Atribui a um técnico (só `ADMIN`)                                 |
| Incidentes   | PUT    | `/incidents/{id}/status`         | Atualiza o estado (`ADMIN` ou técnico atribuído)                  |
| Incidentes   | PUT    | `/incidents/{id}/close`          | Encerra o incidente (`ADMIN` ou técnico atribuído)                |
| Notificações | GET    | `/notifications`                 | Lista o histórico de notificações                                 |
| Notificações | GET    | `/notifications?incidentId={id}` | Notificações de um incidente                                      |
| Notificações | GET    | `/notifications/stats`           | Resumo calculado na hora: total e contagem por tipo de evento     |
| Todos        | GET    | `/health`                        | Estado do serviço                                                 |

Os pedidos de criação e alteração de incidentes indicam quem os faz no cabeçalho `X-User-Id` (não há autenticação completa). Exemplos de pedidos: `examples/requests.http`.

## Comunicação assíncrona

- Exchange `incidents.events` (tipo `topic`, durável), onde o Serviço de Incidentes publica.
- Routing keys: `incident.created`, `incident.assigned`, `incident.updated` e `incident.closed`.
- Fila `notifications.queue`, ligada a `incident.*`, consumida pelo Serviço de Notificações.
- Mensagens inválidas ou que falham repetidamente passam pelo exchange `incidents.dlx` para a dead-letter queue `notifications.dlq`.

O Serviço de Incidentes grava cada evento na mesma transação que altera o incidente (padrão outbox) e publica-o em segundo plano. Se não existir nenhuma fila para receber o evento, este fica pendente e é publicado mais tarde. O Serviço de Notificações confirma cada mensagem manualmente e ignora eventos já processados (`eventId`).

Formato dos eventos (contrato completo em `docs/contrato-eventos.md`):

```json
{
  "eventId": "c98211c5-71d8-4684-862d-ee67b367e660",
  "eventType": "INCIDENT_ASSIGNED",
  "incidentId": "2",
  "version": 2,
  "timestamp": "2026-11-04T22:35:25.963+00:00",
  "actor": { "userId": "3", "role": "ADMIN" },
  "data": {
    "status": "ATRIBUIDO",
    "assignedTo": "2",
    "category": "EQUIPAMENTO",
    "priority": "ALTA"
  }
}
```

## Testes e demonstrações

| O quê                                                       | Comando                                                                                   |
| ----------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| Testes automáticos do Serviço de Incidentes                 | `cd services/incidents-service` e `python -m pytest -q tests`                             |
| Escalabilidade: 20 eventos repartidos pelas duas instâncias | `bash scripts/demo-escalabilidade.sh`                                                     |
| Falhas do Serviço de Incidentes (cenários B1 a B4)          | `python services/incidents-service/scripts/demo-falhas-incidentes.py`                     |
| Pedidos simultâneos sobre o mesmo incidente                 | `python services/incidents-service/scripts/teste-concorrencia.py http://localhost:2102 3` |

Os scripts precisam de Python com `pip install pika httpx`. Os testes automáticos precisam de `pip install -r services/incidents-service/requirements.txt`. No Windows, o script de escalabilidade corre no Git Bash. Os scripts de falhas e de concorrência assumem os utilizadores de "Primeiros passos".

Para simular eventos sem o Serviço de Incidentes, usar `scripts/teste_rabbitmq/publicar.py`:

```bash
python scripts/teste_rabbitmq/publicar.py INCIDENT_CREATED 5         # evento normal
python scripts/teste_rabbitmq/publicar.py INCIDENT_CREATED 6 abc     # repetir para testar duplicados
python scripts/teste_rabbitmq/publicar.py INVALIDO                   # mensagem inválida (dead-letter queue)
```

Os cenários de teste completos estão em `examples/cenarios-teste.md`.

## Estrutura do repositório

```
├── docker-compose.yml
├── .env.example
├── docs/          contrato das APIs e dos eventos
├── examples/      pedidos de exemplo e cenários de teste
├── scripts/       demonstrações e simulação de eventos
└── services/
    ├── users-service/
    ├── incidents-service/
    └── notifications-service/
```

## Autores

- Nadia Bento (124533)
- Jéssica Pereira (76147)
