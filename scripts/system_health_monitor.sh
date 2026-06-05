#!/usr/bin/env bash
# System Health Monitor — checks CPU, memory, disk, and processes;
# logs alerts when any metric exceeds its threshold.

set -euo pipefail

# ── Thresholds ────────────────────────────────────────────────────────────────
CPU_THRESHOLD=80       # percent
MEM_THRESHOLD=80       # percent
DISK_THRESHOLD=85      # percent (per mount)
ZOMBIE_THRESHOLD=10    # zombie process count

LOG_FILE="${LOG_FILE:-/var/log/system_health.log}"

# ── Helpers ───────────────────────────────────────────────────────────────────
log() {
    local level="$1"; shift
    local msg="$*"
    local ts; ts=$(date '+%Y-%m-%d %H:%M:%S')
    local line="[${ts}] [${level}] ${msg}"
    echo "${line}"
    echo "${line}" >> "${LOG_FILE}" 2>/dev/null || true
}

alert() { log "ALERT" "$@"; }
info()  { log "INFO"  "$@"; }

# ── CPU ───────────────────────────────────────────────────────────────────────
check_cpu() {
    # idle% from the first cpu line in /proc/stat, averaged over 1 second
    local cpu_idle
    cpu_idle=$(top -bn2 -d1 | grep "Cpu(s)" | tail -1 | \
               awk '{for(i=1;i<=NF;i++) if($i~/%id/) {gsub(/%id,?/,"",$i); print $i}}')
    # fallback using vmstat
    if [[ -z "${cpu_idle}" ]]; then
        cpu_idle=$(vmstat 1 2 | tail -1 | awk '{print $15}')
    fi
    local cpu_used; cpu_used=$(echo "100 - ${cpu_idle}" | bc)
    # strip decimal for integer compare
    local cpu_int; cpu_int=${cpu_used%.*}

    info "CPU usage: ${cpu_used}%"
    if (( cpu_int >= CPU_THRESHOLD )); then
        alert "CPU usage ${cpu_used}% exceeds threshold of ${CPU_THRESHOLD}%"
    fi
}

# ── Memory ────────────────────────────────────────────────────────────────────
check_memory() {
    local total used free buffers cache available
    read -r total used free buffers _ <<< "$(awk '/^Mem:/{print $2,$3,$4,$5,$6}' <(free -m))"
    local mem_pct; mem_pct=$(awk "BEGIN{printf \"%.1f\", ($used/$total)*100}")
    local mem_int=${mem_pct%.*}

    info "Memory usage: ${used}MiB / ${total}MiB (${mem_pct}%)"
    if (( mem_int >= MEM_THRESHOLD )); then
        alert "Memory usage ${mem_pct}% exceeds threshold of ${MEM_THRESHOLD}%"
    fi
}

# ── Disk ──────────────────────────────────────────────────────────────────────
check_disk() {
    while IFS= read -r line; do
        local pct mount
        pct=$(echo "${line}" | awk '{print $5}' | tr -d '%')
        mount=$(echo "${line}" | awk '{print $6}')
        info "Disk ${mount}: ${pct}% used"
        if (( pct >= DISK_THRESHOLD )); then
            alert "Disk ${mount} usage ${pct}% exceeds threshold of ${DISK_THRESHOLD}%"
        fi
    done < <(df -h --output=source,size,used,avail,pcent,target | tail -n +2 | grep -v tmpfs)
}

# ── Processes ─────────────────────────────────────────────────────────────────
check_processes() {
    local total zombie
    total=$(ps aux --no-headers | wc -l)
    zombie=$(ps aux --no-headers | awk '$8=="Z"' | wc -l)

    info "Running processes: ${total} (zombies: ${zombie})"
    if (( zombie >= ZOMBIE_THRESHOLD )); then
        alert "Zombie process count ${zombie} exceeds threshold of ${ZOMBIE_THRESHOLD}"
    fi

    # top 5 CPU consumers
    info "Top 5 CPU consumers:"
    ps aux --no-headers --sort=-%cpu | head -5 | \
        awk '{printf "  PID=%-6s CPU=%-5s MEM=%-5s CMD=%s\n", $2, $3, $4, $11}' | \
        while IFS= read -r l; do info "${l}"; done
}

# ── Main ──────────────────────────────────────────────────────────────────────
main() {
    info "==============================="
    info "System Health Check Starting"
    info "==============================="

    check_cpu
    check_memory
    check_disk
    check_processes

    info "Health check complete. Log: ${LOG_FILE}"
}

main
