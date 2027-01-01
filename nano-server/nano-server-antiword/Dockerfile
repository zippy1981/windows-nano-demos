# windows-nano-antiword: antiword 0.37, the Microsoft Word .doc to text converter, on Nano Server.
# Docker Hub categories: developer-tools
#
# antiword has no maintained Windows build, so a Nano Server (-pwsh) build stage compiles it from the pinned source with llvm-mingw
# (static, no extra DLLs). The final image is nanoserver-base plus antiword.exe and its mapping files in C:\antiword.
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-nano-antiword):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-nano-antiword:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# The image the final stage is built on. Defaults to nanoserver-base for WINDOWS_VERSION (ADR 0017); CI pins it to a digest.
# Set with --build-arg BASE_IMAGE=zippy1981/nanoserver-base:ltsc2022.
ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}

# Build stage: compile antiword on Nano Server. llvm-mingw runs on Nano Server, and the -pwsh base has bsdtar, curl and
# PowerShell 7 for the SHA-256 checks.
FROM zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts AS build

# The antiword release to build. Debian keeps the original upstream tarball (winfield.demon.nl is often down).
# Set with --build-arg ANTIWORD_VERSION=0.37 (the SHA-256 below is for 0.37 only).
ARG ANTIWORD_VERSION=0.37
# SHA-256 of antiword_${ANTIWORD_VERSION}.orig.tar.gz. The build fails if the download differs.
# Set with --build-arg ANTIWORD_SHA256=<hash> when changing ANTIWORD_VERSION.
ARG ANTIWORD_SHA256=4415e79d9f4c8d282a1cffbdaffe7ec0178982b9608e79bfd18561234a43e0cc
# The llvm-mingw release (a date) used as the C compiler, from github.com/mstorsjo/llvm-mingw/releases.
# Set with --build-arg LLVM_MINGW_VERSION=20261104 (the SHA-256 below is for that release only).
ARG LLVM_MINGW_VERSION=20261104
# SHA-256 of llvm-mingw-${LLVM_MINGW_VERSION}-ucrt-x86_64.zip. The build fails if the download differs.
# Set with --build-arg LLVM_MINGW_SHA256=<hash> when changing LLVM_MINGW_VERSION.
ARG LLVM_MINGW_SHA256=552191b5754c49a5a20723276a6fc56541ea1922c4c50b7b669022333fc1b40f

# The C files that make up the Windows (Cygwin/MinGW) build of antiword, from Makefile.cygming.
ENV ANTIWORD_SOURCES="main_u.c asc85enc.c blocklist.c chartrans.c datalist.c depot.c dib2eps.c doclist.c fail.c finddata.c findtext.c fmt_text.c fontlist.c fonts.c fonts_u.c hdrftrlist.c imgexam.c imgtrans.c jpeg2eps.c listlist.c misc.c notes.c options.c out2window.c output.c pdf.c pictlist.c png2eps.c postscript.c prop0.c prop2.c prop6.c prop8.c properties.c propmod.c rowlist.c sectlist.c stylelist.c stylesheet.c summary.c tabstop.c text.c unix.c utf8.c word2text.c worddos.c wordlib.c wordmac.c wordole.c wordwin.c xmalloc.c xml.c"

