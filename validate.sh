#!/bin/bash
# ==============================================================================
# validate.sh - prove the SQL Server lab works and is locked down
#
# Database checks run on the Adminer VM over SSH, because nothing outside the
# VPC can reach the instance. They read the password from a root-only file
# there, so it never crosses the network or appears in this output.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
CLOUDSDK_CORE_PROJECT=$(jq -r .project_id credentials.json)
export CLOUDSDK_CORE_PROJECT

# ==============================================================================
# CONFIGURATION
# ==============================================================================

DB_ID="sqlserver-instance"
DB_HOST="sqlserver.internal.sqlserver-zone.local"
DB_VERSION="SQLSERVER_2025_STANDARD"
SECRET_NAME="sqlserver-credentials"
VM="adminer-vm"
ZONE="us-central1-a"
IAP_RANGE="35.235.240.0/20"
# Row counts of the standard Pagila sample data.
EXPECT_PAGILA="1000 200 16044"

ADMINER_IP=$(gcloud compute instances describe "${VM}" --zone "${ZONE}" \
  --format='value(networkInterfaces[0].accessConfigs[0].natIP)')
ADMINER_URL="http://${ADMINER_IP}/adminer/"

# ==============================================================================
# HELPERS
# ==============================================================================

total=0
failed=0

# result NAME DETAIL yes|no
result() {
  local status=PASS
  total=$((total + 1))
  if [ "$3" != "yes" ]; then
    status=FAIL
    failed=$((failed + 1))
  fi
  printf "%-3s %-18s %-52s %s\n" "${total}" "$1" "${2:0:52}" "${status}"
}

# same A B: "yes" if equal and not empty, so a missing answer never passes.
same() { if [ -n "$1" ] && [ "$1" = "$2" ]; then echo yes; else echo no; fi; }

# on_vm: run the script on stdin as root on the Adminer VM. It is read whole
# before it starts, so no command in it can swallow the lines that follow.
on_vm() {
  gcloud compute ssh "${VM}" --zone "${ZONE}" --tunnel-through-iap --quiet \
    --strict-host-key-checking=no \
    --command 'sudo bash -c '\''s=$(cat); exec bash -c "$s" </dev/null'\' \
    -- -o LogLevel=ERROR 2>/dev/null
}

# ==============================================================================
# WAIT FOR THE ADMINER VM'S FIRST BOOT
# ==============================================================================
# The boot script builds the PHP drivers and loads Pagila: several minutes.

echo "NOTE: Waiting for the Adminer VM's first boot to finish."
boot=""
for _ in $(seq 1 60); do
  boot=$(on_vm <<<'tail -n 1 /var/log/adminer-setup.log
systemctl is-failed google-startup-scripts' || true)
  case "${boot}" in
    *"startup complete"*|*failed*) break ;;
  esac
  sleep 15
done

echo "NOTE: Waiting for ${ADMINER_URL}"
for _ in $(seq 1 30); do
  curl -fsS -m 10 --head "${ADMINER_URL}" >/dev/null 2>&1 && break
  sleep 10
done

# ==============================================================================
# GATHER
# ==============================================================================
# One visit to the VM collects every answer as key=value lines.

facts=$(on_vm <<'REMOTE' || true
set -a; . /root/.sqlserver.env; set +a
. /etc/os-release

# -N encrypts and, without -C, checks the certificate against the instance's
# own CA. -F is the name that certificate must carry.
sql() {
  /opt/mssql-tools18/bin/sqlcmd -S "$DBENDPOINT" -U "$DBUSER" -N \
    -F "${2:-$DBCERTNAME}" -d pagila -h -1 -W -Q "SET NOCOUNT ON; $1" 2>&1 \
    | tr -s '[:space:]' ' ' | sed 's/ $//'
}
echo "os=$VERSION_ID"
echo "dns=$(getent ahostsv4 "$DBENDPOINT" | awk 'NR==1 {print $1}')"
echo "version=$(sql "SELECT
  CAST(SERVERPROPERTY('ProductVersion') AS varchar(32));")"
echo "encrypt=$(sql "SELECT encrypt_option FROM sys.dm_exec_connections
  WHERE session_id = @@SPID;")"
echo "wrongname=$(sql "SELECT 1;" not-this-server)"
echo "pagila=$(sql "SELECT (SELECT COUNT(*) FROM film),
  (SELECT COUNT(*) FROM actor), (SELECT COUNT(*) FROM rental);")"

# Log in the way a person would, but on the VM itself, so the password never
# crosses the internet in plain HTTP. Success lands on the pagila page, which
# lists its tables.
jar=$(mktemp); page=$(mktemp)
curl -s -c "$jar" -b "$jar" http://localhost/adminer/ >/dev/null
printf "%s" "$SQLCMDPASSWORD" | curl -s -L -c "$jar" -b "$jar" -o "$page" \
  --data-urlencode "auth[driver]=mssql" \
  --data-urlencode "auth[server]=$DBENDPOINT" \
  --data-urlencode "auth[username]=$DBUSER" \
  --data-urlencode "auth[password]@-" \
  --data-urlencode "auth[db]=pagila" http://localhost/adminer/
if grep -q film_actor "$page"; then echo "login=ok"; else echo "login=no"; fi
rm -f "$jar" "$page"

echo "v_Ubuntu=$PRETTY_NAME"
echo "v_PHP=$(php -r 'echo PHP_VERSION;')"
for p in msodbcsql18 mssql-tools18; do
  echo "v_$p=$(dpkg-query -W -f='${Version}' $p)"
done
for e in sqlsrv pdo_sqlsrv; do
  echo "v_$e=$(php -r "echo phpversion('$e');")"
done
echo "v_Adminer fork=$(git -c safe.directory='*' \
  -C /var/www/html/adminer-full rev-parse --short HEAD)"
REMOTE
)
fact() { sed -n "s/^$1=//p" <<<"${facts}" | head -n 1; }

