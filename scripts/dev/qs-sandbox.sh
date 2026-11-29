# Sourced by run-qs-tests.sh and check-widget.sh: watch and stop a sandboxed
# `setsid qs` run. Both poll the log file instead of piping `tail -f` into
# grep: that pipeline only ends when tail writes again after grep has quit,
# so a run whose last line is RESULT waited out the whole timeout.

# Return once $2 holds a "RESULT:" line, process $1 has exited, or $3 seconds
# have passed, whichever is first.
await_result() {
    local pid=$1 log=$2 deadline=$((SECONDS + $3))
    while kill -0 "$pid" 2>/dev/null && ((SECONDS < deadline)); do
        grep -q 'RESULT:' "$log" 2>/dev/null && return 0
        sleep 0.1
    done
}

# Stop the process group $1 leads (qs and its D-Bus daemon): TERM, then KILL
# whatever is still there after 3 s, so a qs stuck on exit can't hang the run.
stop_group() {
    local pid=$1 i
    kill -TERM -- "-$pid" 2>/dev/null || true
    for ((i = 0; i < 30; i++)); do
        kill -0 -- "-$pid" 2>/dev/null || break
        sleep 0.1
    done
    kill -KILL -- "-$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}
