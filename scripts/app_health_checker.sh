#!/usr/bin/env bash
# Application Health Checker — polls a list of HTTP endpoints and reports
# whether each is "up" (2xx/3xx) or "down" (4xx/5xx/unreachable).

set -euo pipefail

# ── Configuration ─────────────────────────────────────────────────────────────
# Space- or newline-separated list of URLs to monitor.
# Override via TARGETS env var or pass as CLI arguments.
DEFAULT_TARGETS=(
    "http://localhost:4499"
)

INTERVAL="${INTERVAL:-60}"         # seconds between checks (used in --watch mode)
TIMEOUT="${TIMEOUT:-10}"           # curl connect + read timeout in seconds
LOG_FILE="${LOG_FILE:-/var/log/app_health.log}"

# ── Helpers ───────────────────────────────────────────────────────────────────
ts()    { date '+%Y-%m-%d %H:%M:%S'; }
log()   {
    local level="$1"; shift
    local line="[$(ts)] [${level}] $*"
    echo "${line}"
    echo "${line}" >> "${LOG_FILE}" 2>/dev/null || true
}
info()  { log "INFO"  "$@"; }
alert() { log "ALERT" "$@"; }
ok()    { log "OK"    "$@"; }

# ── Check a single URL ────────────────────────────────────────────────────────
check_url() {
    local url="$1"
    local http_code response_time

    # -o /dev/null  — discard body
    # -s            — silent (no progress)
    # -w            — write-out format for code + time
    # --max-time    — overall cap
    local raw
    raw=$(curl -s -o /dev/null \
        --max-time "${TIMEOUT}" \
        --connect-timeout "${TIMEOUT}" \
        -w "%{http_code} %{time_total}" \
        "${url}" 2>&1) || true

    http_code=$(echo "${raw}" | awk '{print $1}')
    response_time=$(echo "${raw}" | awk '{print $2}')

    # curl returns "000" when it cannot connect
    if [[ -z "${http_code}" || "${http_code}" == "000" ]]; then
        alert "DOWN  ${url} — unreachable (timeout or connection refused)"
        return 1
    fi

    local code_int="${http_code}"
    if (( code_int >= 200 && code_int < 400 )); then
        ok    "UP    ${url} — HTTP ${http_code} (${response_time}s)"
        return 0
    else
        alert "DOWN  ${url} — HTTP ${http_code} (${response_time}s)"
        return 1
    fi
}

# ── Run one pass over all targets ─────────────────────────────────────────────
run_checks() {
    local targets=("$@")
    local up=0 down=0

    info "--- Health check pass at $(ts) ---"
    for url in "${targets[@]}"; do
        if check_url "${url}"; then
            (( up++ )) || true
        else
            (( down++ )) || true
        fi
    done

    local total=$(( up + down ))
    info "Summary: ${up}/${total} endpoints UP, ${down}/${total} DOWN"
    info "Log: ${LOG_FILE}"
    echo ""
}

# ── Main ──────────────────────────────────────────────────────────────────────
main() {
    local watch_mode=false
    local targets=()

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --watch|-w) watch_mode=true; shift ;;
            --interval|-i) INTERVAL="$2"; shift 2 ;;
            --timeout|-t) TIMEOUT="$2"; shift 2 ;;
            --log|-l) LOG_FILE="$2"; shift 2 ;;
            -h|--help)
                echo "Usage: $0 [--watch] [--interval N] [--timeout N] [--log FILE] [URL ...]"
                exit 0 ;;
            *) targets+=("$1"); shift ;;
        esac
    done

    # Fall back to env var, then defaults
    if [[ ${#targets[@]} -eq 0 ]]; then
        if [[ -n "${TARGETS:-}" ]]; then
            read -r -a targets <<< "${TARGETS}"
        else
            targets=("${DEFAULT_TARGETS[@]}")
        fi
    fi

    if "${watch_mode}"; then
        info "Watch mode: checking every ${INTERVAL}s. Ctrl-C to stop."
        while true; do
            run_checks "${targets[@]}"
            sleep "${INTERVAL}"
        done
    else
        run_checks "${targets[@]}"
    fi
}

main "$@"
