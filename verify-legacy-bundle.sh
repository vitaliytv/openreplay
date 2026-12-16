#!/usr/bin/env bash
set -euo pipefail

test "$(uname -m)" = x86_64
source_dir=$(mktemp -d)
trap 'rm -rf "$source_dir"' EXIT
source_commit=25cac8af41e672a0c9a65f21e54debd50c90cc59
expected_base=3f68c2c62a56c2d0614388deb555a6bb4f8f16d9
expected_patched=f4dc681bd8f46354d733e64a20fb6540b614ff15
git -C "$source_dir" init -q
git -C "$source_dir" remote add origin https://github.com/openreplay/openreplay.git
git -C "$source_dir" sparse-checkout init --cone
git -C "$source_dir" sparse-checkout set backend
git -C "$source_dir" fetch --no-tags --depth 1 --filter=blob:none origin "$source_commit"
git -C "$source_dir" checkout --detach FETCH_HEAD
test "$(git -C "$source_dir" rev-parse HEAD:backend)" = "$expected_base"
git -C "$source_dir" apply --index --unidiff-zero "$PWD/alpine325.patch"
patched_index=$(git -C "$source_dir" write-tree)
test "$(git -C "$source_dir" rev-parse "$patched_index:backend")" = "$expected_patched"

image=openreplay-native-legacy:test
# Use the same AMD64 manifests from Docker Hub's GCR mirror.
sed \
  -e 's|^FROM golang:1.26-alpine3.25 AS prepare$|FROM mirror.gcr.io/library/golang:1.26-alpine3.25@sha256:22fd5e8c283a9b316d354936249e36b061c10f6861331230732988d7c39ad3af AS prepare|' \
  -e 's|^FROM alpine:3.25 AS entrypoint$|FROM mirror.gcr.io/library/alpine:3.25@sha256:4982316723c1242097cdb63f1362899011d8f95168da8a619a774453b7d9e1c1 AS entrypoint|' \
  "$source_dir/backend/Dockerfile.bundle" > "$source_dir/Dockerfile.native"
docker build --platform linux/amd64 --pull -t "$image" \
  -f "$source_dir/Dockerfile.native" "$source_dir/backend"
test "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image")" = linux/amd64
docker run --rm -i --network none --entrypoint /bin/sh "$image" -se <<'CONTAINER'
. /etc/os-release
case "$VERSION_ID" in 3.25|3.25.*) echo "Alpine $VERSION_ID" ;; *) exit 1 ;; esac
for service in assets db ender http integrations sink storage; do
  binary=/work/bin/$service
  test -x "$binary"
  /lib/ld-musl-x86_64.so.1 --list "$binary" >/dev/null
  printf '%s: executable and dynamic libraries verified\n' "$service"
done
CONTAINER
