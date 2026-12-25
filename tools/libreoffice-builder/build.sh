#!/bin/bash
# Builds LibreOffice for Nano Server: gets the source, applies docs/libreoffice/patches and cross-builds it in a Linux
# container. Run it on Linux or in WSL, with Docker. usage: build.sh <work folder> [parallel jobs] [memory limit]
# The work folder must be on a Linux file system, not under /mnt/c. Needs about 15 GB there and 9 GB for the image.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=${1:?usage: build.sh <work folder> [parallel jobs] [memory limit]}
jobs=${2:-3}
memory=${3:-$((jobs * 2))g}
patches=$here/../../docs/libreoffice/patches
# 26.8 as of 2026-12-24. The patches apply to this commit.
commit=73d6d445e5f05a7d3b8ae04fe6bf249b5b612d12

mkdir -p "$work"/{src,build,out}
work=$(cd "$work" && pwd)
case $work in /mnt/[a-z]/*) echo "use a Linux folder: $work is on a Windows drive"; exit 1 ;; esac
if [ -n "$(ls -A "$work/src" "$work/build" | grep -v ':$' || true)" ]; then
  echo "$work already holds a build. Only a build from scratch is reliable, so give an empty folder."; exit 1
fi
# WSL's disk is a file on C:, which can fill up although Linux still sees free space
if [ -d /mnt/c ]; then
  free=$(df --output=avail -BG /mnt/c | tail -1 | tr -dc 0-9)
  [ "$free" -ge 40 ] || { echo "only ${free} GB free on C:, need 40"; exit 1; }
fi

docker build -t libreoffice-builder "$here"

cd "$work/src"
git init -q
git fetch -q --depth 1 https://github.com/LibreOffice/core.git "$commit"
git checkout -q FETCH_HEAD
git -c user.name=builder -c user.email=builder@localhost -c commit.gpgsign=false am -q --keep-cr --whitespace=nowarn "$patches"/*.patch
echo "source tree $(git rev-parse 'HEAD^{tree}')"

docker run --rm --name "libreoffice-builder-$$" --memory "$memory" --cpus "$jobs" \
  -v "$work/src:/lo/src" -v "$work/build:/lo/build" -v "$work/out:/lo/out" libreoffice-builder "$jobs"
ls -l "$work/out"
sha256sum "$work/out/libreoffice.tar"
