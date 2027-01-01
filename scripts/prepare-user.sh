#!/bin/bash
set -eu
[[ "$PUID" =~ ^[1-9][0-9]*$ && "$PGID" =~ ^[1-9][0-9]*$ ]] || exit 1
if [[ "$(id -u steam)" != "$PUID" || "$(id -g steam)" != "$PGID" ]]; then
    groupmod -o -g "$PGID" steam
    usermod -o -u "$PUID" steam
    chown -R steam:steam /home/steam
fi
if [[ "$1" = init ]]; then
    mkdir -p /palworld
    chown steam:steam /palworld
fi
