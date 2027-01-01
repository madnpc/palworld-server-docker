#!/bin/bash
set -euo pipefail
image=$1
run() {
    docker run --pull=never --rm -i --network none --entrypoint bash "$@" "$image" -se
}
run <<'TEST'
test ! -e /home/steam/.mitmproxy/mitmproxy-ca.pem
test ! -e /usr/local/share/ca-certificates/mitmproxy.crt
for f in *.sh autopause/*.sh autopause/community/*.sh /usr/local/bin/{backup,restore,update}; do bash -n "$f"; done
for cmd in supercronic rcon-cli DepotDownloader knockd mitmdump; do command -v "$cmd"; done
/opt/mitmproxy-venv/bin/pip check
mitmdump --version
supercronic -version
knockd --version
TEST
run -e UPDATE_ON_BOOT=false -e ENABLE_INVADER_ENEMY=False -e LOG_FILTER_ENABLED=false -e ENABLE_PLAYER_LOGGING=false <<'TEST'
mkdir -p /palworld/steamapps
touch /palworld/steamapps/appmanifest_2394010.acf
printf '#!/bin/sh\nid -u > /palworld/ran\n' >/palworld/PalServer.sh
chmod 755 /palworld/PalServer.sh
timeout 25 ./init.sh
test "$(cat /palworld/ran)" = 1000
grep -q 'bEnableInvaderEnemy=False' /palworld/Pal/Saved/Config/LinuxServer/PalWorldSettings.ini
test "$(stat -c %a rcon.yaml)" = 600
TEST
run -e COMMUNITY=true -e AUTO_PAUSE_ENABLED=true <<'TEST'
source ./helper_functions.sh
source ./autopause/init.sh
test -s "$SSL_CERT_FILE"
test "$(stat -c %a /home/steam/.mitmproxy/mitmproxy-ca.pem)" = 600
openssl verify -CAfile "$SSL_CERT_FILE" /home/steam/.mitmproxy/mitmproxy-ca.pem
TEST
