FROM ubuntu:22.04
ARG FLUTTER_VERSION=3.41.2
ARG QA_UID=1001
ARG QA_GID=1001
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git unzip xz-utils zip python3 clang lld llvm cmake \
    ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev libmpv-dev \
    libepoxy-dev libglu1-mesa xvfb xauth && rm -rf /var/lib/apt/lists/*
RUN git clone --depth=1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git /opt/flutter
ENV PATH=/opt/flutter/bin:$PATH PUB_CACHE=/qa-cache HOME=/tmp/qa-home
RUN mkdir -p /tmp/qa-home /qa-cache && flutter config --no-analytics && flutter precache --linux
RUN chown -R "$QA_UID:$QA_GID" /opt/flutter /qa-cache /tmp/qa-home
USER $QA_UID:$QA_GID
WORKDIR /work
