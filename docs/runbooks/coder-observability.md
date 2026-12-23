# Observabilidad de Coder: operacion y verificacion

Coder v2.40.2 en `kind-hub`. Verificado el 2026-12-23 (00:00-00:20 CET) contra
<https://coder.com/docs/@v2.40.2/admin/monitoring>.

## Componentes

No se instalo el chart `coder/observability` (duplicaria la plataforma); se adaptaron sus dashboards y umbrales.

| Pieza | Donde | Fichero en el repo |
|---|---|---|
| Metricas de coderd (`:2112`) y PostgreSQL (`:9187`) | `coder`; jobs `coder/coder`, `coder/postgresql` | `apps/coder/base/{kustomization,database}.yaml` |
| Recogida de metricas y sonda `/healthz` | `observability/otel-gateway` | `apps/otel-collector/base/values-gateway.yaml` |
| Recogida de logs | `observability/otel-agent-agent` (DaemonSet) -> Loki | `apps/otel-collector/base/values-agent.yaml` |
| Almacen | Mimir (sin limite de retencion), Loki (168 h) | `apps/{mimir,loki}` |
| Dashboards (carpeta Coder, 7) | Grafana | `apps/grafana/base/dashboards/coder/` |
| Alertas (12) | Grafana managed -> Discord | `apps/grafana/base/alerting/rules-coder-{metrics,logs}.yaml` |
| Destino y politica de avisos | Grafana (compartido con todo el homelab) | `apps/grafana/base/alerting/rules-homelab.yaml` |

Detalle: [coder-metrics.md](coder-metrics.md), [coder-logs.md](coder-logs.md), [coder-alerts.md](coder-alerts.md)
(tabla de respuesta por alerta), [coder.md](coder.md).

## Acceso

- Grafana: `https://grafana.hub.localtest.me` (login con GitHub), carpeta **Coder**; Explore para consultas.
- Coder: `https://coder.hub.localtest.me`; salud en `/health` (JSON en `/api/v2/debug/health`), con sesion de administrador.
- Cluster (dentro de WSL): `kubectl -n coder get pods`, `kubectl -n coder logs deploy/coder`.

## Comprobacion rapida

| Que | Como | Esperado |
|---|---|---|
| Targets | Mimir: `up{namespace="coder"}` | 2 series a 1 |
| Sonda | Mimir: `httpcheck_status{http_status_class="2xx"}` | 1 |
| Logs | Loki: `{k8s_namespace_name="coder", k8s_container_name="coder"}` | lineas recientes (Coder es silencioso: pueden pasar muchos minutos) |
| Reglas | Grafana, Alerting, carpeta Coder | 12 reglas sin errores |
| Recolectores | `kubectl -n observability get pods \| grep otel-agent` | 3 pods 1/1 sin reinicios recientes |

## Probar la entrega de avisos

Sin tocar Coder: crear en Grafana (Alerting, New alert rule) una regla temporal con expresion matematica `1 > 0`,
`for` 0s y etiqueta `test=true`; esperar el aviso en Discord (~1-2 min), cambiar a `0 > 1`, esperar el "resolved"
(hasta 5 min, `group_interval`) y borrar la regla.

## Problemas

| Sintoma | Mirar |
|---|---|
| `otel-agent` reinicia (exit 137, liveness con timeout) | `kubectl -n observability describe pod <pod>`; memoria frente al limite de 512Mi. Ver "Huecos" |
| Faltan lineas en Loki | Reinicios del `otel-agent` del nodo: no guarda checkpoints y pierde el hueco. `kubectl logs` conserva el original |
| `up{namespace="coder"}` vacio | Anotaciones `prometheus.io/*` del pod y logs de `otel-gateway` |
| Paneles de builds vacios | Normal hasta que haya una build desde el ultimo arranque de coderd |
| Paneles de sesiones y trafico de agentes vacios | Sin series en la verificacion; comprobar con un workspace en uso |
| Cambie una regla y no se aplica | Recargar provisioning de alerting o `rollout restart deploy/grafana` |
| No llega nada con el PC apagado | Esperado: no hay vigilancia externa |

## Rollback

Flujo normal: rama, `git revert`, PR, CI verde, merge ff-only, esperar Synced/Healthy. **No probado en el cluster**; los cuatro
`revert` de la tabla si se aplican sin conflicto en una copia local.

| Orden | Commit | Quita | Efecto |
|---|---|---|---|
| 1 | `bbfa0d7` | dashboards y reglas de metricas | `rollout restart deploy/grafana` despues |
| 2 | `3485fc1` | dashboard y reglas de logs | `rollout restart deploy/grafana` despues |
| 3 | `55d0982` | sonda `/healthz` | reinicia `otel-gateway` |
| 4 | `efc57e4` | metricas de Coder y PostgreSQL | **reinicia Coder**; comprobar que `coder-db-1` pierde las anotaciones |

No revertir el cableado de Grafana (`c040ab6`): el montaje de alertas es ahora compartido con las del homelab
(`44443a9`). Revertir solo 3 o 4 sin quitar antes las reglas dispara `CoderHealthz`/`CoderDown`/`CoderDBDown`.
Los datos ya guardados en Mimir y Loki se quedan.

