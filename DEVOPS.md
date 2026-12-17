# Meridian Weather — DevOps Deployment on AWS

This document explains how the Meridian Weather app (Laravel 11 API + React 19 frontend + MySQL)
is built, tested and deployed to AWS, and which DevOps course topic each part demonstrates.

| | |
|---|---|
| **Live app** | http://52.205.53.77 |
| **Jenkins** | http://52.205.53.77:8080 (user `admin`) |
| **SonarQube** | http://52.205.53.77:9000 (user `admin`) |
| **Grafana** | http://52.205.53.77:30300 (user `admin`) |
| **Prometheus** | http://52.205.53.77:30900 |
| **Region** | us-east-1 (N. Virginia) |
| **Server** | EC2 `m7i-flex.large` (2 vCPU, 8 GB, free-tier eligible), Ubuntu 24.04 |

---

## 1. Architecture

```
                        Internet
                           │  :80                         :8080
                           ▼                                ▼
┌──────────────────── AWS EC2  (Elastic IP 52.205.53.77) ─────────────────────┐
│  Security Group: 22 (SSH), 80 (app), 8080 (Jenkins)                         │
│                                                                             │
│  ┌──────────── k3s Kubernetes cluster (namespace: meridian) ────────────┐   │
│  │  Traefik Ingress ─► Service frontend ─► 2× Pod  nginx + React build  │   │
│  │                                           │ /api/*                   │   │
│  │                          Service backend ─► 2-4× Pod  Laravel (HPA)  │   │
│  │                                           │                          │   │
│  │                            Service mysql ─► 1× Pod  MySQL 8 ── PVC   │   │
│  │  Job: migrate      CronJob: uptime-check (every 5 min)               │   │
│  └──────────────────────────────────────────────────────────────────────┘   │
│  ┌──────────── namespace: monitoring (Helm) ────────────────────────────┐   │
│  │  Prometheus :30900   Grafana :30300   node-exporter                  │   │
│  │  kube-state-metrics  blackbox-exporter (probes the app)  alert rules │   │
│  └──────────────────────────────────────────────────────────────────────┘   │
│  SonarQube container :9000 (installed and configured by Ansible)            │
│                                                                             │
│  Docker Engine ── Jenkins container (CI/CD)  ── local registry :5000        │
│  Linux: group "devops", user "deployer", /opt/meridian (setgid 2775)        │
└─────────────────────────────────────────────────────────────────────────────┘
        CloudWatch alarms: CPU > 80 %, auto-recover on hardware failure
        S3 bucket: release artifacts       IAM role: SSM + S3 read
```

### CI/CD flow

```
git push ─► Jenkins (polls every 2 min / GitHub webhook)
   1. Checkout            tag = <build>-<commit>
   2. Static checks       PHP lint · kubectl dry-run of manifests · compose config
   3. SonarQube analysis  code quality + security hotspots; pipeline stops if the Quality Gate fails
   4. Build images        docker build backend + frontend (multi-stage)
   5. Security scan       Trivy: image vulnerabilities + Dockerfile/K8s/Terraform misconfigurations;
                          pipeline stops on any CRITICAL vulnerability that has a fix
   6. Test                docker compose test stack → 10 API smoke tests → 5 Selenium UI tests
   7. Push images         localhost:5000/meridian-{backend,frontend}:<tag>
   8. Deploy to k8s       Secret + ConfigMap → MySQL → migrate Job → rolling update
   9. Monitor & verify    pods / HPA / kubectl top / events · Prometheus probe status · live smoke test
                          (automatic `kubectl rollout undo` if deploy or smoke test fails)
```

---

## 2. Course topic → where it is used

