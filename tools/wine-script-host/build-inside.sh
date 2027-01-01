#!/bin/bash
# Runs in the wine-script-host-builder container: gets Wine's source, applies the patches, builds only the script host
# and packs it as /out/wine-script-host.tar.gz. usage: build-inside.sh <parallel jobs>
set -euo pipefail
version=12.0-rc3
sha256=99e8c611ad69ceeabc62862d9bea4b11e8b81d8e3c3f9dcdf503311dfd3b60e5
modules=(
  programs/cscript/x86_64-windows/cscript.exe
  dlls/vbscript/x86_64-windows/vbscript.dll
  dlls/jscript/x86_64-windows/jscript.dll
  dlls/scrrun/x86_64-windows/scrrun.dll
  dlls/wshom.ocx/x86_64-windows/wshom.ocx
  # Only to register the others
  dlls/atl100/x86_64-windows/atl100.dll
  programs/regsvr32/x86_64-windows/regsvr32.exe
)
mkdir /work && cd /work
curl -fsSLo wine.tar.xz "https://dl.winehq.org/wine/source/12.0/wine-$version.tar.xz"
echo "$sha256  wine.tar.xz" | sha256sum -c -
tar -xf wine.tar.xz
cd "wine-$version"
for p in /opt/patches/*.patch; do patch -p1 --fuzz=0 -s <"$p"; done

mkdir /work/build && cd /work/build
"../wine-$version/configure" --enable-archs=x86_64 --without-x --without-freetype --disable-tests >configure.out 2>&1 ||
  { tail -20 configure.out; exit 1; }
make -j"${1:-4}" "${modules[@]}" >make.out 2>&1 || { grep -E 'error|\*\*\*' make.out | head -20; exit 1; }

package=/work/wine-script-host
mkdir "$package"
for m in "${modules[@]}"; do x86_64-w64-mingw32-strip -o "$package/$(basename "$m")" "$m"; done
# The LGPL asks for the licence, and for the source: Wine's archive plus these patches
cp "../wine-$version"/{COPYING.LIB,LICENSE,AUTHORS} "$package/"
cp -r /opt/patches "$package/patches"
cat >"$package/SOURCE.txt" <<EOF
Wine $version, changed by the files in patches\\. Not made or supported by the Wine project.
Source: https://dl.winehq.org/wine/source/12.0/wine-$version.tar.xz
SHA-256: $sha256
EOF
tar -C /work -czf /out/wine-script-host.tar.gz wine-script-host
