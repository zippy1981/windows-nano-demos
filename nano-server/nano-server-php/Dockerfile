# windows-nano-php: PHP 8.5 and Node.js with Composer, the Laravel installer, vite and the micro editor on Nano Server.
# Docker Hub categories: languages-and-frameworks, developer-tools
#
# Build from this folder (build.cmd does the same, and also tags zippy1981/windows-nano-php):
#   docker build --memory 4g --build-arg WINDOWS_VERSION=2022 -t windows-nano-php:2022 .
# Each build argument is described where it is declared below.

# Windows Server LTSC version to build for: 2019, 2022 or 2025 (the default). Set with --build-arg WINDOWS_VERSION=2022.
ARG WINDOWS_VERSION=2025
# The image the final stage is built on. Defaults to nanoserver-base for WINDOWS_VERSION, which has bsdtar, jq,
# Microsoft Edit and the Visual C++ runtime (ADR 0017). CI pins it to a digest.
# Set with --build-arg BASE_IMAGE=zippy1981/nanoserver-base:ltsc2022.
ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}

# PHP needs the Visual C++ runtime (vcruntime140.dll for php.exe and every extension, vcruntime140_1.dll and
# msvcp140.dll for the ICU DLLs and a few other extensions). The base image ships all three in System32.
FROM ${BASE_IMAGE}

# Pinned versions
ENV \
    MICROEDITOR_VERSION=2.0.15 \
    NODE_VERSION=26.15.0 \
    NPM_VERSION=12.2.2 \
    PHP_VERSION=8.5.13 \
    PHP_VS_VERSION=17

# Install locations derived from the versions above.
# This has to be a separate ENV instruction: ENV can't reference variables set in the same instruction.
ENV \
    MICROEDITOR_PATH="C:\\Program Files\\micro-${MICROEDITOR_VERSION}" \
    NODE_DIRECTORY="C:\\Program Files\\node-v${NODE_VERSION}-win-x64" \
    PHP_DIR="C:\\Program Files\\php"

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
    for %h in (github.com codeload.github.com release-assets.githubusercontent.com objects.githubusercontent.com nodejs.org windows.php.net downloads.php.net getcomposer.org) do @echo resolve = "%h:443:%CACHE_IP%")> "%CURL_HOME%\.curlrc" )

# Download and install Node.js. Download to a file first, then tar -xf the file: piping a zip into
# tar silently drops files on Windows, and tests/test_no_tar_from_pipe.py forbids it here for good.
RUN mkdir "%NODE_DIRECTORY%" && \
    curl -fLOJ https://nodejs.org/dist/v%NODE_VERSION%/node-v%NODE_VERSION%-win-x64.zip && \
    tar -xf node-v%NODE_VERSION%-win-x64.zip -C "%ProgramFiles%" && \
    del node-v%NODE_VERSION%-win-x64.zip

# Download PHP and extract it to %PHP_DIR% using curl and tar
# Use the archives path: it keeps every release, while /releases/ only has the latest patch of each branch
# Download to a file first: piping the zip into tar silently skips entries (it dropped brotlicommon.dll, which
# php_curl.dll needs). That stays forbidden here even after the upstream fix lands
# (https://github.com/zippy1981/windows-nano-baseimages/issues/8, tests/test_no_tar_from_pipe.py).
# The PostgreSQL extensions are deleted with the libpq.dll they load: PHP 8.5.13 still bundles libpq 16.15, which has
# known vulnerabilities, and this image never enables them. Restore them once PHP ships a fixed libpq (#145).
# scripts/binary_pins.py drops the same files before the binary scan.
# The last command fails the build if any of the enabled extensions doesn't load
RUN mkdir "%PHP_DIR%" && \
    curl -fLo php.zip https://windows.php.net/downloads/releases/archives/php-%PHP_VERSION%-nts-Win32-vs%PHP_VS_VERSION%-x64.zip && \
    tar -xf php.zip -C "%PHP_DIR%" && \
    del php.zip && \
    del "%PHP_DIR%\libpq.dll" "%PHP_DIR%\ext\php_pgsql.dll" "%PHP_DIR%\ext\php_pdo_pgsql.dll" && \
    echo extension_dir="%PHP_DIR%\ext" >> "%PHP_DIR%\php.ini" && \
    echo extension=curl >> "%PHP_DIR%\php.ini" && \
    echo extension=fileinfo >> "%PHP_DIR%\php.ini" && \
    echo extension=openssl >> "%PHP_DIR%\php.ini" && \
    echo extension=zip >> "%PHP_DIR%\php.ini" && \
    "%PHP_DIR%\php.exe" -r "exit(count(array_diff(['curl', 'fileinfo', 'openssl', 'zip'], get_loaded_extensions())));"

# Install micro editor. The zip holds a micro-<version> folder, which becomes %MICROEDITOR_PATH%
RUN mkdir "%MICROEDITOR_PATH%" && \
    curl -fLO https://github.com/micro-editor/micro/releases/download/v%MICROEDITOR_VERSION%/micro-%MICROEDITOR_VERSION%-win64.zip && \
    tar -xf micro-%MICROEDITOR_VERSION%-win64.zip -C "%ProgramFiles%" && \
    del micro-%MICROEDITOR_VERSION%-win64.zip

# Add what we installed to the path
# The users path is empty at this point so we dont need to append
# In nano 2019 we need to make the users environment key before we can add values to it. We dont need the call to reg.exe in 2022 and later
RUN reg query HKCU\Environment 2> NUL || reg add HKCU\Environment /v PATH
RUN setx PATH "%PHP_DIR%;%USERPROFILE%\AppData\Roaming\Composer\vendor\bin;%NODE_DIRECTORY%;%MICROEDITOR_PATH%"

# Download Composer and place composer.phar in %PHP_DIR%.
# Install the Laravel installer as well. It creates Laravel projects that will execute.
# npm is pinned so a new npm major can't drop support for the pinned Node version.
# Download the installer to a file first: piped into php, it arrived cut short on ltsc2019 ("Unclosed '{'").
RUN curl -fsSLo composer-setup.php https://getcomposer.org/installer && \
    php composer-setup.php --install-dir="%PHP_DIR%" && \
    del composer-setup.php && \
    echo @php "%PHP_DIR%\\composer.phar" %* > "%PHP_DIR%\\composer.bat" && \
    npm install -g npm@%NPM_VERSION% vite && \
    composer global require laravel/installer

# The last download is done, so remove the cache settings. CURL_HOME is a build argument, so the image's curl never
# looks there anyway.
RUN if exist "%CURL_HOME%" rmdir /s /q "%CURL_HOME%"

# The container has two users, ContainerAdministrator and ContainerUser.
# They don't show up in the Net User command, but they have profile directories with registry hives.
WORKDIR C:/users/containeruser

# Set the entry point and default command
ENTRYPOINT ["cmd", "/S", "/C"]

