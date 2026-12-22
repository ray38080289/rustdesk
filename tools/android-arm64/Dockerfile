FROM ubuntu:22.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates curl git wget unzip zip xz-utils file python3 make g++ clang cmake libclang-dev \
    libgtk-3-dev libssl-dev pkg-config ninja-build nasm yasm openjdk-17-jdk-headless \
    autoconf automake libtool patch perl bison flex rsync libgl1-mesa-glx && rm -rf /var/lib/apt/lists/*
ENV HOME=/cache JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 ANDROID_HOME=/cache/sdk \
    ANDROID_NDK_HOME=/cache/sdk/ndk/28.2.13676358 VCPKG_ROOT=/cache/vcpkg \
    FLUTTER_SUPPRESS_ANALYTICS=true PUB_ENVIRONMENT=bot CI=true
ENV PATH=/cache/.cargo/bin:/cache/flutter/bin:/cache/sdk/cmdline-tools/latest/bin:/cache/sdk/build-tools/35.0.0:$PATH \
    ANDROID_NDK_ROOT=$ANDROID_NDK_HOME ANDROID_SDK_ROOT=$ANDROID_HOME
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    gcc-multilib g++-multilib && rm -rf /var/lib/apt/lists/*
WORKDIR /src
ENTRYPOINT ["bash","/scripts/build.sh"]
