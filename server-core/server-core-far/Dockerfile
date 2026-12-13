# windows-servercore-far: Far Manager 3 (x64) on Server Core. Run it with docker run -it.
# Docker Hub categories: developer-tools
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-servercore-far):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-servercore-far:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# Far Manager can NOT run on nanoserver, so this image is based on servercore.
# Far.exe statically imports desktop Win32 DLLs that nanoserver doesn't ship (WINSPOOL.DRV, COMDLG32,
# SHELL32, SETUPAPI, IMM32, ...). On nanoserver ltsc2022 it exits with 0xC0000135 (STATUS_DLL_NOT_FOUND)
# before printing anything. Copying those DLLs over from servercore just changes the error to
# 0xC0000139 (STATUS_ENTRYPOINT_NOT_FOUND), because the OS DLLs depend on each other across SKUs.
# Set with --build-arg BASE_IMAGE=mcr.microsoft.com/windows/servercore:ltsc2022-amd64.
ARG BASE_IMAGE=mcr.microsoft.com/windows/servercore:ltsc${WINDOWS_VERSION}-amd64
FROM ${BASE_IMAGE}

# Pinned versions. FAR_BUILD/FAR_DATE identify the stable build listed on https://www.farmanager.com/download.php
ENV \
    FAR_VERSION=3.0.6699 \
    FAR_BUILD=6699 \
    FAR_DATE=20260614 \
    SEVENZIP_VERSION=26.06 \
    FAR_DIR="C:\\Program Files\\Far Manager"

SHELL ["cmd", "/S", "/C"]

# The artifact cache's IP address (nano-server/nano-server-artifact-cache/README.md). CI sets it when it builds on the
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
    for %h in (github.com codeload.github.com release-assets.githubusercontent.com objects.githubusercontent.com www.farmanager.com) do @echo resolve = "%h:443:%CACHE_IP%")> "%CURL_HOME%\.curlrc" )

# Far Manager is only published as .7z and .msi. Windows Server's tar.exe can't read Far's .7z
# ("tar: LZMA codec is unsupported" on ltsc2022), so we download the standalone 7zr.exe (a 32-bit
# binary; servercore has WoW64, nanoserver doesn't), extract with it, and delete it again.
# Far statically links the VC runtime (no vcruntime140.dll / msvcp140.dll imports), so no DLLs need staging.
RUN curl -fL -o C:\7zr.exe https://github.com/ip7z/7zip/releases/download/%SEVENZIP_VERSION%/7zr.exe && \
    curl -fL -o C:\far.7z https://www.farmanager.com/files/Far30b%FAR_BUILD%.x64.%FAR_DATE%.7z && \
    C:\7zr.exe x C:\far.7z -o"%FAR_DIR%" -y && \
    del C:\far.7z C:\7zr.exe

# The last download is done, so remove the cache settings. CURL_HOME is a build argument, so the image's curl never
# looks there anyway.
RUN if exist "%CURL_HOME%" rmdir /s /q "%CURL_HOME%"

# servercore runs as ContainerAdministrator by default; nanoserver runs as ContainerUser.
# Switch so this image behaves like the nanoserver ones (non-admin user, PATH in that user's HKCU).
USER ContainerUser

# Add Far to the path
# The users path is empty at this point so we dont need to append
# Set path. In nano 2019 we need to make the users environment key before we can add values to it. We dont need the call to reg.exe in 2022
RUN reg query HKCU\Environment 2> NUL || reg add HKCU\Environment /v PATH
RUN setx PATH "%FAR_DIR%"

# The container has two users, ContainerAdministrator and ContainerUser.
# They don't show up in the Net User command, but they have profile directories with registry hives.
WORKDIR C:/users/containeruser

# Set the entry point and default command
ENTRYPOINT ["cmd", "/S", "/C"]
