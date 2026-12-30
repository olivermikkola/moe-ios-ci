#!/usr/bin/env python3
"""Unit tests for apps/ios/scripts/apple_testflight.py."""
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import apple_testflight as atf  # noqa: E402


class FakeAppleAPI:
    def __init__(self, apps, builds_by_app=None, bundle_ids=None, caps=None, infos=None, locales=None):
        self.apps = apps
        self.builds_by_app = builds_by_app or {}
        self.bundle_ids = bundle_ids or []
        self.caps = caps or {}
        self.infos = infos or {}
        self.locales = locales or {}
        self.calls = []

    def __call__(self, method, path, data=None, **query):
        self.calls.append((method, path, data, query))
        if method == "GET" and path == "apps":
            return {"data": self.apps}
        if method == "GET" and path == "builds":
            app_id = query.get("filter[app]")
            return {"data": self.builds_by_app.get(app_id, [])}
        if method == "GET" and path.startswith("builds/") and path.endswith("/buildBetaDetail"):
            return {"data": {"attributes": {"internalBuildState": "IN_BETA_TESTING"}}}
        if method == "GET" and path.endswith("/betaGroups"):
            return {"data": []}
        if method == "GET" and path == "bundleIds":
            return {"data": self.bundle_ids}
        if method == "POST" and path == "bundleIds":
            attrs = data["data"]["attributes"]
            created = {"id": f"bid-{len(self.bundle_ids)+1}", "attributes": attrs}
            self.bundle_ids.append(created)
            return {"data": created}
        if method == "GET" and path.endswith("/bundleIdCapabilities"):
            bid = path.split("/")[1]
            return {"data": self.caps.get(bid, [])}
        if method == "POST" and path == "bundleIdCapabilities":
            bid = data["data"]["relationships"]["bundleId"]["data"]["id"]
            self.caps.setdefault(bid, []).append({"attributes": data["data"]["attributes"]})
            return {"data": {"id": "cap-1"}}
        if method == "PATCH" and path.startswith("apps/"):
            app_id = path.split("/")[1]
            for a in self.apps:
                if a["id"] == app_id:
                    a["attributes"].update(data["data"]["attributes"])
                    return {"data": a}
        if method == "GET" and path.endswith("/appInfos"):
            app_id = path.split("/")[1]
            return {"data": self.infos.get(app_id, [])}
        if method == "GET" and path.endswith("/appInfoLocalizations"):
            info_id = path.split("/")[1]
            return {"data": self.locales.get(info_id, [])}
        if method == "PATCH" and path.startswith("appInfoLocalizations/"):
            return {"data": data["data"]}
        raise AssertionError(f"Unhandled request: {method} {path} {query}")


class AppleTestFlightTests(unittest.TestCase):
    def test_refuses_to_align_keel_harness_if_builds_exist(self):
        api = FakeAppleAPI(
            apps=[
                {"id": "111", "attributes": {"name": "Keel Mobile - Local Coding", "bundleId": "com.olivermikkola.keelmobile"}},
                {"id": "222", "attributes": {"name": "Keel Harness", "bundleId": "com.olivermikkola.keelharness"}},
            ],
            builds_by_app={"222": [{"id": "b1", "attributes": {"version": "1"}}]},
        )
        with self.assertRaises(RuntimeError) as ctx:
            atf.align_obsolete_app(api, "MoE Personal AI")
        self.assertIn("already has builds", str(ctx.exception))
        self.assertFalse(any(m == "PATCH" for m, *_ in api.calls))

    def test_aligns_empty_keel_harness_and_registers_three_bundles(self):
        api = FakeAppleAPI(
            apps=[
                {"id": "111", "attributes": {"name": "Keel Mobile - Local Coding", "bundleId": "com.olivermikkola.keelmobile"}},
                {"id": "222", "attributes": {"name": "Keel Harness", "bundleId": "com.olivermikkola.keelharness", "primaryLocale": "en-US"}},
            ],
            infos={"222": [{"id": "info1", "attributes": {"appStoreState": "PREPARE_FOR_SUBMISSION"}}]},
            locales={"info1": [{"id": "loc1", "attributes": {"locale": "en-US", "name": "Keel Harness"}}]},
        )
        with tempfile.TemporaryDirectory() as tmp:
            old = Path.cwd()
            try:
                import os
                os.chdir(tmp)
                bundles = atf.ensure_bundle_ids(api)
                atf.align_obsolete_app(api, "MoE Personal AI")
                atf.cmd_status(api)
                report = json.loads(Path("artifacts/testflight-status.json").read_text())
            finally:
                os.chdir(old)
        self.assertEqual(set(bundles), {"com.olivermikkola.moe", "com.olivermikkola.moe.widgets", "com.olivermikkola.moe.share"})
        self.assertEqual(api.apps[1]["attributes"]["bundleId"], "com.olivermikkola.moe")
        self.assertEqual(api.apps[0]["attributes"]["bundleId"], "com.olivermikkola.keelmobile")
        self.assertEqual(len(report["registered_bundle_ids"]), 3)


if __name__ == "__main__":
    unittest.main()
