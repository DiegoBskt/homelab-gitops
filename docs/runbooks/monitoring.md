# Monitorizacion del cluster y del PC

Paneles en Grafana (carpeta Plataforma): **Cluster hub: resumen** y **PC: hardware**.

**PC: hardware** (<https://grafana.hub.localtest.me/d/hub-pc>): resumen con temperaturas, consumo, estado y medidores, y
secciones de procesador (por nucleo e hilo), grafica, memoria y discos, refrigeracion, juego y red, y voltajes con
los errores de Windows. El JSON se edita en `apps/grafana/base/dashboards/platform/pc-hardware.json`.

## Cadena
HWiNFO (Gadget) -> `bootstrap/windows/hw-agent.ps1` (Windows, sin admin) -> OTLP/HTTPS `otlp.hub.localtest.me`
(clave en `x-api-key`) -> colector -> Mimir y Loki -> Grafana. Solo hay datos con el cluster encendido.

## Puesta en marcha
1. HWiNFO: ventana de sensores -> engranaje -> pestana "HWiNFO Gadget" -> "Enable reporting to Gadget", seleccionar
   todo (clic + Mayus clic) y marcar "Report value in Gadget". En Settings, activar "Auto Start".
2. `bootstrap/scripts/hw-agent-install.sh`
3. Webhook de Discord (canal -> Integraciones -> Webhooks): `bootstrap/scripts/discord-webhook.sh`

Quitar el agente: `powershell -File %LOCALAPPDATA%\homelab\install-hw-agent.ps1 -Uninstall`.

## Si no llegan datos
- `%LOCALAPPDATA%\homelab\hw-agent.log`.
- "HWiNFO enviando = No": HWiNFO cerrado o Gadget desactivado.
- Los nombres de las lecturas salen en el idioma de HWiNFO; si cambia, hay que ajustar paneles y alertas.

## Alertas
Hay 28: 12 del PC y 4 del cluster (`rules-homelab.yaml`) y 12 de Coder (ver [coder-alerts.md](coder-alerts.md) y
[coder-logs.md](coder-logs.md)). Se repiten cada 4 h mientras sigan activas.

Definidas en `apps/grafana/base/alerting/rules-homelab.yaml` (incluye el destino Discord y la politica:
todas las alertas de Grafana, tambien las de Coder, van alli); Grafana solo las relee al reiniciarse. No avisan con el cluster
apagado. El sensor +12 V de la placa da lecturas erroneas, por eso la alerta usa el que mide la GPU.

## Grafana lento o reiniciandose
Con 512Mi no cabian los dashboards y alertas: la memoria quedaba clavada en el limite sin llegar a OOM, releia disco
sin parar (varios nucleos ocupados) y las sondas lo reiniciaban. Ahora tiene 1536Mi. Si vuelve a pasar, comparar
`memory.current` con `memory.max` en el cgroup del pod (dentro del nodo kind) y mirar `memory.pressure`.
