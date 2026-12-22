# Monitorizacion del cluster y del PC

Paneles en Grafana (carpeta Plataforma): **Cluster hub: resumen** y **PC: hardware**.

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
Definidas en `apps/grafana/base/alerting/rules-homelab.yaml` (incluye el destino Discord y la politica:
todas las alertas de Grafana, tambien las de Coder, van alli); Grafana solo las relee al reiniciarse. No avisan con el cluster
apagado. El sensor +12 V de la placa da lecturas erroneas, por eso la alerta usa el que mide la GPU.
