#!/system/bin/sh
# Keep min_refresh_rate at 60.0 only while Android Auto holds video focus
# so LTPO 30 Hz idle never starves AA's Choreographer VSync, while keeping
# full 10-120 Hz LTPO battery savings when not projecting.
PIDFILE="/data/oneos_aa_refresh_guard.pid"
WD_PIDFILE="/data/oneos_aa_refresh_wd.pid"
LOG="/data/oneos_aa_refresh_guard.log"
CAR_PREFS="/data/data/com.google.android.projection.gearhead/shared_prefs/carservice.xml"

trap '' HUP
echo $$ > "$PIDFILE"

log_msg() {
  printf '%s %s\n' "$(date '+%H:%M:%S')" "$1" >> "$LOG"
}

stop_watchdog() {
  _wd=$(cat "$WD_PIDFILE" 2>/dev/null)
  if [ -n "$_wd" ]; then
    kill "$_wd" 2>/dev/null
    rm -f "$WD_PIDFILE" 2>/dev/null
  fi
}

set_rate() {
  settings put system min_refresh_rate "$1" 2>/dev/null
  log_msg "$2 -> min_refresh_rate=$1"
}

activate() {
  stop_watchdog
  set_rate 60.0 "$1"
  # Only while AA holds video focus, watch for crash/force-stop so 60.0 never sticks
  (
    while pidof com.google.android.projection.gearhead:car >/dev/null 2>&1; do
      sleep 10
    done
    rm -f "$WD_PIDFILE" 2>/dev/null
    settings put system min_refresh_rate 0.0 2>/dev/null
    printf '%s car_proc_exited -> min_refresh_rate=0.0\n' "$(date '+%H:%M:%S')" >> "$LOG"
  ) </dev/null >/dev/null 2>&1 &
  echo $! > "$WD_PIDFILE"
}

deactivate() {
  stop_watchdog
  set_rate 0.0 "$1"
}

cleanup() {
  stop_watchdog
  settings put system min_refresh_rate 0.0 2>/dev/null
  rm -f "$PIDFILE" 2>/dev/null
  log_msg "term -> min_refresh_rate=0.0"
  exit 0
}
trap cleanup TERM INT

# Wait for settings service at boot
_w=0
while ! settings get system min_refresh_rate >/dev/null 2>&1 && [ "$_w" -lt 60 ]; do
  sleep 2
  _w=$((_w + 1))
done

# Sync to actual current AA projection state
if pidof com.google.android.projection.gearhead:car >/dev/null 2>&1 && \
   grep -q 'name="has_video_focus" value="true"' "$CAR_PREFS" 2>/dev/null; then
  activate "init_active"
else
  deactivate "init_idle"
fi

# Event-driven loop: blocks on logd with 0% CPU and 0 wakeups when off-car
while true; do
  logcat -b main -T 1 -v raw -s CAR.VIDEO:I 2>/dev/null | while IFS= read -r line; do
    case "$line" in
      *"Video focus gained"*)
        activate "video_focus_gained"
        ;;
      *"Video focus lost"*)
        deactivate "video_focus_lost"
        ;;
    esac
  done
  sleep 2
done
