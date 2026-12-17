#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Meridian Weather - EC2 bootstrap (Ubuntu 24.04)
# Called from EC2 user_data. Idempotent: safe to re-run.
#   1. Linux users, groups, permissions     5. Ansible (config + SonarQube)
#   2. Docker Engine + Compose              6. Prometheus + Grafana (Helm)
#   3. k3s Kubernetes                       7. Jenkins (Docker container, JCasC)
#   4. Local Docker registry                8. First pipeline run
# Usage: bootstrap.sh <repo_url> <branch> <public_url>
# ---------------------------------------------------------------------------
set -euo pipefail
# This script updates its own Git checkout, so run from a private copy
if [ -z "${MERIDIAN_BOOTSTRAP_COPY:-}" ]; then
  cp "$0" /tmp/meridian-bootstrap.sh
  MERIDIAN_BOOTSTRAP_COPY=1 exec bash /tmp/meridian-bootstrap.sh "$@"
fi
exec > >(tee -a /var/log/meridian-bootstrap.log) 2>&1

REPO_URL="${1:-https://github.com/rizwankhan1144/meridian-weather.git}"
BRANCH="${2:-devops}"
PUBLIC_URL="${3:-http://$(curl -s http://checkip.amazonaws.com)}"
BASE=/opt/meridian
APP_DIR=$BASE/app
SECRETS=$BASE/secrets
export DEBIAN_FRONTEND=noninteractive
log() { echo -e "\n=== [$(date -u +%T)] $* ==="; }

# ---------------------------------------------------------------- 1. Linux
log "Linux packages, users, groups and permissions"
apt-get update -y
apt-get install -y ca-certificates curl git jq openssl unzip htop
getent group devops >/dev/null || groupadd devops
id deployer >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Deployment user" -G devops deployer
usermod -aG devops ubuntu
mkdir -p "$BASE" "$SECRETS"
chown root:devops "$BASE" && chmod 2775 "$BASE"          # setgid: new files inherit the devops group
chown root:devops "$SECRETS" && chmod 0750 "$SECRETS"     # secrets: root rw, devops read, others nothing

# 2 GB swap as a safety net for Docker builds
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# ---------------------------------------------------------------- 2. Docker
if ! command -v docker >/dev/null; then
  log "Installing Docker Engine"
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo $VERSION_CODENAME) stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
systemctl enable --now docker
usermod -aG docker ubuntu
usermod -aG docker deployer

# ---------------------------------------------------------------- 3. Source code
log "Fetching $REPO_URL ($BRANCH)"
if [ -d "$APP_DIR/.git" ]; then
  git -C "$APP_DIR" remote set-url origin "$REPO_URL"
  git -C "$APP_DIR" fetch origin "$BRANCH" && git -C "$APP_DIR" checkout -f -B "$BRANCH" "origin/$BRANCH"
else
  git clone --branch "$BRANCH" "$REPO_URL" "$APP_DIR"
fi
chgrp -R devops "$APP_DIR"

# ---------------------------------------------------------------- 4. Registry
log "Local Docker registry on 127.0.0.1:5000"
docker inspect registry >/dev/null 2>&1 || \
  docker run -d --name registry --restart=always -p 127.0.0.1:5000:5000 \
    -v registry-data:/var/lib/registry registry:2

# ---------------------------------------------------------------- 5. k3s
if ! command -v k3s >/dev/null; then
  log "Installing k3s (lightweight Kubernetes)"
  mkdir -p /etc/rancher/k3s
  cat > /etc/rancher/k3s/registries.yaml <<'YAML'
mirrors:
  "localhost:5000":
    endpoint:
      - "http://localhost:5000"
YAML
  curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server --write-kubeconfig-mode 0640" sh -
fi
chgrp devops /etc/rancher/k3s/k3s.yaml
for u in ubuntu deployer; do
  h=$(getent passwd $u | cut -d: -f6); mkdir -p $h/.kube
  cp /etc/rancher/k3s/k3s.yaml $h/.kube/config && chown -R $u:$u $h/.kube && chmod 600 $h/.kube/config
done
until k3s kubectl get nodes 2>/dev/null | grep -q " Ready"; do sleep 5; done
k3s kubectl get nodes -o wide

# ---------------------------------------------------------------- 6. Secrets
if [ ! -f "$SECRETS/jenkins.env" ]; then
  log "Generating application secrets"
  umask 027
  cat > "$SECRETS/jenkins.env" <<ENV
JENKINS_ADMIN_PASSWORD=$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 16)
APP_KEY=base64:$(openssl rand -base64 32)
JWT_SECRET=$(openssl rand -base64 48 | tr -d '\n')
DB_PASSWORD=$(openssl rand -hex 16)
DB_ROOT_PASSWORD=$(openssl rand -hex 16)
OPENWEATHER_API_KEY=none
GMAIL_USERNAME=none
GMAIL_APP_PASSWORD=none
ENV
  chgrp devops "$SECRETS/jenkins.env"
