#!/bin/bash
# Builds the Rust core for phones and for the emulator: android/core.sh
# Needs the Android NDK, in ANDROID_NDK_HOME or in the SDK.
set -euo pipefail
cd "$(dirname "$0")"
ndk=${ANDROID_NDK_HOME:-$(ls -d "${ANDROID_HOME:?}"/ndk/* | sort -V | tail -1)}
tools=$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin | head -1)
build() {
  local abi=$1 target=$2 clang=$3
  local name=${target//-/_}
  rustup target add "$target" > /dev/null
  export "CC_$name=$tools/$clang" "AR_$name=$tools/llvm-ar"
  local linker="CARGO_TARGET_$(echo "$name" | tr '[:lower:]' '[:upper:]')_LINKER"
  export "$linker=$tools/$clang"
  # Phones with memory pages of 16 KB need this.
  RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384" cargo build --release --manifest-path core/Cargo.toml --target "$target"
  mkdir -p "app/src/main/jniLibs/$abi"
  cp "core/target/$target/release/librusttube.so" "app/src/main/jniLibs/$abi/"
}
build arm64-v8a aarch64-linux-android aarch64-linux-android26-clang
build armeabi-v7a armv7-linux-androideabi armv7a-linux-androideabi26-clang
build x86_64 x86_64-linux-android x86_64-linux-android26-clang
ls -lh app/src/main/jniLibs/*/