| Course topic | Where in this project |
|---|---|
| **Cloud computing, IaaS** | The whole stack runs on an EC2 virtual machine (IaaS) in a public cloud |
| **Virtualization / hypervisors** | EC2 instances are VMs on the AWS Nitro hypervisor; contrast with containers below |
| **AWS Regions, AZs** | Deployed in `us-east-1`, default VPC subnet in one AZ |
| **EC2** | `m7i-flex.large`, Ubuntu 24.04, encrypted 30 GB gp3 disk, IMDSv2 only |
| **Security Groups** | `meridian-weather-sg`: 80 open, 8080 (Jenkins), 22 only from EC2 Instance Connect |
| **S3** | `meridian-weather-artifacts-<account>` holds release bundles (private, public access blocked) |
| **IAM** | Instance role with least privilege: SSM management + read-only on `releases/*` |
| **Auto Scaling (concept)** | Kubernetes HorizontalPodAutoscaler scales backend pods 2→4 on CPU |
| **Linux users & groups** | `infra/scripts/bootstrap.sh`: creates group `devops`, user `deployer`, adds users to `docker` |
| **Linux permissions** | `/opt/meridian` is `root:devops 2775` (setgid), secrets dir `0750`, secret file `0640`; container writes only to `storage/` |
| **Package managers** | `apt` on the host, `composer` (PHP) and `npm` (Node) inside Docker builds |
| **Monolith vs microservices** | App split into 3 independently deployable services: frontend, API, database |
| **Docker / Dockerfile** | `backend/Dockerfile`, `frontend/Dockerfile` — multi-stage builds, healthchecks |
| **Docker volumes** | `mysql_data` volume (compose), PersistentVolumeClaim `mysql-data` (k8s) |
| **Container lifecycle** | Compose test stack is created, tested and destroyed (`down -v`) on every build |
| **Kubernetes architecture** | k3s single-node cluster: control plane + worker on one node |
| **Pods, Deployments, Services** | `k8s/10-mysql.yaml`, `k8s/20-backend.yaml`, `k8s/30-frontend.yaml` |
| **Git branching** | Work lives on the `devops` branch; Jenkins builds that branch |
| **Jenkins + GitHub integration** | `jenkins/casc.yaml` defines the job (SCM polling + GitHub push trigger) |
| **CI/CD pipeline stages** | `Jenkinsfile`: build → test → deploy → monitor |
| **Testing stage** | `tests/api/smoke.sh` (9 HTTP checks) |
| **Selenium in CI/CD** | `tests/selenium/test_ui.py`: headless Chromium, full register → verify → login → search journey |
| **Deploy stage** | Rolling update with `maxUnavailable: 0` (zero downtime) + migration Job |
| **Monitoring & operation** | Liveness/readiness probes, `uptime-check` CronJob, `kubectl top`, CloudWatch CPU alarm + EC2 auto-recover, automatic rollback |
| **Configuration management (Ansible)** | `infra/ansible/site.yml`: roles `common` (packages, kernel settings, swap, auto security updates), `users`, `docker` (log rotation, image clean-up), `sonarqube` (container, admin password, project, Jenkins token) |
| **Terraform (IaC)** | `infra/terraform/` describes every AWS resource above; state stored in S3 |
| **Monitoring (Prometheus + Grafana)** | `infra/monitoring/`: kube-prometheus-stack via Helm, blackbox probes for the app, 7 custom alert rules, "Meridian Weather - Overview" Grafana dashboard |
| **Security (SonarQube + Trivy)** | SonarQube Quality Gate and Trivy image/config scans run in every Jenkins build; Trivy reports are archived as build artifacts |

---

## 3. Repository layout (DevOps files)

```
Jenkinsfile                     CI/CD pipeline
docker-compose.yml              Local / CI stack (mysql, backend, frontend)
docker-compose.ci.yml           CI overlay: test port + Selenium runner
.env.docker.example             Template for local secrets
backend/Dockerfile              PHP 8.4 + Apache image (multi-stage, Composer)
backend/docker/                 Apache vhost + entrypoint (waits for DB, migrates, caches)
frontend/Dockerfile             Node 22 build → Nginx image
frontend/nginx.conf             SPA routing + /api reverse proxy + /healthz
k8s/                            Namespace, ConfigMap, MySQL, backend+HPA, migrate Job,
                                frontend+Ingress, uptime CronJob
jenkins/                        Jenkins image (Docker CLI, kubectl), plugins, JCasC config
tests/api/smoke.sh              API smoke tests
tests/selenium/                 Selenium test suite + its Docker image
sonar-project.properties        SonarQube analysis settings
infra/ansible/                  Ansible playbook + roles (server configuration, SonarQube)
infra/monitoring/               Prometheus/Grafana Helm values, blackbox probes, alerts, dashboard
infra/terraform/                AWS infrastructure as code
infra/scripts/bootstrap.sh      Server setup: Linux, Docker, k3s, registry, Jenkins
```

---

## 4. Everyday operations

**Open a terminal on the server:** AWS console → EC2 → Instances → `meridian-weather` →
**Connect** → *EC2 Instance Connect* → **Connect**. Port 22 only accepts
connections from AWS's EC2 Instance Connect service, not from the open internet.

