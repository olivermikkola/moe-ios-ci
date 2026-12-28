#!/usr/bin/env python3
"""Manage MoE's App Store Connect record, profiles, and TestFlight status.

Uses the Codemagic App Store Connect integration (`MoE`). Never prints keys,
tokens, raw server payloads, or tester emails, and never touches Keel Mobile.
"""
import argparse
import base64
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

MAIN_BUNDLE = "com.olivermikkola.moe"
BUNDLE_SPECS = (
    (MAIN_BUNDLE, "MoE"),
    ("com.olivermikkola.moe.widgets", "MoE Widgets"),
    ("com.olivermikkola.moe.share", "MoE Share"),
)
OBSOLETE_APP_NAME = "Keel Harness"
KEEL_BUNDLE = "com.olivermikkola.keelmobile"


def _env(name):
    val = os.environ[name]
    if val.startswith("@file:"):
        return Path(val[6:]).read_text().strip()
    return os.environ[val[5:]] if val.startswith("@env:") else val


def make_client():
    import jwt

    req_vars = ("APP_STORE_CONNECT_ISSUER_ID", "APP_STORE_CONNECT_KEY_IDENTIFIER", "APP_STORE_CONNECT_PRIVATE_KEY")
    if any(not os.environ.get(n) for n in req_vars):
        raise RuntimeError("Missing Apple integration credentials; no request sent.")
    now = int(time.time())
    try:
        tok = jwt.encode(
            {"iss": _env(req_vars[0]), "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
            _env(req_vars[2]), algorithm="ES256", headers={"kid": _env(req_vars[1]), "typ": "JWT"},
        )
    except (ValueError, KeyError, OSError):
        raise RuntimeError("Could not load Apple integration credentials.") from None

    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args):
            return None

    opener = urllib.request.build_opener(NoRedirect())

    def request(method, path, data=None, **query):
        url = "https://api.appstoreconnect.apple.com/v1/" + path + (("?" + urllib.parse.urlencode(query)) if query else "")
        req = urllib.request.Request(
            url, data=json.dumps(data).encode() if data is not None else None, method=method,
            headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"},
        )
        try:
            with opener.open(req, timeout=30) as resp:
                raw = resp.read()
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as err:
            try:
                codes = [e.get("code", "unknown") for e in json.load(err).get("errors", [])]
            except (ValueError, OSError):
                codes = []
            raise RuntimeError(f"Apple API failed: HTTP {err.code} ({path}); codes={codes}.") from None
        except (urllib.error.URLError, TimeoutError):
            raise RuntimeError(f"Apple API network error on {path}.") from None

    return request


def summarize_app(request, app):
    app_id, attrs = app["id"], app["attributes"]
    builds = request("GET", "builds", **{"filter[app]": app_id, "limit": 10, "sort": "-uploadedDate"})["data"]
    groups = request("GET", f"apps/{app_id}/betaGroups", limit=100)["data"]
    return {
        "id": app_id,
        "name": attrs["name"],
        "bundle_id": attrs["bundleId"],
        "testflight_url": f"https://appstoreconnect.apple.com/apps/{app_id}/testflight/ios",
        "builds": [{
            "id": b["id"],
            **{k: b["attributes"].get(k) for k in ("version", "processingState", "expired", "usesNonExemptEncryption", "uploadedDate")},
            "beta_detail": request("GET", f"builds/{b['id']}/buildBetaDetail")["data"]["attributes"],
        } for b in builds],
        "groups": [{
            "id": g["id"],
            **{k: g["attributes"].get(k) for k in ("name", "isInternalGroup", "hasAccessToAllBuilds")},
            "build_ids": [b["id"] for b in request("GET", f"betaGroups/{g['id']}/builds", limit=100)["data"]],
            "tester_states": [t["attributes"].get("state") for t in request("GET", f"betaGroups/{g['id']}/betaTesters", limit=200)["data"]],
        } for g in groups],
    }


