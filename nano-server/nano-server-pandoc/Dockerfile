# windows-nano-pandoc: pandoc, the universal document converter, on Nano Server (no LaTeX, so no PDF output).
# Docker Hub categories: developer-tools
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-nano-pandoc):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-nano-pandoc:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# The image the final stage is built on. Defaults to nanoserver-base for WINDOWS_VERSION, which has bsdtar, jq,
# Microsoft Edit, curl and the Visual C++ runtime (ADR 0017). CI pins it to a digest.
# Set with --build-arg BASE_IMAGE=zippy1981/nanoserver-base:ltsc2022.
ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}

# The download is checked in a throwaway stage on the PowerShell nanoserver base, which has Get-FileHash. bsdtar
# unpacks the zip: Expand-Archive crashes pwsh on the ltsc2019 and ltsc2022 bases. Only the pandoc folder is copied out.
FROM zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts AS fetch
USER ContainerAdministrator
SHELL ["pwsh", "-NoProfile", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]

# The pandoc version, from https://github.com/jgm/pandoc/releases. Set with --build-arg PANDOC_VERSION=<version>.
# scripts/check_versions.py compares it with the newest release; bump PANDOC_SHA256 together with it.
ARG PANDOC_VERSION=3.14
# The SHA-256 of pandoc-<PANDOC_VERSION>-windows-x86_64.zip, as shown on the release's asset (its digest).
# Set with --build-arg PANDOC_SHA256=<hash>.
ARG PANDOC_SHA256=0144B96E8C7B023FD382EC5EF5BDC475E873F1019D6FA72502492DF2C9A94A3B

# Download to a file, check the hash, then unpack. Never pipe a download into an extractor: on Windows
# libarchive silently drops the first ~64 KB of a zip read from a pipe.
RUN $zip = 'C:\pandoc.zip'; \
    curl.exe -fsSLo $zip ('https://github.com/jgm/pandoc/releases/download/' + $env:PANDOC_VERSION + '/pandoc-' + $env:PANDOC_VERSION + '-windows-x86_64.zip'); \
    if ($LASTEXITCODE) { throw ('pandoc download failed: ' + $LASTEXITCODE) }; \
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $env:PANDOC_SHA256) { throw 'pandoc zip has the wrong SHA-256' }; \
    New-Item -ItemType Directory C:\unpacked | Out-Null; \
    tar.exe -xf $zip -C C:\unpacked; if ($LASTEXITCODE) { throw ('tar failed: ' + $LASTEXITCODE) }; \
    Move-Item ('C:\unpacked\pandoc-' + $env:PANDOC_VERSION) C:\pandoc; \
    Get-ChildItem C:\pandoc | Format-Table -AutoSize Length, Name

FROM ${BASE_IMAGE}

ARG PANDOC_VERSION=3.14

COPY --from=fetch ["C:/pandoc", "C:/Program Files/pandoc"]

# Put pandoc on the machine PATH, so it is found for every user.
USER ContainerAdministrator
RUN setx /M PATH "%PATH%;C:\Program Files\pandoc"
USER ContainerUser

# Record the installed version and location for consumers of the image.
ENV PANDOC_VERSION=${PANDOC_VERSION} \
    PANDOC_DIR="C:\Program Files\pandoc"

WORKDIR C:/users/containeruser

ENTRYPOINT ["cmd", "/S", "/C"]
CMD ["pandoc", "--version"]
