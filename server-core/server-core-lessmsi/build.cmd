@echo off
setlocal
if "%WINDOWS_VERSION%"=="" set WINDOWS_VERSION=2025
set BASE_IMAGE_ARG=
if not "%BASE_IMAGE%"=="" set BASE_IMAGE_ARG=--build-arg "BASE_IMAGE=%BASE_IMAGE%"
rem Hyper-V isolated builds default to a 1 GB memory limit and can hang, so give them 4 GB.
docker build --memory 4g --build-arg WINDOWS_VERSION=%WINDOWS_VERSION% %BASE_IMAGE_ARG% -t windows-servercore-lessmsi:%WINDOWS_VERSION% -t zippy1981/windows-servercore-lessmsi:%WINDOWS_VERSION% "%~dp0."
