"""Verify one locally signed One Node draft on the trusted main workflow."""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

REPO = "voiceofhu/one-action"
API = f"repos/{REPO}"
# SHA-256 of the public APK signing certificate from one-node-android-v26.1228.1851.
SIGNER = "a205e56e1f58e2c35cde2918662ea3bd14cdff12da97c912b7f11dc2eacb01d4"


def require(condition, message):
    if not condition:
        sys.exit(message)


def api(route, *args):
    return json.loads(subprocess.check_output(["gh", "api", f"{API}/{route}", *args]))


def verify_apk(path, version):
    # Match the SDK used to sign and verify the release locally. The
    # human-readable --print-certs labels vary across Build Tools versions.
    tools = Path(os.environ["ANDROID_HOME"]) / "build-tools" / "36.1.0"
    require((tools / "apksigner").is_file(), "Android Build Tools 36.1.0 required")
    report = subprocess.check_output(
        [tools / "apksigner", "verify", "--min-sdk-version", "26", "--print-certs", path],
        text=True,
    )
    signers = re.findall(r"^Signer #\d+ certificate SHA-256 digest: ([a-f0-9]+)$", report, re.M)
    require(signers == [SIGNER], "Unexpected One Node Android signing certificate")
    badging = subprocess.check_output([tools / "aapt2", "dump", "badging", path], text=True)
    major, minor, patch = map(int, version.split("."))
    require(21 <= major <= 40 and minor <= 9999 and patch <= 9999, "Invalid Android version")
    code = (major - 20) * 100000000 + minor * 10000 + patch
    identity = f"package: name='com.voh.onenode' versionCode='{code}' versionName='{version}'"
    require(badging.startswith(identity), "APK package or version mismatch")


def main():
    env = os.environ
    require(env["GITHUB_REPOSITORY"] == REPO and env["GITHUB_REF"] == "refs/heads/main"
            and env["GITHUB_EVENT_NAME"] == "workflow_dispatch", "Unexpected workflow context")
    require(env["MIRROR_CONFIGURED"] == "true", "Configure the One Object release credentials")
    version, release_id, source = env["VERSION"], env["RELEASE_ID"], env["APP_SHA"]
    require(re.fullmatch(r"[1-9]\d{1}\.(?:0|[1-9]\d{0,3})\.(?:0|[1-9]\d{0,3})", version, re.ASCII)
            and re.fullmatch(r"[1-9][0-9]{0,19}", release_id)
            and re.fullmatch(r"[a-f0-9]{40}", source)
            and re.fullmatch(r"[a-f0-9]{64}", env["MANIFEST_SHA"]), "Invalid release inputs")

    tag = f"one-node-android-v{version}"
    apk = f"one-node-android-{version}.apk"
    names = {apk, apk + ".sig", "android.json", "SHA256SUMS"}
    route = f"releases/{release_id}"
    release = api(route)
    require(release["tag_name"] == tag and not release["prerelease"]
            and release["name"] == f"One Node App Android {version}"
            and release["target_commitish"] == env["GITHUB_SHA"]
            and release["author"]["login"] == env["GITHUB_ACTOR"]
            and f"Source: voiceofhu/one-node-app@{source}" in release["body"].splitlines(),
            "Release provenance mismatch")
    require(release["draft"] or int(env["GITHUB_RUN_ATTEMPT"]) > 1,
            "Existing public releases can only be mirrored on a workflow retry")
    entries = release["assets"]
    require(len(entries) == len(names) and {a["name"] for a in entries} == names,
            "Expected the APK, signature, manifest and checksums")

    folder = Path("release-assets")
    folder.mkdir()
    hashes = {}
    for entry in entries:
        name = entry["name"]
        require(entry["state"] == "uploaded" and entry["size"] > 0, "Incomplete asset")
        path = folder / name
        with path.open("xb") as dst:
            subprocess.run(["gh", "api", "-H", "Accept: application/octet-stream",
                            f"{API}/releases/assets/{int(entry['id'])}"], stdout=dst, check=True)
        with path.open("rb") as data:
            hashes[name] = hashlib.file_digest(data, "sha256").hexdigest()
        require(entry["size"] == path.stat().st_size and entry["digest"] == "sha256:" + hashes[name],
                "Asset differs from its GitHub digest")
    require(hashes.pop("SHA256SUMS") == env["MANIFEST_SHA"], "Local checksum manifest mismatch")
    sums = (folder / "SHA256SUMS").read_text().splitlines()
    require(sorted(sums) == sorted(f"{value}  {key}" for key, value in hashes.items()),
            "Release checksum mismatch")
    manifest = json.loads((folder / "android.json").read_text())
    signature = (folder / (apk + ".sig")).read_text().strip()
    require(manifest["version"] == version and manifest["url"] == apk
            and manifest["size"] == (folder / apk).stat().st_size
            and manifest["sha256"] == hashes[apk] and signature and manifest["signature"] == signature,
            "Android updater metadata mismatch")
    verify_apk(folder / apk, version)
    require(api("git/ref/heads/main")["object"]["sha"] == env["GITHUB_SHA"], "Action main moved")
    ref = f"tags/{tag}"
    if release["draft"]:
        current = api(route)
        def asset_ids(data):
            return sorted((a["id"], a["name"], a["state"], a["size"], a["digest"]) for a in data["assets"])

        require(asset_ids(current) == asset_ids(release) and all(
            current[k] == release[k] for k in ("draft", "prerelease", "name", "tag_name", "target_commitish", "body")
        ), "Draft changed during verification")
        subprocess.run(["gh", "api", "--silent", "--method", "POST", f"{API}/git/refs",
                        "-f", f"ref=refs/{ref}", "-f", f"sha={env['GITHUB_SHA']}"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    target = api(f"git/ref/{ref}")["object"]
    require(target["type"] == "commit" and target["sha"] == env["GITHUB_SHA"], "Wrong release tag")
    if release["draft"]:
        result = api(route, "--method", "PATCH", "-F", "draft=false", "-f", "make_latest=false")
        require(not result["draft"] and result["tag_name"] == tag, "Release not published")
    print(f"Verified {tag} for One Node App {source}")
    with open(env["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        print(f"tag={tag}", file=output)


if __name__ == "__main__":
    main()
