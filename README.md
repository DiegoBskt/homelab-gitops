# homelab-gitops

Laboratorio local de Kubernetes gestionado por GitOps: un cluster **kind** en WSL2 donde **Argo CD** aplica todo lo que
hay en `main`. Incluye observabilidad completa (cluster y hardware del PC), gestion de secretos, login con GitHub y **Coder Agents** con un modelo
de lenguaje local.

> Es un laboratorio de una sola maquina. No esta pensado para produccion ni para exponerlo a una red.
> En este repositorio no se guardan secretos.

![Arquitectura del cluster hub](docs/architecture.svg)

## Que hay dentro
| Area | Componentes |
|---|---|
| Cluster | kind (1 control-plane + 2 workers, Kubernetes 1.37), Cilium 1.20 sin kube-proxy, Hubble |
| GitOps | Argo CD 3.5 (app-of-apps), Kustomize; Helm solo como fuente de charts |
| Entrada y TLS | Envoy Gateway (Gateway API), cert-manager con CA local |
| Identidad | Dex (OIDC con GitHub) para el API server, Argo CD, Grafana, OpenBao, Hubble UI, Headlamp y Coder |
| Secretos | OpenBao + External Secrets |
| Observabilidad | OpenTelemetry Collector, Mimir, Loki, Tempo, Grafana, SeaweedFS (S3), node-exporter, kube-state-metrics; sensores del PC con HWiNFO y alertas a Discord |
| Desarrollo con agentes | Coder 2.40 + Coder Agents, PostgreSQL (CloudNativePG), Ollama en el host |
| Consola | Headlamp |

## Accesos
Todos resuelven a `127.0.0.1`:

| URL | Servicio | Entrada |
|---|---|---|
| `https://argocd.hub.localtest.me` | Argo CD | GitHub (`admin` local de emergencia en OpenBao) |
| `https://grafana.hub.localtest.me` | Grafana | GitHub (`admin` local de emergencia en OpenBao) |
| `https://headlamp.hub.localtest.me` | Headlamp | GitHub |
| `https://coder.hub.localtest.me` | Coder y Agents | GitHub |
| `https://hubble.hub.localtest.me` | Hubble UI | GitHub (lo exige Envoy Gateway; Cilium cierra el acceso directo) |
| `https://openbao.hub.localtest.me` | OpenBao | GitHub, metodo OIDC (root token de emergencia) |

`kubectl`: contexto `kind-hub` (certificado, emergencia) o `hub-github` (login con GitHub).

## Estructura
```
bootstrap/        kind, Cilium, Argo CD y scripts que se ejecutan a mano
clusters/         Applications que Argo CD despliega en cada cluster
apps/             un directorio por componente (base + overlays/hub)
coder-templates/  plantillas de workspace de Coder
docs/             arquitectura, contrato de interfaces, versiones y runbooks
scripts/          instalacion de herramientas y validacion (lo mismo que CI)
```

## Levantarlo desde cero
Requisitos: Linux o WSL2 con Docker, unos 16 GB libres y, para el modelo local, una GPU NVIDIA de 8 GB.
Este orden sale de los scripts; **no se ha probado una reconstruccion completa de principio a fin**.

1. `scripts/install-tools.sh` y `bootstrap/scripts/create-hub.sh`. Terminara por tiempo de espera: faltan los secretos.
2. `bootstrap/scripts/openbao-configure.sh`
3. `bootstrap/scripts/coder-setup.sh seed` y `bootstrap/scripts/argocd-access.sh seed`
4. Crear una OAuth App en GitHub y ejecutar `bootstrap/scripts/dex-github-secret.sh` ([runbook](docs/runbooks/github-login.md)).
5. `bootstrap/scripts/apiserver-oidc.sh` y `bootstrap/scripts/kubectl-github-login.sh`
6. `bootstrap/scripts/ollama-install.sh mimo-v2.6:9b-q4_K_M`
7. `bootstrap/scripts/coder-setup.sh configure <correo-de-github>`
8. `bootstrap/scripts/argocd-access.sh password` y `bootstrap/scripts/openbao-oidc.sh`
9. Crear una GitHub App y ejecutar `bootstrap/scripts/coder-github-secret.sh` ([runbook](docs/runbooks/coder.md)).
10. Opcional: sensores del PC y alertas a Discord ([runbook](docs/runbooks/monitoring.md)).

Para usarlo con otra cuenta hay que cambiar `DiegoBskt` en `apps/dex/base/rbac.yaml`, el repositorio en
`clusters/` y el correo noreply de la plantilla de Coder.

## Dia a dia
Desde PowerShell. **Parar** el cluster y liberar la RAM:

```powershell
wsl -d Ubuntu -- docker update --restart=no kind-registry hub-control-plane hub-worker hub-worker2
wsl -d Ubuntu -- docker stop -t 60 hub-worker hub-worker2 hub-control-plane kind-registry
wsl --shutdown
```

**Arrancarlo** de nuevo (OpenBao arranca sellado y hay que desellarlo; esperar un par de minutos tras el `start`):

```powershell
wsl -d Ubuntu -- docker start kind-registry hub-control-plane hub-worker hub-worker2
wsl -d Ubuntu -- bash /home/diego/src/homelab-gitops/bootstrap/scripts/openbao-unseal.sh
```

- WSL apaga una distro sin sesiones abiertas aunque Docker siga corriendo. Para que el cluster no se detenga solo,
  `%USERPROFILE%\.wslconfig` lleva `[general]` con `instanceIdleTimeout=-1`. No hay arranque automatico con Windows.
- kind crea los contenedores con reinicio automatico: sin el `docker update`, el cluster vuelve solo en cuanto algo
  arranca WSL. Con `restart=no` solo arranca con el `docker start` de abajo.
- Con el cluster parado no hay graficas ni alertas, tampoco las de temperatura.
- El modelo ocupa VRAM mientras esta cargado; `ollama stop mimo-agent` la libera.

## Cambios y validacion
```bash
scripts/setup-hooks.sh     # pre-commit con gitleaks
scripts/validate.sh        # kustomize, kubeconform, kube-linter, trivy, gitleaks
scripts/check-contract.sh  # nombres, puertos, olas y secretos segun docs/contract.md
```

## Seguridad
- Los secretos viven en OpenBao y llegan como `Secret` por External Secrets. El repo tiene secret scanning y push protection.
- El acceso es solo local (`127.0.0.1`).
- En Dex puede autenticarse cualquier cuenta de GitHub, pero solo `DiegoBskt` tiene permisos. Coder no admite altas libres.
- Los workspaces de Coder ejecutan comandos decididos por un modelo: corren con Pod Security `baseline` y una politica de
  red que solo les permite DNS, Coder e internet.
- **Argo CD aplica automaticamente lo que entra en `main`**: cualquier credencial con escritura en este repo equivale a
  administrar el cluster.
- Concesiones de laboratorio: OpenBao con una sola clave de unseal guardada en disco local y cuentas de emergencia.
- Hallazgos de configuracion aceptados: [docs/security-findings.md](docs/security-findings.md).
