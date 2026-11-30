#!/usr/bin/env python3
"""Prepare signed Mac and Android update assets without publishing them."""

import argparse
import json
import plistlib
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path


MAC_ARCHIVE = "BBPlayer-macOS.zip"
ANDROID_ARCHIVE = "BBPlayer-Android-Personal.apk"
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
REPOSITORY_PATTERN = r"(?:https://github\.com/|git@github\.com:)([a-zA-Z0-9-]+/BBPlayer-macOS)(?:\.git)?"


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def prepare(args, repository, destination):
    apk = args.apk.resolve()
    if output("apkanalyzer", "manifest", "application-id", apk) != "com.bbplayer.personal":
        raise ValueError("The APK must be the Android personal edition.")
    android_version = output("apkanalyzer", "manifest", "version-name", apk)
    android_build = int(output("apkanalyzer", "manifest", "version-code", apk))
    if not re.fullmatch(r"\d+\.\d+\.\d+", android_version) or android_build <= 0:
        raise ValueError("APK version information is invalid.")

    app = args.mac_app.resolve()
    signatures = subprocess.run(("codesign", "-d", "-r-", app), check=True, capture_output=True, text=True)
    if app.name != "BBPlayer.app" or "certificate " not in (signatures.stdout + signatures.stderr):
        raise ValueError("Use a BBPlayer.app built with persistent code signing.")
    subprocess.run(("codesign", "--verify", "--deep", "--strict", app), check=True)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    github = f"https://github.com/{repository}/releases"
    if not info.get("SUPublicEDKey") or info.get("SUFeedURL") != f"{github}/latest/download/bbplayer-macos-appcast.xml":
        raise ValueError("Build the app with the public update key for this repository.")
    version = info["CFBundleShortVersionString"]
    build = info["CFBundleVersion"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not re.fullmatch(r"[1-9]\d*", build):
        raise ValueError("Mac version information is invalid.")
    if output(args.generate_keys, "-p", "--account", args.sparkle_account) != info["SUPublicEDKey"]:
        raise ValueError("The Sparkle signing key does not match the Mac app.")

    release_url = f"{github}/download/{args.tag}"
    mac_zip = destination / MAC_ARCHIVE
    subprocess.run(("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, mac_zip), check=True)
    signature = output(args.sign_update, "-p", "--account", args.sparkle_account, mac_zip)
    ET.register_namespace("sparkle", SPARKLE)
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "BBPlayer Mac Updates"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"BBPlayer {version}"
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = build
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = "14.0"
    ET.SubElement(item, "description").text = args.notes.read_text()
    ET.SubElement(item, "enclosure", {
        "url": f"{release_url}/{MAC_ARCHIVE}",
        "length": str(mac_zip.stat().st_size),
        "type": "application/octet-stream",
        f"{{{SPARKLE}}}edSignature": signature,
    })
    ET.ElementTree(rss).write(destination / "bbplayer-macos-appcast.xml", encoding="utf-8", xml_declaration=True)

    shutil.copyfile(apk, destination / ANDROID_ARCHIVE)
    (destination / "bbplayer-android-update.json").write_text(json.dumps({
        "applicationId": "com.bbplayer.personal",
        "version": android_version,
        "build": android_build,
        "url": f"{release_url}/{ANDROID_ARCHIVE}",
        "notes": args.notes.read_text(),
    }, ensure_ascii=False, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mac-app", type=Path, required=True)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--notes", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--sparkle-account", default="ed25519")
    tools = Path(__file__).resolve().parents[1] / ".build/artifacts/sparkle/Sparkle/bin"
    parser.add_argument("--sign-update", type=Path, default=tools / "sign_update")
    parser.add_argument("--generate-keys", type=Path, default=tools / "generate_keys")
    args = parser.parse_args()
    origin = output("git", "-C", Path(__file__).resolve().parent, "remote", "get-url", "origin")
    repository = re.fullmatch(REPOSITORY_PATTERN, origin)
    if repository is None or not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]*", args.tag):
        parser.error("The personal repository or release tag is invalid.")
    target = args.output.resolve()
    if target.exists():
        parser.error("Choose an output directory that does not exist.")
    with tempfile.TemporaryDirectory(prefix=".bbplayer-release-", dir=target.parent) as temp:
        staged = Path(temp) / "assets"
        staged.mkdir()
        prepare(args, repository[1], staged)
        staged.rename(target)


if __name__ == "__main__":
    main()
