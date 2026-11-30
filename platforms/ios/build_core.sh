#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds MeleeCore.framework, the game for the iOS app, with CMake and Ninja.
#
#   platforms/ios/build_core.sh [iphonesimulator|iphoneos]
#
# Xcode runs this as the app's first build phase, for the platform it is
# building; it can also be run by hand. The framework lands in
# build/ios-<platform>/MeleeCore.framework, where the Xcode project looks for it.
#
# Needs Homebrew's gcc (the game's C), cmake, ninja and rustup with the
# aarch64-apple-ios and aarch64-apple-ios-sim targets (nod, the disc reader):
#   brew install gcc cmake ninja rustup
#   rustup default stable && rustup target add aarch64-apple-ios aarch64-apple-ios-sim
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PLATFORM="${1:-${PLATFORM_NAME:-iphonesimulator}}"
BUILD="${ROOT}/build/ios-${PLATFORM}"

case "${PLATFORM}" in
iphonesimulator) RUST_TARGET=aarch64-apple-ios-sim ;;
iphoneos) RUST_TARGET=aarch64-apple-ios ;;
*)
    echo "build_core.sh: unknown platform ${PLATFORM} (iphonesimulator or iphoneos)" >&2
    exit 1
    ;;
esac

# Xcode's script environment has a bare PATH and its own compiler settings,
# which would leak into CMake's checks.
export PATH="/opt/homebrew/bin:/opt/homebrew/opt/rustup/bin:${HOME}/.cargo/bin:/usr/local/bin:${PATH}"
unset SDKROOT CC CXX LD LDPLUSPLUS CPATH LIBRARY_PATH MACOSX_DEPLOYMENT_TARGET TOOLCHAINS 2>/dev/null || true
# cargo and cc-rs (nod) take the minimum iOS version from here.
export IPHONEOS_DEPLOYMENT_TARGET=17.0

for tool in cmake ninja cargo; do
    if ! command -v "${tool}" >/dev/null; then
        echo "build_core.sh: ${tool} not found; see the top of this script" >&2
        exit 1
    fi
done

if [[ ! -f "${BUILD}/CMakeCache.txt" ]]; then
    # Release: every platform builds the simulation at -O2, and netplay needs
    # the same bits on both sides. Homebrew's libraries are macOS ones, so
    # they are kept out of the search and aurora builds its own (libpng,
    # freetype) for iOS.
    cmake -S "${ROOT}" -B "${BUILD}" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_SYSROOT="${PLATFORM}" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
        -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=ON \
        -DMELEE_SHELL=ON \
        -DAURORA_DAWN_PROVIDER=package \
        -DAURORA_SDL3_PROVIDER=vendor \
        -DAURORA_NOD_PROVIDER=vendor \
        -DAURORA_CACHE_USE_ZSTD=OFF \
        -DRust_CARGO_TARGET="${RUST_TARGET}" \
        -DBUILD_SHARED_LIBS=OFF \
        -DPNG_SHARED=OFF \
        -DPNG_STATIC=ON
fi

cmake --build "${BUILD}" --target melee

# The game's own files (fonts, the launcher's fallback UI, the controller
# database) next to the framework, for the app bundle's game-resources/.
rm -rf "${BUILD}/app-resources"
cp -R "${ROOT}/resources" "${BUILD}/app-resources"
if [[ -f "${BUILD}/initial_pipeline_cache.db" ]]; then
    cp "${BUILD}/initial_pipeline_cache.db" "${BUILD}/app-resources/"
fi
