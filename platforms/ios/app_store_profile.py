#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Makes sure Melee Tactics can be signed for the App Store, through the App
Store Connect API (used by testflight.sh):

- the bundle id is registered,
- an App Store provisioning profile exists for it with an Apple Distribution
  certificate whose identity is in this Mac's keychain, and is installed in
  ~/Library/MobileDevice/Provisioning Profiles.

Prints the profile's name. Run once a year, when the profile lapses, or after
changing the bundle id.

    ASC_KEY_ID=... ASC_ISSUER=... platforms/ios/app_store_profile.py [--ad-hoc] [bundle id]

With --ad-hoc, an Ad Hoc profile instead (build.sh --adhoc), listing every
iPhone and iPad registered on the account; it is made again when that list
grows.

The key is ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8 (an App
Manager key is enough). Standard library and the openssl command only.
"""
import base64
import datetime
import hashlib
import json
import os
import plistlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"
AD_HOC = "--ad-hoc" in sys.argv[1:]
ARGS = [a for a in sys.argv[1:] if a != "--ad-hoc"]
BUNDLE_ID = ARGS[0] if ARGS else "com.benrasmussen.meleetactics"
APP_NAME = "Melee Tactics"
PROFILE_NAME = f"{APP_NAME} {'Ad Hoc' if AD_HOC else 'App Store'}"
PROFILES = os.path.expanduser("~/Library/MobileDevice/Provisioning Profiles")


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def token(key_id, issuer, key_path):
    """An ES256 JWT, signed by openssl (its DER signature turned into r || s)."""
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    now = int(time.time())
    claims = b64url(json.dumps({"iss": issuer, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}).encode())
    signing_input = f"{header}.{claims}".encode()
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path], input=signing_input,
                         capture_output=True, check=True).stdout
    # SEQUENCE { INTEGER r, INTEGER s }
    def integer(at):
        assert der[at] == 2
        length = der[at + 1]
        value = der[at + 2:at + 2 + length].lstrip(b"\0")
        return value.rjust(32, b"\0"), at + 2 + length
    at = 2 if der[1] < 0x80 else 3
    r, at = integer(at)
    s, _ = integer(at)
    return f"{header}.{claims}.{b64url(r + s)}"


class Api:
    def __init__(self, jwt):
        self.jwt = jwt

    def call(self, method, path, body=None):
        request = urllib.request.Request(API + path, method=method,
                                         data=json.dumps(body).encode() if body else None,
                                         headers={"Authorization": f"Bearer {self.jwt}",
                                                  "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request) as response:
                text = response.read()
                return json.loads(text) if text else {}
        except urllib.error.HTTPError as error:
            sys.exit(f"app_store_profile: {method} {path}: {error.code} {error.read().decode(errors='replace')}")


def keychain_identities():
    out = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"],
                         capture_output=True, text=True).stdout
    return set(re.findall(r"^\s*\d+\)\s+([0-9A-F]{40})\s", out, re.M))


def installed_profile(bundle_id, identities, devices=None):
    """An unexpired distribution profile for the bundle id already installed:
    an App Store one, or with devices (UDIDs) an Ad Hoc one listing them all."""
    if not os.path.isdir(PROFILES):
        return None
    for name in os.listdir(PROFILES):
        raw = subprocess.run(["security", "cms", "-D", "-i", os.path.join(PROFILES, name)],
                             capture_output=True).stdout
        try:
            p = plistlib.loads(raw)
        except Exception:
            continue
        team, _, app = p["Entitlements"]["application-identifier"].partition(".")
        certs = {hashlib.sha1(c).hexdigest().upper() for c in p.get("DeveloperCertificates", [])}
        listed = p.get("ProvisionedDevices")
        kind_ok = (listed is None) if devices is None else (listed is not None and set(devices) <= set(listed))
        if (app == bundle_id and kind_ok and not p["Entitlements"].get("get-task-allow")
                and p["ExpirationDate"] > datetime.datetime.now() + datetime.timedelta(days=7)
                and certs & identities):
            return p["Name"]
    return None


def main():
    key_id, issuer = os.environ.get("ASC_KEY_ID"), os.environ.get("ASC_ISSUER")
    if not key_id or not issuer:
        sys.exit("app_store_profile: set ASC_KEY_ID and ASC_ISSUER")
    key = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")
    identities = keychain_identities()
    api = Api(token(key_id, issuer, key))
    devices = None
    if AD_HOC:
        devices = [d for d in api.call("GET", "/devices?limit=200")["data"]
                   if d["attributes"]["status"] == "ENABLED" and d["attributes"]["deviceClass"] in ("IPHONE", "IPAD")]
        if not devices:
            sys.exit("app_store_profile: no iPhone or iPad is registered on the account")
    name = installed_profile(BUNDLE_ID, identities, [d["attributes"]["udid"] for d in devices] if devices else None)
    if name:
        print(name)
        return

    found = api.call("GET", f"/bundleIds?filter[identifier]={BUNDLE_ID}&limit=200")["data"]
    found = [b for b in found if b["attributes"]["identifier"] == BUNDLE_ID]
    if found:
        bundle = found[0]["id"]
    else:
        bundle = api.call("POST", "/bundleIds", {"data": {"type": "bundleIds", "attributes": {
            "identifier": BUNDLE_ID, "name": APP_NAME, "platform": "IOS"}}})["data"]["id"]
        print(f"app_store_profile: registered {BUNDLE_ID}", file=sys.stderr)

    # A distribution certificate whose identity this Mac holds.
    certs = api.call("GET", "/certificates?limit=200")["data"]
    cert = next((c["id"] for c in certs
                 if c["attributes"]["certificateType"] in ("DISTRIBUTION", "IOS_DISTRIBUTION")
                 and hashlib.sha1(base64.b64decode(c["attributes"]["certificateContent"])).hexdigest().upper()
                 in identities), None)
    if cert is None:
        sys.exit("app_store_profile: no Apple Distribution certificate on the account matches this Mac's keychain")

    profile = api.call("POST", "/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": f"{PROFILE_NAME} {datetime.datetime.now().strftime('%Y-%m-%d %H%M')}",
                       "profileType": "IOS_APP_ADHOC" if AD_HOC else "IOS_APP_STORE"},
        "relationships": dict({"bundleId": {"data": {"type": "bundleIds", "id": bundle}},
                               "certificates": {"data": [{"type": "certificates", "id": cert}]}},
                              **({"devices": {"data": [{"type": "devices", "id": d["id"]} for d in devices]}}
                                 if AD_HOC else {}))}})["data"]
    content = base64.b64decode(profile["attributes"]["profileContent"])
    uuid = profile["attributes"]["uuid"]
    os.makedirs(PROFILES, exist_ok=True)
    with open(os.path.join(PROFILES, f"{uuid}.mobileprovision"), "wb") as f:
        f.write(content)
    print(profile["attributes"]["name"])


if __name__ == "__main__":
    main()
