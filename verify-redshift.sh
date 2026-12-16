#!/usr/bin/env bash
set -euo pipefail

test "$(uname -m)" = x86_64
source_dir=$(mktemp -d)
trap 'rm -rf "$source_dir"' EXIT
source_commit=279aacefc9fbea8eab07744f9ebd4ad88c2ac1e8
expected_tree=7967469aef9458ac98b68c09703607d3c08b1b0d
git -C "$source_dir" init -q
git -C "$source_dir" remote add origin https://github.com/vitaliytv/openreplay.git
git -C "$source_dir" sparse-checkout init --cone
git -C "$source_dir" sparse-checkout set ee/connectors
git -C "$source_dir" fetch --no-tags --depth 1 --filter=blob:none origin "$source_commit"
git -C "$source_dir" checkout --detach FETCH_HEAD
test "$(git -C "$source_dir" rev-parse HEAD:ee/connectors)" = "$expected_tree"
git -C "$source_dir" apply --unidiff-zero "$PWD/alpine325.patch"
context="$source_dir/ee/connectors"
docker build --platform linux/amd64 -t redshift-alpine325-base:test \
  -f "$context/deploy/Dockerfile_redshift_base" "$context"
docker build --platform linux/amd64 -t redshift-alpine325-connector:test \
  -f "$context/deploy/Dockerfile_redshift" "$context"
os_check=". /etc/os-release; case \"\$VERSION_ID\" in 3.25|3.25.*) echo \"Alpine \$VERSION_ID\" ;; *) exit 1 ;; esac"
docker run --rm --network none --entrypoint /bin/sh redshift-alpine325-base:test -ec "$os_check; python -m pip check"
docker run --rm -i --network none -e CLOUD_SERVICE=redshift --entrypoint /bin/sh \
  redshift-alpine325-connector:test -ec "$os_check; test \"\$PWD\" = /work; python -m pip check; python -" < verify-loader.py
