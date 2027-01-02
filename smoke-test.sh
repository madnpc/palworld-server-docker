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
for cmd in supercronic curl jq jo nc envsubst pgrep setpriv flock pidof; do command -v "$cmd"; done
supercronic -version
python3 -c 'import ctypes; ctypes.CDLL("/home/steam/.steam/sdk64/steamclient.so")'
if command -v mitmdump; then
    for cmd in rcon-cli DepotDownloader knockd; do command -v "$cmd"; done
    /opt/mitmproxy-venv/bin/pip check
    mitmdump --version
    knockd --version
else
    test ! -e /home/steam/steamcmd
    for cmd in rcon-cli knockd pip; do if command -v "$cmd"; then exit 1; fi; done
    if command -v DepotDownloader; then
        DepotDownloader --version
    else
        test ! -e /usr/lib/x86_64-linux-gnu/libicuuc.so.76
    fi
fi
TEST
run -e UPDATE_ON_BOOT=false -e ENABLE_INVADER_ENEMY=False -e LOG_FILTER_ENABLED=false -e ENABLE_PLAYER_LOGGING=false <<'TEST'
mkdir -p /palworld/Pal/Binaries/Linux
cp /bin/true /palworld/Pal/Binaries/Linux/PalServer-Linux-Shipping
printf '#!/bin/sh\nid -u > /palworld/ran\n' >/palworld/PalServer.sh
chmod 755 /palworld/PalServer.sh
chown -R steam:steam /palworld
timeout 25 ./init.sh
test "$(cat /palworld/ran)" = 1000
grep -q 'bEnableInvaderEnemy=False' /palworld/Pal/Saved/Config/LinuxServer/PalWorldSettings.ini
test "$(stat -c %a rcon.yaml)" = 600
TEST
# Exercise the real logger with both default and remapped game accounts.
for uid in 1000 12001; do
    run -e PUID="$uid" -e PGID="$uid" -e LOG_FILTER_ENABLED=true -e ENABLE_PLAYER_LOGGING=false -e BACKUP_ENABLED=false -e AUTO_UPDATE_ENABLED=false <<'TEST'
mkdir -p /palworld/Pal/Binaries/Linux
cp /bin/true /palworld/Pal/Binaries/Linux/PalServer-Linux-Shipping
cat >/palworld/PalServer.sh <<'GAME'
#!/bin/bash
set -eu
fifo=/home/steam/server/.palserver_log_fifo
for i in {1..100}; do
    if [ -p "$fifo" ]; then break; fi
    sleep .05
done
test -p "$fifo"
test "$(stat -c '%u:%g:%a' "$fifo")" = "$PUID:$PGID:600"
test -n "$(xdg-user-dir DOCUMENTS)"
printf 'LOG:fifo-write-ok\nLOG_FLUSH\n' > "$fifo"
touch /palworld/checked
GAME
chmod 755 /palworld/PalServer.sh
chown -R "$PUID:$PGID" /palworld
mkfifo -m 600 .palserver_log_fifo
timeout 25 ./init.sh >/tmp/start.log 2>&1 || { cat /tmp/start.log; exit 1; }
test -f /palworld/checked
for i in {1..50}; do
    if grep -q fifo-write-ok /tmp/start.log; then break; fi
    sleep .05
done
grep -q fifo-write-ok /tmp/start.log
if grep -Eq 'Permission denied|Failed to flush|xdg-user-dir:.*not found' /tmp/start.log; then exit 1; fi
echo "Logger and XDG (uid $PUID): OK"
TEST
done
run -e COMMUNITY=true -e AUTO_PAUSE_ENABLED=true <<'TEST'
if ! command -v mitmdump; then
    rc=0
    palctl start || rc=$?
    test "$rc" = 2
    exit 0
fi
source ./helper_functions.sh
source ./autopause/init.sh
test -s "$SSL_CERT_FILE"
test "$(stat -c %a /home/steam/.mitmproxy/mitmproxy-ca.pem)" = 600
openssl verify -CAfile "$SSL_CERT_FILE" /home/steam/.mitmproxy/mitmproxy-ca.pem
TEST
# Even legacy settings must not initiate a download on start.
run -e UPDATE_ON_BOOT=true -e AUTO_UPDATE_ENABLED=true -e AUTO_UPDATE_CRON_EXPRESSION='0 0 29 2 *' -e LOG_FILTER_ENABLED=false -e ENABLE_PLAYER_LOGGING=false <<'TEST'
set -eu
mkdir -p /palworld/Pal/Binaries/Linux
cp /bin/true /palworld/Pal/Binaries/Linux/PalServer-Linux-Shipping
printf '#!/bin/sh\necho started >>/palworld/ran\nsleep 1\n' >/palworld/PalServer.sh
chmod 755 /palworld/PalServer.sh
chown -R steam:steam /palworld
expected=0
for tool in /home/steam/steamcmd/steamcmd.sh /usr/local/bin/DepotDownloader /usr/local/bin/curl; do
    if [ "$tool" != /usr/local/bin/curl ]; then
        if [ ! -x "$tool" ]; then continue; fi
        expected=$((expected+1))
    fi
    printf '#!/bin/sh\necho failed >>/palworld/attempts\nexit 1\n' > "$tool"
    chmod 755 "$tool"
