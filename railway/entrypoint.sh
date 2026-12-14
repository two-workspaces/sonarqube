#!/bin/bash
# Railway wrapper for the official sonarqube community image. Starts as root, runs everything
# else as the image's sonarqube user. In order:
#   1. too little memory or a missing/bad variable -> notice page, nothing started
#   2. the volume (/opt/sonarqube/data) holds the search indexes and extensions/ (plugins
#      installed from the Marketplace), so both survive redeploys
#   3. wait for Postgres; wrong password, missing database or no answer -> notice page,
#      retried every 15 s, so SonarQube starts by itself once the database answers
#   4. while the admin account still has SonarQube's default password "admin" (always on the
#      first start), SonarQube runs on 127.0.0.1 only, the wrapper sets SONAR_ADMIN_PASSWORD,
#      then SonarQube restarts on $PORT: admin/admin is never reachable from outside
#   5. SonarQube on $PORT; after an upgrade that needs a database migration, the wrapper starts
#      the migration (SonarQube otherwise waits for an admin to open /setup)
# The notice page answers 200 on every path, so the deploy stays green and shows the reason.
set -u
R=/usr/local/share/railway
SQ=/opt/sonarqube
NOTICE=/tmp/railway-notice.txt
MIN_MB="${SONAR_MIN_MEMORY_MB:-1800}"
DB_WAIT_SEC="${DB_WAIT_SEC:-180}"
START_WAIT_SEC="${SONAR_START_WAIT_SEC:-900}"
SETUP_PORT=9010
export PORT="${PORT:-9000}"
cd "$SQ" || exit 1

log() { echo "[railway] $*"; }
# Run as the image's sonarqube user (Elasticsearch refuses root). An array, not a function, so
# "${AS_SQ[@]}" cmd & gives the command's own pid in $! and signals reach it.
AS_SQ=()
[ "$(id -u)" = 0 ] && AS_SQ=(setpriv --reuid=sonarqube --regid=0 --clear-groups --inh-caps=-all --)
notice_pid=""
sq_pid=""

show_notice() { # title, body (paragraphs separated by blank lines)
  printf '%s\n%s\n' "$1" "$2" > "$NOTICE"
  if [ -z "$notice_pid" ] || ! kill -0 "$notice_pid" 2>/dev/null; then
    "${AS_SQ[@]}" perl "$R/notice.pl" "$NOTICE" "$PORT" &
    notice_pid=$!
  fi
}
stop_notice() {
  if [ -n "$notice_pid" ]; then
    kill "$notice_pid" 2>/dev/null; wait "$notice_pid" 2>/dev/null; notice_pid=""
  fi
}
stop_sq() { # graceful stop: on SIGTERM SonarQube's launcher stops its three processes in order
  # (not SIGINT: bash starts background commands with SIGINT ignored, and so does the JVM)
  [ -n "$sq_pid" ] || return 0
  kill -TERM "$sq_pid" 2>/dev/null
  for _ in $(seq 60); do kill -0 "$sq_pid" 2>/dev/null || break; sleep 1; done
  kill -KILL "$sq_pid" 2>/dev/null
  wait "$sq_pid" 2>/dev/null; sq_pid=""
  # nothing may keep the search port or the data directory locked for the next start
  for _ in $(seq 10); do pgrep -x java >/dev/null || break; sleep 1; done
  pkill -KILL -x java 2>/dev/null
}
trim_pid=""
stop_all() { [ -n "$trim_pid" ] && kill "$trim_pid" 2>/dev/null; stop_sq; stop_notice; exit 0; }
trap stop_all TERM INT

hold() { # title, body: show the notice until the next deploy
  log "$1"
  printf '%s\n' "$2" | sed '/^$/d; s/^/[railway]   /'
  show_notice "$1" "$2"
  while :; do sleep 3600 & wait $!; done
}

# 1. Memory. SonarQube runs four JVMs: its launcher, the web server, the compute engine that
#    processes analysis reports, and an embedded Elasticsearch.
lim=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
if [ "$lim" != max ] && [ "$lim" -lt $((MIN_MB * 1024 * 1024)) ]; then
  hold "SonarQube needs 2 GB of memory" "This service has $((lim / 1024 / 1024)) MB. SonarQube runs four Java processes (its web server, the compute engine that processes analyses, an embedded Elasticsearch and the launcher) and needs at least 2 GB; with less they are killed for lack of memory in a loop.

