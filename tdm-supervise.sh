#!/bin/sh
# Keeps Twitch Drops Miner running: relaunches it whenever it exits, and on
# SIGUSR1 (sent by the restart endpoint) stops it so it can be relaunched.

MINER=/TwitchDropsMiner/TwitchDropsMiner
PID_FILE=/tmp/tdm-supervisor.pid
GRACE=${RESTART_GRACE:-20}

miner_pid=
listener_pid=
stopping=0
restart_requested=0

log() {
    echo "[supervisor] $*"
}

# True while the process exists and is not a zombie waiting to be reaped.
is_running() {
    [ -r "/proc/$1/stat" ] || return 1
    state=$(sed 's/.*) //' "/proc/$1/stat" | cut -d' ' -f1)
    [ "$state" != "Z" ]
}

# Ask the miner (and any browser it spawned) to exit, then force it.
stop_miner() {
    is_running "$miner_pid" || return 0
    kill -TERM "-$miner_pid" 2>/dev/null
    waited=0
    while is_running "$miner_pid" && [ "$waited" -lt "$GRACE" ]; do
        sleep 1
        waited=$((waited + 1))
    done
    if is_running "$miner_pid"; then
        log "Miner did not exit after ${GRACE}s, killing it"
        kill -KILL "-$miner_pid" 2>/dev/null
    fi
}

trap 'restart_requested=1' USR1
trap 'stopping=1' TERM INT

echo $$ > "$PID_FILE"

if [ -n "$RESTART_TOKEN" ]; then
    port=${RESTART_PORT:-5801}
    socat -T 10 "TCP-LISTEN:$port,reuseaddr,fork" EXEC:/usr/local/bin/tdm-restart-handler &
    listener_pid=$!
    log "Restart endpoint listening on port $port"
fi

while :; do
    restart_requested=0
    # Own process group, so a restart also takes down any spawned browser.
    setsid "$MINER" --stdlog &
    miner_pid=$!

    # wait returns early when a trapped signal arrives.
    while :; do
        wait "$miner_pid"
        status=$?
        if [ "$stopping" -eq 1 ] || [ "$restart_requested" -eq 1 ]; then
            stop_miner
        fi
        kill -0 "$miner_pid" 2>/dev/null || break
    done
    miner_pid=

    [ "$stopping" -eq 1 ] && break

    if [ "$restart_requested" -eq 1 ]; then
        log "Restart requested, relaunching miner"
    else
        log "Miner exited with status $status, relaunching in 5 seconds"
        sleep 5
        [ "$stopping" -eq 1 ] && break
    fi
done

[ -n "$listener_pid" ] && kill "$listener_pid" 2>/dev/null
rm -f "$PID_FILE"
exit 0
