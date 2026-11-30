#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# One-time setup for serving the Android build from the lobby server on
# fly.io (server/dist.go), as CliffCrack's scripts/fly-dist-setup.sh does: makes
# the volume the build is kept on, sets the two tokens as secrets, deploys, and
# keeps the upload token and the download page's address in
# ~/.melee-tactics-upload-token for build.sh --publish. Run `fly auth login` first.
set -euo pipefail
cd "$(dirname "$0")/../.."

app=$(sed -n 's/^app = "\(.*\)"/\1/p' fly.toml)
region=$(sed -n 's/^primary_region = "\(.*\)"/\1/p' fly.toml)
fly auth whoami >/dev/null

fly volumes list -a "$app" 2>/dev/null | grep -q melee_tactics_dist ||
    fly volumes create melee_tactics_dist --size 1 --region "$region" -a "$app" --yes
upload=$(openssl rand -hex 24)
download=$(openssl rand -hex 16)
fly secrets set -a "$app" DIST_UPLOAD_TOKEN="$upload" DIST_TOKEN="$download" --stage
fly deploy -a "$app"

(umask 077; printf 'export MELEE_TACTICS_UPLOAD_TOKEN=%s\nexport MELEE_TACTICS_DIST_URL=https://%s.fly.dev/dist/%s\n' \
    "$upload" "$app" "$download" >~/.melee-tactics-upload-token)
echo
echo "Publish:        platforms/android/build.sh --publish"
echo "Download page:  https://$app.fly.dev/dist/$download/  (Add to Obtainium is there)"
