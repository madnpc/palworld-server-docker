#!/bin/bash
set -euo pipefail
image=$1
maintenance=${2:-$image}
volume=$(docker volume create)
game=
cleanup() {
    if [ -n "$game" ]; then docker rm -f "$game" >/dev/null; fi
    docker volume rm "$volume" >/dev/null
}
trap cleanup EXIT
opts=(--pull=never --network none -v "$volume:/palworld")
docker run --rm -i "${opts[@]}" --entrypoint bash "$maintenance" -se <<'SETUP'
cat >/usr/local/bin/DepotDownloader <<'MOCK'
#!/bin/bash
set -eu
while [ "$1" != -dir ]; do shift; done
cd "$2"
mkdir -p Pal/Binaries/Linux .DepotDownloader
echo mock > .DepotDownloader/2394012_42.manifest
cp /bin/true Pal/Binaries/Linux/PalServer-Linux-Shipping
printf '#!/bin/bash\ntouch /palworld/ready\nsleep 40\n' >PalServer.sh
MOCK
chmod 755 /usr/local/bin/DepotDownloader
USE_DEPOT_DOWNLOADER=true palctl update install
cd /palworld
mkdir -p Pal/Saved/SaveGames/0/mock
echo before > Pal/Saved/SaveGames/0/mock/Level.sav
chown -R steam:steam /palworld
SETUP
task() { docker run --rm "${opts[@]}" "$image" "$@"; }
file=$(task backup create)
game=$(docker run -d "${opts[@]}" -e LOG_FILTER_ENABLED=false -e ENABLE_PLAYER_LOGGING=false "$image")
for i in {1..25}; do
    if docker exec "$game" test -f /palworld/ready; then break; fi
    sleep .2
done
docker exec "$game" test -f /palworld/ready
task saves list
if result=$(docker run --rm "${opts[@]}" "$maintenance" update apply 2>&1); then exit 1; fi
grep -q "Stop the game" <<<"$result"
if task saves restore "$file" --confirm; then exit 1; fi
docker rm -f "$game" >/dev/null
game=
task saves restore "$file" --confirm
echo 'Cross-container maintenance lock: OK'
