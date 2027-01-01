#!/bin/bash
# shellcheck source=scripts/helper_functions.sh
source "/home/steam/server/helper_functions.sh"

if isTrue "$AUTO_PAUSE_ENABLED" && ! command -v knockd >/dev/null; then
    LogError "AUTO_PAUSE_ENABLED requires the -full image."
    exit 2
fi
if isTrue "$RCON_ENABLED" && ! command -v rcon-cli >/dev/null; then
    LogError "RCON_ENABLED requires the -full image. REST API is available in the slim image."
    exit 2
fi

if [ "${LOG_FILTER_ENABLED,,}" = true ]; then
    # Remove old FIFO to prevent deadlock on restart
    rm -f "${PalServerLog_fifo}"
    exec > >(python3 /home/steam/server/pal_logger.py) 2>&1
fi

# Shared data lock permits online backups, but excludes maintenance.
exec 8</palworld || exit 2
flock -sn 8 || { LogError "Maintenance in progress."; exit 1; }
if [ "$(id -u)" = 0 ]; then
    ./prepare-user.sh existing || exit 1
elif [ "$(id -g)" = 0 ]; then
    exit 1
fi
if [ ! -d /palworld/Pal ]; then
    LogError "Local installation missing. Run palctl update install first."
    exit 2
fi
exec 9</palworld/Pal || exit 1
flock -n 9 || { LogError "Already running."; exit 1; }

# shellcheck source=scripts/autopause/init.sh
source "/home/steam/server/autopause/init.sh"

# shellcheck disable=SC2317
term_handler() {
    autopause stop "term_handler"

  DiscordMessage "Shutdown" "${DISCORD_PRE_SHUTDOWN_MESSAGE}" "in-progress" "${DISCORD_PRE_SHUTDOWN_MESSAGE_ENABLED}" "${DISCORD_PRE_SHUTDOWN_MESSAGE_URL}"

    if ! shutdown_server; then
        # Does not save
        kill -SIGTERM "$(pidof PalServer-Linux-Shipping)"
    fi

    tail --pid="$killpid" -f 2>/dev/null
}

trap 'term_handler' SIGTERM

if [[ "$(id -u)" -eq 0 ]]; then
    su steam -c ./start.sh &
else
    ./start.sh &
fi
# Process ID of su
killpid="$!"
wait "$killpid"
server_status=$?

exit "$server_status"