## Lista de requisitos

Estados: **hecho**, **omitido** (con motivo), **fallo**.

| Requisito de la documentacion | Estado | Evidencia o motivo |
|---|---|---|
| Logs de coderd | hecho | 1251 lineas en 24 h en Loki |
| Logs de provisionerd (integrado) | hecho | consulta con 747 lineas en 24 h |
| Auditoria, errores y SSO en logs de coderd | hecho | 61 lineas `audit_log` en 24 h; no se probo SSO aparte |
| Logs de workspace/agente (stdout del pod) | hecho | 3893 lineas en 24 h |
| `/tmp/coder-agent.log` y logs de scripts | omitido | viven dentro del workspace; visibles en la UI |
| Formato y filtro de logs | omitido | formato por defecto suficiente para las consultas |
| Eventos de Kubernetes (`coder-logstream-kube`) | omitido | componente nuevo con RBAC propio, no aprobado |
| Recogida de logs sin perdidas | hecho, en observacion | limite de `otel-agent` subido a 512Mi (#40); ~75 min despues, 0 reinicios. Las lineas perdidas antes no se recuperan y sigue sin haber checkpoints |
| Activar metricas Prometheus | hecho | 793 series de `coder/coder` |
| Scrape de coderd | hecho | por anotaciones; no hace falta Service ni ServiceMonitor |
| Metricas de agentes (`COLLECT_AGENT_STATS`) | hecho | 43 series `coderd_agentstats_*` |
| Metricas de ultimo uso de workspace | omitido | desactivadas por defecto; ningun panel las usa |
| Metricas de provisioners externos, proxies, prebuilds, AI Gateway standalone, Agent Relay | omitido | no desplegados |
| Metricas de base de datos | hecho | exporter de CNPG, 497 series |
| Chart `coder/observability` | omitido | duplicaria Prometheus, Grafana, Loki y exporters |
| Dashboards | hecho | 7; consultas contra la API de Grafana sin errores, con paneles vacios (ver Huecos); no revisados visualmente |
| Reglas de alerta | hecho | 12 con `health=ok` |
| Entrega de avisos | hecho | regla de prueba: firing 00:09:59 y resolved 00:14:56 sin error de Discord; falta que Diego confirme que los vio |
| Pagina `/health` y `/api/v2/debug/health` | omitido | exige sesion de administrador; no se uso la cuenta de emergencia sin permiso (sin sesion responde 401) |
| Salud: Access URL | omitido | sin alerta automatica; comprobado a mano `/healthz` 200 por el Gateway (TLS no validado) |
| Salud: base de datos | hecho | `CoderDBDown`, `CoderDBConnections`, `CoderDBFatal`; la latencia (EDB02) no tiene alerta |
| Salud: DERP y STUN | omitido | manual en `/health`; solo se comprobo `/derp/latency-check` 200 |
| Salud: websocket | omitido | manual en `/health`; no verificado |
| Salud: workspace proxy | omitido | no hay proxies |
| Salud: provisioners | hecho | EPD01 con `CoderNoProvisioners` (3 daemons); EPD02/03 solo en `/health` |
| Salud: pubsub | hecho | `CoderPubsubDisconnected` |
| Connection logs | omitido | licencia Premium (edicion Community) |

## Comparacion con el inventario inicial

- Sin recursos duplicados: no hay Prometheus, Alertmanager, segundo Grafana/Loki ni exporters nuevos; sin PVC nuevos en
  `observability`; sin CRDs de ServiceMonitor; ningun `instance` se scrapea dos veces.
- Monitorizacion previa: 50 de 50 targets `up` al cierre, todas las apps Synced/Healthy, reglas de cluster y PC
  evaluando. Los `otel-agent` fallaron al cierre y se corrigieron despues (ver abajo).

## Huecos

1. **`otel-agent`: causa sin confirmar.** Con 256Mi, los de `hub-worker` y `hub-control-plane` llegaban a 251-255 MiB y la
   liveness los reiniciaba. El 2026-12-23 00:35 CET se subio el limite a 512Mi (#40). Unos 75 min despues: 0 reinicios,
   ningun `Dropping data` y maximo de 114 MiB. Ese maximo cabe en el limite antiguo, asi que no demuestra que la memoria
   fuera la causa (pudo ser un atasco que el reinicio despejo). Vigilar si vuelve a subir. Sin checkpoints, un reinicio
   sigue perdiendo lineas.
2. `/health` sin revisar (Access URL, websocket, DERP, STUN).
3. Ninguna alerta propia de Coder se ha forzado con un fallo real; se probo la ruta con una regla artificial.
4. Paneles vacios: builds (ninguna desde que hay metricas), sesiones y trafico de agentes, series sin eventos.
5. Sin vigilancia externa: con el cluster o el PC apagados no avisa nada. La sonda no pasa por Gateway ni TLS.
6. PostgreSQL de Coder sin backups.
7. Mimir sin limite de retencion.
8. Rollback no probado.
