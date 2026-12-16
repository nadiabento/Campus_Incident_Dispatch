# Cenários de teste

Os pedidos estão prontos a executar em `examples/requests.http` (secção indicada em cada cenário). Os comandos são para o PowerShell, a partir da raiz do projeto.

**Pré-requisitos**

- Docker Desktop aberto e o sistema a correr: `docker compose up -d --build` (para começar com a base de dados vazia: `docker compose down -v` antes).
- Esperar uns 40 segundos e confirmar com `docker compose ps` que os serviços estão `Up` e o `incidents-service` e o `rabbitmq` estão `(healthy)`.
- Utilizadores criados pela secção 0 do `requests.http`, nesta ordem: 1 = Ana (CAMPUS_USER), 2 = Rui (TECHNICIAN), 3 = Eva (ADMIN), 4 = Tó (TECHNICIAN).
- Documentação das APIs: http://localhost:2101/docs (Utilizadores), http://localhost:2102/docs (Incidentes), http://localhost:2103/docs e http://localhost:2104/docs (Notificações).

## Parte A - Serviço de Incidentes

### A1. Fluxo completo
**Pedidos:** secções 0 e 1 do `requests.http`.
**Esperado:**
- Estados e versões: ABERTO (v1) -> ATRIBUIDO (v2) -> EM_CURSO (v3) -> RESOLVIDO (v4) -> ENCERRADO (v5).
- Cada passo devolve 200 (o primeiro devolve 201).
- Em `GET http://localhost:2104/notifications?incidentId=1` aparecem 5 notificações: `INCIDENT_CREATED`, `INCIDENT_ASSIGNED`, `INCIDENT_UPDATED`, `INCIDENT_UPDATED` e `INCIDENT_CLOSED`.

### A2. Transições inválidas (máquina de estados)
**Pedidos:** 3.7, 3.8 e 3.9 (usam o incidente 2, criado antes com o pedido 1.1).
**Esperado:** 409 em ABERTO -> EM_CURSO e ao encerrar sem estar RESOLVIDO; 422 ao tentar atribuir por `/status`. Nenhum destes pedidos gera evento (o `pendingEvents` de `GET http://localhost:2102/health` não aumenta).

### A3. Permissões por papel
**Pedidos:** 3.1, 3.2, 3.5, 3.6 e 3.10.
**Esperado:** 401 sem cabeçalho `X-User-Id`; 404 com utilizador inexistente; 403 para CAMPUS_USER a atribuir e para um técnico que não é o atribuído; 422 ao atribuir a quem não é TECHNICIAN.

### A4. Dados inválidos
**Pedido:** 3.3.
**Esperado:** 422 com `{"detail": ...}`.

### A5. Conflito de versão (controlo otimista)
**Pedidos:** secção 4 do `requests.http`.
**Esperado:** o 4.1 devolve 200 e o 4.2, com a mesma `version`, devolve 409 com a mensagem de conflito de versão. O 4.2 não gera evento.

### A6. Pedidos simultâneos sobre o mesmo incidente
**Comando:**
```powershell
python services\incidents-service\scripts\teste-concorrencia.py http://localhost:2102 3
```
Em cada ronda o script cria um incidente e dispara ao mesmo tempo duas atribuições (técnicos 2 e 4) com a mesma `version`.
**Esperado:** em cada ronda um 200 e um 409, `version` final 2, e no fim `3/3 rondas OK`. Em `GET http://localhost:2104/notifications?incidentId=N` existe um só `INCIDENT_ASSIGNED` por incidente.

### A7. Consultas e filtros
**Pedidos:** secção 2 do `requests.http` (ou os endereços `http://localhost:2102/incidents?status=ABERTO`, `?priority=ALTA` e `?assignedTo=2`).
**Esperado:** os filtros `status`, `priority` e `assignedTo` devolvem só os incidentes correspondentes; um filtro sem resultados devolve `[]`.

