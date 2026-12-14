#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

installed=$1 version=$2 digest=$3 size=$4 url=$5
[[ $installed =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ $digest =~ ^[0-9a-f]{64}$ && $size =~ ^[0-9]+$ && $size -le 2000000000 ]]
[[ $url == "https://github.com/ai-timon/timon/releases/download/v$version/timon-desktop_${version}_amd64.deb" ]]
project=compose-override-1080p-driver-nmaqvj
container="$project-pumba-1"
compose_file="/etc/dokploy/compose/$project/code/docker-compose.pumba.yml"
image="pumba:$version-codex0.174.0-full"
old_image="pumba:$installed-codex0.174.0-full"
workdir=$(mktemp -d)
scripts=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
stage="pumba-update-check-${workdir##*.}"
volume=$(docker volume inspect --format '{{.Mountpoint}}' "${project}_pumba_data")
rollback=false
backup=
backup_ready=false
stage_created=false

compose() { PUMBA_IMAGE="$1" docker compose --env-file /dev/null -p "$project" -f "$compose_file" "${@:2}"; }
copy_data() {
  rsync -a --delete --exclude=/run --exclude=/tmp --exclude=/backups --exclude='/daemon.lock*' "$1/" "$2/"
}
cleanup() {
  local result=$?
  set +e
  if $rollback; then
    if $backup_ready; then
      docker stop -t 25 "$container" >/dev/null 2>&1
      if copy_data "$backup/data" "$volume"; then
        docker tag "$old_image" pumba:production
        compose "$old_image" up -d --no-deps pumba
      else
        printf 'Rollback data could not be restored from %s\n' "$backup" >&2
      fi
    else
      docker start "$container" >/dev/null
    fi
  fi
  if $stage_created; then docker rm -f "$stage" >/dev/null 2>&1; fi
  rm -rf -- "$workdir"
  exit "$result"
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
exec 9>/run/lock/pumba-release.lock
flock -n 9

await_version() {
  local target=$1 status= health
  for _ in {1..60}; do
    if status=$(docker exec "$target" /opt/timon/cli/timon update status 2>/dev/null); then
      break
    fi
    sleep 2
  done
  health=$(python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["daemonVersion"] == sys.argv[1]; sys.exit(42) if d.get("destructiveMigrations") else print(d["status"])' "$version" <<< "$status")
  if [[ $health == pending ]]; then
    docker exec "$target" /opt/timon/cli/timon update approve "$version" >/dev/null
  fi
  for _ in {1..60}; do
    if docker exec "$target" /opt/timon/cli/timon update status 2>/dev/null \
      | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["status"]=="ready" and d["daemonVersion"]==d["dataVersion"]==sys.argv[1]' "$version" 2>/dev/null \
      && docker exec "$target" curl -fsS --max-time 3 -o /dev/null http://127.0.0.1:3110/ 2>/dev/null \
      && docker exec "$target" test -x /usr/local/bin/codex-code-mode-host; then
      return 0
    fi
    sleep 2
  done
  return 1
}

cd -- "$workdir"
actual=$(docker inspect --format '{{.Image}}' "$container")
test "$actual" = "$(docker image inspect --format '{{.Id}}' "$old_image")"
test "$(compose "$image" config --images)" = "$image"
curl -fLsS --proto '=https' --proto-redir '=https' --max-filesize "$size" \
  --retry 2 --connect-timeout 10 --max-time 300 "$url" -o timon.deb
test "$(stat -c '%s' timon.deb)" = "$size"
printf '%s  timon.deb\n' "$digest" | sha256sum --check
test "$(dpkg-deb -f timon.deb Version)" = "$version"
test "$(dpkg-deb -f timon.deb Architecture)" = amd64
dpkg-deb -x timon.deb package
tar -C package/opt/Timon -cf runtime.tar cli resources/app resources/node resources/orchestrator
printf '*\n!runtime.tar\n' > .dockerignore
docker build --file "$scripts/Dockerfile.upgrade" --build-arg "TIMON_VERSION=$version" --tag "$image" .

mkdir -m 700 stage
rsync -a --exclude=/run --exclude=/tmp --exclude=/backups --exclude=/updates --exclude='/daemon.lock*' \
  --exclude='/*.db' --exclude='/*.db-wal' --exclude='/*.db-shm' "$volume/" stage/
python3 - "$volume" "$PWD/stage" <<'PY'
import os, pathlib, sqlite3, sys
source, stage = map(pathlib.Path, sys.argv[1:])
for original in source.glob('*.db'):
    if original.is_symlink() or not original.is_file():
        continue
    copy = stage / original.name
    with sqlite3.connect(original.as_uri() + '?mode=ro', uri=True) as db, sqlite3.connect(copy) as target:
        db.backup(target)
        assert target.execute('pragma quick_check').fetchone()[0] == 'ok'
    os.chmod(copy, 0o600)
    os.chown(copy, 10001, 10001)
PY
docker run -d --name "$stage" --network none --security-opt no-new-privileges:true --cap-drop ALL \
  -e CODEX_HOME=/home/timon/.timon/pumba-runtime/codex --mount "type=bind,src=$PWD/stage,dst=/home/timon/.timon" "$image" >/dev/null
stage_created=true
await_version "$stage"
docker rm -f "$stage" >/dev/null
stage_created=false

backup=$(mktemp -d "/var/backups/pumba-pre-$version.XXXXXXXX")
mkdir -m 700 "$backup/data"
copy_data "$volume" "$backup/data"
docker exec "$container" node -e '
  const fs = require("node:fs");
  const token = fs.readFileSync(process.env.TIMON_HOME + "/daemon-token", "utf8").trim();
  fetch("http://127.0.0.1:3010/api/updates/missions", {
    headers: { authorization: "Bearer " + token }, signal: AbortSignal.timeout(3000),
  }).then(async res => {
    if (!res.ok || (await res.json()).working !== 0) process.exitCode = 1;
  }).catch(() => { process.exitCode = 1; });
'
docker stop -t 30 "$container" >/dev/null
rollback=true
copy_data "$volume" "$backup/data"
rsync -ac --include='/*.db' --include='/*.db-wal' --include='/*.db-shm' --exclude='*' "$volume/" "$backup/data/"
python3 - "$backup/data" <<'PY'
import pathlib, sqlite3, sys
root = pathlib.Path(sys.argv[1])
assert (root / 'timon.db').is_file() and not (root / 'timon.db').is_symlink()
for f in root.glob('*.db'):
    if f.is_symlink() or not f.is_file():
        continue
    with sqlite3.connect(f.as_uri() + '?mode=ro', uri=True) as db:
        assert db.execute('pragma quick_check').fetchone()[0] == 'ok'
PY
backup_ready=true
compose "$image" up -d --no-deps pumba
await_version "$container"
for _ in {1..30}; do
  if [[ $(docker inspect --format '{{.State.Health.Status}}' "$container") == healthy ]]; then break; fi
  sleep 2
done
test "$(docker inspect --format '{{.State.Health.Status}}' "$container")" = healthy
test "$(curl -sS --max-time 3 -o /dev/null -w '%{http_code}' http://127.0.0.1:13010/api/agents)" = 401
curl -fsS --max-time 3 -o /dev/null http://127.0.0.1:13111/
docker tag "$image" pumba:production
rollback=false
printf 'Timon %s running. Rollback data saved in %s\n' "$version" "$backup"
