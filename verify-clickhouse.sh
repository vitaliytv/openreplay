#!/usr/bin/env bash
set -euo pipefail

version=$1
case "$version" in
  25.1.8.25) commit=990179ead8b70778910b7ec8c7cdd14d798918a0 ;;
  25.11.9.34) commit=2e110e54d8cbdc1230a391abd2068f5f2ac73966 ;;
  *) exit 2 ;;
esac
test "$(uname -m)" = x86_64
grep -qm1 -w avx2 /proc/cpuinfo

build_context=$(mktemp -d)
volume="clickhouse-fixture-${GITHUB_RUN_ID:-local}-$version"
old="clickhouse-baseline-$version"
new="clickhouse-rebased-$version"
cleanup() {
  for container in "$old" "$new"; do
    if docker inspect "$container" >/dev/null 2>&1; then
      docker rm -f "$container" >/dev/null
    fi
  done
  if docker volume inspect "$volume" >/dev/null 2>&1; then
    docker volume rm "$volume" >/dev/null
  fi
  rm -rf "$build_context"
}
trap cleanup EXIT

source_url="https://raw.githubusercontent.com/ClickHouse/ClickHouse/$commit/docker/server"
for file in Dockerfile.alpine entrypoint.sh docker_related_config.xml; do
  curl -fsSL --retry 2 -o "$build_context/$file" "$source_url/$file"
done
grep -qx 'FROM alpine' "$build_context/Dockerfile.alpine"
sed -e 's|^FROM ubuntu:22.04 |FROM docker.io/library/ubuntu:22.04 |' \
    -e 's|^FROM alpine$|FROM docker.io/library/alpine:3.25|' \
    "$build_context/Dockerfile.alpine" > "$build_context/Dockerfile"
baseline="docker.io/clickhouse/clickhouse-server:$version-alpine"
candidate="clickhouse-alpine325-verify:$version"
docker pull "$baseline"
docker build --platform linux/amd64 --build-arg TARGETARCH=amd64 \
  --build-arg "VERSION=$version" -t "$candidate" "$build_context"
docker volume create "$volume" >/dev/null

query() {
  docker exec "$1" clickhouse-client --query "$2"
}

await_server() {
  local name=$1
  for ((attempt=0; attempt<35; attempt++)); do
    if [[ $(query "$name" 'SELECT version()' 2>/dev/null) == "$version" ]]; then
      return 0
    fi
    sleep 1
  done
  docker logs --tail 50 "$name"
  return 1
}

start() {
  local name=$1 image=$2
  docker run -d --name "$name" --network none -v "$volume:/var/lib/clickhouse" \
    -e CLICKHOUSE_DEFAULT_ACCESS_MANAGEMENT=1 "$image" -- \
    --background_schedule_pool_size=16 --background_buffer_flush_schedule_pool_size=4 \
    --background_message_broker_schedule_pool_size=4 --background_distributed_schedule_pool_size=4 >/dev/null
  await_server "$name"
}

start "$old" "$baseline"
query "$old" 'CREATE TABLE default.alpine_fixture (id UInt64, text String) ENGINE=MergeTree ORDER BY id'
query "$old" "INSERT INTO default.alpine_fixture VALUES (1,'before')"
schema=$(query "$old" 'SHOW CREATE TABLE default.alpine_fixture')
docker stop -t 20 "$old" >/dev/null

start "$new" "$candidate"
docker exec "$new" /bin/sh -ec '. /etc/os-release; case "$VERSION_ID" in 3.25|3.25.*) echo "Alpine $VERSION_ID" ;; *) exit 1 ;; esac'
test "$(query "$new" 'SHOW CREATE TABLE default.alpine_fixture')" = "$schema"
test "$(query "$new" 'SELECT id,text FROM default.alpine_fixture')" = $'1\tbefore'
query "$new" "INSERT INTO default.alpine_fixture VALUES (2,'after')"
docker restart -t 20 "$new" >/dev/null
await_server "$new"
test "$(query "$new" 'SELECT id,text FROM default.alpine_fixture ORDER BY id')" = $'1\tbefore\n2\tafter'
printf 'Native AMD64 ClickHouse %s preserved MergeTree schema and data through restart.\n' "$version"
