"""Publish One Action's verified build directory to One Object after GitHub archival."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import nullcontext
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from urllib.parse import urlsplit


REPO = "voiceofhu/one-action"
PART_SIZE = 16 * 1024 * 1024
VERSION = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
TAG = rf"(one-(?:node|browser-runtime|node-android|(?:browser|node|mail)-app))-v({VERSION})"


def slot_for(product, version, name):
    """Names vary by version and digest. Retain one object per actual build target."""
    if name == "SHA256SUMS":
        return "sha256sums"
    if product == "one-node":
        if name in {"SHA256SUMS.rsa.sig", "SHA256SUMS.sig", "one-node-licenses.tar.gz"}:
            return name.lower()
        match = re.fullmatch(r"one-node-((?:linux|darwin|windows)-(?:amd64|arm64))(?:\.exe)?", name)
        if match:
            return match[1]
    elif product == "one-browser-runtime":
        match = re.fullmatch(
            rf"one-browser-chromium-((?:macos|windows|linux)-(?:arm64|x64))-{VERSION}-[a-f0-9]{{64}}\.tar\.gz",
            name,
        )
        if match:
            return match[1]
    elif product == "one-node-android":
        if name == "android.json":
            return name
        apk = f"{product}-{version}.apk"
        if name in {apk, apk + ".sig"}:
            return "android-arm64.apk" + name[len(apk):]
    elif product.endswith("-app"):
        if name == "latest.json":
            return name
        match = re.fullmatch(
            rf"{product}-((?:macos|windows|linux)-(?:amd64|arm64))-.+\."
            r"((?:app\.tar\.gz|dmg|exe|AppImage|deb)(?:\.sig)?)", name,
        )
        if match:
            return f"{match[1]}.{match[2].lower()}"
    raise RuntimeError(f"unknown {product} asset type: {name}")


def published_release(tag):
    # GitHub may take a moment to expose the just-created Release.
    for delay in (0, 2, 4):
        time.sleep(delay)
        try:
            raw = subprocess.check_output(["gh", "api", f"repos/{REPO}/releases/tags/{tag}"], timeout=30)
            release = json.loads(raw)
            if release.get("assets") and all(asset.get("digest") for asset in release["assets"]):
                return release
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            continue
    raise RuntimeError(f"could not read complete GitHub metadata and asset digests for {tag}")


def release_assets(tag, product, version, directory, download):
    release = published_release(tag)
    if release["tag_name"] != tag or release["draft"] or release["prerelease"]:
        raise RuntimeError("expected an exact public, non-prerelease tag")
    assets = {}
    slots = set()
    for entry in release["assets"]:
        name = entry["name"]
        if entry["state"] != "uploaded" or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]{0,254}", name):
            raise RuntimeError("invalid or incomplete GitHub asset")
        slot = slot_for(product, version, name)
        if slot in slots:
            raise RuntimeError(f"duplicate slot: {slot}")
        slots.add(slot)
        assets[name] = (entry, slot)
    if "SHA256SUMS" not in assets or len(assets) < 2:
        raise RuntimeError("missing checksums or packages")

    if download:
        subprocess.run(["gh", "release", "download", tag, "--repo", REPO, "--dir", str(directory)], check=True)
    if any(not path.is_file() or path.is_symlink() for path in directory.iterdir()):
        raise RuntimeError("expected regular release files only")
    if {path.name for path in directory.iterdir()} != set(assets):
        raise RuntimeError("files differ from published GitHub assets")

    # The signed Node manifest also lists installer sources, which are not release assets.
    sums = {}
    for line in (directory / "SHA256SUMS").read_text(encoding="utf-8").splitlines():
        digest, _, name = line.partition("  ")
        if product == "one-node" and name.startswith("node/"):
            continue
        if name not in assets or name in sums or not re.fullmatch("[0-9a-f]{64}", digest):
            raise RuntimeError("invalid SHA256SUMS or missing release asset")
        sums[name] = digest

    verified = []
    for name, (entry, slot) in assets.items():
        path = directory / name
        size = path.stat().st_size
        if size < 1 or size != entry["size"]:
            raise RuntimeError(f"GitHub size mismatch: {name}")
        whole = hashlib.sha256()
        hashes = []
        with path.open("rb") as source:
            while chunk := source.read(PART_SIZE):
                whole.update(chunk)
                hashes.append(hashlib.sha256(chunk).hexdigest())
        digest = whole.hexdigest()
        if entry.get("digest") != "sha256:" + digest:
            raise RuntimeError(f"missing or inconsistent GitHub SHA-256: {name}")
        if name not in {"SHA256SUMS", "SHA256SUMS.sig", "SHA256SUMS.rsa.sig"} and sums.get(name) != digest:
            raise RuntimeError(f"SHA256SUMS mismatch: {name}")
        verified.append(({"slot": slot, "name": name, "size": size, "sha256": digest}, hashes))
    return verified


class OneObject:
    def __init__(self, key, storage_id):
        url = urlsplit(os.environ.get("ONE_OBJECT_URL") or "https://object.aicbe.com")
        if url.scheme != "https" or not url.hostname or url.username or url.password or url.query or url.fragment:
            raise RuntimeError("ONE_OBJECT_URL must be a trusted HTTPS service URL")
        self.url = url
        self.storage_id = storage_id
        self.authorization = "Bearer " + key

    def request(self, path, payload=None):
        # No redirects. Never forward the application key or print provider responses.
        binary = isinstance(payload, bytes)
        headers = {
            "Authorization": self.authorization,
            "Content-Type": "application/octet-stream" if binary else "application/json",
        }
        body = payload or b""
        if payload is not None and not binary:
            body = json.dumps(payload).encode()
        # Completion and promotion are idempotent. Only retry a create if the
        # service explicitly rejected it before admitting the upload (429).
        creating = path == "/api/releases/uploads"
        attempts = 3
        for attempt in range(attempts):
            connection = http.client.HTTPSConnection(self.url.hostname, self.url.port, timeout=180)
            try:
                connection.request("PUT" if binary else "POST", self.url.path.rstrip("/") + path, body, headers)
                response = connection.getresponse()
                if response.status == 200:
                    return json.load(response)
                error = f"One Object HTTP {response.status}"
                if creating and response.status != 429:
                    raise RuntimeError(error)
                if response.status not in (408, 429, 500, 502, 503, 504):
                    raise RuntimeError(error)
            except (OSError, http.client.HTTPException) as exc:
                error = f"One Object connection failed ({type(exc).__name__})"
                if creating:
                    raise RuntimeError(error) from exc
            finally:
                connection.close()
            if attempt + 1 == attempts:
                raise RuntimeError(error)
            time.sleep(2 ** attempt)

    def upload(self, path, asset, hashes):
        print(f"Mirroring {path.name} ({asset['size']} bytes)", flush=True)
        result = self.request("/api/releases/uploads", {
            "storage_id": self.storage_id, "original_filename": path.name, "file_size": asset["size"],
            "part_size": PART_SIZE, "hashes": hashes, "sha256": asset["sha256"],
        })
        upload = result["upload"]
        file_id = upload["id"]
        if (
            not re.fullmatch("[A-Za-z0-9_-]+", file_id)
            or upload["original_filename"] != path.name
            or upload["file_size"] != asset["size"]
            or upload["part_size"] != PART_SIZE
            or upload["total_parts"] != len(hashes)
        ):
            raise RuntimeError("unexpected upload parameters")
        if upload["status"] == "completed":
            if [part["sha256"] for part in result["parts"]] != hashes:
                raise RuntimeError("reused object does not match declared parts")
            return file_id
        if upload["status"] != "initiated" or upload["method"] != "multipart":
            raise RuntimeError("expected a multipart upload")

        endpoint = f"/api/uploads/{file_id}"
        try:
            with path.open("rb") as source:
                for number, digest in enumerate(hashes, 1):
                    chunk = source.read(PART_SIZE)
                    part = self.request(f"{endpoint}/parts/{number}", chunk)["part"]
                    if part["sha256"] != digest or part["size"] != len(chunk) or part["part_number"] != number:
                        raise RuntimeError(f"part {number} verification failed")
            result = self.request(endpoint + "/complete")
            if result["completed"] is not True or result["file_id"] != file_id:
                raise RuntimeError("incomplete upload")
        except Exception:
            try:
                self.request(endpoint + "/abort")
            except Exception:
                print("Warning: could not abort upload. Object will expire unfinished parts.", file=sys.stderr)
            raise
        return file_id


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag")
    parser.add_argument("--assets", type=Path, help="local directory already published to GitHub")
    args = parser.parse_args()
    match = re.fullmatch(TAG, args.tag)
    if not match:
        parser.error("expected an official One Action App, Android or Runtime release tag")
    # Keep the Object credential out of child processes, including gh.
    key = os.environ.pop("ONE_OBJECT_API_KEY", "")
    storage_id = os.environ.get("ONE_OBJECT_STORAGE_ID")
    if not key or not storage_id:
        raise RuntimeError("configure both ONE_OBJECT_API_KEY and ONE_OBJECT_STORAGE_ID")
    client = OneObject(key, storage_id)
    source = nullcontext(args.assets) if args.assets else tempfile.TemporaryDirectory()
    with source as root:
        directory = Path(root)
        verified = release_assets(args.tag, match[1], match[2], directory, download=args.assets is None)

        def upload(item):
            asset, hashes = item
            try:
                file_id = client.upload(directory / asset["name"], asset, hashes)
            except RuntimeError as exc:
                raise RuntimeError(f"{asset['name']}: {exc}") from exc
            return dict(asset, file_id=file_id)

        # Bound memory and leave capacity for other publishers on One Object.
        with ThreadPoolExecutor(max_workers=3) as executor:
            assets = list(executor.map(upload, verified))
        print(f"Publishing {len(assets)} slots for {args.tag}", flush=True)
        result = client.request("/api/releases", {"tag": args.tag, "assets": assets})
        if result["tag"] != args.tag or result["published"] + result["skipped"] != len(assets):
            raise RuntimeError("unexpected One Object release result")
        print(f"One Object: {result['published']} published, {result['skipped']} skipped (newer versions).")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        # Avoid printing server payloads, transient URLs or credentials.
        detail = str(exc) if isinstance(exc, RuntimeError) else type(exc).__name__
        sys.exit(f"One Object mirror failed ({detail}). Retry only the mirror for the published GitHub tag.")
