#!/usr/bin/env bash

set -euo pipefail
umask 077

[[ $EUID -eq 0 ]] || {
    printf '✗ Run this installer with sudo.\n' >&2
    exit 1
}

RESULTS="$PWD/results.yaml"

[[ ! -e $RESULTS && ! -e /etc/elasticsearch/elasticsearch.yml ]] || {
    printf '✗ Existing installation or results.yaml found; nothing changed.\n' >&2
    exit 1
}

IP=$(ip -4 route get 1.1.1.1 2>/dev/null |
    awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}') || {
    printf '✗ Could not detect the primary IPv4 address.\n' >&2
    exit 1
}

[[ -n $IP ]] || {
    printf '✗ No primary IPv4 address found.\n' >&2
    exit 1
}

PUBLIC_URL="https://$IP:5601"
LOG=$(mktemp "$PWD/install-elastic.XXXXXX.log")

# Keep progress output on the terminal and send command output to the log.
exec 3>&1
exec >>"$LOG" 2>&1

GREEN='' RED='' RESET=''

if [[ -t 3 && -z ${NO_COLOR:-} ]]; then
    GREEN=$'\033[32m'
    RED=$'\033[31m'
    RESET=$'\033[0m'
fi

STEP='Initialising'

begin() {
    STEP=$1
    printf '  %s ... ' "$STEP" >&3
}

passed() {
    printf '%s✓%s\n' "$GREEN" "$RESET" >&3
}

failed() {
    local rc=$1 line=$2

    printf '%s✗%s\n\nFailed: %s (line %s).\nLog: %s\n' \
        "$RED" "$RESET" "$STEP" "$line" "$LOG" >&3

    if [[ -s ${CHECK_ERROR:-/dev/null} ]]; then
        printf '\nHTTPS check error:\n' >&3
        tail -n 1 "$CHECK_ERROR" >&3
    fi

    journalctl -u kibana.service -b -n 80 --no-pager -o cat >>"$LOG" 2>&1 || true

    if [[ -n ${PASSWORD:-} ]]; then
        printf '\nUsername: elastic\nPassword: %s\nSecrets:  %s\n' \
            "$PASSWORD" "$RESULTS" >&3
    fi

    printf '\nInstallation did not complete successfully.\n' >&3
    exit "$rc"
}

trap 'failed "$?" "$LINENO"' ERR

printf '\nElastic Stack installation\n\n' >&3

export DEBIAN_FRONTEND=noninteractive

begin 'Installing prerequisites'
apt-get update
apt-get install -y ca-certificates curl gnupg apt-transport-https openssl
passed

begin 'Adding the Elastic repository and installing packages'
curl -fsSL https://artifacts.elastic.co/GPG-KEY-elasticsearch |
    gpg --batch --dearmor -o /usr/share/keyrings/elasticsearch-keyring.gpg

chmod 644 /usr/share/keyrings/elasticsearch-keyring.gpg

printf '%s\n' \
    'deb [signed-by=/usr/share/keyrings/elasticsearch-keyring.gpg] https://artifacts.elastic.co/packages/9.x/apt stable main' \
    >/etc/apt/sources.list.d/elastic-9.x.list

chmod 644 /etc/apt/sources.list.d/elastic-9.x.list

apt-get update
apt-get install -y elasticsearch kibana
passed

begin 'Configuring and starting Elasticsearch'

# Let Elasticsearch finish its automatic security setup before changing the bind address.
systemctl daemon-reload
systemctl enable --now elasticsearch

sed -i '/^[[:space:]]*\(network.host\|http.host\|transport.host\|discovery.type\|cluster.initial_master_nodes\):/d' \
    /etc/elasticsearch/elasticsearch.yml

cat >>/etc/elasticsearch/elasticsearch.yml <<EOF
network.host: "$IP"
http.host: "$IP"
transport.host: "$IP"
discovery.type: single-node
EOF

mkdir -p /etc/systemd/system/elasticsearch.service.d

cat >/etc/systemd/system/elasticsearch.service.d/logging.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/share/elasticsearch/bin/systemd-entrypoint -p ${PID_DIR}/elasticsearch.pid
EOF

systemctl daemon-reload
systemctl restart elasticsearch
passed

begin 'Setting and verifying the elastic password'

PASSWORD=$(/usr/share/elasticsearch/bin/elasticsearch-reset-password \
    -b -a -s -u elastic --url "https://$IP:9200")

[[ -n $PASSWORD ]]

