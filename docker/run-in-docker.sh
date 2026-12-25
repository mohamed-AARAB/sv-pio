#!/usr/bin/env bash
# Host-UID transparent Docker runner for ahb5_pio
# Edit files natively in Neovim on your host; run EDA flows inside the minimal container
# with zero root-owned file permission issues and persistent ccache across builds.

set -euo pipefail

IMAGE="${DOCKER_IMAGE:-ahb5_pio-eda:dev}"
CCACHE_VOL="${DOCKER_CCACHE_VOL:-ahb5_pio-ccache}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

TTY_FLAGS=()
if [ -t 0 ] && [ -t 1 ]; then
  TTY_FLAGS=(-it)
fi

exec docker run --rm "${TTY_FLAGS[@]}" \
  --user "$(id -u):$(id -g)" \
  -e HOME=/tmp \
  -e CCACHE_DIR=/ccache \
  -e SIM="${SIM:-verilator}" \
  -e WAVES="${WAVES:-0}" \
  -v "${REPO_ROOT}:/work" \
  -v "${CCACHE_VOL}:/ccache" \
  -w /work \
  "${IMAGE}" \
  "$@"
