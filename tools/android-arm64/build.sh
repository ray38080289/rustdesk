#!/bin/bash
set -euo pipefail
export CARGO_NET_GIT_FETCH_WITH_CLI=true CARGO_NET_RETRY=5 CARGO_BUILD_JOBS=7
export JAVA_TOOL_OPTIONS="-Duser.home=/cache" GRADLE_USER_HOME=/cache/.gradle
export VCPKG_MAX_CONCURRENCY=8
retry() { for i in 1 2 3; do "$@" && return 0; sleep 4; done; return 1; }
sdk() {
  if ! command -v sdkmanager >/dev/null; then
    mkdir -p /cache/sdk/cmdline-tools
    curl -fsSL --retry 3 https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip -o /tmp/cli.zip
    unzip -q /tmp/cli.zip -d /tmp
    mv /tmp/cmdline-tools /cache/sdk/cmdline-tools/latest
  fi
  (yes || :) | sdkmanager --licenses >/dev/null
  sdkmanager 'platforms;android-36' 'build-tools;35.0.0' 'platform-tools' 'ndk;28.2.13676358'
  test -e "$ANDROID_NDK_HOME/source.properties"
}
native() {
  local rev=9e593bb18ea69cc5095e012465dcd675a822ed0d
  if [ ! -e "$VCPKG_ROOT/bootstrap-vcpkg.sh" ]; then
    git init "$VCPKG_ROOT"
    git -C "$VCPKG_ROOT" fetch --depth 1 https://github.com/microsoft/vcpkg "$rev"
    git -C "$VCPKG_ROOT" checkout FETCH_HEAD
  fi
  test "$(git -C "$VCPKG_ROOT" rev-parse HEAD)" = "$rev"
  test -x "$VCPKG_ROOT/vcpkg" || "$VCPKG_ROOT/bootstrap-vcpkg.sh" -disableMetrics
  ./flutter/build_android_deps.sh arm64-v8a
}
rust() {
  if ! command -v rustup >/dev/null; then
    curl -fsSL --retry 3 https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain 1.75.0
  fi
  rustup default 1.75.0
  rustup component add rustfmt
  rustup target add aarch64-linux-android
  retry cargo fetch --locked
  cargo install cargo-ndk --version 3.1.2 --locked
  cargo install cargo-expand --version 1.0.95 --locked
  cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked
}
dart() {
  test -d /cache/flutter/.git || git clone --depth 1 -b 3.24.5 https://github.com/flutter/flutter.git /cache/flutter
  local patch=/src/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff
  git -C /cache/flutter apply -R --check "$patch" 2>/dev/null || git -C /cache/flutter apply "$patch"
  flutter config --no-analytics
  flutter precache --android
  (cd flutter && flutter pub get --enforce-lockfile)
}
bridge() {
  flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart --c-output ./flutter/macos/Runner/bridge_generated.h
}
apk() {
  local jni=flutter/android/app/src/main/jniLibs/arm64-v8a
  mkdir -p "$jni"
  cp "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$jni/"
  cp target/aarch64-linux-android/release/liblibrustdesk.so "$jni/librustdesk.so"
  cp flutter/android/app/build.gradle /tmp/app.gradle
  cp flutter/android/gradle.properties /tmp/gradle.properties
  trap 'cp /tmp/app.gradle /src/flutter/android/app/build.gradle; cp /tmp/gradle.properties /src/flutter/android/gradle.properties' EXIT
  sed -i s/signingConfigs.release/signingConfigs.debug/g flutter/android/app/build.gradle
  sed -i s/Xmx1024M/Xmx2g/g flutter/android/gradle.properties
  (cd flutter && flutter build apk --release --target-platform android-arm64 --split-per-abi)
  local name=rustdesk-$(git rev-parse --short HEAD)-arm64-v8a.apk
  cp flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "/out/$name"
  cd /out
  apksigner verify --verbose --print-certs "$name"
  aapt dump badging "$name" | grep -E '^package:|^native-code:'
  test "$(unzip -Z1 "$name" | awk -F/ '/^lib\//{print $2}' | sort -u)" = arm64-v8a
  sha256sum "$name" | tee "$name.sha256"
}
case ${1:-full} in
  full)
    (sdk; native) >/cache/native.log 2>&1 & a=$!
    rust >/cache/rust.log 2>&1 & b=$!
    dart >/cache/dart.log 2>&1 & c=$!
    failed=0
    for pid in "$a" "$b" "$c"; do wait "$pid" || failed=1; done
    if [ "$failed" != 0 ]; then
      tail -n 10 /cache/{native,rust,dart}.log
      exit 1
    fi
    bridge
    ./flutter/ndk_arm64.sh
    apk ;;
  sdk|native|rust|dart|bridge|apk) "$1" ;;
  lib) ./flutter/ndk_arm64.sh ;;
  *) exit 2 ;;
esac
