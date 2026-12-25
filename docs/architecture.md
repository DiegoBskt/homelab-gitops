# Arquitectura

![Arquitectura del cluster hub](architecture.svg)

- **hub** (kind: 1 control-plane + 2 workers, CNI Cilium): plataforma GitOps, observabilidad, secretos, identidad y Coder.
- **spoke-1** (mas adelante): kind pequeno registrado en Argo CD; su colector enviara telemetria al hub.
- **GitOps:** `bootstrap/` instala Argo CD una vez; la app `root` lee `clusters/hub`, que declara una `Application`
  por componente apuntando a `apps/<componente>/overlays/hub`.
- **Entrada:** Envoy Gateway publicado en el 80/443 del host; TLS con cert-manager (CA local). Coder usa listeners propios.
- **Identidad:** GitHub -> Dex (OIDC) -> API server, Argo CD, Grafana, OpenBao, Hubble UI, Headlamp y Coder.
- **Observabilidad:** el colector OpenTelemetry envia a Mimir, Loki y Tempo. El hardware del PC lo lee HWiNFO en
  Windows y un agente lo manda por OTLP con clave ([runbook](runbooks/monitoring.md)). Grafana avisa por Discord.
- **Secretos:** OpenBao -> External Secrets (provider `vault`) -> `Secret` de Kubernetes.
- **Agentes:** el bucle del agente corre en Coder y llama a Ollama (en WSL, fuera del cluster); las herramientas se ejecutan
  en workspaces aislados de `coder-workspaces`.

Detalle de interfaces en [contract.md](contract.md), reglas en [conventions.md](conventions.md) y procedimientos en
[runbooks/](runbooks/).
