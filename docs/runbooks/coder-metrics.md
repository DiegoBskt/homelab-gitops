# Metricas de Coder

## Que se recoge
| job (Mimir) | Origen | Puerto |
|---|---|---|
| `coder/coder` | coderd y provisioners integrados, stats de agentes | 2112 |
| `coder/postgresql` | exporter de CloudNativePG | 9187 |

Los recoge el job `kubernetes-pods` de `otel-gateway` por las anotaciones `prometheus.io/*`: no hay
ServiceMonitor, Service ni exporters nuevos. El 2112 no se publica en ningun Service ni HTTPRoute.

## Comprobacion (Grafana, Explore, datasource Mimir)
- `up{namespace="coder"}`: exactamente dos series a 1.
- `go_goroutines{job="coder/coder"}`, `coderd_provisionerd_num_daemons`, `cnpg_collector_up`: con datos.

## Impacto
El merge reinicia Coder (RollingUpdate): terminales y agentes se reconectan. Hacerlo sin builds en curso.
La base de datos no deberia reiniciarse: comparar `startTime` y `restartCount` de `coder-db-1`.

## Rollback
1. `git revert` del commit y merge a `main` (Argo sincroniza solo; reinicia Coder otra vez).
2. Comprobar que `coder-db-1` pierde las anotaciones; si no:
   `kubectl annotate pod -n coder coder-db-1 prometheus.io/scrape-`
3. Las muestras ya guardadas se quedan en Mimir.
