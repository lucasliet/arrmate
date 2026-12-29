FROM ubuntu:22.04
ARG FLUTTER_VERSION=3.41.2
ARG QA_UID=1001
ARG QA_GID=1001
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git unzip xz-utils zip python3 clang lld llvm cmake \
    ninja-build make pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev libmpv-dev \
    libepoxy-dev libglu1-mesa xvfb xauth && rm -rf /var/lib/apt/lists/*
# media_kit_libs_linux 1.2.1 pins mimalloc 2.1.2. Fetch only the known,
# integrity-checked archive while building this trusted image, not PR code.
RUN mkdir -p /opt/qa-deps \
    && curl --fail --location --retry 3 --output /opt/qa-deps/mimalloc-2.1.2.tar.gz \
       https://github.com/microsoft/mimalloc/archive/refs/tags/v2.1.2.tar.gz \
    && echo '2b1bff6f717f9725c70bf8d79e4786da13de8a270059e4ba0bdd262ae7be46eb  /opt/qa-deps/mimalloc-2.1.2.tar.gz' | sha256sum -c -
RUN git clone --depth=1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git /opt/flutter
ENV PATH=/opt/flutter/bin:$PATH PUB_CACHE=/qa-cache HOME=/tmp/qa-home
RUN mkdir -p /tmp/qa-home /qa-cache && flutter config --no-analytics && flutter precache --linux
RUN chown -R "$QA_UID:$QA_GID" /opt/flutter /qa-cache /tmp/qa-home
USER $QA_UID:$QA_GID
WORKDIR /work
