#!/usr/bin/env bash
set -Eeuo pipefail

version=0.1.16
digest=1225f45657133e469af01f8a2c9402e66dcc50b68b9be3f45bd110f24acbe4a3
base=pumba:0.1.14-codex0.174.0-full
image=pumba:${version}-codex0.174.0-full
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
build_dir=$(mktemp -d)
trap 'rm -rf -- "$build_dir"' EXIT
artifact="timon-desktop_${version}_amd64.deb"

docker image inspect "$base" >/dev/null
curl -fLsS --retry 3 --connect-timeout 10 --max-time 300 \
  "https://github.com/ai-timon/timon/releases/download/v${version}/${artifact}" \
  -o "$build_dir/$artifact"
(
  cd -- "$build_dir"
  printf '%s  %s\n' "$digest" "$artifact" | sha256sum --check
  test "$(dpkg-deb -f "$artifact" Version)" = "$version"
  test "$(dpkg-deb -f "$artifact" Architecture)" = amd64
  dpkg-deb -x "$artifact" package
  tar -C package/opt/Timon -cf runtime.tar \
    cli resources/app resources/node resources/orchestrator
)
printf '*\n!runtime.tar\n' > "$build_dir/.dockerignore"
docker build --file "$script_dir/Dockerfile.upgrade" \
  --build-arg "BASE_IMAGE=$base" --build-arg "TIMON_VERSION=$version" \
  --tag "$image" "$build_dir"
docker run --rm --network none --entrypoint /bin/sh "$image" -ec '
  test "$TIMON_DESKTOP_VERSION" = 0.1.16
  test -x /opt/timon/cli/timon
  test -r /opt/timon/entrypoint.sh
  /bin/sh -n /opt/timon/entrypoint.sh
  test -x /usr/local/bin/codex-code-mode-host
  /usr/local/bin/codex --version
'
printf 'Built and checked %s\n' "$image"
