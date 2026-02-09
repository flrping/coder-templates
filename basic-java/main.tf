terraform {
  required_providers {
    coder = {
      source = "coder/coder"
    }
    docker = {
      source = "kreuzwerker/docker"
    }
  }
}

locals {
  username = data.coder_workspace_owner.me.name
}

variable "docker_socket" {
  default     = ""
  description = "(Optional) Docker socket URI"
  type        = string
}

provider "docker" {
  host = var.docker_socket != "" ? var.docker_socket : null
}

data "coder_provisioner" "me" {}
data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

# Coder Agent
resource "coder_agent" "main" {
  arch = data.coder_provisioner.me.arch
  os   = "linux"

  startup_script = <<-EOT
    set -eux

# Initialize home (idempotent)
if [ ! -f ~/.init_done ]; then
  cp -rT /etc/skel ~ || true
  touch ~/.init_done
fi

# Fix broken Yarn repo in Bookworm devcontainers
rm -f /etc/apt/sources.list.d/yarn.list

# System upgrade + base tooling
export DEBIAN_FRONTEND=noninteractive

apt-get update -y
apt-get upgrade -y

apt-get install -y --no-install-recommends \
  curl \
  tar \
  git \
  unzip \
  ca-certificates \
  gnupg \
  lsb-release

# Install latest Java (Temurin / Adoptium)
if ! apt-cache policy temurin-25-jdk | grep -q Candidate; then
  curl -fsSL https://packages.adoptium.net/artifactory/api/gpg/key/public \
    | gpg --dearmor -o /usr/share/keyrings/adoptium.gpg

  echo "deb [signed-by=/usr/share/keyrings/adoptium.gpg] \
https://packages.adoptium.net/artifactory/deb \
$(lsb_release -cs) main" \
    > /etc/apt/sources.list.d/adoptium.list
fi

apt-get update -y
apt-get install -y temurin-25-jdk maven nodejs npm

# Java environment
JAVA_HOME="$(dirname "$(dirname "$(readlink -f "$(which javac)")")")"
export JAVA_HOME

if ! grep -q JAVA_HOME ~/.bashrc; then
  {
    echo "export JAVA_HOME=$JAVA_HOME"
    echo 'export PATH=$JAVA_HOME/bin:$PATH'
  } >> ~/.bashrc
fi

# code-server user settings
USER_SETTINGS="$HOME/.local/share/code-server/User"
mkdir -p "$USER_SETTINGS"

cat > "$USER_SETTINGS/settings.json" <<EOF
{
  "workbench.colorTheme": "Catppuccin Macchiato",
  "editor.fontFamily": "Fira Code, Consolas, 'Courier New', monospace",
  "editor.fontLigatures": true,
  "editor.formatOnSave": true,
  "editor.codeActionsOnSave": { "source.organizeImports": true },
  "java.configuration.updateBuildConfiguration": "automatic",
  "java.referencesCodeLens.enabled": true,
  "java.home": "$JAVA_HOME"
}
EOF

# Install GitHub Copilot (safe if already installed)
EXT_DIR="$HOME/.local/share/code-server/extensions"
mkdir -p "$EXT_DIR"

if ! code-server --list-extensions | grep -q '^github.copilot$'; then
  curl -fsSL -o /tmp/copilot.vsix \
    "https://marketplace.visualstudio.com/_apis/public/gallery/publishers/GitHub/vsextensions/copilot/1.388.0/vspackage"
  code-server --install-extension /tmp/copilot.vsix || true
  rm -f /tmp/copilot.vsix
fi

# Sanity checks (non-fatal)
java -version
mvn -version
node -v
npm -v

  EOT

  env = {
    GIT_AUTHOR_NAME     = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_AUTHOR_EMAIL    = data.coder_workspace_owner.me.email
    GIT_COMMITTER_NAME  = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_COMMITTER_EMAIL = data.coder_workspace_owner.me.email
  }

    metadata {
    display_name = "CPU Usage"
    key          = "0_cpu_usage"
    script       = "coder stat cpu"
    interval     = 10
    timeout      = 1
  }

  metadata {
    display_name = "RAM Usage"
    key          = "1_ram_usage"
    script       = "coder stat mem"
    interval     = 10
    timeout      = 1
  }

  metadata {
    display_name = "Home Disk"
    key          = "3_home_disk"
    script       = "coder stat disk --path $${HOME}"
    interval     = 60
    timeout      = 1
  }

  metadata {
    display_name = "CPU Usage (Host)"
    key          = "4_cpu_usage_host"
    script       = "coder stat cpu --host"
    interval     = 10
    timeout      = 1
  }

  metadata {
    display_name = "Memory Usage (Host)"
    key          = "5_mem_usage_host"
    script       = "coder stat mem --host"
    interval     = 10
    timeout      = 1
  }

  metadata {
    display_name = "Load Average (Host)"
    key          = "6_load_host"
    # get load avg scaled by number of cores
    script   = <<EOT
      echo "`cat /proc/loadavg | awk '{ print $1 }'` `nproc`" | awk '{ printf "%0.2f", $1/$2 }'
    EOT
    interval = 60
    timeout  = 1
  }

  metadata {
    display_name = "Swap Usage (Host)"
    key          = "7_swap_host"
    script       = <<EOT
      free -b | awk '/^Swap/ { printf("%.1f/%.1f", $3/1024.0/1024.0/1024.0, $2/1024.0/1024.0/1024.0) }'
    EOT
    interval     = 10
    timeout      = 1
  }
}

# IDE Modules
module "code-server" {
  count  = data.coder_workspace.me.start_count
  source = "registry.coder.com/coder/code-server/coder"
  version = "~> 1.0"

  agent_id = coder_agent.main.id
  order    = 1

  extensions = [
    "Catppuccin.catppuccin-vsc",
    "redhat.java",
    "vscjava.vscode-java-debug",
    "vscjava.vscode-java-test",
    "vscjava.vscode-java-dependency",
    "vscjava.vscode-maven",
    "esbenp.prettier-vscode",
    "SonarSource.sonarlint-vscode"
  ]
}

module "jetbrains_gateway" {
  count  = data.coder_workspace.me.start_count
  source = "registry.coder.com/coder/jetbrains-gateway/coder"
  version = "~> 1.0"

  agent_id   = coder_agent.main.id
  agent_name = "main"
  jetbrains_ides = ["IU", "PS", "WS", "PY", "CL", "GO", "RM", "RD", "RR"]
  default        = "IU"
  folder         = "/home/coder"
  order          = 2
}

# Docker resources
resource "docker_volume" "home_volume" {
  name = "coder-${data.coder_workspace.me.id}-home"
  lifecycle { ignore_changes = all }
}

resource "docker_container" "workspace" {
  count = data.coder_workspace.me.start_count
  image = "mcr.microsoft.com/devcontainers/java"

  name      = "coder-${data.coder_workspace_owner.me.name}-${lower(data.coder_workspace.me.name)}"
  hostname  = data.coder_workspace.me.name

  entrypoint = ["sh", "-c", replace(coder_agent.main.init_script, "/localhost|127\\.0\\.0\\.1/", "host.docker.internal")]
  env        = ["CODER_AGENT_TOKEN=${coder_agent.main.token}"]

  host {
    host = "host.docker.internal"
    ip   = "host-gateway"
  }

  volumes {
    container_path = "/home/coder"
    volume_name    = docker_volume.home_volume.name
  }

  labels {
    label = "coder.workspace_name"
    value = data.coder_workspace.me.name
  }
}
