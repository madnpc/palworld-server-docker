ARG VARIANT=slim
FROM golang:1.25.12-alpine@sha256:56961d79ea8129efddcc0b8643fd8a5416b4e6228cfd477e3fd61deb2672c587 AS rcon-cli_builder

ENV RCON_VERSION=0.10.3 GOTOOLCHAIN=local

WORKDIR /build

# install rcon
SHELL ["/bin/ash", "-o", "pipefail", "-c"]

ENV CGO_ENABLED=0
RUN wget -q https://github.com/gorcon/rcon-cli/archive/refs/tags/v${RCON_VERSION}.tar.gz -O rcon.tar.gz \
    && echo e871753e970300ff4fade6bc7e39eb086fd7a87c772657870b071b9e5f0468fe rcon.tar.gz | sha256sum -c - \
    && tar -xzvf rcon.tar.gz \
    && rm rcon.tar.gz \
    && mv rcon-cli-${RCON_VERSION}/* ./ \
    && rm -rf rcon-cli-${RCON_VERSION} \
    && go mod download && go mod verify && go build -mod=readonly -trimpath ./cmd/gorcon

FROM cm2network/steamcmd:root-trixie@sha256:e6b6b3503bf0e41feafe12dc709c90151afba193e1292cac55d28a7d470b1493 AS base-amd64
# Ignoring --platform=arm64 as this is required for the multi-arch build to continue to work on amd64 hosts
# hadolint ignore=DL3029
FROM --platform=arm64 sonroyaalmerol/steamcmd-arm64:root-trixie-2026-06-07@sha256:550faa563cf0fb376e3642eacb13c6f7db4ef3ca18b3635fe60de122072f52a5 AS base-arm64
ARG TARGETARCH
# Ignoring the lack of a tag here because the tag is defined in the above FROM lines
# and hadolint isn't aware of those.
# hadolint ignore=DL3006
FROM base-${TARGETARCH} AS full-deps

# Only the immutable snapshot source is used. APT still verifies Debian signatures.
COPY locks/debian.list /tmp/debian.list
RUN set -eu; \
    apt_snapshot() { apt-get -o Dir::Etc::SourceList=/tmp/debian.list -o Dir::Etc::SourceParts=- -o Acquire::Retries=3 -o APT::Update::Error-Mode=any "$@"; }; \
    apt_snapshot update && apt_snapshot install -y --no-install-recommends \
    procps \
    wget \
    gettext-base \
    xdg-user-dirs \
    jo \
    jq \
    netcat-traditional \
    unzip \
    libcap2-bin libpcap0.8 \
    ca-certificates \
    python3 python3-venv libicu76 openssl \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

ARG TARGETARCH
COPY locks/mitmproxy-*.txt /tmp/
RUN python3 -m venv /opt/mitmproxy-venv \
    && /opt/mitmproxy-venv/bin/pip install --disable-pip-version-check --no-cache-dir --only-binary=:all: --require-hashes -r "/tmp/mitmproxy-$TARGETARCH.txt" \
    && /opt/mitmproxy-venv/bin/pip check \
    && ln -s /opt/mitmproxy-venv/bin/mitmproxy /usr/local/bin/ \
    && ln -s /opt/mitmproxy-venv/bin/mitmdump /usr/local/bin/ \
    && ln -s /opt/mitmproxy-venv/bin/mitmweb /usr/local/bin/

# install rcon and supercronic
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

COPY --from=rcon-cli_builder /build/gorcon /usr/bin/rcon-cli

COPY locks/tools-*.sha256 /tmp/
RUN set -eu; \
    case "$TARGETARCH" in amd64) cpu=x64 ;; arm64) cpu=arm64 ;; *) exit 1 ;; esac; \
    cd /tmp; \
    wget -q "https://github.com/aptible/supercronic/releases/download/v0.2.46/supercronic-linux-$TARGETARCH" -O supercronic; \
    wget -q "https://github.com/SteamRE/DepotDownloader/releases/download/DepotDownloader_3.4.0/DepotDownloader-linux-$cpu.zip" -O DepotDownloader.zip; \
    wget -q "https://github.com/Metalcape/knock/releases/download/0.8.1/knock-0.8.1-$TARGETARCH.tar.gz" -O knock.tar.gz; \
    sha256sum --strict -c "tools-$TARGETARCH.sha256"; \
    install -m 0755 supercronic /usr/local/bin/; \
    unzip -q DepotDownloader.zip DepotDownloader; \
    install -m 0755 DepotDownloader /usr/local/bin/; \
    tar -xf knock.tar.gz -C /usr/local/; \
    rm supercronic DepotDownloader.zip DepotDownloader knock.tar.gz; \
    ln -s /usr/local/sbin/knockd /usr/sbin/knockd; \
    setcap cap_net_raw=ep /usr/local/sbin/knockd; \
    find /usr/lib -name 'libpcap.so.0.8' -execdir cp '{}' libpcap.so.1 \;

# The normal AMD64 server only needs the 64-bit Steam client library.
FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS slim-deps
ARG TARGETARCH
RUN test "$TARGETARCH" = amd64 || { echo "Use --build-arg VARIANT=full for ARM64" >&2; exit 1; }
COPY --from=base-amd64 /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY locks/debian.list /tmp/debian.list
RUN set -eu; \
    apt_snapshot() { apt-get -o Acquire::https::CaInfo=/etc/ssl/certs/ca-certificates.crt -o Dir::Etc::SourceList=/tmp/debian.list -o Dir::Etc::SourceParts=- -o Acquire::Retries=3 -o APT::Update::Error-Mode=any "$@"; }; \
    apt_snapshot update; \
    apt_snapshot install -y --no-install-recommends \
        ca-certificates curl gettext-base jo jq netcat-traditional procps python3 tzdata xdg-user-dirs; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd -g 1000 steam; \
    useradd -u 1000 -g steam -m -s /bin/bash steam
ENV LANG=C.UTF-8 USER=steam HOMEDIR=/home/steam PYTHONDONTWRITEBYTECODE=1
COPY --chown=steam:steam --from=base-amd64 /home/steam/steamcmd/linux64/steamclient.so /home/steam/.steam/sdk64/steamclient.so
COPY locks/tools-amd64.sha256 /tmp/tools-amd64.sha256
RUN set -eu; cd /tmp; \
    curl -fsSL --retry 3 -o supercronic https://github.com/aptible/supercronic/releases/download/v0.2.46/supercronic-linux-amd64; \
    grep '  supercronic$' tools-amd64.sha256 | sha256sum --strict -c -; \
    install -m 0755 supercronic /usr/local/bin/; rm supercronic

# Keep the shared entrypoint, defaults and CLI identical across variants.
FROM ${VARIANT}-deps AS app
LABEL name="madnpc/palworld-server-docker" \
    org.opencontainers.image.authors="madnpc, Thijs van Loef" \
    org.opencontainers.image.source="https://github.com/madnpc/palworld-server-docker"

# hadolint ignore=DL3044
ENV HOME=/home/steam \
    PORT= \
    PUID=1000 \
    PGID=1000 \
    PLAYERS= \
    MULTITHREADING=false \
    COMMUNITY=false \
    PUBLIC_IP= \
    PUBLIC_PORT= \
    SERVER_PASSWORD= \
    SERVER_NAME= \
    ADMIN_PASSWORD= \
    RCON_ENABLED=false \
    RCON_PORT=25575 \
    QUERY_PORT=27015 \
    REST_API_ENABLED=true \
    REST_API_PORT=8212 \
    TZ=UTC \
    SERVER_DESCRIPTION= \
    BACKUP_ENABLED=true \
    DELETE_OLD_BACKUPS=false \
    OLD_BACKUP_DAYS=30 \
    BACKUP_CRON_EXPRESSION="0 0 * * *" \
    AUTO_UPDATE_ENABLED=false \
    AUTO_UPDATE_CRON_EXPRESSION="0 * * * *" \
    AUTO_REBOOT_ENABLED=false \
    AUTO_REBOOT_WARN_MINUTES=5 \
    AUTO_REBOOT_EVEN_IF_PLAYERS_ONLINE=false \
    AUTO_REBOOT_CRON_EXPRESSION="0 0 * * *" \
    AUTO_PAUSE_ENABLED=false \
    AUTO_PAUSE_TIMEOUT_EST=180 \
    AUTO_PAUSE_LOG=true \
    AUTO_PAUSE_DEBUG=false \
    DISCORD_SUPPRESS_NOTIFICATIONS= \
    DISCORD_WEBHOOK_URL= \
    DISCORD_CONNECT_TIMEOUT=30 \
    DISCORD_MAX_TIMEOUT=30 \
    DISCORD_PRE_UPDATE_BOOT_MESSAGE="Server is updating..." \
    DISCORD_PRE_UPDATE_BOOT_MESSAGE_URL= \
    DISCORD_PRE_UPDATE_BOOT_MESSAGE_ENABLED=true \
    DISCORD_POST_UPDATE_BOOT_MESSAGE="Server update complete!" \
    DISCORD_POST_UPDATE_BOOT_MESSAGE_URL= \
    DISCORD_POST_UPDATE_BOOT_MESSAGE_ENABLED=true \
    DISCORD_PRE_START_MESSAGE="Server has been started!" \
    DISCORD_PRE_START_MESSAGE_URL= \
    DISCORD_PRE_START_MESSAGE_ENABLED=true \
    DISCORD_PRE_SHUTDOWN_MESSAGE="Server is shutting down..." \
    DISCORD_PRE_SHUTDOWN_MESSAGE_URL= \
    DISCORD_PRE_SHUTDOWN_MESSAGE_ENABLED=true \
    DISCORD_POST_SHUTDOWN_MESSAGE="Server has been stopped!" \
    DISCORD_POST_SHUTDOWN_MESSAGE_URL= \
    DISCORD_POST_SHUTDOWN_MESSAGE_ENABLED=true \
    DISCORD_PLAYER_JOIN_MESSAGE="player_name has joined Palworld!" \
    DISCORD_PLAYER_JOIN_MESSAGE_URL= \
    DISCORD_PLAYER_JOIN_MESSAGE_ENABLED=true \
    DISCORD_PLAYER_LEAVE_MESSAGE="player_name has left Palworld." \
    DISCORD_PLAYER_LEAVE_MESSAGE_URL= \
    DISCORD_PLAYER_LEAVE_MESSAGE_ENABLED=true \
    DISCORD_PRE_BACKUP_MESSAGE="Creating backup..." \
    DISCORD_PRE_BACKUP_MESSAGE_URL= \
    DISCORD_PRE_BACKUP_MESSAGE_ENABLED=true \
    DISCORD_POST_BACKUP_MESSAGE="Backup created at file_path" \
    DISCORD_POST_BACKUP_MESSAGE_URL= \
    DISCORD_POST_BACKUP_MESSAGE_ENABLED=true \
    DISCORD_PRE_BACKUP_DELETE_MESSAGE="Removing backups older than old_backup_days days" \
    DISCORD_PRE_BACKUP_DELETE_MESSAGE_URL= \
    DISCORD_PRE_BACKUP_DELETE_MESSAGE_ENABLED=true \
    DISCORD_POST_BACKUP_DELETE_MESSAGE="Removed backups older than old_backup_days days" \
    DISCORD_POST_BACKUP_DELETE_MESSAGE_URL= \
    DISCORD_POST_BACKUP_DELETE_MESSAGE_ENABLED=true \
    DISCORD_ERR_BACKUP_DELETE_MESSAGE="Unable to delete old backups, OLD_BACKUP_DAYS is not an integer. OLD_BACKUP_DAYS=old_backup_days" \
    DISCORD_ERR_BACKUP_DELETE_MESSAGE_URL= \
    DISCORD_ERR_BACKUP_DELETE_MESSAGE_ENABLED=true \
    ENABLE_PLAYER_LOGGING=true \
    PLAYER_LOGGING_POLL_PERIOD=5 \
    ARM64_DEVICE=generic \
    DISABLE_GENERATE_ENGINE=true \
    CROSSPLAY_PLATFORMS="(Steam,Xbox,PS5,Mac)" \
    USE_DEPOT_DOWNLOADER=false \
    INSTALL_BETA_INSIDER=false \
    LOG_FILTER_ENABLED=true \
    LOG_FORMAT_TYPE=default

# Sane Box64 config defaults
# hadolint ignore=DL3044
ENV BOX64_DYNAREC_STRONGMEM=1 \
    BOX64_DYNAREC_BIGBLOCK=1 \
    BOX64_DYNAREC_SAFEFLAGS=1 \
    BOX64_DYNAREC_FASTROUND=1 \
    BOX64_DYNAREC_FASTNAN=1 \
    BOX64_DYNAREC_X87DOUBLE=0

# Passed from Github Actions
ARG GIT_VERSION_TAG=2.4.2-madnpc.5

COPY ./scripts /home/steam/server/

RUN chmod -R go-w /home/steam/server && chmod +x /home/steam/server/*.sh && \
    for cmd in palctl backup update restore; do ln -s /home/steam/server/palctl.sh /usr/local/bin/$cmd; done && \
    ln -sf /home/steam/server/rest_api.sh /usr/local/bin/rest-cli

# AUTO_PAUSE
RUN chmod +x /home/steam/server/autopause/*.sh && \
    ln -sf /home/steam/server/autopause/autopause.sh /usr/local/bin/autopause && \
    ln -sf /home/steam/server/autopause/knockd-ctl.sh /usr/local/sbin/knockd-ctl

WORKDIR /home/steam/server

# Make GIT_VERSION_TAG file to be able to check the version
RUN echo "$GIT_VERSION_TAG" > GIT_VERSION_TAG

RUN touch rcon.yaml crontab && \
    mkdir -p /home/steam/Steam/package && \
    chown steam:steam /home/steam/Steam/package && \
    rm -rf /tmp/dumps && \
    chmod 600 rcon.yaml crontab && \
    chown steam:steam -R /home/steam/server

HEALTHCHECK --start-period=5m \
    CMD pgrep "PalServer-Linux" > /dev/null || exit 1

EXPOSE ${PORT} ${RCON_PORT}
ENTRYPOINT ["/usr/local/bin/palctl"]
CMD ["start"]

# Offline maintenance adds only DepotDownloader and ICU to the runtime layers.
FROM app AS maintenance
RUN set -eu; cd /tmp; \
    apt_snapshot() { apt-get -o Acquire::https::CaInfo=/etc/ssl/certs/ca-certificates.crt -o Dir::Etc::SourceList=/tmp/debian.list -o Dir::Etc::SourceParts=- -o Acquire::Retries=3 -o APT::Update::Error-Mode=any "$@"; }; \
    apt_snapshot update; \
    apt_snapshot install -y --no-install-recommends libicu76; \
    rm -rf /var/lib/apt/lists/*; \
    curl -fsSL --retry 3 -o DepotDownloader.zip https://github.com/SteamRE/DepotDownloader/releases/download/DepotDownloader_3.4.0/DepotDownloader-linux-x64.zip; \
    grep '  DepotDownloader.zip$' tools-amd64.sha256 | sha256sum --strict -c -; \
    python3 -c 'import zipfile; zipfile.ZipFile("DepotDownloader.zip").extract("DepotDownloader")'; \
    install -m 0755 DepotDownloader /usr/local/bin/; rm DepotDownloader DepotDownloader.zip
ENV USE_DEPOT_DOWNLOADER=true
HEALTHCHECK NONE
CMD ["update", "check"]

FROM app AS runtime
