# windows-nano-cscript: cscript with VBScript and JScript, from Wine, on Nano Server.
# Docker Hub categories: developer-tools, languages-and-frameworks
#
# Nano Server has no Windows Script Host. tools/wine-script-host builds Wine's version of it for real Windows, and this
# image downloads that package and registers its COM classes.
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-nano-cscript):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-nano-cscript:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# The image the final stage is built on. Defaults to nanoserver-base for WINDOWS_VERSION (ADR 0017); CI pins it to a digest.
# Set with --build-arg BASE_IMAGE=zippy1981/nanoserver-base:ltsc2022.
ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}

FROM zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts AS fetch
# The package to install, a release tag of this repository made with tools/wine-script-host.
# Set with --build-arg SCRIPT_HOST_RELEASE=wine-script-host-12.0-rc3-1.
ARG SCRIPT_HOST_RELEASE=wine-script-host-12.0-rc3-1
# SHA-256 of the release's wine-script-host.tar.gz. The build fails if the download differs.
# Set with --build-arg SCRIPT_HOST_SHA256=<hash> when changing SCRIPT_HOST_RELEASE.
ARG SCRIPT_HOST_SHA256=5a1caec9a48f661f04c23f291c36db86cb5d7b632796f3e06e95915a76d55123
RUN curl -fLo C:\package.tar.gz https://github.com/zippy1981/windows-nano-demos/releases/download/%SCRIPT_HOST_RELEASE%/wine-script-host.tar.gz && \
    pwsh -NoProfile -Command "$got = (Get-FileHash C:\package.tar.gz).Hash; if ($got -ne $env:SCRIPT_HOST_SHA256) { throw ('package has SHA-256 {0}, expected {1}' -f $got, $env:SCRIPT_HOST_SHA256) }" && \
    tar -xf C:\package.tar.gz -C /

FROM ${BASE_IMAGE}
COPY --from=fetch C:/wine-script-host C:/wine-script-host

# Registering COM classes and changing the machine's PATH need an administrator
USER ContainerAdministrator
RUN (for %d in (vbscript.dll jscript.dll scrrun.dll wshom.ocx) do C:\wine-script-host\regsvr32.exe /s C:\wine-script-host\%d || exit /b 1) && \
    setx /M PATH "%PATH%;C:\wine-script-host"
USER ContainerUser

# Wine's notes about what it doesn't implement go to standard error. Set WINEDEBUG=fixme+all,err+all to see them.
ENV WINEDEBUG="-all"

# ContainerUser can create files in the default C:\Windows\TEMP, but not delete them
RUN if not exist C:\Users\ContainerUser\AppData\Local\Temp mkdir C:\Users\ContainerUser\AppData\Local\Temp
ENV TEMP="C:\\Users\\ContainerUser\\AppData\\Local\\Temp" TMP="C:\\Users\\ContainerUser\\AppData\\Local\\Temp"

WORKDIR C:/users/containeruser
ENTRYPOINT ["C:\\wine-script-host\\cscript.exe", "//nologo"]
