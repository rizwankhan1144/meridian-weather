#!/usr/bin/env bash
# Update one Jenkins/app secret and redeploy.
#   sudo /opt/meridian/app/infra/scripts/set-secret.sh OPENWEATHER_API_KEY abc123
#   sudo /opt/meridian/app/infra/scripts/set-secret.sh GMAIL_USERNAME you@gmail.com
#   sudo /opt/meridian/app/infra/scripts/set-secret.sh GMAIL_APP_PASSWORD "abcd efgh ijkl mnop"
# Values live in /opt/meridian/secrets/jenkins.env (root:devops 0640) and are
# loaded into Jenkins credentials by Configuration-as-Code.
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: $0 KEY VALUE"; exit 1; }
KEY=$1; VAL=$2
case "$KEY" in
  OPENWEATHER_API_KEY|GMAIL_USERNAME|GMAIL_APP_PASSWORD|JENKINS_ADMIN_PASSWORD) ;;
  *) echo "Refusing to change $KEY (allowed: OPENWEATHER_API_KEY GMAIL_USERNAME GMAIL_APP_PASSWORD JENKINS_ADMIN_PASSWORD)"; exit 1 ;;
esac
S=/opt/meridian/secrets
OLDPASS=$(grep ^JENKINS_ADMIN_PASSWORD= $S/jenkins.env | cut -d= -f2-)
tmp=$(mktemp); grep -v "^$KEY=" $S/jenkins.env > "$tmp"; printf '%s=%s\n' "$KEY" "$VAL" >> "$tmp"
install -o root -g devops -m 0640 "$tmp" $S/jenkins.env; rm -f "$tmp"
chmod 0600 $S/casc/"$KEY" 2>/dev/null || true
printf '%s' "$VAL" > $S/casc/"$KEY"; chown 1000:1000 $S/casc/"$KEY"; chmod 0400 $S/casc/"$KEY"

J=$(mktemp)
crumb() { curl -s -c "$J" -b "$J" -u "admin:$1" http://localhost:8080/crumbIssuer/api/json | jq -r '.crumbRequestField + ":" + .crumb'; }
C=$(crumb "$OLDPASS")
curl -sf -c "$J" -b "$J" -u "admin:$OLDPASS" -H "$C" -X POST http://localhost:8080/configuration-as-code/reload -o /dev/null && echo "Jenkins configuration reloaded"
NEWPASS=$(grep ^JENKINS_ADMIN_PASSWORD= $S/jenkins.env | cut -d= -f2-)
sleep 3; rm -f "$J"; J=$(mktemp); C=$(crumb "$NEWPASS")
curl -sf -c "$J" -b "$J" -u "admin:$NEWPASS" -H "$C" -X POST http://localhost:8080/job/meridian-weather/build -o /dev/null && echo "Redeploy started - watch it at Jenkins"
rm -f "$J"
