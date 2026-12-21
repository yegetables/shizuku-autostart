#!/system/bin/sh
# Auto-start or upgrade Shizuku to a root server when a root session starts or soft-reboots.
# Covers:
# - no shizuku_server running -> start root server
# - adb-mode shizuku_server (uid 2000) already running -> replace with root after a short delay
# - already root (uid 0) -> idempotent skip

PKG=moe.shizuku.privileged.api
LOG=/data/local/tmp/shizuku-autostart.log
LOCKFILE=/data/local/tmp/shizuku-autostart.lock
CONF=/data/adb/shizuku-autostart.conf

DELAY=3
SETTLE=3
if [ -f "$CONF" ]; then
  . "$CONF" 2>/dev/null
fi
DELAY=${DELAY:-3}
SETTLE=${SETTLE:-3}

log() { echo "$(date) $*" >> "$LOG"; }
get_pid() { pidof shizuku_server 2>/dev/null | awk '{print $1}'; }
get_uid() {
  [ -n "$1" ] || return 0
  awk '/^Uid:/{print $2}' "/proc/$1/status" 2>/dev/null
}

# Serialize via kernel flock: lock is released automatically even if this process is killed.
BUSYBOX=/data/adb/ksu/bin/busybox
if [ "$1" != "--locked" ] && [ -x "$BUSYBOX" ]; then
  exec "$BUSYBOX" flock "$LOCKFILE" -c "sh '$0' --locked"
fi

# Wait until Android is up and package manager can resolve Shizuku (up to 120s).
i=0
APK=
while [ $i -lt 120 ]; do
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

# Require boot_completed to stay 1 briefly (avoid starting in the middle of a soft reboot).
s=0
while [ $s -lt "$SETTLE" ]; do
  if [ "$(getprop sys.boot_completed)" = "1" ]; then
    s=$((s + 1))
  else
    s=0
  fi
  sleep 1
done

STARTER="$(dirname "$APK")/lib/arm64/libshizuku.so"
if [ ! -f "$STARTER" ]; then
  log "starter not found: $STARTER"
  exit 0
fi
[ -x "$STARTER" ] || chmod 755 "$STARTER" 2>/dev/null

# ksud late-load runs module scripts with only PATH; app_process exits immediately
# without the Android runtime environment. Borrow it from a running core process.
setup_android_env() {
  for src in $(pidof zygote64 2>/dev/null) $(pidof zygote 2>/dev/null) $(pidof adbd 2>/dev/null); do
    [ -r "/proc/$src/environ" ] || continue
    while IFS='=' read -r k v; do
      case "$k" in
        ANDROID_ROOT) [ -n "$ANDROID_ROOT" ] || export ANDROID_ROOT="$v" ;;
        ANDROID_DATA) [ -n "$ANDROID_DATA" ] || export ANDROID_DATA="$v" ;;
        ANDROID_ART_ROOT) [ -n "$ANDROID_ART_ROOT" ] || export ANDROID_ART_ROOT="$v" ;;
        ANDROID_I18N_ROOT) [ -n "$ANDROID_I18N_ROOT" ] || export ANDROID_I18N_ROOT="$v" ;;
        ANDROID_TZDATA_ROOT) [ -n "$ANDROID_TZDATA_ROOT" ] || export ANDROID_TZDATA_ROOT="$v" ;;
        BOOTCLASSPATH) [ -n "$BOOTCLASSPATH" ] || export BOOTCLASSPATH="$v" ;;
        DEX2OATBOOTCLASSPATH) [ -n "$DEX2OATBOOTCLASSPATH" ] || export DEX2OATBOOTCLASSPATH="$v" ;;
      esac
    done <<EOF