Raise the memory limit of this service to 2 GB or more in Railway (Settings, Resources) and redeploy. On Railway's Free and Trial plans a service can't have 2 GB."
fi

missing=""
for v in SONAR_JDBC_URL SONAR_JDBC_USERNAME SONAR_JDBC_PASSWORD; do
  [ -n "${!v:-}" ] || missing="$missing $v"
done
if [ -n "$missing" ]; then
  hold "SonarQube is missing a database setting" "These variables are empty:$missing

They come from the bundled Postgres service: \`SONAR_JDBC_URL\` is \`jdbc:postgresql://\${{Postgres.PGHOST}}:\${{Postgres.PGPORT}}/\${{Postgres.PGDATABASE}}\`, the user and password \`\${{Postgres.PGUSER}}\` and \`\${{Postgres.PGPASSWORD}}\`. Fix them and redeploy."
fi
case "$SONAR_JDBC_URL" in
  jdbc:postgresql://?*) ;;
  *) hold "SonarQube's database address is not a Postgres JDBC URL" "SONAR_JDBC_URL is \`$SONAR_JDBC_URL\`. It must look like \`jdbc:postgresql://host:5432/database\`; with the bundled Postgres it is \`jdbc:postgresql://\${{Postgres.PGHOST}}:\${{Postgres.PGPORT}}/\${{Postgres.PGDATABASE}}\`.

Fix the variable and redeploy." ;;
esac

base="${SONAR_CORE_SERVERBASEURL:-}"
case "$base" in https://|http://)  # the service has no public domain yet: leave the setting alone
  log "warning: SONAR_CORE_SERVERBASEURL has no host (no public domain?); links in SonarQube use its default"
  base=""; unset SONAR_CORE_SERVERBASEURL ;;  # SonarQube would read the variable itself
esac
if [ -n "$base" ] && ! printf '%s' "$base" | grep -Eq '^https?://[^/[:space:]]+[^[:space:]]*$'; then
  hold "SonarQube's address is not a web address" "SONAR_CORE_SERVERBASEURL is \`$base\`. It must be the full address of this server, such as \`https://sonar.example.com\`. With the Railway domain it is \`https://\${{RAILWAY_PUBLIC_DOMAIN}}\`; if the service has no public domain, generate one under Settings, Networking.

Fix the variable and redeploy."
fi

# 2. Volume. data/ holds Elasticsearch's indexes (rebuilt from Postgres when missing);
#    extensions/ is a link into it (see the Dockerfile) for Marketplace plugins.
DATA="$SQ/data"
if ! mountpoint -q "$DATA" 2>/dev/null; then
  log "warning: no volume at $DATA; search indexes are rebuilt and installed plugins are lost on every deploy"
fi
mkdir -p "$DATA/extensions/plugins" "$DATA/extensions/downloads"
rm -rf "$DATA/extensions/jdbc-driver"
cp -a "$SQ/extensions-image/jdbc-driver" "$DATA/extensions/jdbc-driver" 2>/dev/null
[ -f "$DATA/extensions/plugins/README.txt" ] || cp -a "$SQ/extensions-image/plugins/README.txt" "$DATA/extensions/plugins/" 2>/dev/null
if [ "$(stat -c %u "$DATA")" != 1000 ] || [ "$(stat -c %u "$DATA/extensions/plugins")" != 1000 ]; then
  chown -R sonarqube:0 "$DATA"
fi
chown -R sonarqube:0 "$DATA/extensions"
chmod 0770 "$DATA"
# SonarQube refuses to start when another instance left its pid-like lock files behind.
rm -f "$SQ"/temp/*.pid 2>/dev/null

# 3. Database.
JDBC_JAR=$(ls "$SQ"/lib/jdbc/postgresql/postgresql-*.jar 2>/dev/null | head -1)
db_check() { "${AS_SQ[@]}" java -Xmx32m -XX:TieredStopAtLevel=1 -XX:+UseSerialGC -cp "$R:$JDBC_JAR" DbCheck 2>&1; }
waited=0
while :; do
  res=$(db_check); rc=$?
  [ $rc -eq 0 ] && break
  detail=${res#*detail=}
  case $rc in
    10) show_notice "SonarQube can't sign in to its database" "Postgres refused the user \`${SONAR_JDBC_USERNAME}\`: ${detail}

SONAR_JDBC_USERNAME and SONAR_JDBC_PASSWORD on this service must match the Postgres service. With the bundled Postgres they are \`\${{Postgres.PGUSER}}\` and \`\${{Postgres.PGPASSWORD}}\`. Fix them and redeploy; this page retries every 15 seconds." ;;
    11) show_notice "SonarQube's database doesn't exist" "${detail}

Point SONAR_JDBC_URL at an existing database (with the bundled Postgres, \`jdbc:postgresql://\${{Postgres.PGHOST}}:\${{Postgres.PGPORT}}/\${{Postgres.PGDATABASE}}\`) and redeploy. This page retries every 15 seconds." ;;
    12) if [ "$waited" -ge "$DB_WAIT_SEC" ]; then
          show_notice "SonarQube is waiting for its database" "Postgres at \`${SONAR_JDBC_URL}\` hasn't answered for ${waited} seconds (${detail}).

Check that the Postgres service is running and that SONAR_JDBC_URL points at it. SonarQube starts by itself as soon as the database answers."
        fi ;;
    *)  show_notice "SonarQube can't use its database" "${detail}

This page retries every 15 seconds." ;;
  esac
  log "database not ready ($rc): $detail"
  sleep 15 & wait $!
  waited=$((waited + 15))
done
state=${res#state=}
log "database ready, admin account: $state"

# 4. The admin password has to be set before SonarQube listens on the public port.
need_setup=0
if [ "$state" != ready ]; then
  need_setup=1
  pw="${SONAR_ADMIN_PASSWORD:-}"
  if [ "${#pw}" -lt 12 ] || ! printf '%s' "$pw" | grep -q '[A-Z]' || ! printf '%s' "$pw" | grep -q '[a-z]' \
     || ! printf '%s' "$pw" | grep -q '[0-9]' || ! printf '%s' "$pw" | grep -q '[^A-Za-z0-9]'; then
    hold "SonarQube needs a stronger admin password" "SonarQube creates its admin account with the password \"admin\", and the template replaces it with SONAR_ADMIN_PASSWORD before anyone can reach it. That variable can't be used: SonarQube requires at least 12 characters with an uppercase letter, a lowercase letter, a digit and a special character. SonarQube has not been started, so nobody can sign in with the default.

Set SONAR_ADMIN_PASSWORD to such a password (the template generates one) and redeploy."
  fi
fi

opts=(-Dsonar.log.console=true)
[ -n "$base" ] && opts+=("-Dsonar.core.serverBaseURL=${base%/}")
start_sq() { # host port
  "${AS_SQ[@]}" java $SONAR_LAUNCHER_JAVAOPTS -jar "$SQ/lib/sonarqube.jar" "${opts[@]}" \
    "-Dsonar.web.host=$1" "-Dsonar.web.port=$2" &
  sq_pid=$!
}
status_of() { curl -s -m 5 "http://127.0.0.1:$1/api/system/status" | sed -n 's/.*"status":"\([A-Z_]*\)".*/\1/p'; }
wait_up() { # port: wait until SonarQube says UP, starting a pending database migration on the way
  local t=0 st="" migrated=0
  while [ "$t" -lt "$START_WAIT_SEC" ]; do
    kill -0 "$sq_pid" 2>/dev/null || return 1
    st=$(status_of "$1")
    case "$st" in
      UP) return 0 ;;
      DB_MIGRATION_NEEDED)
        if [ $migrated = 0 ]; then
          log "the database is from an older SonarQube: starting its migration"
          curl -s -m 10 -X POST "http://127.0.0.1:$1/api/system/migrate_db"; echo
          migrated=1
        fi ;;
      DB_MIGRATION_RUNNING) [ $((t % 30)) = 0 ] && log "database migration running" ;;
    esac
    sleep 3; t=$((t + 3))
  done
  return 2
}
died() { # what to show when SonarQube stops during its start
  hold "SonarQube stopped while starting" "SonarQube exited before it was up. The reason is in this service's deploy logs (look for ERROR lines and \"Caused by\").

Common causes: a plugin installed from the Marketplace that doesn't fit this SonarQube version (remove it from \`/opt/sonarqube/data/extensions/plugins\` on the volume), or too little memory for the Java options set in SONAR_WEB_JAVAOPTS, SONAR_CE_JAVAOPTS or SONAR_SEARCH_JAVAOPTS. Fix it and redeploy."
}

if [ $need_setup = 1 ]; then
  show_notice "SonarQube is starting for the first time" "It creates its database and search indexes and sets the admin password from the SONAR_ADMIN_PASSWORD variable before it opens to the internet. This takes two to four minutes; the page reloads by itself.

Then sign in as \`admin\` with SONAR_ADMIN_PASSWORD from this service's Variables tab."
  log "admin still has the default password: starting SonarQube on 127.0.0.1 only to replace it"
  start_sq 127.0.0.1 "$SETUP_PORT"
  wait_up "$SETUP_PORT"; rc=$?
  [ $rc = 1 ] && died
  [ $rc = 2 ] && hold "SonarQube didn't finish starting" "SonarQube hasn't reported itself up after ${START_WAIT_SEC} seconds. The deploy logs show how far it got. Redeploy to try again."
  code=$(curl -s -o /tmp/pw.out -w '%{http_code}' -m 20 -u admin:admin -X POST \
    "http://127.0.0.1:$SETUP_PORT/api/users/change_password" \
    --data-urlencode login=admin --data-urlencode previousPassword=admin --data-urlencode "password=$SONAR_ADMIN_PASSWORD")
  case "$code" in
    204) log "admin password set from SONAR_ADMIN_PASSWORD" ;;
    401) log "admin no longer accepts the default password; leaving it as it is" ;;
    *) stop_sq
       hold "SonarQube didn't accept the admin password" "Setting the admin password from SONAR_ADMIN_PASSWORD failed (HTTP $code: $(head -c 300 /tmp/pw.out)). SonarQube is not open to the internet while the default password is in place.

Check SONAR_ADMIN_PASSWORD and redeploy." ;;
  esac
  rm -f /tmp/pw.out
  log "restarting SonarQube on port $PORT"
  stop_sq
  stop_notice
fi

# 5. SonarQube on the public port.
start_sq 0.0.0.0 "$PORT"
wait_up "$PORT"; rc=$?
case $rc in
  0) log "SonarQube is up${base:+ at $base}" ;;
  1) sq_pid=""; died ;;
  2) log "SonarQube hasn't reported itself up after ${START_WAIT_SEC} seconds; leaving it running" ;;
esac
# Railway's memory graph (and bill) counts the kernel's file cache. A start reads the image's
# jars (~0.5 GB) and copies ~300 MB of plugins into data/web and temp/, which leaves about 1 GB
# of cache that nothing needs: the graph shows ~1.9 GB where the processes use ~0.9 GB. Drop it
# a few minutes after the start and every 15 minutes (the search index's cache in data/es9 is
# kept). Unprivileged: dd's nocache is posix_fadvise(DONTNEED); ~350 files, a quarter second.
( sleep 180
  while :; do
    sync
    nice -n 19 find "$DATA/web" "$SQ/temp" "$SQ/lib" "$SQ/elasticsearch" "$SQ/web" /opt/java \
      -type f -size +32k -exec dd if={} iflag=nocache count=0 status=none \; 2>/dev/null
    sleep 900
  done ) &
trim_pid=$!
wait "$sq_pid"; rc=$?
kill "$trim_pid" 2>/dev/null
# Only a crash gets here (a redeploy's SIGTERM exits in stop_all): exit non-zero so Railway's
# on-failure policy starts it again, even when SonarQube's launcher reports 0.
log "SonarQube exited with code $rc"
[ "$rc" = 0 ] && rc=1
exit "$rc"
