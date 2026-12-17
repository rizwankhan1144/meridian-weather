// ---------------------------------------------------------------------------
// Meridian Weather - Jenkins CI/CD pipeline
//
//   Checkout -> Static checks -> SonarQube analysis (Quality Gate)
//            -> Build images -> Security scan (Trivy) -> Test (API + Selenium)
//            -> Push -> Deploy to Kubernetes (k3s) -> Monitor & verify (Prometheus)
//
// Runs on the Jenkins controller set up by infra/scripts/bootstrap.sh, which
// has the Docker CLI, Docker Compose and kubectl. Secrets come from Jenkins
// credentials (see jenkins/casc.yaml) and are never stored in Git.
// ---------------------------------------------------------------------------
pipeline {
  agent any

  options {
    timestamps()
    timeout(time: 45, unit: 'MINUTES')
    buildDiscarder(logRotator(numToKeepStr: '15'))
    disableConcurrentBuilds()
  }

  environment {
    REGISTRY   = "${env.REGISTRY ?: 'localhost:5000'}"
    CI_PROJECT = "meridian-ci-${env.BUILD_NUMBER}"
    CI_PORT    = '8081'
    NAMESPACE  = 'meridian'
  }

  stages {

    stage('Checkout') {
      steps {
        checkout scm
        script {
          env.GIT_SHORT = sh(script: 'git rev-parse --short HEAD', returnStdout: true).trim()
          env.TAG = "${env.BUILD_NUMBER}-${env.GIT_SHORT}"
          currentBuild.displayName = "#${env.BUILD_NUMBER} (${env.GIT_SHORT})"
        }
        sh 'git log -1 --pretty=format:"%h %an: %s"'
      }
    }

    stage('Static checks') {
      parallel {
        stage('PHP syntax') {
          steps {
            sh '''
              docker run --rm -v "$WORKSPACE/backend:/src" -w /src php:8.4-cli \
                sh -c 'find app bootstrap config database routes public -name "*.php" -print0 | xargs -0 -n1 php -l > /dev/null && echo "PHP lint OK"'
            '''
          }
        }
        stage('Kubernetes manifests') {
          steps {
            sh '''
              for f in k8s/*.yaml; do
                sed -e "s|__REGISTRY__|$REGISTRY|g" -e "s|__TAG__|$TAG|g" \
                    -e "s|__APP_URL__|$PUBLIC_URL|g" -e "s|__MAIL_MAILER__|log|g" "$f" \
                  | kubectl apply --dry-run=client -f - > /dev/null
              done
              echo "Kubernetes manifests OK"
            '''
          }
        }
        stage('Compose file') {
          steps {
            sh 'APP_KEY=x JWT_SECRET=x docker compose -f docker-compose.yml -f docker-compose.ci.yml config -q && echo "Compose OK"'
          }
        }
      }
    }

    stage('SonarQube analysis') {
      steps {
        withCredentials([string(credentialsId: 'sonar-token', variable: 'SONAR_TOKEN')]) {
          // Scans the code and waits for the Quality Gate; a failed gate stops the pipeline
          sh '''
            docker run --rm --network host -e SONAR_TOKEN -v "$WORKSPACE:/usr/src" \
              sonarsource/sonar-scanner-cli:latest \
              -Dsonar.host.url=http://localhost:9000 \
              -Dsonar.projectVersion="$TAG" \
              -Dsonar.qualitygate.wait=true -Dsonar.qualitygate.timeout=300
          '''
        }
      }
    }

    stage('Build images') {
      steps {
        sh '''
          docker build -t "$REGISTRY/meridian-backend:$TAG"  -t "$REGISTRY/meridian-backend:latest"  backend
          docker build -t "$REGISTRY/meridian-frontend:$TAG" -t "$REGISTRY/meridian-frontend:latest" frontend
          docker images | grep meridian- | head -6
        '''
      }
    }

    stage('Security scan (Trivy)') {
      steps {
        sh '''
          mkdir -p reports
          TRIVY="docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v trivy-cache:/root/.cache/ -v $WORKSPACE:/src aquasec/trivy:latest"

          for img in meridian-backend meridian-frontend; do
            echo "=== Vulnerabilities in $img:$TAG (HIGH + CRITICAL) ==="
            $TRIVY image --quiet --scanners vuln --severity HIGH,CRITICAL \
              --format table --output "/src/reports/trivy-$img.txt" "$REGISTRY/$img:$TAG"
            grep -A12 "Report Summary" "reports/trivy-$img.txt" || head -30 "reports/trivy-$img.txt"
          done

          echo "=== Misconfigurations in Dockerfiles and Kubernetes manifests ==="
          $TRIVY config --quiet --severity HIGH,CRITICAL --format table \
            --output /src/reports/trivy-config.txt /src
          grep -E "Failures:|^Tests:" reports/trivy-config.txt | head -20 || true

          echo "=== Security gate: no CRITICAL vulnerability that already has a fix ==="
          for img in meridian-backend meridian-frontend; do
            $TRIVY image --quiet --scanners vuln --severity CRITICAL --ignore-unfixed \
              --exit-code 1 "$REGISTRY/$img:$TAG"
          done
          echo "Security gate passed"
        '''
      }
      post {
        always { archiveArtifacts artifacts: 'reports/trivy-*.txt', allowEmptyArchive: true }
      }
    }

    stage('Test') {
      environment {
        COMPOSE = "docker compose -p ${CI_PROJECT} -f docker-compose.yml -f docker-compose.ci.yml"
        OPENWEATHER_API_KEY = 'mock'   // tests use deterministic mock weather data
        MAIL_MAILER = 'log'            // never send real e-mail from CI
      }
      steps {
        sh '''
          cat > ci.env <<EOF
REGISTRY=$REGISTRY
TAG=$TAG
HTTP_PORT=$CI_PORT
APP_URL=http://localhost:$CI_PORT
APP_KEY=base64:$(openssl rand -base64 32 2>/dev/null || head -c32 /dev/urandom | base64)
JWT_SECRET=$(head -c48 /dev/urandom | base64 | tr -d '\\n')
DB_PASSWORD=ci_pass
DB_ROOT_PASSWORD=ci_root
MAIL_MAILER=log
EOF
          $COMPOSE --env-file ci.env up -d mysql backend frontend

          echo "Waiting for the test stack..."
          for i in $(seq 1 60); do
            curl -fs "http://localhost:$CI_PORT/healthz" >/dev/null && \
            [ "$(curl -s -o /dev/null -w '%{http_code}' -H 'Accept: application/json' http://localhost:$CI_PORT/api/profile)" = "401" ] && break
            sleep 3
          done
        '''
        sh 'bash tests/api/smoke.sh "http://localhost:$CI_PORT"'
        sh '''
          $COMPOSE --env-file ci.env --profile test build selenium
          $COMPOSE --env-file ci.env --profile test run --name "$CI_PROJECT-selenium" selenium || STATUS=$?
          mkdir -p reports
          docker cp "$CI_PROJECT-selenium:/reports/selenium-results.xml" reports/ || true
          docker rm -f "$CI_PROJECT-selenium" >/dev/null 2>&1 || true
          exit ${STATUS:-0}
        '''
      }
      post {
        always {
          junit allowEmptyResults: true, testResults: 'reports/*.xml'
          sh '$COMPOSE --env-file ci.env logs --tail=40 backend || true'
          sh '$COMPOSE --env-file ci.env --profile test down -v --remove-orphans || true'
        }
      }
    }

    stage('Push images') {
      steps {
        sh '''
          for img in meridian-backend meridian-frontend; do
            docker push "$REGISTRY/$img:$TAG"
            docker push "$REGISTRY/$img:latest"
          done
        '''
      }
    }

    stage('Deploy to Kubernetes') {
      steps {
        withCredentials([
          string(credentialsId: 'meridian-app-key',          variable: 'APP_KEY'),
          string(credentialsId: 'meridian-jwt-secret',       variable: 'JWT_SECRET'),
          string(credentialsId: 'meridian-db-password',      variable: 'DB_PASSWORD'),
          string(credentialsId: 'meridian-db-root-password', variable: 'DB_ROOT_PASSWORD'),
          string(credentialsId: 'openweather-api-key',       variable: 'OPENWEATHER_API_KEY'),
          string(credentialsId: 'gmail-username',            variable: 'GMAIL_USERNAME'),
          string(credentialsId: 'gmail-app-password',        variable: 'GMAIL_APP_PASSWORD'),
        ]) {
          sh '''
            set +x
            kubectl apply -f k8s/00-namespace.yaml

            # "none" placeholders mean: use mock weather / write codes to the log
            OW_KEY="$OPENWEATHER_API_KEY";  [ "$OW_KEY" = "none" ] && OW_KEY=""
            if [ "$GMAIL_USERNAME" != "none" ] && [ "$GMAIL_APP_PASSWORD" != "none" ]; then
              MAILER=smtp; MAIL_USER="$GMAIL_USERNAME"; MAIL_PASS="$GMAIL_APP_PASSWORD"
            else
              MAILER=log;  MAIL_USER="";                MAIL_PASS=""
            fi

            kubectl -n "$NAMESPACE" create secret generic meridian-secrets \
              --from-literal=APP_KEY="$APP_KEY" \
              --from-literal=JWT_SECRET="$JWT_SECRET" \
              --from-literal=DB_PASSWORD="$DB_PASSWORD" \
              --from-literal=DB_ROOT_PASSWORD="$DB_ROOT_PASSWORD" \
              --from-literal=OPENWEATHER_API_KEY="$OW_KEY" \
              --from-literal=MAIL_USERNAME="$MAIL_USER" \
              --from-literal=MAIL_PASSWORD="$MAIL_PASS" \
              --from-literal=MAIL_FROM_ADDRESS="${MAIL_USER:-noreply@meridian.local}" \
              --dry-run=client -o yaml | kubectl apply -f -

            render() {
              sed -e "s|__REGISTRY__|$REGISTRY|g" -e "s|__TAG__|$TAG|g" \
                  -e "s|__APP_URL__|$PUBLIC_URL|g" -e "s|__MAIL_MAILER__|$MAILER|g" "$1"
            }

            render k8s/01-configmap.yaml | kubectl apply -f -
            render k8s/10-mysql.yaml     | kubectl apply -f -
            kubectl -n "$NAMESPACE" rollout status deploy/mysql --timeout=300s

            # One-off database migration Job for this release
            kubectl -n "$NAMESPACE" delete job migrate --ignore-not-found
            render k8s/25-migrate-job.yaml | kubectl apply -f -
            kubectl -n "$NAMESPACE" wait --for=condition=complete job/migrate --timeout=300s

            render k8s/20-backend.yaml  | kubectl apply -f -
            render k8s/30-frontend.yaml | kubectl apply -f -
            render k8s/40-monitoring.yaml | kubectl apply -f -
            # Pick up any changed secrets/config even if the image did not change
            kubectl -n "$NAMESPACE" rollout restart deploy/backend

            kubectl -n "$NAMESPACE" rollout status deploy/backend  --timeout=300s
            kubectl -n "$NAMESPACE" rollout status deploy/frontend --timeout=300s
          '''
        }
      }
      post {
        failure {
          echo 'Deployment failed - rolling back to the previous release'
          sh '''
            kubectl -n "$NAMESPACE" rollout undo deploy/backend  || true
            kubectl -n "$NAMESPACE" rollout undo deploy/frontend || true
          '''
        }
      }
    }

    stage('Monitor & verify') {
      steps {
        sh '''
          echo "=== Pods ===";      kubectl -n "$NAMESPACE" get pods -o wide
          echo "=== Services ===";  kubectl -n "$NAMESPACE" get svc,ingress
          echo "=== Autoscaler ==="; kubectl -n "$NAMESPACE" get hpa
          echo "=== Resource usage ==="; kubectl -n "$NAMESPACE" top pods || echo "(metrics warming up)"
          echo "=== Recent events ==="; kubectl -n "$NAMESPACE" get events --sort-by=.lastTimestamp | tail -10
        '''
        // Prometheus: are the blackbox probes for the app reporting UP?
        sh '''
          HOST=$(hostname -I | awk '{print $1}')
          echo "=== Prometheus probe_success (1 = up) ==="
          curl -s "http://$HOST:30900/api/v1/query?query=probe_success" \
            | grep -oE '"instance":"[^"]+"|"value":\\[[^]]+\\]' | paste - - || echo "(Prometheus not reachable)"
          echo "=== Active alerts ==="
          curl -s "http://$HOST:30900/api/v1/alerts" | grep -oE '"alertname":"[^"]+"|"state":"[^"]+"' | paste - - || true
        '''
        // Production smoke test through the Traefik ingress on port 80
        sh '''
          LIVE="http://$(hostname -I | awk '{print $1}')"
          for i in $(seq 1 20); do curl -fs "$LIVE/healthz" >/dev/null && break; sleep 3; done
          bash tests/api/smoke.sh "$LIVE"
        '''
      }
      post {
        failure {
          echo 'Live smoke test failed - rolling back'
          sh '''
            kubectl -n "$NAMESPACE" rollout undo deploy/backend  || true
            kubectl -n "$NAMESPACE" rollout undo deploy/frontend || true
          '''
        }
      }
    }
  }

  post {
    success { echo "Deployed ${env.TAG} - live at ${env.PUBLIC_URL}" }
    failure { echo "Pipeline failed for ${env.TAG}. Check the stage logs above." }
    always  {
      // Keep the 30 GB disk healthy: old images and build cache go after 24 hours
      sh 'docker image prune -af --filter "until=24h" >/dev/null 2>&1 || true'
      sh 'docker builder prune -af --filter "until=24h" >/dev/null 2>&1 || true'
      cleanWs(deleteDirs: true, notFailBuild: true)
    }
  }
}
