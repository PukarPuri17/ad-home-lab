#!/usr/bin/env bash
# Installs the osTicket help desk on ubuntu01 (after 06-docker-host.sh). No sudo needed. Safe to run again.
# Passwords are generated on this VM and stay in ~/helpdesk/.env (readable only by you).
set -euo pipefail
umask 077
SRC="$(cd "$(dirname "$0")/../helpdesk" && pwd)"
DIR="$HOME/helpdesk"
HOST="helpdesk.pukarlab.local"

mkdir -p "$DIR/certs"
cp "$SRC"/{Dockerfile,compose.yaml,apache.conf,automation.php,setup.php} "$DIR/"
chmod 644 "$DIR"/{Dockerfile,compose.yaml,apache.conf,automation.php,setup.php}
cd "$DIR"

if [[ ! -f .env ]]; then
    rand() { openssl rand -hex 16; }
    printf 'DB_PASSWORD=%s\nADMIN_PASSWORD=%s\nADMIN_EMAIL=%s\n' "$(rand)" "Lab-$(rand)" "admin@pukarlab.local" > .env
fi
if [[ ! -f certs/helpdesk.crt ]]; then
    openssl req -x509 -newkey rsa:2048 -nodes -days 825 -subj "/CN=$HOST" -addext "subjectAltName=DNS:$HOST" \
        -addext "basicConstraints=critical,CA:FALSE" -addext "extendedKeyUsage=serverAuth" \
        -keyout certs/helpdesk.key -out certs/helpdesk.crt 2>/dev/null
    chmod 644 certs/helpdesk.crt
fi

docker compose up -d --build
docker compose exec -T app php /opt/helpdesk/setup.php | tee >(sed -n 's/^worker-key: //p' > worker-key.new) | sed 's/^worker-key: .*/worker key saved to worker-key/'
sleep 1
if [[ -s worker-key.new ]]; then mv worker-key.new worker-key; else rm -f worker-key.new; fi
docker compose exec -T app curl -fsS --cacert /certs/helpdesk.crt --resolve "$HOST:443:127.0.0.1" "https://$HOST/" | grep -o "<title>.*</title>"
