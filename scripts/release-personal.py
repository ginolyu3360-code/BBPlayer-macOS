#!/usr/bin/env python3
"""Build, verify and publish both personal BBPlayer apps from the synced main branch."""

import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[1]
MAC = "BBPlayer-macOS.zip"
APK = "BBPlayer-Android-Personal.apk"
APPCAST = "bbplayer-macos-appcast.xml"
ANDROID = "bbplayer-android-update.json"
FILES = (MAC, APK, APPCAST, ANDROID)
APP_ID = "com.bbplayer.personal"
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
MAC_SCRIPTS = ROOT / "apps/macos/scripts"
SPARKLE_BIN = ROOT / "apps/macos/.build/artifacts/sparkle/Sparkle/bin"
ACCOUNT = "bbplayer-release"
ENV = os.environ.copy()


def run(*args, capture=False, env=None):
    result = subprocess.run(args, cwd=ROOT, env=env, check=True, text=True,
                            stdout=subprocess.PIPE if capture else None)
    return result.stdout.strip() if capture else None


def output(*args, env=None):
    return run(*args, capture=True, env=env)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version_tuple(version):
    require(re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", version),
            "Use a stable version such as 0.0.4.")
    return tuple(map(int, version.split(".")))


def remote_sha(ref):
    value = output("git", "ls-remote", "origin", ref)
    return value.split()[0] if value else ""


def clean_main(revision):
    require(output("git", "branch", "--show-current") == "main"
            and not output("git", "status", "--porcelain")
            and output("git", "rev-parse", "HEAD") == revision
            and remote_sha("refs/heads/main") == revision,
            "Use a clean main checkout synchronized with GitHub.")


def manifests(folder, repo, version):
    base = f"https://github.com/{repo}/releases/download/v{version}"
    android = json.loads((folder / ANDROID).read_text())
    item = ET.parse(folder / APPCAST).find("channel/item")
    require(item is not None, "Missing Mac update entry.")
    enclosure = item.find("enclosure")
    require(enclosure is not None, "Missing Mac update enclosure.")
    require(android["version"] == item.findtext(SPARKLE + "shortVersionString") == version
            and android["applicationId"] == APP_ID and android["url"] == f"{base}/{APK}"
            and enclosure.get("url") == f"{base}/{MAC}",
            "The update files do not match the version, app ID or repository.")
    android_build = android["build"]
    mac_build = int(item.findtext(SPARKLE + "version", ""))
    require(type(android_build) is int and 0 < android_build <= 2100000000 and mac_build > 0,
            "Invalid update build numbers.")
    require(int(enclosure.get("length", "0")) == (folder / MAC).stat().st_size,
            "The Mac archive size does not match its update file.")
    return mac_build, android_build, enclosure.attrib[SPARKLE + "edSignature"]


def android_environment():
    configured = ENV.get("ANDROID_HOME") or ENV.get("ANDROID_SDK_ROOT")
    candidates = ([Path(configured)] if configured else
                  [Path.home() / "Library/Android/sdk", Path("/opt/homebrew/share/android-commandlinetools"),
                   Path("/usr/local/share/android-commandlinetools")])
    sdk = next((path for path in candidates if (path / "build-tools").is_dir()), None)
    require(sdk is not None, "Install the Android SDK or set ANDROID_HOME.")
    analyzers = sdk / "cmdline-tools/latest/bin"
    require((analyzers / "apkanalyzer").is_file(), "Install the latest Android command-line tools.")
    signers = [path / "apksigner" for path in (sdk / "build-tools").iterdir()
               if re.fullmatch(r"\d+\.\d+\.\d+", path.name) and (path / "apksigner").is_file()]
    require(signers, "Install stable Android build tools with apksigner.")
    signer = max(signers, key=lambda path: version_tuple(path.parent.name))
    env = dict(ENV, ANDROID_HOME=str(sdk), PATH=f"{analyzers}{os.pathsep}{ENV['PATH']}")
    if "JAVA_HOME" not in env:
        for path in (Path("/opt/homebrew/opt/openjdk@17"), Path("/usr/local/opt/openjdk@17")):
            if (path / "bin/java").is_file():
                env["JAVA_HOME"] = str(path)
                break
        else:
            env["JAVA_HOME"] = output("/usr/libexec/java_home", "-v", "17")
    return env, signer


