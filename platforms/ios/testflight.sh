#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds Melee Tactics for the App Store and uploads it to TestFlight.
#
#   ASC_KEY_ID=2YTHYYRR2Z ASC_ISSUER=11e470c9-5c97-4c9d-97a7-320908293930 platforms/ios/testflight.sh [version]
#
# The version defaults to 1.0; the build number is the time (UTC, to the
# minute), so every upload has one of its own. It uses what this Mac has, as
# CliffCrack's build-ios.sh --testflight does: the App Store Connect API key in
# ~/.appstoreconnect/private_keys/AuthKey_<id>.p8, an Apple Distribution
# identity in the keychain, and an App Store profile for the bundle id, which
# app_store_profile.py makes through the API when there is none.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
IOS="${ROOT}/platforms/ios"
BUILD="${ROOT}/build/testflight"
VERSION="${1:-1.0}"
BUILD_NUMBER="$(date -u +%y%m%d%H%M)"
TEAM=9BD5CYJ2VD
BUNDLE_ID=com.benrasmussen.meleetactics

[[ -n ${ASC_KEY_ID:-} && -n ${ASC_ISSUER:-} ]] || { echo "set ASC_KEY_ID and ASC_ISSUER" >&2; exit 1; }
KEY="${HOME}/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"

PROFILE="$(python3 -I "${IOS}/app_store_profile.py" "${BUNDLE_ID}")"
echo "== Signing with profile '${PROFILE}'"

rm -rf "${BUILD}"
mkdir -p "${BUILD}"

echo "== Archiving ${VERSION} (${BUILD_NUMBER})"
xcodebuild -project "${IOS}/MeleeTactics.xcodeproj" -scheme MeleeTactics -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "${ROOT}/build/ios-dd" \
    -archivePath "${BUILD}/MeleeTactics.xcarchive" \
    MARKETING_VERSION="${VERSION}" CURRENT_PROJECT_VERSION="${BUILD_NUMBER}" \
    archive >"${BUILD}/archive.log" 2>&1 || { tail -40 "${BUILD}/archive.log"; exit 1; }

cat >"${BUILD}/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>upload</string>
	<key>teamID</key><string>${TEAM}</string>
	<key>signingStyle</key><string>manual</string>
	<key>signingCertificate</key><string>Apple Distribution</string>
	<key>provisioningProfiles</key>
	<dict><key>${BUNDLE_ID}</key><string>${PROFILE}</string></dict>
	<key>uploadSymbols</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

echo "== Uploading to TestFlight"
xcodebuild -exportArchive -archivePath "${BUILD}/MeleeTactics.xcarchive" \
    -exportOptionsPlist "${BUILD}/ExportOptions.plist" -exportPath "${BUILD}/export" \
    -authenticationKeyPath "${KEY}" -authenticationKeyID "${ASC_KEY_ID}" -authenticationKeyIssuerID "${ASC_ISSUER}" \
    >"${BUILD}/upload.log" 2>&1 || { grep -vE '^\s*$' "${BUILD}/upload.log" | tail -30; exit 1; }
grep -vE '^\s*$' "${BUILD}/upload.log" | tail -5
echo "Uploaded ${VERSION} (${BUILD_NUMBER}): it shows in TestFlight once Apple has processed it"
