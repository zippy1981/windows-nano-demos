@echo off
setlocal
if not defined WINDOWS_VERSION set "WINDOWS_VERSION=2025"
set "BUILD_ARGS=--build-arg WINDOWS_VERSION=%WINDOWS_VERSION%"
if defined BASE_IMAGE set "BUILD_ARGS=%BUILD_ARGS% --build-arg BASE_IMAGE=%BASE_IMAGE%"

set "TAGS=-t windows-nano-cscript:%WINDOWS_VERSION% -t zippy1981/windows-nano-cscript:%WINDOWS_VERSION%"
docker build --memory 4g %BUILD_ARGS% %TAGS% "%~dp0."