def cmd_status(request, wait_version=None):
    def fetch_report():
        apps = [a for a in request("GET", "apps", limit=100)["data"]
                if a["attributes"].get("bundleId") == MAIN_BUNDLE or a["attributes"].get("name") == OBSOLETE_APP_NAME]
        bids = [{"id": b["id"], "identifier": b["attributes"].get("identifier"), "name": b["attributes"].get("name")}
                for b in request("GET", "bundleIds", limit=200)["data"]
                if (b["attributes"].get("identifier") or "").startswith(MAIN_BUNDLE)]
        return {"target_bundle_id": MAIN_BUNDLE, "registered_bundle_ids": bids, "apps": [summarize_app(request, a) for a in apps]}

    report = fetch_report()
    if wait_version:
        for attempt in range(21):
            moe = [a for a in report["apps"] if a["bundle_id"] == MAIN_BUNDLE]
            if not moe:
                raise RuntimeError(f"No Apple app found for {MAIN_BUNDLE}.")
            ready = any(
                b["version"] == wait_version and b["beta_detail"].get("internalBuildState") == "IN_BETA_TESTING"
                and any(g["isInternalGroup"] and g["tester_states"] and b["id"] in g["build_ids"] for g in moe[0]["groups"])
                for b in moe[0]["builds"]
            )
            if ready or attempt == 20:
                if not ready:
                    raise RuntimeError(f"Build {wait_version} is not yet IN_BETA_TESTING for an internal group with testers.")
                break
            time.sleep(30)
            report = fetch_report()
    Path("artifacts").mkdir(exist_ok=True)
    Path("artifacts/testflight-status.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


def ensure_bundle_ids(request):
    existing = {b["attributes"]["identifier"]: b for b in request("GET", "bundleIds", limit=200)["data"] if b["attributes"].get("identifier")}
    resolved = {}
    for identifier, name in BUNDLE_SPECS:
        item = existing.get(identifier) or request("POST", "bundleIds", {
            "data": {"type": "bundleIds", "attributes": {"identifier": identifier, "name": name, "platform": "IOS"}},
        })["data"]
        caps = request("GET", f"bundleIds/{item['id']}/bundleIdCapabilities")["data"]
        if not any(c["attributes"].get("capabilityType") == "APP_GROUPS" for c in caps):
            request("POST", "bundleIdCapabilities", {
                "data": {"type": "bundleIdCapabilities", "attributes": {"capabilityType": "APP_GROUPS", "settings": []},
                         "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": item["id"]}}}},
            })
        resolved[identifier] = item
    return resolved


def align_obsolete_app(request, listing_name):
    apps = request("GET", "apps", limit=100)["data"]
    if any(a["attributes"].get("bundleId") == MAIN_BUNDLE for a in apps):
        print(f"App Store Connect record already aligned to {MAIN_BUNDLE}.")
        return
    matches = [a for a in apps if a["attributes"].get("name") == OBSOLETE_APP_NAME]
    if len(matches) != 1:
        raise RuntimeError(f"Expected 1 app named '{OBSOLETE_APP_NAME}', found {len(matches)}; left unchanged.")
    app = matches[0]
    attrs = app["attributes"]
    if "keel mobile" in (attrs.get("name") or "").lower() or attrs.get("bundleId") == KEEL_BUNDLE:
        raise RuntimeError("Refusing to modify Keel Mobile.")
    if request("GET", "builds", **{"filter[app]": app["id"], "limit": 1})["data"]:
        raise RuntimeError(f"'{OBSOLETE_APP_NAME}' already has builds, so Apple locks its bundleId ({attrs.get('bundleId')}).")
    Path("artifacts").mkdir(exist_ok=True)
    Path("artifacts/obsolete-app-before.json").write_text(json.dumps(app, indent=2) + "\n")
    updated = request("PATCH", f"apps/{app['id']}", {"data": {"type": "apps", "id": app["id"], "attributes": {"bundleId": MAIN_BUNDLE}}})["data"]
    if updated["attributes"].get("bundleId") != MAIN_BUNDLE:
        raise RuntimeError("Apple did not confirm bundleId update.")
    if listing_name:
        infos = [i for i in request("GET", f"apps/{app['id']}/appInfos")["data"] if i["attributes"].get("appStoreState") == "PREPARE_FOR_SUBMISSION"]
        if len(infos) == 1:
            locales = request("GET", f"appInfos/{infos[0]['id']}/appInfoLocalizations")["data"]
            primary = next((l for l in locales if l["attributes"].get("locale") == attrs.get("primaryLocale")), None)
            if primary:
                request("PATCH", f"appInfoLocalizations/{primary['id']}", {
                    "data": {"type": "appInfoLocalizations", "id": primary["id"], "attributes": {"name": listing_name}},
                })
    print(f"Aligned empty '{OBSOLETE_APP_NAME}' app record ({app['id']}) to {MAIN_BUNDLE}.")


def _decode_profile(raw_b64):
    raw = base64.b64decode(raw_b64, validate=True)
    with tempfile.NamedTemporaryFile(suffix=".mobileprovision") as tmp:
        tmp.write(raw)
        tmp.flush()
        out = subprocess.run(["security", "cms", "-D", "-i", tmp.name], capture_output=True, check=True).stdout
    return raw, plistlib.loads(out)


def _profile_matches(profile, cert_der, bundle_id):
    exp = profile.get("ExpirationDate")
    if not isinstance(exp, dt.datetime):
        return False
    exp = exp.replace(tzinfo=dt.timezone.utc) if exp.tzinfo is None else exp
    ent = profile.get("Entitlements", {})
    return (
        exp > dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=1)
        and cert_der in profile.get("DeveloperCertificates", [])
        and ent.get("application-identifier", "").endswith("." + bundle_id)
        and not ent.get("get-task-allow", False)
        and not profile.get("ProvisionedDevices")
        and not profile.get("ProvisionsAllDevices", False)
        # Xcode's own profiles only work with automatic signing.
        and not profile.get("IsXcodeManaged", False)
    )


