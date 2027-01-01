#!/bin/bash
set -euo pipefail
image=$1
docker run --pull=never --rm -i --network none --entrypoint python3 "$image" - < "$(dirname "$0")/test-startup.py"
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
mkdir -p /palworld/Pal/Binaries/Linux
cp /bin/true /palworld/Pal/Binaries/Linux/PalServer-Linux-Shipping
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
# Real entrypoint, dummy game, failing tools. No access to a production volume.
run -e UPDATE_ON_BOOT=true -e LOG_FILTER_ENABLED=false -e ENABLE_PLAYER_LOGGING=false -e BACKUP_ENABLED=false <<'TEST'
set -eu
mkdir -p /palworld/steamapps /palworld/Pal/Binaries/Linux
cp /bin/true /palworld/Pal/Binaries/Linux/PalServer-Linux-Shipping
printf '#!/bin/sh\necho started >>/palworld/ran\n' >/palworld/PalServer.sh
chmod 755 /palworld/PalServer.sh
echo '"2394012" { "manifest" "42" }' >/palworld/steamapps/appmanifest_2394010.acf
cat >/usr/local/bin/curl <<'CURL'
#!/bin/sh
echo '{"data":{"2394010":{"depots":{"2394012":{"manifests":{"public":{"gid":"43"}}}}}}}'
CURL
for tool in /home/steam/steamcmd/steamcmd.sh /usr/local/bin/DepotDownloader; do
    printf '#!/bin/sh\necho failed >>/palworld/attempts\nexit 1\n' > "$tool"
done
chmod 755 /usr/local/bin/curl /home/steam/steamcmd/steamcmd.sh /usr/local/bin/DepotDownloader
timeout 20 ./init.sh
test "$(cat /palworld/ran)" = started
test "$(wc -l </palworld/attempts)" = 2
grep -q '"42"' /palworld/steamapps/appmanifest_2394010.acf
mv /palworld/PalServer.sh /tmp/mock-game
rc=0
timeout 20 ./init.sh || rc=$?
test "$rc" = 2
test "$(wc -l </palworld/attempts)" = 4
test "$(wc -l </palworld/ran)" = 1
echo "Offline fallback and failed first install: OK"
TEST
