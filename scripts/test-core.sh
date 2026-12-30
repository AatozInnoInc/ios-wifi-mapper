#!/usr/bin/env bash
# Runs the WiFiMapperCore tests. Uses a local Swift toolchain when there is one (macOS, CI), otherwise the
# official Swift container through podman or docker (Linux dev machines without Swift installed).
set -euo pipefail
cd "$(dirname "$0")/../Packages/WiFiMapperCore"

if command -v swift >/dev/null 2>&1; then
  exec swift test "$@"
fi

runtime=$(command -v podman || command -v docker || true)
if [ -z "$runtime" ]; then
  echo "Need swift, podman or docker to run the Core tests." >&2
  exit 1
fi
image="${SWIFT_IMAGE:-docker.io/library/swift:6.4}"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/wifimapper-swift-build"
mkdir -p "$cache"
exec "$runtime" run --rm -v "$PWD":/pkg:Z -v "$cache":/build:Z -w /pkg "$image" swift test --scratch-path /build "$@"
