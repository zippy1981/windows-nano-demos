# wine-script-host-builder: builds Wine's cscript, VBScript and JScript as Windows x64 programs, on Linux.
#
# build.sh builds this image and runs it. To build only the image, on Linux or in WSL:
#   docker build -t wine-script-host-builder .
FROM debian:13-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      bison ca-certificates curl flex gcc gcc-mingw-w64-x86-64 libc6-dev make patch xz-utils >/dev/null \
 && rm -rf /var/lib/apt/lists/*
COPY patches/ /opt/patches/
COPY --chmod=755 build-inside.sh /opt/
ENTRYPOINT ["/opt/build-inside.sh"]
