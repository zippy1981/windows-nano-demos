@echo off
setlocal
rem Scaffolded by scripts/New-NanoServerImage.ps1. Adjust the build steps to match the artifact.
rem Copy any host DLLs the image needs into .\system32 here.
if not defined WINDOWS_VERSION set "WINDOWS_VERSION=2025"
set "BUILD_ARGS=--build-arg WINDOWS_VERSION=%WINDOWS_VERSION%"
if defined BASE_IMAGE set "BUILD_ARGS=%BUILD_ARGS% --build-arg BASE_IMAGE=%BASE_IMAGE%"
rem PANDOC_VERSION is optional. Unset builds the Dockerfile's default.
if not defined PANDOC_VERSION set "PANDOC_VERSION=3.14"
set "BUILD_ARGS=%BUILD_ARGS% --build-arg PANDOC_VERSION=%PANDOC_VERSION%"
set "TAGS=-t windows-nano-pandoc:%WINDOWS_VERSION% -t zippy1981/windows-nano-pandoc:%WINDOWS_VERSION% -t windows-nano-pandoc:%PANDOC_VERSION%-%WINDOWS_VERSION% -t zippy1981/windows-nano-pandoc:%PANDOC_VERSION%-%WINDOWS_VERSION%"
docker build --memory 4g %BUILD_ARGS% %TAGS% "%~dp0."
