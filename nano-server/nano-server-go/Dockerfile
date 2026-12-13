# windows-nano-go: Go, MinGit and the micro editor on Nano Server. CI builds the two Go releases Go still supports.
# Docker Hub categories: languages-and-frameworks, developer-tools
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-nano-go):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 --build-arg GO_VERSION=1.26.12 -t windows-nano-go:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# The image the final stage is built on. Defaults to nanoserver-base for WINDOWS_VERSION, which has bsdtar, jq,
# Microsoft Edit and the Visual C++ runtime (ADR 0017). CI pins it to a digest.
# Set with --build-arg BASE_IMAGE=zippy1981/nanoserver-base:ltsc2022.
ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}
FROM ${BASE_IMAGE}

# The Go toolchain version (issue #20). CI builds the two newest Go releases (the ones Go supports), and the default is the newest.
# Set with --build-arg GO_VERSION=1.26.12.
ARG GO_VERSION=1.27.5

# Pinned tool versions and install locations.
# CGO_ENABLED is set below, after the optional C toolchain. nanoserver has no C compiler, so the default is off.
# GOTOOLCHAIN=local: always use this image's Go, and never download a newer one that a go.mod asks for.
ENV \
    GO_VERSION=${GO_VERSION} \
    GOTOOLCHAIN=local \
    GOROOT="C:\\Program Files\\go" \
    GOPATH="C:\\users\\containeruser\\go" \
    MINGIT_VERSION=2.56.1 \
    MINGIT_RELEASE=2.56.1.windows.2 \
    MINGIT_BUILD=2.56.1.2 \
    MINGIT_DIR="C:\\Program Files\\MinGit" \
    MICROEDITOR_VERSION=2.0.15 \
    MICROEDITOR_PATH="C:\\Program Files\\micro-2.0.15"

# Go, MinGit and micro need no host DLLs, so unlike the PHP image there is no
# COPY system32\* step. If one is ever needed, stage it in build.cmd and add the COPY here.

# The artifact cache's IP address (nano-server/nano-server-artifact-cache/README.md). CI sets it when it builds on the
# runner fleet, so every curl download below goes through the cache. Unset, curl downloads directly.
# Set with --build-arg CACHE_IP=172.31.250.10, and build on the cache's network with --network windows-nano-ci.
ARG CACHE_IP
# Where curl finds the .curlrc that sends it to the cache. A build argument, not ENV, so it never reaches the image.
# Set with --build-arg CURL_HOME=C:\curl-cache.
ARG CURL_HOME="C:\\curl-cache"
# With CACHE_IP: trust the cache's root CA, skip the revocation check its CA can't answer, and resolve every host the
# cache serves to the cache. The hosts must match the cache's Caddyfile (tests/test_artifact_cache_builds.py).
RUN if defined CACHE_IP ( mkdir "%CURL_HOME%" && \
    curl.exe -fsS -o "%CURL_HOME%\cache-root.crt" http://%CACHE_IP%:8080/root.crt && \
    (echo cacert = "%CURL_HOME:\=/%/cache-root.crt"& echo ssl-revoke-best-effort& \
    for %h in (github.com codeload.github.com release-assets.githubusercontent.com objects.githubusercontent.com go.dev dl.google.com) do @echo resolve = "%h:443:%CACHE_IP%")> "%CURL_HOME%\.curlrc" )

# Download and install Go. Nanoserver has no "C:\Program Files" folder until we mkdir under it.
# Download to a file first, then tar -xf the file. Piping a zip into tar silently drops about the
# first 64 KB on Windows, and tests/test_no_tar_from_pipe.py forbids it here for good, whatever the
# upstream fix does (https://github.com/zippy1981/windows-nano-baseimages/issues/8).
RUN mkdir "%GOROOT%" && \
    curl -fLO https://go.dev/dl/go%GO_VERSION%.windows-amd64.zip && \
    tar -xf go%GO_VERSION%.windows-amd64.zip -C "%ProgramFiles%" && \
    del go%GO_VERSION%.windows-amd64.zip

# Install MinGit (non-busybox) so go get / modules can fetch from git repositories
RUN mkdir "%MINGIT_DIR%" && \
    curl -fLO https://github.com/git-for-windows/git/releases/download/v%MINGIT_RELEASE%/MinGit-%MINGIT_BUILD%-64-bit.zip && \
    tar -xf MinGit-%MINGIT_BUILD%-64-bit.zip -C "%MINGIT_DIR%" && \
    del MinGit-%MINGIT_BUILD%-64-bit.zip

