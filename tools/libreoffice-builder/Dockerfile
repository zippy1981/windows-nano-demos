# libreoffice-builder: cross-builds LibreOffice for Windows x64 on Linux, with clang-cl, lld-link and Microsoft's libraries.
#
# Local use only. The Visual C++ and Windows SDK files in this image are Microsoft's and may not be redistributed:
# never push this image to a registry. Building it accepts the Visual Studio Build Tools licence.
#
# build.sh builds this image and runs it. To build only the image, on Linux or in WSL:
#   docker build --build-arg MSVC_WINE_COMMIT=<commit> -t libreoffice-builder .
FROM debian:13-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

SHELL ["/bin/bash", "-eo", "pipefail", "-c"]

# The -dev packages are for the tools the build compiles for Linux and then runs itself
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      autoconf automake bison bzip2 ca-certificates clang-19 clang-tools-19 cmake curl file flex g++ gawk gettext git \
      gperf libarchive-zip-perl libcairo2-dev libexpat1-dev libfont-ttf-perl libfontconfig-dev libfreetype-dev \
      libglib2.0-dev liblockfile-bin libtool libx11-dev libxml2-dev libxrandr-dev libxslt1-dev lld-19 llvm-19 make \
      meson msitools nasm ninja-build patch perl pkg-config procps python3 python3-dev python3-setuptools rsync \
      unzip uuid-dev wine wine64 xsltproc xz-utils zip zlib1g-dev >/dev/null \
 && rm -rf /var/lib/apt/lists/* && git config --global --add safe.directory '*'

# The msvc-wine commit whose vsdownload.py fetches Visual C++ and the Windows SDK from Microsoft.
# Set it with --build-arg MSVC_WINE_COMMIT=<commit>.
ARG MSVC_WINE_COMMIT=38ecd7f1e1d8a0d247e68e1c35499ae089b4fe02
# The test at the end fails when Microsoft changes the SDK version, which later steps and the rc shim name
RUN git init -q /opt/msvc-wine && cd /opt/msvc-wine \
 && git fetch -q --depth 1 https://github.com/mstorsjo/msvc-wine "$MSVC_WINE_COMMIT" && git checkout -q FETCH_HEAD \
 && { ./vsdownload.py --accept-license --major 17 --architecture x64 --dest /opt/msvc >/tmp/vs.log 2>&1 || { tail -20 /tmp/vs.log; exit 1; }; } \
 && ./install.sh /opt/msvc >/dev/null && rm /tmp/vs.log \
 && test -d /opt/msvc/kits/10/Include/10.0.26100.0 && ls /opt/msvc/VC/Tools/MSVC

# Wine programs look for a temporary folder under these names
RUN export USER=root WINEDEBUG=-all; for n in TEMP TMP; do wine reg add 'HKCU\Environment' /v $n /t REG_SZ /d 'Z:\tmp' /f; done; wineserver -w

# Windows ignores case in file names and Linux doesn't: links for folders and files that LibreOffice names differently
COPY pragma-libs.txt /opt/
RUN cd /opt/msvc/VC/Tools/MSVC/* && ln -sfn include Include && ln -sfn lib Lib \
 && { [ -e atlmfc/include/atlcommem.h ] || ln -s ATLComMem.h atlmfc/include/atlcommem.h; } \
 && cd /opt/msvc/kits/10/Include/10.0.26100.0/um && { [ -e SqlUcode.h ] || ln -s sqlucode.h SqlUcode.h; } \
 && for d in /opt/msvc/kits/10/lib/*/um/x64 /opt/msvc/VC/Tools/MSVC/*/lib/x64; do cd "$d"; while read -r n; do \
      l=$(ls | grep -ix -m1 -- "$n" || true); [ -z "$l" ] || [ -e "$n" ] || ln -s "$l" "$n"; done </opt/pragma-libs.txt; done

# The same for every header, through clang's virtual file system
COPY vfs_overlay.py /opt/
RUN K='/opt/msvc/Windows Kits/10/Include/10.0.26100.0'; \
    python3 /opt/vfs_overlay.py /opt/vfs.yaml /opt/msvc/VC/Tools/MSVC/*/include "$K/um" "$K/shared" "$K/ucrt" "$K/winrt"

# Compiler shims, under every name the build uses, and the 128-bit division helper that the link shim adds
COPY --chmod=755 shims/ /shims/
COPY --chmod=755 stand-ins/ /opt/stand-ins/
COPY udivti3.c /tmp/
RUN cd /shims && ln -s cygpath cygpath.exe && ln -s lib lib.exe && ln -s lib LIB.EXE && ln -s link link.exe && ln -s link LINK.EXE \
 && ln -s link lld-link && ln -s ml64 ml64.exe && ln -s mt mt.exe && ln -s rc rc.exe && ln -s rc RC.EXE \
 && ln -s nmake nmake.exe && ln -s nmake msbuild.exe && ln -s nmake MSBuild.exe \
 && clang-cl-19 --target=x86_64-pc-windows-msvc /c /O2 /GS- /Zl /Fo/tmp/udivti3.obj /tmp/udivti3.c \
 && llvm-lib-19 /out:/shims/rt128.lib /tmp/udivti3.obj && rm /tmp/udivti3.*

COPY expected-failures.txt /opt/
COPY --chmod=755 build-inside.sh /opt/
ENV PATH=/shims:$PATH USER=root WINEDEBUG=-all container=docker
ENTRYPOINT ["/opt/build-inside.sh"]