def cmd_prepare(request, align, listing_name, cert_serial, destination):
    bundles = ensure_bundle_ids(request)
    if align:
        align_obsolete_app(request, listing_name)
    certs = request("GET", "certificates", **{"filter[certificateType]": "IOS_DISTRIBUTION,DISTRIBUTION", "limit": 200})["data"]
    if cert_serial is not None:
        matches = [c for c in certs if int(c["attributes"]["serialNumber"], 16) == cert_serial]
    else:
        fps = set(re.findall(r"\b[0-9A-Fa-f]{40}\b", subprocess.run(
            ["security", "find-identity", "-v", "-p", "codesigning"], text=True, capture_output=True, check=True).stdout.upper()))
        matches = [c for c in certs if hashlib.sha1(base64.b64decode(c["attributes"]["certificateContent"], validate=True)).hexdigest().upper() in fps]
    if len(matches) != 1:
        raise RuntimeError(f"Expected 1 matching distribution certificate; found {len(matches)} of {len(certs)} in the Apple account.")
    cert = matches[0]
    cert_der = base64.b64decode(cert["attributes"]["certificateContent"], validate=True)
    folder = destination or (Path.home() / "Library/MobileDevice/Provisioning Profiles")
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    for identifier, label in BUNDLE_SPECS:
        bundle = bundles[identifier]
        selected = None
        for p in request("GET", f"bundleIds/{bundle['id']}/profiles", limit=50)["data"]:
            attrs = p["attributes"]
            if attrs.get("profileType") == "IOS_APP_STORE" and attrs.get("profileState") == "ACTIVE":
                raw, parsed = _decode_profile(attrs["profileContent"])
                if _profile_matches(parsed, cert_der, identifier):
                    selected = (raw, parsed)
                    break
        if selected is None:
            created = request("POST", "profiles", {
                "data": {"type": "profiles", "attributes": {"name": f"{label} {dt.datetime.now(dt.timezone.utc):%Y%m%d%H%M%S}", "profileType": "IOS_APP_STORE"},
                         "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}}, "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}},
            })["data"]
            selected = _decode_profile(created["attributes"]["profileContent"])
        raw, parsed = selected
        path = folder / f"{uuid.UUID(parsed['UUID'])}.mobileprovision"
        if not path.exists():
            with path.open("xb") as fh:
                fh.write(raw)
            path.chmod(0o600)
        print(f"Profile ready for {identifier}: {path.name}")


def cmd_enable_build(request, build_id, group_name=None):
    apps = request("GET", "apps", **{"filter[bundleId]": MAIN_BUNDLE})["data"]
    if len(apps) != 1:
        raise RuntimeError(f"Expected 1 app for {MAIN_BUNDLE}; found {len(apps)}.")
    app_id = apps[0]["id"]
    target = next((b for b in request("GET", "builds", **{"filter[app]": app_id, "limit": 20, "sort": "-uploadedDate"})["data"] if b["id"] == build_id), None)
    if not target or target["attributes"].get("processingState") != "VALID" or target["attributes"].get("expired"):
        raise RuntimeError("Selected build is not a valid unexpired MoE build.")
    if target["attributes"].get("usesNonExemptEncryption") is None:
        request("PATCH", f"builds/{build_id}", {"data": {"type": "builds", "id": build_id, "attributes": {"usesNonExemptEncryption": False}}})
    groups = [g for g in request("GET", f"apps/{app_id}/betaGroups", limit=100)["data"] if g["attributes"].get("isInternalGroup") and (not group_name or g["attributes"].get("name") == group_name)]
    if not groups:
        raise RuntimeError("No matching internal TestFlight group found.")
    group = groups[0]
    if not group["attributes"].get("hasAccessToAllBuilds") and build_id not in {b["id"] for b in request("GET", f"betaGroups/{group['id']}/builds", limit=100)["data"]}:
        request("POST", f"betaGroups/{group['id']}/relationships/builds", {"data": [{"type": "builds", "id": build_id}]})
    print(f"Enabled build {build_id} for internal group '{group['attributes'].get('name')}'.")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status").add_argument("--wait-for-build-version")
    p_prep = sub.add_parser("prepare")
    p_prep.add_argument("--align-obsolete-app", action="store_true")
    p_prep.add_argument("--app-name", default="MoE Personal AI")
    p_prep.add_argument("--certificate-serial", type=int, help="default: the distribution certificate in the keychain")
    p_prep.add_argument("--destination", type=Path)
    p_en = sub.add_parser("enable-build")
    p_en.add_argument("--build-id", required=True)
    p_en.add_argument("--group-name")
    args = parser.parse_args(argv)
    request = make_client()
    if args.cmd == "status":
        cmd_status(request, args.wait_for_build_version)
    elif args.cmd == "prepare":
        cmd_prepare(request, args.align_obsolete_app, args.app_name, args.certificate_serial, args.destination)
    elif args.cmd == "enable-build":
        cmd_enable_build(request, args.build_id, args.group_name)


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as err:
        raise SystemExit(str(err))
