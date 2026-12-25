# windows-servercore-lessmsi: the lessmsi command line, which extracts the files of an MSI without installing it.
# Docker Hub categories: developer-tools
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-servercore-lessmsi):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-servercore-lessmsi:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# lessmsi can NOT run on nanoserver, so this image is based on servercore. lessmsi.exe and its DLLs are 32-bit
# .NET Framework assemblies (plus the native wixcab.dll and mspack.dll), and nanoserver has neither WoW64 nor the
# .NET Framework. It also reads MSI databases through Windows Installer's msi.dll, which nanoserver doesn't ship.
# Set with --build-arg BASE_IMAGE=mcr.microsoft.com/windows/servercore:ltsc2022-amd64.
ARG BASE_IMAGE=mcr.microsoft.com/windows/servercore:ltsc${WINDOWS_VERSION}-amd64

# The download is checked and unpacked in a throwaway stage on the PowerShell nanoserver base.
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
    for %h in (github.com codeload.github.com release-assets.githubusercontent.com objects.githubusercontent.com) do @echo resolve = "%h:443:%CACHE_IP%")> "%CURL_HOME%\.curlrc" )

SHELL ["pwsh", "-NoProfile", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]

# The lessmsi version, from https://github.com/activescott/lessmsi/releases. Set with --build-arg LESSMSI_VERSION=<version>.
# scripts/check_versions.py compares it with the newest release; bump LESSMSI_SHA256 together with it.
ARG LESSMSI_VERSION=2.12.14
# The SHA-256 of lessmsi-v<LESSMSI_VERSION>.zip. Set with --build-arg LESSMSI_SHA256=<hash>.
ARG LESSMSI_SHA256=450E99A0B081F12385A4543FBB3A59A2410822FEE88979A7F59CED2CF52F823E

# Download to a file, check the hash, then unpack.
RUN $zip = 'C:\lessmsi.zip'; \
    curl.exe -fsSLo $zip ('https://github.com/activescott/lessmsi/releases/download/v' + $env:LESSMSI_VERSION + '/lessmsi-v' + $env:LESSMSI_VERSION + '.zip'); \
    if ($LASTEXITCODE) { throw ('lessmsi download failed: ' + $LASTEXITCODE) }; \
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $env:LESSMSI_SHA256) { throw 'lessmsi zip has the wrong SHA-256' }; \
    New-Item -ItemType Directory C:\lessmsi | Out-Null; \
    tar.exe -xf $zip -C C:\lessmsi; if ($LASTEXITCODE) { throw ('tar failed: ' + $LASTEXITCODE) }

FROM ${BASE_IMAGE}

ARG LESSMSI_VERSION=2.12.14

COPY --from=fetch ["C:/lessmsi", "C:/Program Files/lessmsi"]

# Put lessmsi on the machine PATH, so it is found for every user.
RUN setx /M PATH "%PATH%;C:\Program Files\lessmsi"

# servercore runs as ContainerAdministrator by default. Extracting an MSI needs no administrator.
USER ContainerUser

# Record the installed version for consumers of the image.
ENV LESSMSI_VERSION=${LESSMSI_VERSION}

WORKDIR C:/users/containeruser

# lessmsi with no arguments opens its window, so the default command prints the command line help.
ENTRYPOINT ["cmd", "/S", "/C"]
CMD ["lessmsi", "h"]
