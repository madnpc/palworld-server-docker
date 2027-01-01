#!/bin/bash

#-------------------------------
# launch proxy
#-------------------------------
if isTrue "${COMMUNITY}" && isTrue "${AUTO_PAUSE_ENABLED}" && PlayerLogging_isEnabled; then
    LogAction "AUTO PAUSE with Community"

    # Generate a container-local CA only for this opt-in proxy. Never bake its key into a layer.
    ca_dir=/home/steam/.mitmproxy
    if ! (
        set -eu
        umask 077
        mkdir -p "$ca_dir" || exit 1
        tmp=$(mktemp -d) || exit 1
        trap 'rm -f "$tmp/key" "$tmp/cert"; rmdir "$tmp"' EXIT
        openssl req -x509 -newkey rsa:3072 -nodes -days 365 -subj "/CN=Palworld local proxy" \
            -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign \
            -keyout "$tmp/key" -out "$tmp/cert" || exit 1
        cat "$tmp/key" "$tmp/cert" > "$ca_dir/mitmproxy-ca.pem" || exit 1
        cat /etc/ssl/certs/ca-certificates.crt "$tmp/cert" > "$ca_dir/bundle.pem" || exit 1
    ); then
        LogError "Failed to prepare local proxy certificate."
        exit 1
    fi

    LogInfo "Launch proxy."
    MITMPROXY_ADDONS_DIR="/home/steam/server/autopause/community/addons"
    IGNORE_HOSTS="api.steamcmd.net,discord.com"
    IGNORE_HOSTS_PATTERN=$(echo "$IGNORE_HOSTS" | tr ',' '\n' | sed 's/\./\\./g' | paste -sd '|' -)
    MITMPROXY_OPTIONS=(
        "--set" "block_global=false"
        "--listen-host" "127.0.0.1"
        "--ignore-hosts" "^(${IGNORE_HOSTS_PATTERN})\$"
        "-s" "${MITMPROXY_ADDONS_DIR}/PalCommCapture.py"
    )
    if isTrue "${AUTO_PAUSE_DEBUG}"; then
        mitmweb --web-host 127.0.0.1 "${MITMPROXY_OPTIONS[@]}" &
        LogInfo "Web Interface URL: http://localhost:8081/"
    else
        mitmdump "${MITMPROXY_OPTIONS[@]}" > /var/log/mitmdump.log &
    fi

    proxy_pid=$!
    deadline=$((SECONDS + 30))
    until (echo > /dev/tcp/127.0.0.1/8080) 2>/dev/null; do
        if ! kill -0 "$proxy_pid" 2>/dev/null || (( SECONDS >= deadline )); then
            LogError "Community proxy failed to start."
            exit 1
        fi
        sleep 0.5
    done
    LogInfo "Proxy initialized."
    if [ "$(id -u)" -eq 0 ]; then
        chown -R "${PUID}:${PGID}" "/home/steam/.mitmproxy"
    fi

    LogInfo "Using proxy now."
    export SSL_CERT_FILE="$ca_dir/bundle.pem"
    export CURL_CA_BUNDLE="$SSL_CERT_FILE"
    export http_proxy="localhost:8080"
    export https_proxy="localhost:8080"
    export no_proxy="localhost,127.0.0.1,::1,192.168.0.0/16,172.16.0.0/12,10.0.0.0/8,.local,${IGNORE_HOSTS}"
fi
