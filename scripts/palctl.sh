#!/bin/bash
# CLI and container entrypoint. Only start supervises the game.
set -eu
cd /home/steam/server
case "$(basename "$0")" in
    backup) set -- backup "$@" ;;
    restore) set -- saves restore "$@" ;;
    update) set -- update "$@" ;;
esac
if [ "$#" = 0 ]; then set -- start; fi
case "$1" in
    start)
        [ "$#" = 1 ] || exit 2
        exec ./init.sh ;;
    help|-h|--help)
        echo "palctl start | update {install,check,apply,repair} | backup {create,list,verify FILE,prune DAYS [--confirm]} | saves {list,flush,restore FILE --confirm}"
        exit 0 ;;
    update|backup|saves) ;;
    *) echo "Unknown command. See palctl help." >&2; exit 2 ;;
esac
if [[ "$1" = update && "${2:-check}" =~ ^(apply|repair|install)$ ]] && ! command -v DepotDownloader >/dev/null; then
    echo "Use the maintenance image for downloads: docker compose run --rm maintenance update $2" >&2
    exit 2
fi
if [ "$(id -u)" = 0 ]; then
    if [ "$1" = update ] && [ "${2:-}" = install ]; then
        # An empty Docker volume is normally owned by root.
        ./prepare-user.sh init
    else
        ./prepare-user.sh existing
    fi
    exec setpriv --reuid=steam --regid=steam --init-groups ./palctl.sh "$@"
fi
umask 077
case "$1" in
    update) shift; exec python3 server_install.py "$@" ;;
    backup|saves) exec python3 storage.py "$@" ;;
esac
