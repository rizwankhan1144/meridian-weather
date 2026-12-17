#!/bin/bash
# Collect real command output from the server for the report (each file = one "terminal").
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
OUT=/opt/meridian/report/txt
rm -rf "$OUT" && mkdir -p "$OUT"
P='ubuntu@ip-172-31-24-170'
cd /opt/meridian/app

run() { # file  dir-label  command...
  local f=$1 dir=$2; shift 2
  { echo "$P:$dir\$ $*"; sudo -u ubuntu -H env KUBECONFIG=/etc/rancher/k3s/k3s.yaml bash -lc "cd /opt/meridian/app; $*" 2>&1; } >> "$OUT/$f.txt"
}
runroot() {
  local f=$1 dir=$2; shift 2
  { echo "$P:$dir\$ sudo $*"; bash -lc "cd /opt/meridian/app; $*" 2>&1; } >> "$OUT/$f.txt"
}
end() { echo "$P:${2:-~}\$ " >> "$OUT/$1.txt"; }

run os "~" "lsb_release -d; uname -r"
run os "~" "nproc; free -h"
run os "~" "df -h /"
end os

run users "~" "id deployer; id ubuntu"
run users "~" "getent group devops docker"
run users "~" "ls -ld /opt/meridian /opt/meridian/secrets /opt/meridian/app"
runroot users "~" "ls -l /opt/meridian/secrets"
end users

run git "~/app" "git branch -a"
run git "~/app" "git log --oneline --graph -18"
run git "~/app" "git remote -v"
end git "~/app"

run docker_images "~" "docker images --format 'table {{.Repository}}\t{{.Tag}}\t{{.Size}}\t{{.CreatedSince}}' | grep -E 'REPOSITORY|meridian|sonarqube|registry|trivy|scanner' | head -16"
end docker_images
run docker_ps "~" "docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'"
run docker_ps "~" "curl -s http://localhost:5000/v2/_catalog; echo; curl -s http://localhost:5000/v2/meridian-backend/tags/list | head -c 300; echo"
end docker_ps
run docker_volumes "~" "docker volume ls"
end docker_volumes

run k8s_nodes "~" "kubectl get nodes -o wide"
run k8s_nodes "~" "kubectl get namespaces"
end k8s_nodes
run k8s_all "~" "kubectl -n meridian get deploy,rs,pods,svc -o wide | cut -c1-150"
end k8s_all
run k8s_more "~" "kubectl -n meridian get pvc,ingress,hpa,cronjob,jobs,configmap,secret"
end k8s_more
run k8s_top "~" "kubectl -n meridian top pods"
run k8s_top "~" "kubectl top node"
end k8s_top
run k8s_rollout "~" "kubectl -n meridian rollout history deploy/backend | tail -6"
run k8s_rollout "~" "kubectl -n meridian rollout status deploy/backend"
run k8s_rollout "~" "kubectl -n meridian describe hpa backend | grep -E 'Name:|Reference|Metrics|resource cpu|Min replicas|Max replicas|Deployment pods'"
end k8s_rollout
run k8s_uptime "~" "kubectl -n meridian logs \$(kubectl -n meridian get pods -l job-name --sort-by=.metadata.creationTimestamp -o name | grep uptime | tail -1)"
end k8s_uptime

run monitoring "~" "helm list -A"
run monitoring "~" "kubectl -n monitoring get pods"
run monitoring "~" "kubectl -n monitoring get svc | grep -E 'NAME|NodePort'"
run monitoring "~" "kubectl -n monitoring get prometheusrules,servicemonitors | cut -c1-110"
end monitoring

{ echo "$P:~/app/infra/ansible\$ ansible --version | head -1"; ansible --version | head -1
  echo "$P:~/app/infra/ansible\$ ansible-playbook site.yml"; cd /opt/meridian/app/infra/ansible && ansible-playbook site.yml 2>&1 | grep -v '^$'; echo "$P:~/app/infra/ansible\$ "; } > "$OUT/ansible_run.txt"
cd /opt/meridian/app
{ echo "$P:~/app/infra/ansible\$ ansible-playbook site.yml --check --diff"; cd /opt/meridian/app/infra/ansible && ansible-playbook site.yml --check 2>&1 | grep -E 'PLAY|RECAP|localhost|ok:|changed:' | tail -12; } > "$OUT/ansible_check.txt"
cd /opt/meridian/app
run ansible_tree "~/app" "tree infra/ansible"
end ansible_tree "~/app"

run sonar "~" "docker ps --filter name=sonarqube --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'"
run sonar "~" "curl -s http://localhost:9000/api/system/status; echo"
end sonar

run smoke "~/app" "bash tests/api/smoke.sh http://52.205.53.77"
end smoke "~/app"

run curl_api "~" "curl -s -X POST http://52.205.53.77/api/login -H 'Accept: application/json' -H 'Content-Type: application/json' -d '{\"email\":\"nobody@gmail.com\",\"password\":\"Wrong#Pass1\"}'; echo"
run curl_api "~" "curl -s -X POST http://52.205.53.77/api/register -H 'Accept: application/json' -H 'Content-Type: application/json' -d '{\"email\":\"bad\"}'; echo"
run curl_api "~" "curl -s http://52.205.53.77/api/weather?city=Lahore -H 'Accept: application/json'; echo"
run curl_api "~" "curl -s -o /dev/null -w 'frontend /healthz -> HTTP %{http_code}\n' http://52.205.53.77/healthz"
end curl_api

# Jenkins: console of the last successful build + Trivy reports
JP=$(cat /opt/meridian/secrets/casc/JENKINS_ADMIN_PASSWORD)
B=$(curl -s -u admin:$JP http://localhost:8080/job/meridian-weather/lastSuccessfulBuild/buildNumber)
curl -s -u admin:$JP "http://localhost:8080/job/meridian-weather/$B/consoleText" > "$OUT/jenkins_console_full.txt"
for r in trivy-meridian-backend trivy-meridian-frontend trivy-config; do
  curl -s -u admin:$JP "http://localhost:8080/job/meridian-weather/$B/artifact/reports/$r.txt" > "$OUT/$r.txt"
done
curl -s -u admin:$JP "http://localhost:8080/job/meridian-weather/api/json?tree=builds%5Bnumber,result,duration,timestamp%5D" > "$OUT/jenkins_builds.json"
echo "$B" > "$OUT/jenkins_build_number.txt"
ls -la "$OUT"