$(tr '\0' '\n' < "/proc/$src/environ" 2>/dev/null)
EOF
    if [ -n "$BOOTCLASSPATH" ] && [ -n "$DEX2OATBOOTCLASSPATH" ] && [ -n "$ANDROID_ROOT" ] && [ -n "$ANDROID_DATA" ] && [ -n "$ANDROID_ART_ROOT" ] && [ -n "$ANDROID_I18N_ROOT" ] && [ -n "$ANDROID_TZDATA_ROOT" ]; then
      return 0
    fi
  done
  [ -n "$ANDROID_ROOT" ] || export ANDROID_ROOT=/system
  [ -n "$ANDROID_DATA" ] || export ANDROID_DATA=/data
  [ -n "$ANDROID_ART_ROOT" ] || export ANDROID_ART_ROOT=/apex/com.android.art
  [ -n "$ANDROID_I18N_ROOT" ] || export ANDROID_I18N_ROOT=/apex/com.android.i18n
  [ -n "$ANDROID_TZDATA_ROOT" ] || export ANDROID_TZDATA_ROOT=/apex/com.android.tzdata
  if [ -z "$BOOTCLASSPATH" ] || [ -z "$DEX2OATBOOTCLASSPATH" ]; then
    log "warning: Android runtime environment incomplete (BOOTCLASSPATH/DEX2OATBOOTCLASSPATH unavailable)"
  fi
  return 0
}

start_root() {
  attempt=1
  while [ $attempt -le 5 ]; do
    # Re-sample the runtime env on every attempt: a soft reboot may land between
    # attempts and replace zygote/its /proc environ.
    setup_android_env
    # Close inherited lock fds so the server daemon does not keep the flock held forever.
    "$STARTER" "--apk=$APK" >> "$LOG" 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-
    j=0
    ok=0
    while [ $j -lt 6 ]; do
      sleep 1
      j=$((j + 1))
      PID=$(get_pid)
      UID=$(get_uid "$PID")
      if [ "$UID" = "0" ]; then
        ok=$((ok + 1))
        if [ $ok -ge 2 ]; then
          log "started root shizuku_server pid=$PID uid=0 (attempt $attempt)"
          return 0
        fi
      else
        ok=0
      fi
    done
    log "attempt $attempt failed: pid=${PID:-none} uid=${UID:-none}"
    attempt=$((attempt + 1))
    sleep 3
  done
  log "failed to start root shizuku_server after 5 attempts"
  return 1
}

# A server started before the current zygote survived a soft reboot with its
# binder dead; compare process start times to detect and replace it.
is_stale_server() {
  [ -n "$PID" ] || return 1
  ZP=$(pidof zygote64 2>/dev/null | awk '{print $1}')
  [ -n "$ZP" ] || ZP=$(pidof zygote 2>/dev/null | awk '{print $1}')
  # Cannot verify against a running zygote (e.g. during framework restart): treat as stale.
  [ -n "$ZP" ] || return 0
  SS=$(awk '{print $22}' "/proc/$PID/stat" 2>/dev/null)
  ZS=$(awk '{print $22}' "/proc/$ZP/stat" 2>/dev/null)
  [ -n "$SS" ] && [ -n "$ZS" ] && [ "$SS" -le "$ZS" ] 2>/dev/null
}

PID=$(get_pid)
UID=$(get_uid "$PID")

if [ -z "$PID" ]; then
  log "no shizuku_server running; starting root server"
  start_root
elif [ "$UID" = "0" ]; then
  if is_stale_server; then
    log "shizuku_server pid=$PID is stale after soft reboot; restarting root server"
    kill "$PID" 2>/dev/null
    sleep 1
    start_root
  else
    log "shizuku_server pid=$PID already root uid=0; skip"
  fi
else
  log "shizuku_server pid=$PID uid=${UID:-unknown}; wait ${DELAY}s before replacing"
  sleep "$DELAY"
  PID=$(get_pid)
  UID=$(get_uid "$PID")
  if [ "$UID" = "0" ]; then
    if is_stale_server; then
      log "shizuku_server pid=$PID is stale after soft reboot; restarting root server"
      kill "$PID" 2>/dev/null
      sleep 1
      start_root
    else
      log "shizuku_server pid=$PID already root uid=0 after delay; skip"
    fi
  else
    log "replacing shizuku_server pid=${PID:-none} uid=${UID:-unknown} with root server"
    start_root
  fi
fi

exit 0
