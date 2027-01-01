#!/bin/bash
# Runs in the libreoffice-builder container. Configures and builds LibreOffice from /lo/src in /lo/build, then packs it
# as /lo/out/libreoffice.tar. usage: build-inside.sh <parallel jobs>
set -euo pipefail
jobs=${1:?parallel jobs}
export XDG_RUNTIME_DIR=/tmp/run BUILDDIR=/lo/build SRCDIR=/lo/src
mkdir -p -m700 "$XDG_RUNTIME_DIR"
step() { echo "== $(date +%T) $*"; }
fail() { echo "FAILED: $1"; tail -40 "$2" | cut -c1-300; exit 1; }

options=(
  # Windows x64 from Linux
  --build=x86_64-pc-linux-gnu --host=x86_64-pc-cygwin --with-msvc-root=/opt/msvc --with-visual-studio=2022
  # Command line only
  --enable-headless --disable-win
  # Tools and tests that conversions don't need
  --enable-python=no --without-java --without-doxygen --without-junit --without-lxml --without-export-validation
  --disable-ccache --disable-pch --disable-breakpad --disable-online-update --disable-odk --disable-cli
  # Features that conversions don't need
  --disable-avmedia --disable-skia --disable-opencl --disable-opengl --without-galleries --without-help
  --without-helppack-integration --disable-firebird-sdbc --disable-mariadb-sdbc --disable-postgresql-sdbc
  --disable-lotuswordpro --disable-lpsolve --disable-coinmp --disable-poppler --disable-gpgmepp --disable-ldap
  --disable-libcmis --disable-sdremote --disable-sdremote-bluetooth --with-fonts --with-theme=colibre
  # Without these, password-protected files don't open
  --disable-nss --disable-openssl --with-tls=no
  --with-system-lockfile=/usr/bin/dotlockfile --with-parallelism="$jobs"
)

step configure
cd /lo/src
NOCONFIGURE=1 ./autogen.sh >/lo/build/autogen.out 2>&1 || fail autogen /lo/build/autogen.out
cd /lo/build
CC=clang-cl CXX=clang-cl CC_FOR_BUILD=gcc CXX_FOR_BUILD=g++ /lo/src/autogen.sh "${options[@]}" >configure.out 2>&1 ||
  fail configure configure.out

step 'tools that the build runs itself, for Linux'
make -k cross-toolset >tools.out 2>&1 || fail cross-toolset tools.out

# These two would produce Linux files: run clang-cl for LibreOffice's gcc wrappers, and make ICU's data a Windows DLL
wrappers=workdir_for_build/LinkTarget/Executable
for n in gcc-wrapper g++-wrapper; do install -m755 /opt/stand-ins/gcc-wrapper "$wrappers/$n"; done
rm -f workdir_for_build/UnpackedTarball/icu/source/bin/pkgdata
install -m755 /opt/stand-ins/pkgdata workdir_for_build/UnpackedTarball/icu/source/bin/pkgdata

step 'LibreOffice, for Windows (hours)'
wineserver -p
# Some parts need Microsoft tools that don't exist here, so make always ends with an error. The list decides.
make -k -j"$jobs" -rs -f /lo/src/Makefile.gbuild build-non-l10n-only gb_SUPPRESS_TESTS=1 SHELL=/bin/bash >build.out 2>&1 || true
grep -E '^make.*\*\*\* ' build.out >failures.out || true
if grep -vFf /opt/expected-failures.txt failures.out; then fail 'unexpected errors, listed above' build.out; fi
grep -q "Target 'build-non-l10n-only' not remade because of errors" build.out || fail 'the build stopped early' build.out
for f in soffice.com soffice.bin sofficeapp.dll swlo.dll sclo.dll sdlo.dll; do
  [ -s "instdir/program/$f" ] || fail "no instdir/program/$f" build.out
done

step pack
tar -chf /lo/out/libreoffice.tar --exclude=instdir/sdk --exclude='instdir/program/*.lib' instdir
step "done: $(find instdir/program -name '*.dll' | wc -l) DLLs, $(tar -tf /lo/out/libreoffice.tar | grep -vc '/$') files"