# The artifact cache's IP address (https://github.com/kothar-hq/windows-runner-fleet-images/tree/main/images/artifact-cache). CI sets it when it builds on the
# runner fleet, so the curl downloads below go through the cache. Unset, curl downloads directly.
# Set with --build-arg CACHE_IP=172.31.250.10, and build on the cache's network with --network windows-nano-ci.
ARG CACHE_IP
# Where curl finds the .curlrc that sends it to the cache. A build argument, not ENV, so it never reaches the image.
# Set with --build-arg CURL_HOME=C:\curl-cache.
ARG CURL_HOME="C:\\curl-cache"
# With CACHE_IP: trust the cache's root CA, skip the revocation check its CA can't answer, and resolve the hosts this
# image downloads from to the cache. They must be hosts the cache's Caddyfile serves (tests/test_artifact_cache_builds.py).
RUN if defined CACHE_IP ( mkdir "%CURL_HOME%" && \
    curl.exe -fsS -o "%CURL_HOME%\cache-root.crt" http://%CACHE_IP%:8080/root.crt && \
    (echo cacert = "%CURL_HOME:\=/%/cache-root.crt"& echo ssl-revoke-best-effort& \
    for %h in (github.com codeload.github.com release-assets.githubusercontent.com objects.githubusercontent.com) do @echo resolve = "%h:443:%CACHE_IP%")> "%CURL_HOME%\.curlrc" )

# Download the compiler and the source to files (never pipe into tar), check their SHA-256, then extract.
RUN curl -fLo C:\llvm-mingw.zip https://github.com/mstorsjo/llvm-mingw/releases/download/%LLVM_MINGW_VERSION%/llvm-mingw-%LLVM_MINGW_VERSION%-ucrt-x86_64.zip && \
    curl -fLo C:\antiword.tar.gz http://deb.debian.org/debian/pool/main/a/antiword/antiword_%ANTIWORD_VERSION%.orig.tar.gz && \
    pwsh -NoProfile -Command "$want = @{ 'C:\llvm-mingw.zip' = $env:LLVM_MINGW_SHA256; 'C:\antiword.tar.gz' = $env:ANTIWORD_SHA256 }; foreach ($file in $want.Keys) { $got = (Get-FileHash -Algorithm SHA256 -Path $file).Hash; if ($got -ne $want[$file]) { throw ('{0} has SHA-256 {1}, expected {2}' -f $file, $got, $want[$file]) } }" && \
    tar -xf C:\llvm-mingw.zip -C C:\ && \
    ren C:\llvm-mingw-%LLVM_MINGW_VERSION%-ucrt-x86_64 llvm-mingw && \
    tar -xf C:\antiword.tar.gz -C C:\ && \
    ren C:\antiword-%ANTIWORD_VERSION% antiword-src

# Compile statically. -D__CYGMING__ selects the Windows paths in antiword.h: resources are read from C:\antiword
# (or ANTIWORDHOME). Then lay out C:\antiword\antiword.exe and the mapping files the way Makefile.cygming's global_install does.
WORKDIR C:/antiword-src
RUN copy Unix-only\fontinfo.h . && \
    C:\llvm-mingw\bin\clang.exe -O2 -D__CYGMING__ -DNDEBUG -static %ANTIWORD_SOURCES% -o antiword.exe && \
    mkdir C:\antiword && \
    copy antiword.exe C:\antiword && \
    copy Resources\*.txt C:\antiword && \
    copy Resources\fontnames C:\antiword && \
    copy Docs\COPYING C:\antiword && \
    C:\antiword\antiword.exe

# Final stage: nanoserver-base plus the compiled antiword.
FROM ${BASE_IMAGE}

# Where antiword.exe and its mapping files live. This is also the folder antiword looks in when ANTIWORDHOME is not set.
ENV ANTIWORD_DIR="C:\\antiword"
# antiword warns it cannot find a HOME directory unless this is set; it also names the folder with the mapping files.
ENV ANTIWORDHOME="C:\\antiword"
COPY --from=build C:/antiword C:/antiword

# Add the install folder to the user PATH. Nano Server 2019 needs the HKCU\Environment key
# to exist before setx can write to it; 2022 and later create it on demand.
RUN reg query HKCU\Environment 2> NUL || reg add HKCU\Environment /v PATH
RUN setx PATH "%ANTIWORD_DIR%"

# The container has two users, ContainerAdministrator and ContainerUser.
# They don't show up in the Net User command, but they have profile directories with registry hives.
WORKDIR C:/users/containeruser

# Set the entry point and default command
ENTRYPOINT ["cmd", "/S", "/C"]