def apk_identity(apk, signer, env):
    def manifest(field):
        return output("apkanalyzer", "manifest", field, apk, env=env)
    certs = re.findall(r"^Signer #\d+ certificate SHA-256 digest: (\w+)$",
                      output(signer, "verify", "--print-certs", apk, env=env), re.MULTILINE)
    require(certs, "APK does not have a verified signing certificate.")
    return manifest("application-id"), manifest("version-name"), int(manifest("version-code")), certs


def android_build(env, version, build):
    keys = ("BBPLAYER_PERSONAL_KEYSTORE_FILE", "BBPLAYER_PERSONAL_KEYSTORE_PASSWORD",
            "BBPLAYER_PERSONAL_KEY_ALIAS", "BBPLAYER_PERSONAL_KEY_PASSWORD")
    config = Path.home() / ".local/share/bbplayer/signing/android-personal.json"
    saved = json.loads(config.read_text()) if config.exists() else {}
    signing = {key: env.get(key) or saved.get(key) for key in keys}
    require(all(isinstance(value, str) and value.strip() for value in signing.values()),
            "Configure the existing Android personal signing key.")
    splash = ROOT / "apps/mobile/assets/bootsplash/manifest.json"
    original = splash.read_bytes()
    try:
        run("node", "apps/mobile/scripts/personal-android.mjs", "build",
            env=dict(env, **signing, VERSION_CODE=str(build), BBPLAYER_ANDROID_VERSION=version))
    finally:
        changed = splash.read_bytes()
        if changed != original and json.loads(changed) == json.loads(original):
            splash.write_bytes(original)
    return ROOT / "apps/mobile/android/app/build/outputs/apk/release/app-release.apk"


def code_requirement(app):
    run("codesign", "--verify", "--deep", "--strict", app)
    result = subprocess.run(("codesign", "-d", "-r-", app), check=True, text=True,
                            capture_output=True)
    requirement = next((line for line in (result.stdout + result.stderr).splitlines()
                        if line.startswith("designated =>")), "")
    require("certificate " in requirement, "Mac app is missing persistent signing.")
    return requirement


def verify_sparkle(folder, signature):
    run(SPARKLE_BIN / "sign_update", "--verify", "--account", ACCOUNT, folder / MAC, signature)


def matching_draft(release, revision, marker):
    require(release["draft"] and not release["prerelease"]
            and release["target_commitish"] == revision and marker in (release["body"] or "").splitlines(),
            "This release already exists and is not a matching personal release draft.")


def verify_upload(release, folder):
    uploaded = {asset["name"]: asset for asset in release["assets"]}
    require(set(uploaded) == set(FILES), "GitHub must have all four release assets.")
    for name in FILES:
        local = folder / name
        with local.open("rb") as stream:
            digest = hashlib.sha256()
            for block in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(block)
        asset = uploaded[name]
        require(asset["state"] == "uploaded" and asset["size"] == local.stat().st_size
                and asset.get("digest") == "sha256:" + digest.hexdigest(),
                f"GitHub could not verify the uploaded bytes for {name}.")


def finish_draft(find_release, get_latest, gh, latest_id, tag, revision, marker, assets):
    uploaded = find_release()
    matching_draft(uploaded, revision, marker)
    verify_upload(uploaded, assets)
    require(get_latest()["id"] == latest_id, "Latest changed during upload. Draft is preserved.")
    clean_main(revision)
    gh("edit", tag, "--draft=false", "--latest")


