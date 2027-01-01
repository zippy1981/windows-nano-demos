# windows-nano-editors: Console text editors on Nano Server: GNU nano and Helix, plus Microsoft Edit from the base image.
# Docker Hub categories: developer-tools
#
# The editors need a console: run the image with docker run -it. CI runs only their non-interactive checks.
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-nano-editors):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-nano-editors:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# The image the final stage is built on. Defaults to nanoserver-base for WINDOWS_VERSION, which has bsdtar, jq,
# Microsoft Edit and the Visual C++ runtime (ADR 0017). CI pins it to a digest.
# Set with --build-arg BASE_IMAGE=zippy1981/nanoserver-base:ltsc2022.
ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}

# Downloads are checked and unpacked in a throwaway stage on the PowerShell nanoserver base. Helix needs
# vcruntime140.dll and vcruntime140_1.dll, which the base image ships in System32.
FROM zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts AS fetch
USER ContainerAdministrator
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

SHELL ["pwsh", "-NoProfile", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]
# Docker passes each RUN to pwsh -Command, and Windows argument parsing strips double quotes, so strings with
# spaces use single quotes and + rather than "...".
# 7-Zip unpacks the downloads. The nano zip uses Deflate64, which PowerShell's Expand-Archive can't decompress and the
# base's bsdtar (vanilla libarchive 3.8.11) writes as zero bytes: https://github.com/zippy1981/windows-nano-baseimages/issues/7
# (a fix is merged in #21 but not in a published base). bsdtar does read the .7z "extra" package, which holds the
# 64-bit 7za.exe. 7zr.exe is not used: it is a 32-bit program and Nano Server has no WoW64, so it can't start.
# Drop 7-Zip once a base with the Deflate64 fix is on Docker Hub.
ENV SEVENZIP_VERSION=26.06 \
    SEVENZIP_EXTRA_SHA256=396C180F12D2247C24B0B1FCD482C6FC2A2700F61211FFEDE1061DD971F5E104
RUN $base = 'https://github.com/ip7z/7zip/releases/download/' + ${env:SEVENZIP_VERSION}; \
    $extra = '7z' + (${env:SEVENZIP_VERSION} -replace '[.]', '') + '-extra.7z'; \
    curl.exe -fsSLo C:\7z-extra.7z ($base + '/' + $extra); if ($LASTEXITCODE) { throw ($extra + ' download failed: ' + $LASTEXITCODE) }; \
    if ((Get-FileHash C:\7z-extra.7z).Hash -ne ${env:SEVENZIP_EXTRA_SHA256}) { throw ($extra + ' has the wrong SHA-256') }; \
    New-Item -ItemType Directory C:\7z | Out-Null; \
    tar.exe -xf C:\7z-extra.7z -C C:\7z; if ($LASTEXITCODE) { throw ('tar exited with ' + $LASTEXITCODE) }; \
    if (-not (Test-Path C:\7z\x64\7za.exe)) { throw '7za.exe is missing after extraction' }; \
    Remove-Item C:\7z-extra.7z
COPY Get-VerifiedZip.ps1 C:/build/Get-VerifiedZip.ps1

# One RUN per editor, so a broken one is easy to drop. Each download is pinned by version and SHA-256. Microsoft Edit
# isn't downloaded: the base image has it on PATH (ADR 0017).

# GNU nano 7.2 for Windows (okibcn), built with MinGW against the UCRT. The port's last release is from 2023.
ENV NANO_VERSION=7.2-22.1 \
    NANO_SHA256=CE50A799A5FAE37AC36FF2D7F3680968CA4AF11A808EDAD96BCCE746C13CCD20
RUN C:\build\Get-VerifiedZip.ps1 -Destination C:\x\nano -Executable nano.exe \
      -Url "https://github.com/okibcn/nano-for-windows/releases/download/v${env:NANO_VERSION}/nano-for-windows_win64_v${env:NANO_VERSION}.zip" \
      -Sha256 ${env:NANO_SHA256}; \
    New-Item -ItemType Directory C:\editors\nano | Out-Null; \
    Move-Item C:\x\nano\nano.exe, C:\x\nano\.nanorc, C:\x\nano\LICENSE C:\editors\nano

ENV HELIX_VERSION=25.07.1 \
    HELIX_SHA256=5C8325CED8BACD8418D62706F669E96D9C3578A9237526E34D546900CBC049B6
RUN C:\build\Get-VerifiedZip.ps1 -Destination C:\x\helix -Executable "helix-${env:HELIX_VERSION}-x86_64-windows\hx.exe" \
      -Url "https://github.com/helix-editor/helix/releases/download/${env:HELIX_VERSION}/helix-${env:HELIX_VERSION}-x86_64-windows.zip" \
      -Sha256 ${env:HELIX_SHA256}; \
    Move-Item "C:\x\helix\helix-${env:HELIX_VERSION}-x86_64-windows" C:\editors\helix; \
    Remove-Item -Recurse C:\editors\helix\contrib

FROM ${BASE_IMAGE}

COPY --from=fetch ["C:/editors/nano", "C:/Program Files/nano"]
COPY --from=fetch ["C:/editors/helix", "C:/Program Files/helix"]

# The nano port can't start on ltsc2019: it exits with 0xC0000139 (STATUS_ENTRYPOINT_NOT_FOUND), because it imports
# a function ltsc2019's DLLs don't have. Leave it out there rather than ship a program that can't run.
ARG WINDOWS_VERSION
USER ContainerAdministrator
RUN if "%WINDOWS_VERSION%"=="2019" rmdir /s /q "C:\Program Files\nano"
USER ContainerUser

# Helix finds its themes and tree-sitter grammars through HELIX_RUNTIME
ENV HELIX_RUNTIME="C:\\Program Files\\helix\\runtime"
ENV PATH="C:\\Program Files\\nano;C:\\Program Files\\helix;${PATH}"
