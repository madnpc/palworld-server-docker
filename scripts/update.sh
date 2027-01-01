#!/bin/bash
# shellcheck source=scripts/helper_functions.sh
source "/home/steam/server/helper_functions.sh"

# Scheduled and manual requests share the same version check.
exec 9>>/palworld/.update-lock
flock -n 9 || exit 1
python3 /home/steam/server/server_install.py check
case $? in
    0) ;;
    1) exit 0 ;;
    *) LogWarn "Update check failed; keeping the running server."; exit 2 ;;
esac

if [ "${REST_API_ENABLED,,}" != true ]; then
    LogWarn "An update is available however auto updating without REST API is not supported"
    DiscordMessage "Update" "An update is available however auto updating without REST API is not supported" "warn"
    exit 1
fi

if [[ "${AUTO_UPDATE_WARN_MINUTES}" =~ ^[0-9]+$ ]]; then
    DiscordMessage "Update" "Server will update in ${AUTO_UPDATE_WARN_MINUTES} minutes"
fi

countdown_message "${AUTO_UPDATE_WARN_MINUTES}" "Server will update"
countdown_exit_code=$?
case "${countdown_exit_code}" in
    0 )
        backup || exit 1
        # The startup process consumes this request once and verifies the version again.
        touch /palworld/.update-request || exit 1
        if ! shutdown_server; then
            rm -f /palworld/.update-request
            exit 1
        fi
        ;;
    1 )
        LogWarn "Unable to auto update, the server is not empty and AUTO_UPDATE_WARN_MINUTES is empty."
        exit 1
        ;;
    2 )
        LogWarn "Unable to auto update, the server is not empty and AUTO_UPDATE_WARN_MINUTES is not an integer: ${AUTO_UPDATE_WARN_MINUTES}"
        exit 1
        ;;
esac
