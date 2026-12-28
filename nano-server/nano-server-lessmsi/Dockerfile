# windows-nano-lessmsi: the lessmsi command line, which extracts the files of an MSI without installing it, on Nano Server.
# Docker Hub categories: developer-tools
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-nano-lessmsi):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-nano-lessmsi:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# The image the final stage is built on. Defaults to nanoserver-base for WINDOWS_VERSION, which has bsdtar, jq,
# Microsoft Edit, curl and the Visual C++ runtime (ADR 0017). CI pins it to a digest.
# Set with --build-arg BASE_IMAGE=zippy1981/nanoserver-base:ltsc2022.
ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}

# Upstream lessmsi is a 32-bit .NET Framework program, which Nano Server can't run. This stage builds the .NET 10 port
# (https://github.com/zippy1981/lessmsi/pull/3) from source, with its runtime, on the PowerShell nanoserver base.
FROM zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts AS fetch
USER ContainerAdministrator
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
    for %h in (github.com codeload.github.com) do @echo resolve = "%h:443:%CACHE_IP%")> "%CURL_HOME%\.curlrc" )

SHELL ["pwsh", "-NoProfile", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]

# The commit of https://github.com/zippy1981/lessmsi to build. Set with --build-arg LESSMSI_COMMIT=<sha>, and
# LESSMSI_SHA256 with it.
ARG LESSMSI_COMMIT=8260497c25f593a1a8106250b7edece3acd7aa51
# The SHA-256 of that commit's source zip. Set with --build-arg LESSMSI_SHA256=<hash>.
ARG LESSMSI_SHA256=4DE92DDB113FB06EA3E0D8A4BA6BC431A0F6EE6D129CFEA5F417B514414B3915
# The .NET SDK that builds it, which also decides the runtime the image carries. Set with
# --build-arg DOTNET_SDK_VERSION=<version>. scripts/check_versions.py compares it with the newest release; bump
# DOTNET_SDK_SHA512 together with it.
ARG DOTNET_SDK_VERSION=10.0.405
# The SHA-512 of dotnet-sdk-<DOTNET_SDK_VERSION>-win-x64.zip, from the release's entry in
# https://github.com/dotnet/core/blob/main/release-notes/10.0/releases.json.
# Set with --build-arg DOTNET_SDK_SHA512=<hash>.
ARG DOTNET_SDK_SHA512=0F6F74B00A3A610520F722AE54EF00FDD5039DF797EAE23F42ED705A0D7D156759CA4AEDBF888F5039D60D75E9A547E330E03E3F73A567A06C519FB09237C282

ENV DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_NOLOGO=1

# Download to a file, check the hash, then unpack.
RUN curl.exe -fsSLo C:\src.zip ('https://github.com/zippy1981/lessmsi/archive/' + $env:LESSMSI_COMMIT + '.zip'); \
    if ($LASTEXITCODE) { throw ('lessmsi download failed: ' + $LASTEXITCODE) }; \
    if ((Get-FileHash C:\src.zip -Algorithm SHA256).Hash -ne $env:LESSMSI_SHA256) { throw 'lessmsi zip has the wrong SHA-256' }; \
    New-Item -ItemType Directory C:\src | Out-Null; \
    tar.exe -xf C:\src.zip -C C:\src --strip-components 1; if ($LASTEXITCODE) { throw ('tar failed: ' + $LASTEXITCODE) }

# The cache doesn't serve the .NET SDK's host, and its .curlrc trusts only the cache's CA, so remove it first.
SHELL ["cmd", "/S", "/C"]
RUN if exist "%CURL_HOME%" rmdir /s /q "%CURL_HOME%"
SHELL ["pwsh", "-NoProfile", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]

RUN curl.exe -fsSLo C:\sdk.zip ('https://builds.dotnet.microsoft.com/dotnet/Sdk/' + $env:DOTNET_SDK_VERSION + '/dotnet-sdk-' + $env:DOTNET_SDK_VERSION + '-win-x64.zip'); \
    if ($LASTEXITCODE) { throw ('.NET SDK download failed: ' + $LASTEXITCODE) }; \
    if ((Get-FileHash C:\sdk.zip -Algorithm SHA512).Hash -ne $env:DOTNET_SDK_SHA512) { throw '.NET SDK zip has the wrong SHA-512' }; \
    New-Item -ItemType Directory C:\dotnet | Out-Null; \
    tar.exe -xf C:\sdk.zip -C C:\dotnet; if ($LASTEXITCODE) { throw ('tar failed: ' + $LASTEXITCODE) }

RUN C:\dotnet\dotnet.exe publish -c Release -r win-x64 --self-contained -p:UseSharedCompilation=false \
    -o C:\lessmsi C:\src\src\LessMsi.DotNet; if ($LASTEXITCODE) { throw ('dotnet publish failed: ' + $LASTEXITCODE) }; \
    Copy-Item C:\src\LICENSE C:\lessmsi

FROM ${BASE_IMAGE}

ARG LESSMSI_COMMIT=8260497c25f593a1a8106250b7edece3acd7aa51

COPY --from=fetch ["C:/lessmsi", "C:/Program Files/lessmsi"]

# Put lessmsi on the machine PATH, so it is found for every user.
USER ContainerAdministrator
RUN setx /M PATH "%PATH%;C:\Program Files\lessmsi"
USER ContainerUser

# Record the source commit for consumers of the image.
ENV LESSMSI_COMMIT=${LESSMSI_COMMIT}

WORKDIR C:/users/containeruser

ENTRYPOINT ["cmd", "/S", "/C"]
CMD ["lessmsi", "h"]
