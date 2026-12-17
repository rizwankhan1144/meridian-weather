#!/usr/bin/env bash
# Installs / upgrades the monitoring stack in k3s (idempotent).
#   sudo bash infra/monitoring/install.sh
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
SECRETS=/opt/meridian/secrets/jenkins.env

if ! command -v helm >/dev/null; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
fi

# Grafana admin password lives with the other secrets (root:devops 0640)
if ! grep -q '^GRAFANA_ADMIN_PASSWORD=' "$SECRETS"; then
  echo "GRAFANA_ADMIN_PASSWORD=$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 16)" >> "$SECRETS"
fi
GRAFANA_PASS=$(grep '^GRAFANA_ADMIN_PASSWORD=' "$SECRETS" | cut -d= -f2-)

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update >/dev/null

kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -

helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  --namespace monitoring -f "$DIR/kube-prometheus-stack-values.yaml" \
  --set grafana.adminPassword="$GRAFANA_PASS" --wait --timeout 10m

helm upgrade --install blackbox prometheus-community/prometheus-blackbox-exporter \
  --namespace monitoring -f "$DIR/blackbox-values.yaml" --wait --timeout 5m

kubectl apply -f "$DIR/alert-rules.yaml"

kubectl -n monitoring create configmap meridian-dashboard \
  --from-file=meridian-dashboard.json="$DIR/meridian-dashboard.json" \
  --dry-run=client -o yaml | kubectl label --local -f - grafana_dashboard=1 -o yaml \
  | kubectl annotate --local -f - grafana_folder=Meridian -o yaml | kubectl apply -f -

kubectl -n monitoring get pods
echo "Grafana:    http://<server-ip>:30300  (admin / see GRAFANA_ADMIN_PASSWORD in $SECRETS)"
echo "Prometheus: http://<server-ip>:30900"
