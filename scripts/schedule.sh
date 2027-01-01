#!/bin/bash
# Scheduled work runs as steam. Updates are advisory only.
set -eu
shopt -s nocasematch
tab=/home/steam/server/crontab
: > "$tab"
job() {
    # Do not interpret arbitrary shell text from cron environment variables.
    [[ $1 =~ ^[0-9*/,-]+([[:blank:]]+[0-9*/,-]+){4}$ ]] || {
        echo "Expected a numeric five-field cron expression" >&2
        exit 1
    }
    printf '%s %s\n' "$1" "$2" >> "$tab"
}
if [[ "$BACKUP_ENABLED" = true ]]; then
    command="palctl backup create"
    if [[ "$DELETE_OLD_BACKUPS" = true && "$OLD_BACKUP_DAYS" =~ ^[1-9][0-9]*$ ]]; then
        command+=" && palctl backup prune $OLD_BACKUP_DAYS --confirm"
    fi
    job "$BACKUP_CRON_EXPRESSION" "$command"
fi
if [[ "$AUTO_UPDATE_ENABLED" = true ]]; then
    job "$AUTO_UPDATE_CRON_EXPRESSION" 'palctl update check || test $? -eq 1'
fi
if [[ "$AUTO_REBOOT_ENABLED" = true && "$REST_API_ENABLED" = true ]]; then
    job "$AUTO_REBOOT_CRON_EXPRESSION" 'bash /home/steam/server/auto_reboot.sh'
fi
if [ -s "$tab" ]; then
    supercronic -quiet -test -no-reap "$tab"
    exec supercronic -passthrough-logs -no-reap "$tab"
fi