done
timeout 15 palctl start
test "$(cat /palworld/ran)" = started
grep -q 'palctl update check' crontab
grep -q 'palctl backup create' crontab
mv /palworld/PalServer.sh /tmp/mock-game
rc=0
timeout 15 palctl start || rc=$?
test "$rc" = 2
test ! -e /palworld/attempts
touch /palworld/attempts
chown steam:steam /palworld/attempts
rc=0
timeout 15 palctl update install || rc=$?
test "$rc" = 2
test "$(wc -l </palworld/attempts)" = "$expected"
echo "Start and installer separation: OK"
TEST
run <<'TEST'
set -eu
mkdir -p /palworld
cd /palworld
world=Pal/Saved/SaveGames/0/world
mkdir -p "$world/backup"
echo original > "$world/Level.sav"
echo previous > "$world/backup/test"
chown -R steam:steam /palworld
palctl saves list | grep world
file=$(palctl backup create)
palctl backup list | grep -F "$file"
palctl backup verify "$file"
echo changed > "$world/Level.sav"
reject() { if "$@"; then echo "Expected failure: $*" >&2; exit 1; fi; }
reject palctl saves restore "$file"
(
    exec 8</palworld
    flock -sn 8
    reject palctl saves restore "$file" --confirm
    reject palctl update apply
    reject palctl backup create
)
test "$(cat "$world/Level.sav")" = changed
palctl saves restore "$file" --confirm
test "$(cat "$world/Level.sav")" = original
test "$(cat backups/before-restore-*/Saved/SaveGames/0/world/Level.sav)" = changed
test ! -e "$world/backup/test"
reject palctl backup verify "../$file"
python3 - <<'PY'
import tarfile
with tarfile.open("backups/unsafe.tar.gz","w:gz") as tar:
    tar.addfile(tarfile.TarInfo("Saved/../../outside"))
PY
reject palctl saves restore unsafe.tar.gz --confirm
test ! -e outside
echo invalid >>"backups/$file"
reject palctl backup verify "$file"
reject palctl saves restore "$file" --confirm
test "$(cat "$world/Level.sav")" = original
# Old archives have no checksum. Verify and restore without requiring a live API.
tar -czf backups/legacy.tar.gz Pal/Saved --transform="s,^Pal/,,"
palctl backup verify legacy.tar.gz
palctl saves restore legacy.tar.gz --confirm
test "$(cat "$world/Level.sav")" = original
touch -d '5 days ago' "backups/$file"
second=$(backup)
palctl backup prune 2
test -f "backups/$file"
palctl backup prune 2 --confirm
test ! -e "backups/$file"
test -f "backups/$second"
test -f backups/unsafe.tar.gz
echo "Storage lifecycle: OK"
TEST
run <<'TEST'
set -eu
# A game holding the shared lock must flush before the backup is created.
mkdir -p /palworld/Pal/Saved/SaveGames/0/test
chown -R steam:steam /palworld
python3 - <<'MOCK' &
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
class Mock(BaseHTTPRequestHandler):
    def do_POST(self):
        assert self.path == '/v1/api/save'
        Path('/palworld/Pal/Saved/SaveGames/0/test/Level.sav').write_text('saved')
        self.send_response(200)
        self.end_headers()
with HTTPServer(('127.0.0.1',8212),Mock) as server:
    Path('/tmp/ready').touch()
    server.handle_request()
MOCK
pid=$!
for i in {1..50}; do if test -f /tmp/ready; then break; fi; sleep .1; done
exec 8</palworld
flock -sn 8
file=$(palctl backup create)
wait "$pid"
palctl backup verify "$file"
test "$(tar -xOzf "/palworld/backups/$file" Saved/SaveGames/0/test/Level.sav)" = saved
echo "Online save before backup: OK"
TEST
