#!/system/bin/sh
# OneOS gaming thermal trip tuner (CPU-first, GPU-last) with clean One UI restore

ACTION="${1:-}"
STAGE="${2:-/data/local/tmp/oneos}"
LOG="$STAGE/thermal_tune.log"
BEFORE="$STAGE/thermal_trips.before"
BOOTF="$STAGE/thermal_trips.boot"
GDEV="/sys/class/devfreq/3d00000.qcom,kgsl-3d0"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG" 2>/dev/null
    echo "$*"
}

is_num() {
    case "$1" in
        ''|*[!0-9]*) return 1 ;;
        *) return 0 ;;
    esac
}

save_orig() {
    node="$1"
    val="$2"
    if [ -f "$BEFORE" ] && grep -q "^${node} " "$BEFORE" 2>/dev/null; then
        return 0
    fi
    echo "$node $val" >> "$BEFORE"
}

tune_cdev_trip() {
    zglob="$1"
    ctype="$2"
    new_temp="$3"
    new_hyst="${4:-}"
    for z in /sys/class/thermal/thermal_zone*; do
        [ -d "$z" ] || continue
        zt=$(cat "$z/type" 2>/dev/null)
        eval "case \"\$zt\" in $zglob) ;; *) continue ;; esac"
        for c in "$z"/cdev[0-9]*; do
            [ -L "$c" ] || continue
            ct=$(cat "$c/type" 2>/dev/null)
            [ "$ct" = "$ctype" ] || continue
            cn=$(basename "$c")
            tp=$(cat "$z/${cn}_trip_point" 2>/dev/null)
            is_num "$tp" || continue
            tf="$z/trip_point_${tp}_temp"
            if [ -w "$tf" ]; then
                cur=$(cat "$tf" 2>/dev/null)
                if is_num "$cur" && [ "$cur" != "$new_temp" ]; then
                    save_orig "$tf" "$cur"
                    if echo "$new_temp" > "$tf" 2>/dev/null; then
                        log "tuned $zt ($(basename "$z") tp$tp temp): $cur -> $(cat "$tf" 2>/dev/null)"
                    fi
                fi
            fi
            if [ -n "$new_hyst" ]; then
                hf="$z/trip_point_${tp}_hyst"
                if [ -w "$hf" ]; then
                    curh=$(cat "$hf" 2>/dev/null)
                    if is_num "$curh" && [ "$curh" != "$new_hyst" ]; then
                        save_orig "$hf" "$curh"
                        if echo "$new_hyst" > "$hf" 2>/dev/null; then
                            log "tuned $zt ($(basename "$z") tp$tp hyst): $curh -> $(cat "$hf" 2>/dev/null)"
                        fi
                    fi
                fi
            fi
        done
    done
}

apply_tune() {
    boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
    prev_boot=""
    [ -f "$BOOTF" ] && [ ! -L "$BOOTF" ] && prev_boot=$(cat "$BOOTF" 2>/dev/null)
    if [ -z "$boot_id" ] || [ "$prev_boot" != "$boot_id" ]; then
        rm -f "$BEFORE"
        [ -n "$boot_id" ] && echo "$boot_id" > "$BOOTF"
    fi

    # Staggered CPU-first, GPU-last die-temp trip targets
    tune_cdev_trip "gpuss-*" "thermal-devfreq-0" 101000 3000
    tune_cdev_trip "pm8350_tz" "thermal-devfreq-0" 101000
    tune_cdev_trip "cpuss-*" "thermal-cpufreq-0" 90000
    tune_cdev_trip "cpu-1-*" "thermal-cluster-1-2" 88000
    tune_cdev_trip "ddr" "ddr-cdev" 94000 3000

    for k in /sys/class/kgsl/kgsl-3d0/thermal_pwrlevel /sys/class/kgsl/kgsl-3d0/max_pwrlevel /sys/class/kgsl/kgsl-3d0/throttling; do
        if [ -w "$k" ]; then
            kv=$(cat "$k" 2>/dev/null)
            if [ "$kv" != "0" ]; then
                echo 0 > "$k" 2>/dev/null && log "kgsl $(basename "$k"): $kv -> $(cat "$k" 2>/dev/null)"
            fi
        fi
    done
}

restore_gpu_max_freq() {
    if [ -r "$GDEV/available_frequencies" ] && [ -w "$GDEV/max_freq" ]; then
        gmax=$(awk '{print $1}' "$GDEV/available_frequencies" 2>/dev/null)
        if is_num "$gmax"; then
            curg=$(cat "$GDEV/max_freq" 2>/dev/null)
            if [ "$curg" != "$gmax" ]; then
                echo "$gmax" > "$GDEV/max_freq" 2>/dev/null && log "restored gpu max_freq: $curg -> $(cat "$GDEV/max_freq" 2>/dev/null)"
            fi
        fi
    fi
}

restore_tune() {
    if [ -f "$BEFORE" ] && [ ! -L "$BEFORE" ]; then
        boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
        saved_boot=$(cat "$BOOTF" 2>/dev/null)
        if [ -z "$boot_id" ] || [ "$boot_id" != "$saved_boot" ]; then
            rm -f "$BEFORE" "$BOOTF"
        else
            while read -r node val; do
                case "$node" in
                    /sys/class/thermal/thermal_zone*/trip_point_*) ;;
                    *) continue ;;
                esac
                is_num "$val" || continue
                if [ -w "$node" ]; then
                    cur=$(cat "$node" 2>/dev/null)
                    if [ "$cur" != "$val" ]; then
                        echo "$val" > "$node" 2>/dev/null && log "restored $node: $cur -> $(cat "$node" 2>/dev/null)"
                    fi
                fi
            done < "$BEFORE"
            rm -f "$BEFORE" "$BOOTF"
        fi
    fi
    restore_gpu_max_freq
}

case "$ACTION" in
    apply) apply_tune ;;
    restore) restore_tune ;;
    *) echo "Usage: $0 {apply|restore} [STAGE]" >&2; exit 1 ;;
esac
