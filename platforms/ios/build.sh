#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds Melee Tactics for iOS, and optionally installs it or uploads it to
# TestFlight.
#
#   platforms/ios/build.sh                  # for an iPhone (Release, development signed)
#   platforms/ios/build.sh --sim            # for the Simulator (Debug)
#   platforms/ios/build.sh --install        # ... and install and launch it on the connected
#                                           # iPhone (or, with --sim, the booted Simulator)
#   platforms/ios/build.sh --testflight [version]
#                                           # signed for the App Store and uploaded to TestFlight
#   platforms/ios/build.sh --adhoc [version]
#                                           # signed Ad Hoc for the account's registered devices
#                                           # and uploaded to the fly.io server's /ios page
#
# The app lands in build/ios-dd/Build/Products/<config>-<platform>/MeleeTactics.app.
#
# --testflight numbers the build by the time (UTC, to the minute), so every
# upload has one of its own; the version defaults to 0.1.0. Like CliffCrack's
# build-ios.sh --testflight it uses what this Mac has: the App Store Connect API
# key $ASC_KEY_ID of issuer $ASC_ISSUER (~/.appstoreconnect/private_keys/
# AuthKey_<id>.p8), an Apple Distribution identity in the keychain, and an App
# Store profile for the bundle id, which app_store_profile.py makes through the
# API when there is none:
#
#   ASC_KEY_ID=2YTHYYRR2Z ASC_ISSUER=11e470c9-5c97-4c9d-97a7-320908293930 platforms/ios/build.sh --testflight
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
IOS="${ROOT}/platforms/ios"
DD="${ROOT}/build/ios-dd"
TEAM=9BD5CYJ2VD
BUNDLE_ID=com.benrasmussen.meleetactics

