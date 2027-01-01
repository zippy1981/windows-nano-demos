#!/bin/bash
# Builds Wine's script host for Nano Server in a Linux container. Run it on Linux or in WSL, with Docker.
# usage: build.sh <output folder> [parallel jobs]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=${1:?usage: build.sh <output folder> [parallel jobs]}
mkdir -p "$out"
out=$(cd "$out" && pwd)
docker build -q -t wine-script-host-builder "$here"
docker run --rm --name "wine-script-host-builder-$$" --memory 4g -v "$out:/out" wine-script-host-builder "${2:-4}"
ls -l "$out"