db=$(gcloud sql instances describe "${DB_ID}" --format=json)
dbq() { jq -r "$1" <<<"${db}"; }

echo
printf "%-3s %-18s %-52s %s\n" "#" "Check" "Result" "Status"
printf "%-3s %-18s %-52s %s\n" "--" "------------------" \
  "----------------------------------------------------" "------"

# ==============================================================================
# CLOUD SQL
# ==============================================================================

state=$(dbq .state)
result "Cloud SQL status" "${DB_ID} ${state}" "$(same "${state}" RUNNABLE)"

version=$(dbq .databaseVersion)
result "Engine version" "${version}" "$(same "${version}" "${DB_VERSION}")"

kinds=$(dbq '[.ipAddresses[].type] | join(",")')
result "Not public" "address types: ${kinds}" "$(same "${kinds}" PRIVATE)"

tls=$(dbq .settings.ipConfiguration.sslMode)
result "TLS required" "sslMode = ${tls}" "$(same "${tls}" ENCRYPTED_ONLY)"

backup=$(dbq '.settings.backupConfiguration | [.enabled,
  .pointInTimeRecoveryEnabled, .transactionLogRetentionDays]
  | map(tostring) | join(" ")')
read -r b_on b_pitr b_days <<<"${backup}"
result "Backups" "daily ${b_on}, point-in-time ${b_pitr}, ${b_days} days" \
  "$(same "${backup}" "true true 7")"

# ==============================================================================
# NETWORK AND SECRET
# ==============================================================================

ssh_from=$(gcloud compute firewall-rules describe sqlserver-allow-ssh \
  --format='value(sourceRanges.list())')
result "SSH" "port 22 from ${ssh_from} (Google IAP) only" \
  "$(same "${ssh_from}" "${IAP_RANGE}")"

keys=$(gcloud secrets versions access latest --secret "${SECRET_NAME}" \
  | jq -r 'keys | join(",")')
result "Secret" "${SECRET_NAME}: ${keys}" \
  "$(same "${keys}" endpoint,password,username)"

private_ip=$(dbq '.ipAddresses[] | select(.type == "PRIVATE") | .ipAddress')
dns=$(fact dns)
result "Private DNS" "sqlserver.internal... -> ${dns:-nothing}" \
  "$(same "${dns}" "${private_ip}")"

# ==============================================================================
# ADMINER VM
# ==============================================================================

ok=no
[[ "${boot}" == *"startup complete"* ]] && ok=yes
result "First boot" "PHP drivers built, Adminer installed" "${ok}"

os=$(fact os)
result "Ubuntu" "Adminer VM runs Ubuntu ${os}" "$(same "${os}" 26.04)"

code=$(curl -s -m 20 -o /dev/null -w '%{http_code}' "${ADMINER_URL}" || true)
result "Adminer page" "HTTP ${code} from ${ADMINER_IP}" \
  "$(same "${code}" 200)"

# ==============================================================================
# SQL SERVER, FROM THE ADMINER VM
# ==============================================================================

ver=$(fact version)
ok=no
[[ "${ver}" == 17.* ]] && ok=yes
result "@@VERSION" "SQL Server 2025, ProductVersion ${ver}" "${ok}"

enc=$(fact encrypt)
result "Encryption" "encrypt_option = ${enc:-?}" "$(same "${enc}" TRUE)"

# "Verified" only means something if the wrong name is turned away.
ok=no
[ "${enc}" = "TRUE" ] && [[ "$(fact wrongname)" == *certificate* ]] && ok=yes
result "Certificate" "verified by sqlcmd; a wrong name is refused" "${ok}"

counts=$(fact pagila)
read -r film actor rental <<<"${counts}" || true
result "Pagila" "film ${film:-?}, actor ${actor:-?}, rental ${rental:-?}" \
  "$(same "${counts}" "${EXPECT_PAGILA}")"

result "Adminer login" "sqlserver -> pagila tables listed" \
  "$(same "$(fact login)" ok)"

# ==============================================================================
# SUMMARY
# ==============================================================================

echo
echo "NOTE: Versions on the Adminer VM:"
sed -n 's/^v_//p' <<<"${facts}" | while IFS='=' read -r name value; do
  printf "  %-14s %s\n" "${name}" "${value}"
done
echo
if [ "${failed}" -gt 0 ]; then
  echo "ERROR: ${failed} of ${total} checks failed."
  exit 1
fi
echo "NOTE: Adminer:  ${ADMINER_URL}"
echo "NOTE: System:   MS SQL"
echo "NOTE: Server:   ${DB_HOST}"
echo "NOTE: Username: sqlserver"
echo "NOTE: Database: pagila"
echo "NOTE: Password: in Secret Manager. To print it:"
echo "  gcloud secrets versions access latest --secret=${SECRET_NAME} \\"
echo "    --project=${CLOUDSDK_CORE_PROJECT} | jq -r .password"
echo
echo "NOTE: All ${total} checks passed."