fi
# These are refreshed on every run
sed -i '/^PUBLIC_URL=/d;/^JENKINS_URL=/d;/^REPO_URL=/d;/^REPO_BRANCH=/d' "$SECRETS/jenkins.env"
cat >> "$SECRETS/jenkins.env" <<ENV
PUBLIC_URL=$PUBLIC_URL
JENKINS_URL=$PUBLIC_URL:8080/
REPO_URL=$REPO_URL
REPO_BRANCH=$BRANCH
ENV

# ---------------------------------------------------------------- 7. Ansible
log "Ansible: server configuration + SonarQube"
apt-get install -y ansible python3-docker
(cd "$APP_DIR/infra/ansible" && ansible-playbook site.yml)

# ---------------------------------------------------------------- 8. Monitoring
log "Prometheus + Grafana (Helm)"
bash "$APP_DIR/infra/monitoring/install.sh"

# ---------------------------------------------------------------- 9. Jenkins
log "Building and starting Jenkins"
mkdir -p /var/jenkins_home/.kube
cp /etc/rancher/k3s/k3s.yaml /var/jenkins_home/.kube/config
chown -R 1000:1000 /var/jenkins_home && chmod 600 /var/jenkins_home/.kube/config
docker build -t meridian-jenkins:latest "$APP_DIR/jenkins"
docker rm -f jenkins >/dev/null 2>&1 || true
# Same path inside and outside the container so "docker run -v $WORKSPACE:..." works
# Secrets reach Jenkins as files in /run/secrets (read by JCasC), not as
# environment variables, so pipeline steps cannot see them by accident.
CASC=$SECRETS/casc
rm -rf "$CASC" && mkdir -p "$CASC"
while IFS= read -r line; do
  k=${line%%=*}; v=${line#*=}
  case "$k" in ""|PUBLIC_URL|JENKINS_URL|REPO_URL|REPO_BRANCH) continue ;; esac
  printf '%s' "$v" > "$CASC/$k"
done < "$SECRETS/jenkins.env"
chown -R 1000:1000 "$CASC" && chmod 0700 "$CASC" && chmod 0400 "$CASC"/*
envval() { grep "^$1=" "$SECRETS/jenkins.env" | cut -d= -f2-; }

# /opt/meridian/git holds an optional server-side Git repo (push target if
# GitHub is not used); ALLOW_LOCAL_CHECKOUT lets Jenkins build from it.
mkdir -p $BASE/git
docker run -d --name jenkins --restart=always --network host \
  --group-add "$(getent group docker | cut -d: -f3)" \
  -e PUBLIC_URL="$(envval PUBLIC_URL)" -e JENKINS_URL="$(envval JENKINS_URL)" \
  -e REPO_URL="$(envval REPO_URL)" -e REPO_BRANCH="$(envval REPO_BRANCH)" \
  -e JAVA_OPTS="-Djenkins.install.runSetupWizard=false -Xmx1g -Dhudson.plugins.git.GitSCM.ALLOW_LOCAL_CHECKOUT=true" \
  -v /var/jenkins_home:/var/jenkins_home \
  -v $BASE/git:$BASE/git:ro \
  -v "$CASC":/run/secrets:ro \
  -v /var/run/docker.sock:/var/run/docker.sock \
  meridian-jenkins:latest

log "Waiting for Jenkins to come up"
for i in $(seq 1 60); do
  curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/login | grep -q 200 && break; sleep 5
done

# ---------------------------------------------------------------- 10. First build
log "Triggering the first pipeline run"
PASS=$(grep ^JENKINS_ADMIN_PASSWORD= "$SECRETS/jenkins.env" | cut -d= -f2-)
JAR=$(mktemp)
for i in $(seq 1 30); do
  CRUMB=$(curl -s -c "$JAR" -u "admin:$PASS" 'http://localhost:8080/crumbIssuer/api/json' | jq -r '.crumbRequestField + ":" + .crumb') || true
  if [ -n "$CRUMB" ] && curl -sf -b "$JAR" -u "admin:$PASS" -H "$CRUMB" -X POST \
       http://localhost:8080/job/meridian-weather/build -o /dev/null; then
    echo "Pipeline triggered"; break
  fi
  sleep 10
done
rm -f "$JAR"

log "Bootstrap complete. App: $PUBLIC_URL  Jenkins: $PUBLIC_URL:8080  SonarQube: $PUBLIC_URL:9000  Grafana: $PUBLIC_URL:30300  Prometheus: $PUBLIC_URL:30900"
touch $BASE/.bootstrap-done
