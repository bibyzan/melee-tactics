#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Xcode build phase: put MeleeCore.framework and the game's resources/ into the
# app bundle, and sign the framework with the app's identity. Runs after
# build_core.sh has built them for this platform.
set -euo pipefail

BUILD="${SRCROOT}/../../build/ios-${PLATFORM_NAME}"
APP="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"
FRAMEWORKS="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"

mkdir -p "${FRAMEWORKS}"
# The framework's own resources/ copy (launcher_resources) is not needed:
# the game looks for them in game-resources/ next to the app's executable
# (PC_RESOURCES_DIR; an iOS bundle cannot have a resources/ folder).
rsync -a --delete --exclude resources "${BUILD}/MeleeCore.framework" "${FRAMEWORKS}/"
rsync -a --delete "${BUILD}/app-resources/" "${APP}/game-resources/"

if [[ "${CODE_SIGNING_ALLOWED:-YES}" == "YES" && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
    codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" --timestamp=none --generate-entitlement-der \
        "${FRAMEWORKS}/MeleeCore.framework"
fi