### Testes automáticos
**Comando:**
```powershell
cd services\incidents-service
python -m pytest -q tests
```
**Esperado:** `17 passed` (14 testes do serviço e 3 do publicador da outbox).

## Parte B - Tolerância a falhas (Serviço de Incidentes)

Os cenários B1 a B4 podem ser executados de uma só vez com o script (demora cerca de 2 minutos; usa os utilizadores 1 e 3):
```powershell
python services\incidents-service\scripts\demo-falhas-incidentes.py
```
**Esperado:** `11/11 verificações OK`. Os passos manuais correspondentes são os seguintes.

### B1. Serviço de Utilizadores parado, utilizador já conhecido (modo de recurso)
1. Fazer um pedido com `X-User-Id: 1` (o utilizador fica em cache).
2. `docker compose stop users-service`
3. Repetir o pedido com `X-User-Id: 1`.

**Esperado:** 201, com os dados da cache. A primeira chamada com o serviço parado demora cerca de 9 s (três tentativas); os logs do `incidents-service` mostram as tentativas falhadas.

### B2. Serviço de Utilizadores parado, utilizador desconhecido
Com o `users-service` ainda parado, usar um `X-User-Id` que o serviço ainda não consultou.
**Esperado:** 503 com `{"detail": "Serviço de utilizadores indisponível; tente novamente mais tarde"}`. Com o circuit breaker aberto (15 s) a resposta é rápida (cerca de 1 s ou menos).

### B3. Recuperação
`docker compose start users-service`, esperar cerca de 20 s e repetir o pedido do B2.
**Esperado:** 201, sem reiniciar o `incidents-service`.

### B4. RabbitMQ parado (outbox)
1. `docker compose stop rabbitmq`
2. Criar incidentes (pedido 1.1). **Esperado:** continuam a devolver 201.
3. `GET http://localhost:2102/health`. **Esperado:** `"broker": "disconnected"` e `pendingEvents` maior que 0. Os logs mostram "Falha na publicação de eventos" com espera crescente.
4. `docker compose start rabbitmq`. **Esperado:** o `pendingEvents` volta a 0 e as notificações dos incidentes criados durante a falha aparecem em `GET http://localhost:2104/notifications?incidentId=N`, sem reiniciar nenhum serviço.

### B5. Fila das notificações inexistente
1. `docker compose stop notifications-service notifications-service-2`
2. `docker compose exec rabbitmq rabbitmqctl delete_queue notifications.queue`
3. Criar um incidente (pedido 1.1). **Esperado:** 201.
4. `GET http://localhost:2102/health`. **Esperado:** `pendingEvents` 1; os logs mostram `UnroutableError`.
5. `docker compose start notifications-service notifications-service-2` e esperar até 30 s. **Esperado:** `pendingEvents` 0 e a notificação `INCIDENT_CREATED` do incidente em `GET http://localhost:2103/notifications?incidentId=N`.

**Falha encontrada neste cenário (e corrigida).** Na primeira execução, as notificações não apareceram: a fila `notifications.queue` ficou com 2 mensagens e 0 consumidores, porque o consumidor do Serviço de Notificações não voltava a ligar-se quando o contentor do broker estava parado (a thread terminava com `socket.gaierror`). Depois de corrigido o `consumer.py` (passou a tratar também `OSError`), o cenário passou na totalidade.

**Evidência do publicador (log):**
```powershell
docker compose logs --tail 1000 incidents-service | findstr /C:"Nova tentativa" /C:"Ligado ao RabbitMQ"
```

## Parte C - Serviço de Notificações (executados pela Nadia)

Os resultados e as capturas estão nas secções 8.2, 9.3 e 10 do relatório.

### C1. Eventos duplicados
Publicar duas vezes o mesmo evento (mesmo `eventId`) com os scripts de `scripts/teste_rabbitmq/`.
**Esperado:** só uma notificação registada; o log mostra "Evento duplicado ignorado".

