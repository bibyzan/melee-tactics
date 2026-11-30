#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds Melee Tactics for Android, and optionally installs it.
#
#   platforms/android/build.sh              # debug APK
#   platforms/android/build.sh --install    # ... and install and launch it on the connected device
#   platforms/android/build.sh --release    # release APK, signed with platforms/android/melee-release.keystore
#                                           # if there is one, else the debug key (~/.android/debug.keystore)
#   platforms/android/build.sh --publish [version]
#                                           # a release APK uploaded to the lobby server's downloads (server/dist.go),
#                                           # where Obtainium keeps players up to date
#
# Every build is numbered by the time; its version is the release's (0.1.0
# unless given) with that number after it, 0.1.0.262951830, so each upload is
# newer to Obtainium. --publish needs MELEE_TACTICS_UPLOAD_TOKEN and
# MELEE_TACTICS_DIST_URL, which ~/.melee-tactics-upload-token holds (made once
# by platforms/android/dist-setup.sh).
#
# The game (C, built with GCC) becomes libmelee.so with MELEE_SHELL on, so the
# Kotlin app (app/src/main/java/com/benrasmussen/meleetactics) draws the
# controls, picks, fighter grid and link, as the iOS app does in Swift.
#
# Needs, on a Mac: Homebrew's android-commandlinetools (SDK, NDK 26), openjdk@17,
# cmake, ninja, rustup with the aarch64-linux-android target, and an aarch64
# Linux GCC (brew install messense/macos-cross-toolchains/aarch64-unknown-linux-gnu)
# for the game's C. On Linux, the same with gcc-aarch64-linux-gnu.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_DIR="${ROOT}/platforms/android"
BUILD="${ROOT}/build/android-shell"
PACKAGE=com.benrasmussen.meleetactics

release=0 install=0 publish=0 version=0.1.0
while [[ $# -gt 0 ]]; do
    arg="$1"
    case "$arg" in
    --release) release=1 ;;
    --install) install=1 ;;
    --publish)
        publish=1 release=1
        if [[ $# -gt 1 && $2 != --* ]]; then
            version="$2"
            shift
        fi
        ;;
    -h | --help)
        sed -n '3,28p' "$0"
        exit 0
        ;;
    *)
        echo "build.sh: unknown option $arg (see --help)" >&2
        exit 1
        ;;
    esac
    shift
done

# The build number: year, day of the year, hour and minute (UTC), which rises
# with every build and fits Android's version code.
number="$(date -u +%y%j%H%M)"
export MELEE_VERSION_CODE="${number}" MELEE_VERSION="${version}.${number}"

if [[ -z ${ANDROID_HOME:-} ]]; then
    for sdk in /opt/homebrew/share/android-commandlinetools "${HOME}/Library/Android/sdk" "${HOME}/Android"; do
        [[ -d $sdk ]] && ANDROID_HOME="$sdk" && break
    done
fi
export ANDROID_HOME
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$(find "${ANDROID_HOME}/ndk" -maxdepth 1 -mindepth 1 -type d | sort -V | tail -1)}"
[[ -z ${JAVA_HOME:-} && -d /opt/homebrew/opt/openjdk@17 ]] && export JAVA_HOME=/opt/homebrew/opt/openjdk@17
export PATH="/opt/homebrew/opt/rustup/bin:${HOME}/.cargo/bin:${PATH}"
ADB="$(command -v adb || echo "${ANDROID_HOME}/platform-tools/adb")"

step() { printf '\033[1m== %s\033[0m\n' "$*"; }
run() {
    local log="$1"
    shift
    "$@" >"${log}" 2>&1 || {
        grep -vE '^\s*$' "${log}" | tail -40
        echo "build.sh: failed; the whole log is ${log}" >&2
        exit 1
    }
}
mkdir -p "${BUILD}"

step "Game (libmelee.so, NDK $(basename "${ANDROID_NDK_HOME}"))"
rustup target add aarch64-linux-android >/dev/null 2>&1 || true
if [[ ! -f "${BUILD}/CMakeCache.txt" ]]; then
    run "${BUILD}/configure.log" cmake -S "${ROOT}" -B "${BUILD}" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE="${ANDROID_NDK_HOME}/build/cmake/android.toolchain.cmake" \
        -DANDROID_ABI=arm64-v8a \
        -DANDROID_PLATFORM=android-26 \
        -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-z,max-page-size=16384" \
        -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=ON \
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
        -DMELEE_SHELL=ON
fi
run "${BUILD}/build.log" ninja -C "${BUILD}" melee

step "Stage libmelee.so and the game's resources"
STRIP="$(find "${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt" -name llvm-strip -print -quit)"
mkdir -p "${APP_DIR}/app/src/main/jniLibs/arm64-v8a" "${APP_DIR}/app/src/main/assets/resources"
"${STRIP}" --strip-unneeded -o "${APP_DIR}/app/src/main/jniLibs/arm64-v8a/libmelee.so" "${BUILD}/libmelee.so"
cp -R "${ROOT}/resources/"* "${APP_DIR}/app/src/main/assets/"
cp -R "${ROOT}/resources/"* "${APP_DIR}/app/src/main/assets/resources/"
# No initial_pipeline_cache.db: Android builds only the pipelines this device
# has built before (tools/build_android.sh).
rm -f "${APP_DIR}/app/src/main/assets/initial_pipeline_cache.db" \
    "${APP_DIR}/app/src/main/assets/resources/initial_pipeline_cache.db"
echo "sdk.dir=${ANDROID_HOME}" >"${APP_DIR}/local.properties"

if [[ $release == 1 ]]; then
    variant=release task=assembleRelease
    if [[ -f "${APP_DIR}/release-signing.env" ]]; then
        set -a
        # shellcheck disable=SC1091
        source "${APP_DIR}/release-signing.env"
        set +a
    fi
else
    variant=debug task=assembleDebug
fi
step "App (${variant}, ${MELEE_VERSION})"
run "${BUILD}/gradle.log" "${APP_DIR}/gradlew" -p "${APP_DIR}" --no-daemon ":app:${task}"
apk="${APP_DIR}/app/build/outputs/apk/${variant}/app-${variant}.apk"
printf '\033[32mBuilt %s\033[0m\n' "${apk}"

if [[ $publish == 1 ]]; then
    [[ -f "${HOME}/.melee-tactics-upload-token" ]] && source "${HOME}/.melee-tactics-upload-token"
    [[ -n ${MELEE_TACTICS_UPLOAD_TOKEN:-} && -n ${MELEE_TACTICS_DIST_URL:-} ]] || {
        echo "build.sh: no upload token; run platforms/android/dist-setup.sh once" >&2
        exit 1
    }
    server="${MELEE_TACTICS_DIST_URL%%/dist/*}"
    step "Publish ${MELEE_VERSION} to ${server}"
    curl -fsS -X PUT --data-binary @"${apk}" -H "Authorization: Bearer ${MELEE_TACTICS_UPLOAD_TOKEN}" \
        -H "X-Version: ${MELEE_VERSION}" -H "Content-Type: application/vnd.android.package-archive" \
        "${server}/dist/apk" >/dev/null
    printf '\033[32mPublished %s: %s/\033[0m\n' "${MELEE_VERSION}" "${MELEE_TACTICS_DIST_URL}"
fi

[[ $install == 1 ]] || exit 0
step "Install and launch"
"${ADB}" install -r "${apk}" >/dev/null
"${ADB}" shell am start -n "${PACKAGE}/.WelcomeActivity" >/dev/null
