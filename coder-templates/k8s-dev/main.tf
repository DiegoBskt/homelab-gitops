# Workspace de desarrollo en el cluster hub (namespace coder-workspaces).
terraform {
  required_providers {
    coder      = { source = "coder/coder" }
    kubernetes = { source = "hashicorp/kubernetes" }
  }
}

provider "kubernetes" {}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_external_auth" "github" {
  id       = "github"
  optional = true
}

locals {
  # Coder firma por defecto con el correo de la cuenta; aqui se fuerza siempre una direccion noreply.
  git_emails = { diegobskt = "23334227+DiegoBskt@users.noreply.github.com" }
  git_email  = lookup(local.git_emails, data.coder_workspace_owner.me.name, "${data.coder_workspace_owner.me.name}@users.noreply.localhost")

  namespace = "coder-workspaces"
  name      = "ws-${lower(data.coder_workspace.me.id)}"
  labels = {
    "app.kubernetes.io/name"    = "coder-workspace"
    "app.kubernetes.io/part-of" = "homelab"
    "coder.owner"               = data.coder_workspace_owner.me.name
  }
}

resource "coder_agent" "main" {
  os   = "linux"
  arch = "amd64"
  dir  = "/home/coder"

  env = {
    GIT_AUTHOR_NAME     = data.coder_workspace_owner.me.name
    GIT_COMMITTER_NAME  = data.coder_workspace_owner.me.name
    GIT_AUTHOR_EMAIL    = local.git_email
    GIT_COMMITTER_EMAIL = local.git_email
  }

  # gh para abrir PRs; el token lo pide a Coder en cada llamada (no se guarda en disco).
  startup_script = <<-EOT
    set -e
    mkdir -p ~/.local/bin ~/.local/lib
    if [ ! -x ~/.local/lib/gh/bin/gh ]; then
      v=2.96.0
      curl -fsSLo /tmp/gh.tgz "https://github.com/cli/cli/releases/download/v$v/gh_$${v}_linux_amd64.tar.gz"
      echo "83d5c2ccad5498f58bf6368acb1ab32588cf43ab3a4b1c301bf36328b1c8bd60  /tmp/gh.tgz" | sha256sum -c -
      tar -xzf /tmp/gh.tgz -C ~/.local/lib && rm /tmp/gh.tgz
      rm -rf ~/.local/lib/gh && mv ~/.local/lib/gh_$${v}_linux_amd64 ~/.local/lib/gh
    fi
    cat > ~/.local/bin/gh <<'SH'
    #!/bin/sh
    token="$(coder external-auth access-token github 2>/dev/null)" && export GH_TOKEN="$token"
    exec "$HOME/.local/lib/gh/bin/gh" "$@"
    SH
    chmod +x ~/.local/bin/gh
    git config --global credential.useHttpPath false
  EOT
}

resource "kubernetes_persistent_volume_claim_v1" "home" {
  metadata {
    name      = "${local.name}-home"
    namespace = local.namespace
    labels    = local.labels
  }
  wait_until_bound = false
  spec {
    access_modes = ["ReadWriteOnce"]
    resources {
      requests = { storage = "10Gi" }
    }
  }
  lifecycle {
    ignore_changes = all
  }
}

resource "kubernetes_pod_v1" "workspace" {
  count = data.coder_workspace.me.start_count
  metadata {
    name      = local.name
    namespace = local.namespace
    labels    = local.labels
  }
  spec {
    automount_service_account_token = false
    host_aliases {
      ip        = "10.11.250.10"
      hostnames = ["coder.hub.localtest.me"]
    }
    security_context {
      run_as_user  = 1000
      run_as_group = 1000
      fs_group     = 1000
    }
    container {
      name  = "dev"
      image = "codercom/enterprise-base@sha256:6c8a14d74f30945ba3b03beae42b22ac5449e16a560f94497cf8fb1579f2fe9a"   # tag ubuntu, fijado por digest
      # Paquete de CAs = las del sistema + la local, antes de arrancar el agente.
      command = ["sh", "-c", <<-EOT
        cat /etc/ssl/certs/ca-certificates.crt /local-ca/ca.crt > /tmp/ca-bundle.crt
        export SSL_CERT_FILE=/tmp/ca-bundle.crt CURL_CA_BUNDLE=/tmp/ca-bundle.crt GIT_SSL_CAINFO=/tmp/ca-bundle.crt
        export PATH="$HOME/.local/bin:$PATH"
        ${coder_agent.main.init_script}
      EOT
      ]
      env {
        name  = "CODER_AGENT_TOKEN"
        value = coder_agent.main.token
      }
      security_context {
        allow_privilege_escalation = false
        capabilities {
          drop = ["ALL"]
        }
      }
      resources {
        requests = { cpu = "250m", memory = "512Mi" }
        limits   = { cpu = "4", memory = "4Gi" }
      }
      volume_mount {
        name       = "home"
        mount_path = "/home/coder"
      }
      volume_mount {
        name       = "local-ca"
        mount_path = "/local-ca"
        read_only  = true
      }
    }
    volume {
      name = "home"
      persistent_volume_claim {
        claim_name = kubernetes_persistent_volume_claim_v1.home.metadata[0].name
      }
    }
    volume {
      name = "local-ca"
      secret {
        secret_name = "workspace-ca"
        items {
          key  = "ca.crt"
          path = "ca.crt"
        }
      }
    }
  }
}
