# Logs de Coder

Referencia: <https://coder.com/docs/@v2.40.2/admin/monitoring>

## Qué se recoge

La recogida ya existía y no cambia: el DaemonSet `otel-agent` lee `/var/log/pods` y envía por OTLP a Loki.
No hay segundo collector y Coder no envía logs por otra vía.

| Origen | Selector en Loki |
|---|---|
| coderd y provisioner integrado | `{k8s_namespace_name="coder", k8s_container_name="coder"}` |
| Workspaces y agente (stdout del pod) | `{k8s_namespace_name="coder-workspaces"}` |
| PostgreSQL | `{k8s_namespace_name="coder", k8s_pod_name=~"coder-db-.*"}` |

Labels: `cluster`, `service_name`, `k8s_namespace_name`, `k8s_pod_name`, `k8s_container_name`, `k8s_node_name`.
Nivel: `| detected_level="error"` (hay líneas con `unknown`).

No se recogen: `/tmp/coder-agent.log` y los logs de scripts dentro del workspace (se ven en la UI de Coder),
los eventos de Kubernetes (`coder-logstream-kube` no está desplegado) ni los connection logs (Premium).
El agente no guarda checkpoints: al reiniciarse pueden perderse las líneas del hueco.

## Consultas

Dashboard `Coder / Logs` (carpeta Coder). En Explore, además:

```logql
{k8s_namespace_name="coder", k8s_container_name="coder"} | detected_level=~"error|warn"
{k8s_namespace_name="coder", k8s_container_name="coder"} |~ "provisionerd|terraform|\\.runner:"
{k8s_namespace_name="coder", k8s_container_name="coder"} |= "audit_log"
```

## Alertas

`CoderErrorRate` (más de 10 errores en 10 min durante 5 min) y `CoderDBFatal`. Notifican a Discord por la política global de Grafana (`alerting/rules-homelab.yaml`).

## Retención

168 h, la de Loki para toda la plataforma (incluye los `audit_log` de Coder). Sin cambios.

## Secretos

Los logs de coder y de workspaces contienen identificadores de usuario y pueden contener lo que un proceso
escriba en stdout: no imprimas tokens en scripts de arranque y no copies líneas reales a este repo (es público).
No hay filtrado en el collector.

## Cambios y rollback

Ficheros: `apps/grafana/base/dashboards/coder/coder-logs.json`, `apps/grafana/base/alerting/rules-coder-logs.yaml`
y este runbook. El montaje en Grafana está en `apps/grafana/base/kustomization.yaml`.

Rollback: `git revert` del commit, esperar a que Argo sincronice `grafana` y reiniciar el pod
(`kubectl -n observability rollout restart deploy/grafana`). El reinicio es necesario porque quitar el fichero
no borra reglas ya provisionadas; la base de datos de Grafana es `emptyDir`, así que se pierde lo creado a mano.
La ingesta de logs no se ve afectada.
