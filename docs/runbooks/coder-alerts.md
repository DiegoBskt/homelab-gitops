# Alertas, dashboards y salud de Coder

Referencia: <https://coder.com/docs/@v2.40.2/admin/monitoring>. Dashboards y umbrales adaptados de
[coder/observability](https://github.com/coder/observability) (commit e30b3ee, CC0); el chart no se instala.

## Dashboards (carpeta Coder)
`Status`, `Control plane`, `Provisioners`, `Workspaces`, `Workspace detail`, `PostgreSQL` y `Logs`.
En `Workspace detail` los pods se llaman `ws-<id>`: elegir el pod aparte del nombre del workspace.
Los paneles de builds quedan vacios hasta que haya builds desde el ultimo arranque de coderd.

## Salud
| Comprobacion | Cubierta por |
|---|---|
| Proceso y API (`/healthz`) | sonda `httpcheck` + `CoderHealthz`, `CoderDown` |
| Base de datos | `CoderDBDown`, `CoderDBConnections`, `CoderDBFatal` |
| Provisioners (EPD01) | `CoderNoProvisioners` |
| Pubsub (EPS01/02) | `CoderPubsubDisconnected` |
| Access URL externa, DERP, websocket, workspace proxy | **manual**: `https://coder.hub.localtest.me/health` (con sesion de administrador) |

No se automatiza `/api/v2/debug/health` porque exige un token de Coder. La sonda va por el Service interno:
un fallo de Gateway o TLS no la dispara. Si todo el cluster o el PC estan apagados no hay quien avise.

## Alertas y respuesta
Todas llegan a Discord por la politica global de `alerting/rules-homelab.yaml`.

| Alerta | Severidad | Que significa | Que hacer |
|---|---|---|---|
| `CoderDown` | critical | coderd no responde al scrape de metricas. No hay ninguna replica de coderd arriba (o no llegan sus metricas). | kubectl -n coder get pods; kubectl -n coder logs deploy/coder --tail=100. Si el pod esta bien, revisar otel-gateway. |
| `CoderHealthz` | critical | La sonda /healthz de Coder falla. El Service de Coder no devuelve 2xx, o la sonda no envia datos. | Revisar pod y endpoints (kubectl -n coder get pods,endpoints) y los logs de coderd y otel-gateway. |
| `CoderRestarts` | warning | Pod <pod> se reinicia en bucle. Mas de un reinicio en 10 minutos en el namespace coder (coderd o su base de datos). | kubectl -n coder describe pod (motivo, OOMKilled) y kubectl -n coder logs --previous. |
| `CoderMemoryHigh` | warning | Pod <pod> usa mas del 80% de su limite de memoria. Riesgo de OOMKill en coderd o PostgreSQL. | Mirar Coder / Control plane o PostgreSQL; si es sostenido, subir el limite en apps/coder. |
| `CoderMemoryCritical` | critical | Pod <pod> usa mas del 90% de su limite de memoria. Riesgo de OOMKill en coderd o PostgreSQL. | Mirar Coder / Control plane o PostgreSQL; si es sostenido, subir el limite en apps/coder. |
| `CoderWorkspaceBuildFailures` | warning | Fallan builds de workspaces. Dos o mas builds fallidas en 10 minutos; suele ser la plantilla o el cluster. | Abrir el log de la build en la UI de Coder y Coder / Logs (provisioner/terraform). Revisar la plantilla y la cuota de coder-workspaces. |
| `CoderNoProvisioners` | critical | No hay provisioners: no se pueden construir workspaces. Coder registra cero provisioner daemons (health code EPD01). | Revisar CODER_PROVISIONER_DAEMONS y los logs de coderd (provisionerd). |
| `CoderPubsubDisconnected` | warning | Pubsub de Coder desconectado. coderd pierde eventos entre componentes (health code EPS01). | Comprobar PostgreSQL y los logs de coderd (nats/pubsub); si persiste, reiniciar el deployment de coder. |
| `CoderDBDown` | critical | PostgreSQL de Coder caido. El exporter de CloudNativePG no responde o no hay datos. | kubectl -n coder get cluster,pods; kubectl -n coder logs coder-db-1. No borrar el pod ni el PVC: no hay backups. |
| `CoderDBConnections` | warning | PostgreSQL de Coder por encima del 80% de max_connections. Si se agotan, coderd empezara a fallar. | Mirar Coder / PostgreSQL (conexiones por estado, transaccion mas larga) y los logs de coderd. |
| `CoderErrorRate` | warning | Mas de 10 errores de coderd en 10 min. | `Coder / Logs`, filtrar por nivel error; ver [coder-logs.md](coder-logs.md). |
| `CoderDBFatal` | critical | PostgreSQL registro FATAL o PANIC. | `Coder / Logs`, panel PostgreSQL; comprobar `kubectl -n coder get pods`. No borrar el PVC. |

## Cambios y rollback
Cambiar reglas exige recargar el provisioning (`POST /api/admin/provisioning/alerting/reload`) o reiniciar Grafana.
Rollback: `git revert`, esperar a que Argo sincronice `grafana` y `kubectl -n observability rollout restart deploy/grafana`
(quitar un fichero no borra reglas ya provisionadas).