sim=0 install=0 testflight=0 adhoc=0 version=0.1.0
while [[ $# -gt 0 ]]; do
    case "$1" in
    --sim) sim=1 ;;
    --install) install=1 ;;
    --testflight)
        testflight=1
        if [[ $# -gt 1 && $2 != --* ]]; then
            version="$2"
            shift
        fi
        ;;
    --adhoc)
        adhoc=1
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
        echo "build.sh: unknown option $1 (see --help)" >&2
        exit 1
        ;;
    esac
    shift
done

step() { printf '\033[1m== %s\033[0m\n' "$*"; }
# xcodebuild's output, kept in a log; its tail on failure.
run() {
    local log="$1"
    shift
    "$@" >"${log}" 2>&1 || {
        grep -vE '^\s*$' "${log}" | tail -40
        echo "build.sh: failed; the whole log is ${log}" >&2
        exit 1
    }
}
mkdir -p "${ROOT}/build"

# The system's Python: it has the root certificates the API calls need.
python=/usr/bin/python3
[[ -x $python ]] || python=python3

if [[ $adhoc == 1 ]]; then
    [[ -n ${ASC_KEY_ID:-} && -n ${ASC_ISSUER:-} ]] || { echo "build.sh: set ASC_KEY_ID and ASC_ISSUER" >&2; exit 1; }
    [[ -f "${HOME}/.melee-tactics-upload-token" ]] && source "${HOME}/.melee-tactics-upload-token"
    [[ -n ${MELEE_TACTICS_UPLOAD_TOKEN:-} && -n ${MELEE_TACTICS_DIST_URL:-} ]] || {
        echo "build.sh: --adhoc needs MELEE_TACTICS_UPLOAD_TOKEN and MELEE_TACTICS_DIST_URL (~/.melee-tactics-upload-token)" >&2
        exit 1
    }
    out="${ROOT}/build/adhoc"
    number="$(date -u +%y%m%d%H%M)"
    profile="$("${python}" -I "${IOS}/app_store_profile.py" --ad-hoc "${BUNDLE_ID}")"
    rm -rf "${out}"
    mkdir -p "${out}"

    step "Archive ${version} (${number})"
    run "${out}/archive.log" xcodebuild -project "${IOS}/MeleeTactics.xcodeproj" -scheme MeleeTactics \
        -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "${DD}" \
        -archivePath "${out}/MeleeTactics.xcarchive" \
        MARKETING_VERSION="${version}" CURRENT_PROJECT_VERSION="${number}" archive

    cat >"${out}/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>release-testing</string>
	<key>teamID</key><string>${TEAM}</string>
	<key>signingStyle</key><string>manual</string>
	<key>signingCertificate</key><string>Apple Distribution</string>
	<key>provisioningProfiles</key>
	<dict><key>${BUNDLE_ID}</key><string>${profile}</string></dict>
	<key>compileBitcode</key><false/>
	<key>thinning</key><string>&lt;none&gt;</string>
</dict>
</plist>
PLIST

    step "Export (signed with '${profile}')"
    run "${out}/export.log" xcodebuild -exportArchive -archivePath "${out}/MeleeTactics.xcarchive" \
        -exportOptionsPlist "${out}/ExportOptions.plist" -exportPath "${out}/export"
    ipa="${out}/export/MeleeTactics.ipa"

    server="${MELEE_TACTICS_DIST_URL%%/dist/*}"
    step "Upload ${version} (${number}) to ${server}"
    curl -fsS -X PUT --data-binary @"${ipa}" -H "Authorization: Bearer ${MELEE_TACTICS_UPLOAD_TOKEN}" \
        -H "X-Version: ${version}.${number}" "${server}/dist/ipa" >/dev/null
    printf '\033[32mUploaded %s (%s): %s/ios\033[0m\n' "${version}" "${number}" "${server}"
    exit 0
fi

if [[ $testflight == 1 ]]; then
    [[ -n ${ASC_KEY_ID:-} && -n ${ASC_ISSUER:-} ]] || { echo "build.sh: set ASC_KEY_ID and ASC_ISSUER to upload" >&2; exit 1; }
    key="${HOME}/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
    out="${ROOT}/build/testflight"
    number="$(date -u +%y%m%d%H%M)"
    profile="$("${python}" -I "${IOS}/app_store_profile.py" "${BUNDLE_ID}")"
    rm -rf "${out}"
    mkdir -p "${out}"

    step "Archive ${version} (${number})"
    run "${out}/archive.log" xcodebuild -project "${IOS}/MeleeTactics.xcodeproj" -scheme MeleeTactics \
        -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "${DD}" \
        -archivePath "${out}/MeleeTactics.xcarchive" \
        MARKETING_VERSION="${version}" CURRENT_PROJECT_VERSION="${number}" archive

    cat >"${out}/ExportOptions.plist" <<PLIST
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
	<dict><key>${BUNDLE_ID}</key><string>${profile}</string></dict>
	<key>uploadSymbols</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

    step "Upload to TestFlight (signed with '${profile}')"
    run "${out}/upload.log" xcodebuild -exportArchive -archivePath "${out}/MeleeTactics.xcarchive" \
        -exportOptionsPlist "${out}/ExportOptions.plist" -exportPath "${out}/export" \
        -authenticationKeyPath "${key}" -authenticationKeyID "${ASC_KEY_ID}" -authenticationKeyIssuerID "${ASC_ISSUER}"
    printf '\033[32mUploaded %s (%s): it shows in TestFlight once Apple has processed it\033[0m\n' "${version}" "${number}"
    exit 0
fi

if [[ $sim == 1 ]]; then
    config=Debug platform=iphonesimulator destination='generic/platform=iOS Simulator'
else
    config=Release platform=iphoneos destination='generic/platform=iOS'
fi
app="${DD}/Build/Products/${config}-${platform}/MeleeTactics.app"

step "Build (${config}, ${platform})"
run "${ROOT}/build/ios-build.log" xcodebuild -project "${IOS}/MeleeTactics.xcodeproj" -scheme MeleeTactics \
    -configuration "${config}" -destination "${destination}" -derivedDataPath "${DD}" -allowProvisioningUpdates build
printf '\033[32mBuilt %s\033[0m\n' "${app}"

[[ $install == 1 ]] || exit 0
if [[ $sim == 1 ]]; then
    step "Install on the booted Simulator"
    xcrun simctl install booted "${app}"
    xcrun simctl launch booted "${BUNDLE_ID}"
else
    device="$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone|iPad/ && / connected / { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) { print $i; exit } }')"
    [[ -n $device ]] || { echo "build.sh: no iPhone connected (unlock it, or plug it in)" >&2; exit 1; }
    step "Install on ${device}"
    xcrun devicectl device install app --device "${device}" "${app}" >/dev/null
    xcrun devicectl device process launch --device "${device}" "${BUNDLE_ID}" >/dev/null
fi
