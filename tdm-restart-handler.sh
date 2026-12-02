#!/bin/sh
# Handles one HTTP request on the restart port (spawned per connection by socat).
# GET or POST /restart with the token as ?token=... or "Authorization: Bearer ..."
# asks the supervisor to restart the miner.

set -f
PID_FILE=/tmp/tdm-supervisor.pid
CR=$(printf '\r')

respond() {
    body="$2"
    printf 'HTTP/1.1 %s\r\nContent-Type: text/plain\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s\n' \
        "$1" "$((${#body} + 1))" "$body"
    exit 0
}

log() {
    echo "[restart] ${SOCAT_PEERADDR:-unknown}: $*" >&2
}

IFS=' ' read -r method target _ || exit 0
method=${method%"$CR"}
target=${target%"$CR"}

auth=
while IFS= read -r line; do
    line=${line%"$CR"}
    [ -z "$line" ] && break
    case $line in
        [Aa]uthorization:*)
            auth=${line#*:}
            auth=${auth# }
            ;;
    esac
done

path=${target%%\?*}
query=
case $target in
    *\?*) query=${target#*\?} ;;
esac

case $path in
    /restart | /restart/) ;;
    *) respond "404 Not Found" "Not found" ;;
esac

case $method in
    GET | POST) ;;
    *) respond "405 Method Not Allowed" "Use GET or POST" ;;
esac

token=
case $auth in
    Bearer\ * | bearer\ *) token=${auth#* } ;;
esac
if [ -z "$token" ]; then
    IFS='&'
    for pair in $query; do
        case $pair in
            token=*) token=${pair#token=} ;;
        esac
    done
    unset IFS
fi

if [ -z "$RESTART_TOKEN" ] || [ "$token" != "$RESTART_TOKEN" ]; then
    log "rejected (bad or missing token)"
    respond "401 Unauthorized" "Invalid or missing token"
fi

if ! kill -USR1 "$(cat "$PID_FILE" 2>/dev/null)" 2>/dev/null; then
    log "accepted, but the supervisor is not running"
    respond "503 Service Unavailable" "Supervisor not running"
fi

log "accepted, restarting miner"
respond "202 Accepted" "Restarting Twitch Drops Miner"