def release(repo, version, revision, dry_run, scratch):
    def api(path):
        return json.loads(output("gh", "api", f"repos/{repo}/{path}"))

    def find_release():
        raw = output("gh", "api", "--paginate", f"repos/{repo}/releases?per_page=100",
                     "--jq", f'.[] | select(.tag_name=="{tag}")')
        return json.loads(raw) if raw else None

    def gh(action, *args):
        run("gh", "release", action, *args, "--repo", repo)

    tag = "v" + version
    marker = f"<!-- BBPlayer personal release {tag} {revision} -->"
    latest = api("releases/latest")
    old_tag = latest["tag_name"]
    require(not latest["draft"] and not latest["prerelease"] and old_tag.startswith("v")
            and version_tuple(version) > version_tuple(old_tag[1:]),
            "Choose a version newer than the latest stable release.")
    require(not remote_sha(f"refs/tags/{tag}"), "This release tag already exists.")
    existing = find_release()
    if existing:
        matching_draft(existing, revision, marker)
    previous = scratch / "previous"
    previous.mkdir()
    gh("download", old_tag, "--dir", previous, *(arg for name in FILES for arg in ("--pattern", name)))
    old_mac, old_android, old_signature = manifests(previous, repo, old_tag[1:])
    require(old_android < 2100000000, "Android build numbers have reached their limit.")
    mac_build, mobile_build = old_mac + 1, old_android + 1
    print(f"{tag}: Mac build {mac_build}, Android build {mobile_build}", flush=True)

    env, signer = android_environment()
    old_id, old_version, old_build, old_cert = apk_identity(previous / APK, signer, env)
    require((old_id, old_version, old_build) == (APP_ID, old_tag[1:], old_android),
            "The previous Android package does not match its update file.")
    for check in ("type-check", "lint"):
        run("pnpm", check)
    run("node", "--test", *sorted((ROOT / "apps/mobile/tests").glob("*.test.mjs")))
    run("swift", "test", "--package-path", "apps/macos")

    mac_key = output(SPARKLE_BIN / "generate_keys", "-p", "--account", ACCOUNT)
    verify_sparkle(previous, old_signature)
    run("ditto", "-x", "-k", previous / MAC, previous)
    mac_app = scratch / "BBPlayer.app"
    run(MAC_SCRIPTS / "build-app.sh", "release",
        env=dict(ENV, BBPLAYER_MAC_VERSION=version, BBPLAYER_MAC_BUILD=str(mac_build),
                 BBPLAYER_MAC_UPDATE_PUBLIC_KEY=mac_key, BBPLAYER_MAC_BUILD_DIRECTORY=str(scratch)))
    require(code_requirement(mac_app) == code_requirement(previous / "BBPlayer.app"),
            "The Mac app signature is incompatible with the previous release.")
    apk = android_build(env, version, mobile_build)
    require(apk_identity(apk, signer, env) == (APP_ID, version, mobile_build, old_cert),
            "The new Android APK has the wrong version, app ID or signing certificate.")
    with zipfile.ZipFile(apk) as archive:
        config = json.loads(archive.read("assets/app.config"))
        require(config["version"] == version and config["extra"]["personalUpdateRepository"] == repo
                and archive.getinfo("assets/index.android.bundle").file_size > 0,
                "The Android APK is missing its personal update configuration or release bundle.")

    old_revision = remote_sha(f"refs/tags/{old_tag}^{{}}") or remote_sha(f"refs/tags/{old_tag}")
    require(bool(old_revision), "The previous release tag is missing.")
    subjects = output("git", "log", "--no-merges", "--format=- %s", f"{old_revision}..{revision}")
    notes = scratch / "notes.md"
    notes.write_text(f"BBPlayer {version} for macOS and Android Personal.\n\n{subjects}\n", encoding="utf-8")
    assets = scratch / "assets"
    run(sys.executable, MAC_SCRIPTS / "prepare-update-release.py", "--mac-app", mac_app,
        "--apk", apk, "--tag", tag, "--notes", notes, "--output", assets,
        "--sparkle-account", ACCOUNT, env=env)
    mac, android, signature = manifests(assets, repo, version)
    require((mac, android) == (mac_build, mobile_build), "The generated builds do not match the release.")
    verify_sparkle(assets, signature)
    run("unzip", "-tq", assets / MAC)
    clean_main(revision)
    if dry_run:
        print(f"Verified locally: {assets}")
        return

    require(api("releases/latest")["id"] == latest["id"], "Latest changed during the build. Retry.")
    current = find_release()
    if current:
        matching_draft(current, revision, marker)
    else:
        body = scratch / "release-notes.md"
        body.write_text(notes.read_text(encoding="utf-8") + "\n" + marker + "\n", encoding="utf-8")
        gh("create", tag, "--draft", "--target", revision, "--title", f"BBPlayer {tag}",
           "--notes-file", body)
    matching_draft(find_release(), revision, marker)
    gh("upload", tag, *(assets / name for name in FILES), "--clobber")
    finish_draft(find_release, lambda: api("releases/latest"), gh, latest["id"],
                 tag, revision, marker, assets)
    published = api("releases/latest")
    require(published["tag_name"] == tag and not published["draft"] and not published["prerelease"]
            and remote_sha(f"refs/tags/{tag}") == revision, "Could not verify the published release.")
    verify_upload(published, assets)
    print(published["html_url"], flush=True)
    for name in (APPCAST, ANDROID):
        downloaded = scratch / f"online-{name}"
        expected = (assets / name).read_bytes()
        for attempt in range(5):
            run("curl", "-fsSL", "--retry", "2", "--retry-all-errors", "--max-time", "20",
                f"https://github.com/{repo}/releases/latest/download/{name}", "-o", downloaded)
            if downloaded.read_bytes() == expected:
                break
            time.sleep(2 ** attempt)
        else:
            raise ValueError(f"The public update endpoint for {name} does not yet match the published file.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", help="Stable display version, e.g. 0.0.4")
    parser.add_argument("--dry-run", action="store_true", help="Build and verify without changing GitHub")
    args = parser.parse_args()
    try:
        version_tuple(args.version)
        require(sys.platform == "darwin", "Run the personal release on the Mac with the signing keys.")
        require(output("git", "remote") == "origin", "Only the configured personal origin is allowed.")
        url = output("git", "remote", "get-url", "--all", "origin")
        match = re.fullmatch(r"https://github\.com/([A-Za-z0-9-]+/BBPlayer-macOS)\.git", url)
        require(match and not url.startswith("https://github.com/bbplayer-app/")
                and output("git", "remote", "get-url", "--push", "--all", "origin") == url,
                "Origin must be the personal BBPlayer-macOS repository.")
        repo = match[1]
        require(output("gh", "api", "user", "--jq", ".login") == repo.split("/")[0]
                and output("gh", "api", f"repos/{repo}", "--jq", ".full_name") == repo
                and output("gh", "api", f"repos/{repo}/actions/permissions", "--jq", ".enabled") == "false",
                "Use the personal repository owner account with GitHub Actions disabled.")
        revision = output("git", "rev-parse", "HEAD")
        lock_id = hashlib.sha256(repo.encode()).hexdigest()[:16]
        with (Path(tempfile.gettempdir()) / f"bbplayer-release-{lock_id}.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            clean_main(revision)
            scratch = Path(tempfile.mkdtemp(prefix=f"bbplayer-{args.version}-"))
            print(f"Release files: {scratch}", flush=True)
            release(repo, args.version, revision, args.dry_run, scratch)
    except (OSError, ValueError, TypeError, KeyError, ET.ParseError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Release stopped: {error}\n")


if __name__ == "__main__":
    main()
