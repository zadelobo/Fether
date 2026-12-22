#!/usr/bin/env python3
"""App Store Connect steps of the release workflow (.github/workflows/release.yml).

  next-version --tag v1.0.0   Print the next version: the patch after the newest of the tag and every
                              iOS version App Store Connect knows (1.0.0 -> 1.0.1).
  submit --version 1.0.1 --build 42 --notes "..."
                              Wait for the uploaded build to finish processing, put it on that App Store
                              version (created, or the one editable version renamed), set What's New,
                              and submit it for review, released automatically once approved.

  store-state                 For $GITHUB_OUTPUT: live=, the version the public App Store lookup serves
                              (what users get; empty when the app is not on sale there), and review_version= / review_state=, the newest version
                              in App Store Connect and its state (IN_REVIEW, REJECTED, ...).

Auth: an App Store Connect API key. ASC_KEY_ID, ASC_ISSUER_ID, and ASC_KEY_P8 (the .p8 text) or
ASC_KEY_PATH. ASC_APP_ID is the app's Apple ID. Needs PyJWT and cryptography.
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
# Versions that can still take a new build and version string.
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED",
            "INVALID_BINARY", "READY_FOR_REVIEW"}
# Review submissions a newer fix replaces: everything on main is in the newer build.
SUPERSEDABLE = {"WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"}


def env(name):
    v = os.environ.get(name, "").strip()
    if not v:
        sys.exit(f"{name} is not set")
    return v


def token():
    import jwt  # only this needs PyJWT, so the rest loads without it

    key = os.environ.get("ASC_KEY_P8") or open(env("ASC_KEY_PATH")).read()
    now = int(time.time())
    return jwt.encode({"iss": env("ASC_ISSUER_ID"), "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                      key, algorithm="ES256", headers={"kid": env("ASC_KEY_ID"), "typ": "JWT"})


def call(method, path, body=None, query=None):
    url = path if path.startswith("http") else API + path
    if query:
        url += "?" + urllib.parse.urlencode(query)
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")
        sys.exit(f"App Store Connect refused {method} {path}: HTTP {e.code}\n{detail}")


def get_all(path, query=None):
    out, page = [], call("GET", path, query=query)
    while True:
        out += page.get("data", [])
        nxt = page.get("links", {}).get("next")
        if not nxt:
            return out
        page = call("GET", nxt)


def vtuple(s):
    parts = [int(p) for p in s.lstrip("v").split(".")]
    return tuple((parts + [0, 0, 0])[:3])


def versions(app):
    return get_all(f"/v1/apps/{app}/appStoreVersions", {"filter[platform]": "IOS", "limit": 200})


def next_version(args):
    app = env("ASC_APP_ID")
    known = [vtuple(v["attributes"]["versionString"]) for v in versions(app)]
    if args.tag:
        known.append(vtuple(args.tag))
    major, minor, patch = max(known) if known else (1, 0, 0)
    print(f"{major}.{minor}.{patch + 1}")


def wait_for_build(app, version, build, minutes):
    deadline = time.time() + minutes * 60
    while True:
        found = call("GET", "/v1/builds", query={"filter[app]": app, "filter[version]": build,
                                                  "filter[preReleaseVersion.version]": version, "limit": 1})["data"]
        state = found[0]["attributes"]["processingState"] if found else "NOT_YET_VISIBLE"
        print(f"build {version} ({build}): {state}", flush=True)
        if state == "VALID":
            return found[0]["id"]
        if state in ("FAILED", "INVALID"):
            sys.exit(f"App Store Connect could not process build {version} ({build}): {state}")
        if time.time() > deadline:
            sys.exit(f"Build {version} ({build}) did not finish processing in {minutes} minutes")
        time.sleep(30)


def cancel_open_review(app):
    subs = get_all("/v1/reviewSubmissions", {"filter[app]": app, "filter[platform]": "IOS",
                                              "filter[state]": ",".join(sorted(SUPERSEDABLE)), "limit": 50})
    for s in subs:
        print(f"Cancelling review submission {s['id']} ({s['attributes']['state']}): the new build replaces it")
        call("PATCH", f"/v1/reviewSubmissions/{s['id']}",
             {"data": {"type": "reviewSubmissions", "id": s["id"], "attributes": {"canceled": True}}})
    for s in subs:
        for _ in range(40):
            state = call("GET", f"/v1/reviewSubmissions/{s['id']}")["data"]["attributes"]["state"]
            if state not in ("CANCELING",) and state not in SUPERSEDABLE:
                break
            time.sleep(15)
        else:
            sys.exit(f"Review submission {s['id']} is still {state}; cancel it in App Store Connect and re-run")


def version_for(app, version):
    for v in versions(app):
        a = v["attributes"]
        if a["versionString"] == version and a.get("appVersionState") in EDITABLE:
            return v["id"]
    for v in versions(app):
        a = v["attributes"]
        if a.get("appVersionState") in EDITABLE:
            print(f"Renaming editable version {a['versionString']} ({a['appVersionState']}) to {version}")
            call("PATCH", f"/v1/appStoreVersions/{v['id']}", {"data": {"type": "appStoreVersions", "id": v["id"],
                 "attributes": {"versionString": version, "releaseType": "AFTER_APPROVAL"}}})
            return v["id"]
    blocking = [v["attributes"] for v in versions(app)
                if v["attributes"].get("appVersionState") in ("PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE",
                                                               "PROCESSING_FOR_DISTRIBUTION", "ACCEPTED")]
    if blocking:
        b = blocking[0]
        sys.exit(f"Version {b['versionString']} is {b['appVersionState']}: release it in App Store Connect, then re-run")
    print(f"Creating App Store version {version}")
    made = call("POST", "/v1/appStoreVersions", {"data": {"type": "appStoreVersions",
                "attributes": {"platform": "IOS", "versionString": version, "releaseType": "AFTER_APPROVAL"},
                "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})
    return made["data"]["id"]


def submit(args):
    app = env("ASC_APP_ID")
    build_id = wait_for_build(app, args.version, args.build, args.wait_minutes)
    cancel_open_review(app)
    vid = version_for(app, args.version)
    call("PATCH", f"/v1/appStoreVersions/{vid}", {"data": {"type": "appStoreVersions", "id": vid,
         "attributes": {"releaseType": "AFTER_APPROVAL"}}})
    call("PATCH", f"/v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": build_id}})
    for loc in get_all(f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations"):
        call("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}", {"data": {
             "type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": {"whatsNew": args.notes[:4000]}}})
    sub = call("POST", "/v1/reviewSubmissions", {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
               "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["data"]["id"]
    call("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
         "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub}},
         "appStoreVersion": {"data": {"type": "appStoreVersions", "id": vid}}}}})
    call("PATCH", f"/v1/reviewSubmissions/{sub}", {"data": {"type": "reviewSubmissions", "id": sub,
         "attributes": {"submitted": True}}})
    print(f"Submitted {args.version} ({args.build}) for review; it releases automatically once approved")


def store_state(_args):
    app = env("ASC_APP_ID")
    # The public lookup is what the storefront serves; it can trail READY_FOR_DISTRIBUTION by hours.
    url = f"https://itunes.apple.com/lookup?id={app}&country={os.environ.get('ASC_COUNTRY', 'us')}&t={int(time.time())}"
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "fether-release"}), timeout=30) as r:
        results = json.loads(r.read()).get("results", [])
    if results:
        print(f"live={results[0]['version']}")
    else:
        # Not on sale in that storefront (never released, or not available there): nothing is live yet.
        print(f"::warning::The public App Store lookup ({os.environ.get('ASC_COUNTRY', 'us')}) has no app {app}: "
              "it is not on sale there, so no fix counts as live", file=sys.stderr)
        print("live=")
    if not (os.environ.get("ASC_ISSUER_ID") and (os.environ.get("ASC_KEY_P8") or os.environ.get("ASC_KEY_PATH"))):
        return  # No key yet: the live version alone still closes issues
    newest = max(versions(app), key=lambda v: vtuple(v["attributes"]["versionString"]), default=None)
    if newest:
        print(f"review_version={newest['attributes']['versionString']}")
        print(f"review_state={newest['attributes'].get('appVersionState', '')}")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    n = sub.add_parser("next-version")
    n.add_argument("--tag", default="", help="newest v* git tag")
    s = sub.add_parser("submit")
    s.add_argument("--version", required=True)
    s.add_argument("--build", required=True)
    s.add_argument("--notes", required=True)
    s.add_argument("--wait-minutes", type=int, default=90)
    sub.add_parser("store-state")
    a = p.parse_args(argv)
    {"next-version": next_version, "submit": submit, "store-state": store_state}[a.cmd](a)


if __name__ == "__main__":
    main()