printf 'elastic_password: "%s"\n' "$PASSWORD" >"$RESULTS"
chmod 600 "$RESULTS"

# Pass the credentials through stdin rather than the curl arguments.
curl --config - --silent --show-error --fail --output /dev/null \
    --connect-timeout 5 --max-time 15 \
    --cacert /etc/elasticsearch/certs/http_ca.crt "https://$IP:9200/" \
    <<<"user = \"elastic:$PASSWORD\""

passed

begin 'Creating Kibana TLS and encryption keys'

openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 825 \
    -subj /CN=kibana -addext "subjectAltName=IP:$IP" \
    -keyout /etc/kibana/kibana-server.key \
    -out /etc/kibana/kibana-server.crt

chown root:kibana \
    /etc/kibana/kibana-server.key \
    /etc/kibana/kibana-server.crt

chmod 640 /etc/kibana/kibana-server.key
chmod 644 /etc/kibana/kibana-server.crt

SAVED=$(openssl rand -hex 32)
REPORTING=$(openssl rand -hex 32)
SECURITY=$(openssl rand -hex 32)

cat >>"$RESULTS" <<EOF
kibana_url: "$PUBLIC_URL"
saved_objects_key: "$SAVED"
reporting_key: "$REPORTING"
security_key: "$SECURITY"
kibana_private_key: |
EOF

sed 's/^/  /' /etc/kibana/kibana-server.key >>"$RESULTS"

printf 'kibana_certificate: |\n' >>"$RESULTS"
sed 's/^/  /' /etc/kibana/kibana-server.crt >>"$RESULTS"

cat >>/etc/kibana/kibana.yml <<EOF
server.host: "$IP"
server.publicBaseUrl: "$PUBLIC_URL"
server.ssl.enabled: true
server.ssl.certificate: /etc/kibana/kibana-server.crt
server.ssl.key: /etc/kibana/kibana-server.key
xpack.encryptedSavedObjects.encryptionKey: "$SAVED"
xpack.reporting.encryptionKey: "$REPORTING"
xpack.security.encryptionKey: "$SECURITY"
EOF

passed

begin 'Enrolling Kibana and setting file permissions'

TOKEN=$(/usr/share/elasticsearch/bin/elasticsearch-create-enrollment-token \
    -s kibana --url "https://$IP:9200")

[[ -n $TOKEN ]]

printf 'kibana_enrollment_token: "%s"\n' "$TOKEN" >>"$RESULTS"

KBN_PATH_CONF=/etc/kibana /usr/share/kibana/bin/kibana-setup \
    --enrollment-token "$TOKEN" --silent

# The service needs access to the CA certificate created during enrolment.
chown root:kibana /var/lib/kibana/ca_*.crt
chmod 640 /var/lib/kibana/ca_*.crt

chown root:kibana /etc/kibana/kibana.yml
chmod 640 /etc/kibana/kibana.yml

# Check that Kibana can read its configuration and certificates.
runuser -u kibana -- test -r /etc/kibana/kibana-server.key
runuser -u kibana -- test -r /etc/kibana/kibana-server.crt
runuser -u kibana -- test -r /etc/kibana/kibana.yml
runuser -u kibana -- cat /var/lib/kibana/ca_*.crt >/dev/null

printf 'enrolled_kibana_configuration: |\n' >>"$RESULTS"
sed 's/^/  /' /etc/kibana/kibana.yml >>"$RESULTS"

passed

begin 'Starting Kibana and waiting for the HTTPS login page'

systemctl enable --now kibana

CHECK_ERROR=$(mktemp "$PWD/install-elastic-check.XXXXXX.log")

# Test the login page directly; /api/status can report 503 for degraded plugins.
curl --silent --show-error --fail --location --output /dev/null \
    --retry 120 --retry-all-errors --retry-connrefused \
    --retry-delay 2 --retry-max-time 600 \
    --connect-timeout 5 --max-time 15 \
    --cacert /etc/kibana/kibana-server.crt "$PUBLIC_URL/login" \
    2>"$CHECK_ERROR"

systemctl is-active --quiet elasticsearch
systemctl is-active --quiet kibana

rm -f "$CHECK_ERROR"
CHECK_ERROR=''

passed

printf '\n%s✓ Installation complete%s\n\nKibana:   %s\nUsername: elastic\nPassword: %s\nSecrets:  %s\n\nSelf-signed certificate: a browser warning is expected.\n' \
    "$GREEN" "$RESET" "$PUBLIC_URL" "$PASSWORD" "$RESULTS" >&3