### C2. Mensagem inválida e dead-letter queue
Publicar uma mensagem inválida com `publicar.py INVALIDO` e, com a base de dados de notificações parada, um evento válido.
**Esperado:** o erro é registado, o serviço continua a funcionar e as mensagens vão para `notifications.dlq` (as do evento válido depois de duas tentativas).

### C3. Escalabilidade
Com `notifications-service` e `notifications-service-2` a correr, executar `bash scripts/demo-escalabilidade.sh` (publica 20 eventos).
**Esperado:** as mensagens são repartidas entre as duas instâncias (10 em cada) e o total processado é 20 de 20, sem notificações repetidas.

## Registo de execução

| Cenário | Data | Resultado (OK/falhou) | Notas |
| --- | --- | --- | --- |
| A1 | 04/11/2026 | OK | Fluxo completo, versões 1 a 5, 5 eventos publicados |
| A2 | 04/11/2026 | OK | 3.7 e 3.8 deram 409, 3.9 deu 422, sem eventos |
| A3 | 04/11/2026 | OK | 401, 404, 403, 422 e 403 como esperado |
| A4 | 04/11/2026 | OK | 3.3 deu 422 |
| A5 | 04/11/2026 | OK | 4.1 deu 200 e 4.2 deu 409, sem evento no 4.2 |
| A6 | 05/11/2026 | OK | 9 rondas (3 execuções): sempre um 200 e um 409, version final 2; incidentes 4 e 5 com um só INCIDENT_ASSIGNED |
| A7 | 05/11/2026 | OK | Feito antes do A6: filtros por status, priority e assignedTo corretos; assignedTo=4 devolvia lista vazia |
| B1 | 19/11/2026 | OK | demo-falhas-incidentes.py: com o Serviço de Utilizadores parado, o pedido de um utilizador em cache devolveu 201 com os dados da cache (8,3 a 8,8 s de demora nas várias execuções) |
| B2 | 19/11/2026 | OK | Utilizador fora da cache devolveu 503 com a mensagem "Serviço de utilizadores indisponível" |
| B3 | 19/11/2026 | OK | Depois de arrancar o users-service, os pedidos voltaram a funcionar sem reiniciar o incidents-service |
| B4 | 19/11/2026 | OK | 201 com o RabbitMQ parado, pendingEvents > 0 e depois 0. Na primeira execução as notificações dos incidentes 16 e 17 não foram guardadas, o consumidor foi corrigido (OSError) e as notificações dos incidentes 31 e 32 foram guardadas (Figuras 25 a 28). Script: 11 verificações em 11 corretas |
| B4 (log) | 05/12/2026 | OK | Log do incidents-service com falhas de publicação a crescer (1 s, 2 s, 4 s, 8 s) e, no fim, "Ligado ao RabbitMQ" |
| B5 | 10/12/2026 | OK | Fila notifications.queue apagada: UnroutableError e pendingEvents 1; com as notificações de volta, pendingEvents 0 e INCIDENT_CREATED guardado (Figuras 28A e 28B) |
| Testes automáticos | novembro de 2026 | OK | pytest: 17 passed (14 do serviço e 3 da outbox) |
| C1 | 02/12/2026 | OK | Mesmo eventId publicado duas vezes: uma só notificação e log "Evento duplicado ignorado" (Figura 21) |
| C2 | 02/12/2026 | OK | publicar.py INVALIDO: a mensagem foi rejeitada e foi para notifications.dlq. Com a base de dados parada, 10 mensagens chegaram também à DLQ depois de duas tentativas (Figuras 22 a 24) |
| C3 | 27/11/2026 | OK | demo-escalabilidade.sh com 20 eventos: 10 em cada instância, total 20 de 20. Antes, 10 eventos (incidentes 61 a 70) repartidos entre as duas instâncias (Figura 29) |