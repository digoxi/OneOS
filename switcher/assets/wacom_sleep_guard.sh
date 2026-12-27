#!/system/bin/sh
NODE="/sys/class/sec/sec_epen/epen_disable_mode"
PIDFILE="/data/oneos_wacom_guard.pid"
LOG="/data/oneos_wacom_guard.log"
trap '' HUP
echo $$ > "$PIDFILE"
echo 0 > /sys/class/sec/sec_epen/epen_saving_mode 2>/dev/null

# Sync to actual current screen state instead of blindly assuming screen-on
init_state=$(logcat -b events -d -v raw -s screen_toggled 2>/dev/null | tail -n 1)
if [ "$init_state" = "0" ]; then
  echo 1 > "$NODE" 2>/dev/null
  printf '%s init=0 -> disable=1\n' "$(date '+%H:%M:%S')" >> "$LOG"
else
  echo 0 > "$NODE" 2>/dev/null
  printf '%s init=%s -> disable=0\n' "$(date '+%H:%M:%S')" "${init_state:-1}" >> "$LOG"
fi

while true; do
  logcat -b events -T 1 -v raw -s screen_toggled 2>/dev/null | while read -r state; do
    case "$state" in
      0)
        echo 1 > "$NODE" 2>/dev/null
        printf '%s state=0 -> disable=1\n' "$(date '+%H:%M:%S')" >> "$LOG"
        ;;
      1)
        echo 0 > "$NODE" 2>/dev/null
        printf '%s state=1 -> disable=0\n' "$(date '+%H:%M:%S')" >> "$LOG"
        ;;
    esac
  done
  sleep 2
done
