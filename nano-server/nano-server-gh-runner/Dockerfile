# windows-nano-gh-runner: Self-hosted GitHub Actions runner with pwsh, MinGit and a docker CLI for the host's daemon.
# Docker Hub categories: integration-and-delivery, developer-tools
#
# It has the docker CLI but no daemon. Run it with the host's docker pipe mounted, which needs process isolation:
#   docker run --isolation=process -v \\.\pipe\docker_engine:\\.\pipe\docker_engine ...
# See run-runner.ps1.
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-nano-gh-runner):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-nano-gh-runner:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# The image the final stage is built on. Defaults to nanoserver-base's -pwsh tag for WINDOWS_VERSION: PowerShell 7,
# bsdtar, jq, Microsoft Edit and the Visual C++ runtime (ADR 0017). CI pins it to a digest.
# Set with --build-arg BASE_IMAGE=zippy1981/nanoserver-base:ltsc2022-pwshlts.
ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts
FROM ${BASE_IMAGE}

ENV \
    RUNNER_VERSION=2.339.0 \
    DOCKER_VERSION=29.9.3 \
    MINGIT_VERSION=2.56.1.2 \
    MINGIT_TAG=v2.56.1.windows.2 \
    RUNNER_DIR="C:\\actions-runner" \
    PWSH_DIR="C:\\Program Files\\PowerShell\\7" \
    DOCKER_DIR="C:\\Program Files\\docker" \
    MINGIT_DIR="C:\\Program Files\\MinGit"

# The runner configures itself and writes to its own folder, and docker pipe access is easier as admin
USER ContainerAdministrator

# PowerShell 7 comes from the base image (the -pwsh tag), already on the machine PATH: many actions, and the runner's
# default Windows shell, need it. The runner also shells out to powershell.exe, which nano server doesn't have, so a
# copy of pwsh stands in for it.
RUN copy "%PWSH_DIR%\pwsh.exe" "%PWSH_DIR%\powershell.exe"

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
    for %h in (github.com codeload.github.com release-assets.githubusercontent.com objects.githubusercontent.com download.docker.com) do @echo resolve = "%h:443:%CACHE_IP%")> "%CURL_HOME%\.curlrc" )

# Docker CLI only. The zip also contains dockerd.exe, which we don't need.
RUN curl -fLo docker.zip https://download.docker.com/win/static/stable/x86_64/docker-%DOCKER_VERSION%.zip && \
    tar -xf docker.zip -C "%ProgramFiles%" docker/docker.exe && \
    del docker.zip

# Not GIT_DIR: git reads that as the repository location.
# MinGit goes in its own folder: its etc/gitconfig includes "C:/Program Files/Git/etc/gitconfig", so installing it there makes a circular include
# MinGit so actions/checkout does a real clone instead of falling back to the REST API tarball.
# The busybox flavour, because git submodule (which checkout always calls) is a shell script and plain MinGit has no sh.
RUN mkdir "%MINGIT_DIR%" && \
    curl -fLo mingit.zip https://github.com/git-for-windows/git/releases/download/%MINGIT_TAG%/MinGit-%MINGIT_VERSION%-busybox-64-bit.zip && \
    tar -xf mingit.zip -C "%MINGIT_DIR%" && \
    del mingit.zip

# The runner itself. It is self-contained .NET, so nano server can run it.
RUN mkdir "%RUNNER_DIR%" && \
    curl -fLo runner.zip https://github.com/actions/runner/releases/download/v%RUNNER_VERSION%/actions-runner-win-x64-%RUNNER_VERSION%.zip && \
    tar -xf runner.zip -C "%RUNNER_DIR%" && \
    del runner.zip

# The last download is done, so remove the cache settings. CURL_HOME is a build argument, so the image's curl never
# looks there anyway.
RUN if exist "%CURL_HOME%" rmdir /s /q "%CURL_HOME%"

# We are ContainerAdministrator, so set the machine path
RUN setx /M PATH "%PATH%;%DOCKER_DIR%;%MINGIT_DIR%\cmd"

COPY start.ps1 C:/actions-runner/start.ps1

# Before every job, the runner runs this hook. It fails the job when the host's Docker data-root drive has less than
# FLEET_MIN_FREE_GB (default 20) free, measured through the disk probe volume the fleet's compose files mount at
# C:\fleet-disk-probe (ADR 0021). Without the volume it only warns. FLEET_MIN_FREE_GB=0 turns it off.
COPY job-started.ps1 C:/actions-runner/job-started.ps1
ENV ACTIONS_RUNNER_HOOK_JOB_STARTED="C:\\actions-runner\\job-started.ps1"

WORKDIR C:/actions-runner

ENTRYPOINT ["C:\\Program Files\\PowerShell\\7\\pwsh.exe", "-NoLogo", "-NoProfile", "-File", "C:\\actions-runner\\start.ps1"]
