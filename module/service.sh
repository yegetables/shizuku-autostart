#!/system/bin/sh
# Auto-start or upgrade Shizuku to a root server when a root session starts or soft-reboots.
# Covers:
# - no shizuku_server running -> start root server
# - adb-mode shizuku_server (uid 2000) already running -> replace with root after a short delay
# - already root (uid 0) -> idempotent skip

PKG=moe.shizuku.privileged.api
LOG=/data/local/tmp/shizuku-autostart.log
CONF=/data/adb/shizuku-autostart.conf

DELAY=3
if [ -f "$CONF" ]; then
  . "$CONF" 2>/dev/null
fi
DELAY=${DELAY:-3}

log() { echo "$(date) $*" >> "$LOG"; }

# Serialize concurrent runs (e.g. late-load, setup script, soft reboot).
LOCKDIR=/data/local/tmp/shizuku-autostart.lockdir
acquire_lock() {
  mkdir "$LOCKDIR" 2>/dev/null && { echo $$ > "$LOCKDIR/pid"; return 0; }
  OLD=$(cat "$LOCKDIR/pid" 2>/dev/null)
  if [ -n "$OLD" ] && kill -0 "$OLD" 2>/dev/null; then
    return 1
  fi
  rm -rf "$LOCKDIR" 2>/dev/null
  mkdir "$LOCKDIR" 2>/dev/null || return 1
  echo $$ > "$LOCKDIR/pid"
  return 0
}
if ! acquire_lock; then
  log "another instance is running"
  exit 0
fi
trap 'rm -rf "$LOCKDIR" 2>/dev/null' EXIT

get_pid() { pidof shizuku_server 2>/dev/null | awk '{print $1}'; }
get_uid() {
  [ -n "$1" ] || return 0
  awk '/^Uid:/{print $2}' "/proc/$1/status" 2>/dev/null
}

# Wait until Android is up and package manager can resolve Shizuku (up to 90s).
i=0
APK=
while [ $i -lt 90 ]; do
  if [ "$(getprop sys.boot_completed)" = "1" ]; then
    APK=$(pm path "$PKG" 2>/dev/null | head -n 1 | cut -d: -f2)
    [ -n "$APK" ] && [ -f "$APK" ] && break
    APK=
  fi
  sleep 1
  i=$((i + 1))
done
if [ -z "$APK" ]; then
  log "$PKG not ready"
  exit 0
fi

STARTER="$(dirname "$APK")/lib/arm64/libshizuku.so"
if [ ! -f "$STARTER" ]; then
  log "starter not found: $STARTER"
  exit 0
fi
[ -x "$STARTER" ] || chmod 755 "$STARTER" 2>/dev/null

start_root() {
  attempt=1
  while [ $attempt -le 3 ]; do
    "$STARTER" "--apk=$APK" >> "$LOG" 2>&1
    j=0
    while [ $j -lt 5 ]; do
      sleep 1
      j=$((j + 1))
      PID=$(get_pid)
      UID=$(get_uid "$PID")
      if [ "$UID" = "0" ]; then
        log "started root shizuku_server pid=$PID uid=0 (attempt $attempt)"
        return 0
      fi
    done
    log "attempt $attempt failed: pid=${PID:-none} uid=${UID:-none}"
    attempt=$((attempt + 1))
    sleep 1
  done
  log "failed to start root shizuku_server after 3 attempts"
  return 1
}

PID=$(get_pid)
UID=$(get_uid "$PID")

if [ -z "$PID" ]; then
  log "no shizuku_server running; starting root server"
  start_root
elif [ "$UID" = "0" ]; then
  log "shizuku_server pid=$PID already root uid=0; skip"
else
  log "shizuku_server pid=$PID uid=${UID:-unknown}; wait ${DELAY}s before replacing"
  sleep "$DELAY"
  PID=$(get_pid)
  UID=$(get_uid "$PID")
  if [ "$UID" = "0" ]; then
    log "shizuku_server pid=$PID already root uid=0 after delay; skip"
  else
    log "replacing shizuku_server pid=${PID:-none} uid=${UID:-unknown} with root server"
    start_root
  fi
fi

exit 0