# Install micro editor
RUN mkdir "%MICROEDITOR_PATH%" && \
    curl -fLO https://github.com/micro-editor/micro/releases/download/v%MICROEDITOR_VERSION%/micro-%MICROEDITOR_VERSION%-win64.zip && \
    tar -xf micro-%MICROEDITOR_VERSION%-win64.zip -C "%ProgramFiles%" && \
    del micro-%MICROEDITOR_VERSION%-win64.zip

# Add what we installed to the path
# The users path is empty at this point so we dont need to append
# Set path. In nano 2019 we need to make the users environment key before we can add values to it. We dont need the call to reg.exe in 2022
RUN reg query HKCU\Environment 2> NUL || reg add HKCU\Environment /v PATH
RUN mkdir "%GOPATH%\bin" && \
    setx PATH "%GOROOT%\bin;%GOPATH%\bin;%MINGIT_DIR%\cmd;%MICROEDITOR_PATH%"

# Optional cgo support (plans/go-cgo.md). These come after the Go, MinGit and micro layers so the cgo-off and cgo-on builds
# share them. CGO=0 (the default) changes nothing in the filesystem. CGO=1 installs llvm-mingw (clang, ucrt, x86_64), which is
# a plain zip that nanoserver's tar can extract on ltsc2019, ltsc2022 and ltsc2025.
# CGO: 1 adds the C toolchain and sets CGO_ENABLED=1; 0 builds the plain image. Set with --build-arg CGO=1.
ARG CGO=0
# The C toolchain for CGO=1. Only llvm-mingw is supported; anything else fails the build. Set with --build-arg CC_TOOLCHAIN=llvm-mingw.
ARG CC_TOOLCHAIN=llvm-mingw
# The llvm-mingw release (a date) to install when CGO=1, from github.com/mstorsjo/llvm-mingw/releases.
# Set with --build-arg LLVM_MINGW_VERSION=20261104.
ARG LLVM_MINGW_VERSION=20261104

RUN if "%CGO%"=="1" if not "%CC_TOOLCHAIN%"=="llvm-mingw" (echo CC_TOOLCHAIN=%CC_TOOLCHAIN% is not supported, only llvm-mingw is && exit /b 1)

# The zip carries toolchains for x86_64, i686, aarch64 and armv7 (plus arm64ec wrappers); only x86_64 is usable here, so the rest
# is deleted in the same RUN to keep the layer small. Debugger and IDE tools (lldb, clangd, clang-tidy, python) are not needed to build.
RUN if "%CGO%"=="1" ( \
    curl -fLO https://github.com/mstorsjo/llvm-mingw/releases/download/%LLVM_MINGW_VERSION%/llvm-mingw-%LLVM_MINGW_VERSION%-ucrt-x86_64.zip && \
    tar -xf llvm-mingw-%LLVM_MINGW_VERSION%-ucrt-x86_64.zip -C "%ProgramFiles%" && \
    del llvm-mingw-%LLVM_MINGW_VERSION%-ucrt-x86_64.zip && \
    ren "%ProgramFiles%\llvm-mingw-%LLVM_MINGW_VERSION%-ucrt-x86_64" llvm-mingw && \
    cd /d "%ProgramFiles%\llvm-mingw" && \
    (for %a in (aarch64 armv7 i686 arm64ec) do (if exist %a-w64-mingw32 rmdir /s /q %a-w64-mingw32) & del /q /f bin\%a-w64-* 2>NUL & ver >NUL) && \
    (for /d %v in (lib\clang\*) do del /q /f %v\lib\windows\*-aarch64.* %v\lib\windows\*-arm.* %v\lib\windows\*-i386.* 2>NUL & ver >NUL) && \
    rmdir /s /q python busybox && \
    (del /q /f bin\lldb* bin\liblldb.dll bin\libpython* bin\clangd.exe bin\clang-tidy.exe 2>NUL & ver >NUL) && \
    setx PATH "%ProgramFiles%\llvm-mingw\bin;%GOROOT%\bin;%GOPATH%\bin;%MINGIT_DIR%\cmd;%MICROEDITOR_PATH%" && \
    go env -w CC=x86_64-w64-mingw32-clang CXX=x86_64-w64-mingw32-clang++ \
    )

# The last download is done, so remove the cache settings. CURL_HOME is a build argument, so the image's curl never
# looks there anyway.
RUN if exist "%CURL_HOME%" rmdir /s /q "%CURL_HOME%"

ENV CGO_ENABLED=${CGO}

# The container has two users, ContainerAdministrator and ContainerUser.
# They don't show up in the Net User command, but they have profile directories with registry hives.
WORKDIR C:/users/containeruser

# Set the entry point and default command
ENTRYPOINT ["cmd", "/S", "/C"]
