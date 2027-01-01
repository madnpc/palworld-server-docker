#!/bin/bash
set -euo pipefail
image=$1
volume=$(docker volume create)
game=
cleanup() {
    if [ -n "$game" ]; then docker rm -f "$game" >/dev/null; fi
    docker volume rm "$volume" >/dev/null
}
trap cleanup EXIT
opts=(--pull=never --network none -v "$volume:/palworld")
docker run --rm -i "${opts[@]}" --entrypoint bash "$image" -se <<'SETUP'
cd /palworld
mkdir -p Pal/Binaries/Linux Pal/Saved/SaveGames/0/mock
cp /bin/true Pal/Binaries/Linux/PalServer-Linux-Shipping
echo before > Pal/Saved/SaveGames/0/mock/Level.sav
printf '#!/bin/bash\ntouch /palworld/ready\nsleep 40\n' >PalServer.sh
chmod 755 PalServer.sh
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
if task update apply; then exit 1; fi
if task saves restore "$file" --confirm; then exit 1; fi
docker rm -f "$game" >/dev/null
game=
task saves restore "$file" --confirm
echo 'Cross-container maintenance lock: OK'
