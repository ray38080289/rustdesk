#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p cache out logs
test -f src/flutter/ndk_arm64.sh
docker build -t rd-android:arm64 - < Dockerfile
docker run --rm --name rd-android-arm64 --user "$(id -u):$(id -g)" \
  -v "$PWD/cache:/cache" -v "$PWD/src:/src" -v "$PWD/out:/out" \
  -v "$PWD/build.sh:/scripts/build.sh:ro" rd-android:arm64 "$@"