**Jenkins admin password:**
```bash
sudo grep JENKINS_ADMIN_PASSWORD /opt/meridian/secrets/jenkins.env
```

**Check the cluster:**
```bash
kubectl -n meridian get pods,svc,ingress,hpa
kubectl -n meridian logs deploy/backend --tail=50
kubectl -n meridian top pods
kubectl -n meridian get jobs        # uptime-check history
```

**Monitoring and security dashboards:**
```bash
sudo grep GRAFANA_ADMIN_PASSWORD /opt/meridian/secrets/jenkins.env          # Grafana (admin)
echo "$(sudo cat /opt/meridian/secrets/sonarqube_admin_password)#Aa1"       # SonarQube (admin)
cd /opt/meridian/app/infra/ansible && sudo ansible-playbook site.yml         # re-apply server config
sudo bash /opt/meridian/app/infra/monitoring/install.sh                      # re-apply monitoring
```

**Read an e-mail verification code** (while Gmail SMTP is not configured, codes go to the log):
```bash
kubectl -n meridian logs deploy/backend --tail=200 | grep -i -A3 "verification code"
# or straight from the database:
kubectl -n meridian exec deploy/mysql -- sh -c \
  'mysql -umeridian -p"$MYSQL_PASSWORD" meridian_weather -e "select email,verification_code from users"'
```

**Add the real OpenWeather key and Gmail SMTP** (until then the app serves mock weather
and writes verification codes to the log):
```bash
sudo /opt/meridian/app/infra/scripts/set-secret.sh OPENWEATHER_API_KEY  <your-key>
sudo /opt/meridian/app/infra/scripts/set-secret.sh GMAIL_USERNAME       you@gmail.com
sudo /opt/meridian/app/infra/scripts/set-secret.sh GMAIL_APP_PASSWORD   "<16-char app password>"
```
Use a Google *App Password* (Google Account → Security → 2-Step Verification → App passwords),
not your normal password. Each call reloads Jenkins and redeploys. Don't edit these
credentials in the Jenkins UI: Configuration-as-Code would overwrite them on the next restart.

**Roll back manually:**
```bash
kubectl -n meridian rollout undo deploy/backend
kubectl -n meridian rollout undo deploy/frontend
```

---

## 5. Deploying changes

Jenkins builds the `devops` branch of
https://github.com/rizwankhan1144/meridian-weather (checks every 2 minutes):
```bash
git checkout devops
# ...edit code...
git commit -am "My change"
git push origin devops        # Jenkins picks it up, tests it and deploys it
```
For instant builds, add a GitHub webhook: *Settings → Webhooks →*
`http://52.205.53.77:8080/github-webhook/` (content type `application/json`).

---

## 6. Terraform

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
terraform init            # connects to the shared state in S3
terraform plan            # -> "No changes. Your infrastructure matches the configuration."
```
All 12 AWS resources are already imported; the state file lives at
`s3://meridian-weather-artifacts-306180879040/terraform/meridian-weather.tfstate`
(`import-existing.sh` is kept for reference only).
On a brand-new account, skip the import and run `terraform apply` — it creates the same
infrastructure from scratch and the EC2 `user_data` clones the repo and runs the bootstrap.
`terraform destroy` removes everything.

---

## 7. Running locally

```bash
cp .env.docker.example .env.docker      # fill in APP_KEY / JWT_SECRET (commands are inside)
docker compose --env-file .env.docker up -d --build
open http://localhost:8080
```

---

## 8. Application fixes made during the deployment

- **Verification code leak (security):** `POST /api/register` returned the user's
  `verification_code`, so anyone could verify any e-mail without the inbox. Fixed by adding it to
  `$hidden` in `app/Models/User.php`.
- **500 instead of 401:** protected routes tried to redirect guests to a `login` route that
  doesn't exist when the request had no `Accept: application/json` header. Fixed with
  `redirectGuestsTo()` in `bootstrap/app.php`; covered by a new smoke test.
- **PHP version:** `composer.lock` pins Symfony 8 packages that need **PHP 8.4**; README updated,
  and the Docker image uses PHP 8.4.

## 9. Cost & clean-up

The EC2 type is free-tier eligible on accounts created after July 2025 (covered by free
credits). The public IPv4 address costs about $0.005/hour. To stop charges:
stop the instance in the EC2 console (data is kept), or `terraform destroy` to delete everything.
