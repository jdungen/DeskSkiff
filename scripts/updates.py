"""Create and verify the signed DeskSkiff beta channel. No signing key is needed to verify."""
import argparse
import base64
import datetime
import email.utils
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
INFO = plistlib.loads((ROOT / "Config/Info.plist").read_bytes())
REPO = "omarshahine/DeskSkiff"
BASE = f"https://github.com/{REPO}"
FEED = f"https://raw.githubusercontent.com/{REPO}/updates/appcast.xml"
IDENTIFIER = "com.omarshahine.DeskSkiff"
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NS)
S = "{" + NS + "}"
BLOCK = re.compile(rb"<!-- sparkle-signatures:\nedSignature: ([A-Za-z0-9+/=]+)\nlength: (\d+)\n-->\n\Z")


def require(test, message):
    if not test:
        raise ValueError(message)


def number(key):
    text = (ROOT / "project.yml").read_text()
    return re.search(rf'(?m)^\s*{key}: "?([0-9.]+)"?$', text)[1]


VERSION = number("MARKETING_VERSION")
BUILD = number("CURRENT_PROJECT_VERSION")
TAG = f"v{VERSION}-beta.{BUILD}"
ARCHIVE = f"DeskSkiff-{VERSION}-{BUILD}.zip"
DOWNLOAD = f"{BASE}/releases/download/{TAG}/{ARCHIVE}"


def validate_config(info):
    for k in ("SUEnableInstallerLauncherService", "SUEnableAutomaticChecks", "SURequireSignedFeed",
              "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"):
        require(info.get(k) is True, f"Expected {k}")
    for k in ("SUAllowsPackageUpdates", "SUSendProfileInfo", "SUEnableJavaScript"):
        require(info.get(k) is False, f"Unexpected {k}")
    require(info["SUFeedURL"] == FEED, "Unexpected feed address")
    require(info["SUPublicEDKey"] == INFO["SUPublicEDKey"], "Unexpected update key")
    require(len(base64.b64decode(info["SUPublicEDKey"], validate=True)) == 32, "Invalid public key")


def validate_app(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    validate_config(info)
    require(info["CFBundleIdentifier"] == IDENTIFIER, "Wrong bundle identifier")
    require(info["CFBundleShortVersionString"] == VERSION, "Wrong app version")
    require(info["CFBundleVersion"] == BUILD, "Wrong app build")
    require(info["LSMinimumSystemVersion"] == "26.0", "Check the feed minimum system version")
    require((app / "Contents/Frameworks/Sparkle.framework/Sparkle").is_file(), "Missing Sparkle")
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)


def reject_sample(app):
    executable = (app / "Contents/MacOS/DeskSkiff").read_bytes()
    for marker in (b"Offline Sample", b"Demo Studio", b"Sample desktops", b"data-sample-viewer"):
        require(marker not in executable, "The application contains the development sample")


def verify_signature(payload, signature):
    # OpenSSL 3 verifies against the app's embedded public key, independent of the signer.
    raw = base64.b64decode(INFO["SUPublicEDKey"], validate=True)
    signature = base64.b64decode(signature, validate=True)
    require(len(raw) == 32 and len(signature) == 64, "Invalid signature or key length")
    with tempfile.TemporaryDirectory() as temp:
        d = Path(temp)
        (d / "public.der").write_bytes(bytes.fromhex("302a300506032b6570032100") + raw)
        (d / "signature").write_bytes(signature)
        (d / "payload").write_bytes(payload)
        subprocess.run(["openssl", "pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER",
                        "-inkey", d / "public.der", "-sigfile", d / "signature", "-in", d / "payload"],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def read_feed(path):
    data = path.read_bytes()
    block = BLOCK.search(data)
    require(block and int(block[2]) == block.start(), "No complete signed feed")
    verify_signature(data[:block.start()], block[1])
    channel = ET.fromstring(data[:block.start()]).find("channel")
    require(channel is not None and channel.findtext(S + "bundleIdentifier") == IDENTIFIER,
            "Unexpected appcast identity")
    return channel


def verify_feed(path, archive=None):
    items = read_feed(path).findall("item")
    if archive is None:
        require(not items, "Expected an empty initial channel")
        return
    require(len(items) == 1, "Expected a single current beta")
    item = items[0]
    require(item.findtext(S + "version") == BUILD and item.findtext(S + "shortVersionString") == VERSION,
            "The appcast does not describe this build")
    enclosure = item.find("enclosure")
    require(enclosure is not None and enclosure.get("url") == DOWNLOAD, "Wrong download URL")
    require(archive.stat().st_size == int(enclosure.get("length")), "Archive size mismatch")
    verify_signature(archive.read_bytes(), enclosure.get(S + "edSignature"))


def create_feed(path, tool, archive, seed):
    require(seed, "Set SPARKLE_PRIVATE_KEY in the environment")
    def sign(file):
        return subprocess.run([tool, "--ed-key-file", "-", "-p", file], input=seed,
                              stdout=subprocess.PIPE, check=True).stdout.decode("ascii").strip()

    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "DeskSkiff Beta"
    ET.SubElement(channel, "link").text = BASE + "/releases"
    ET.SubElement(channel, "description").text = "Signed macOS updates for DeskSkiff."
    ET.SubElement(channel, S + "bundleIdentifier").text = IDENTIFIER
    if archive is not None:
        require(archive.name == ARCHIVE, "Unexpected archive name")
        item = ET.SubElement(channel, "item")
        ET.SubElement(item, "title").text = f"DeskSkiff {VERSION} beta {BUILD}"
        ET.SubElement(item, "link").text = f"{BASE}/releases/tag/{TAG}"
        ET.SubElement(item, "pubDate").text = email.utils.format_datetime(
            datetime.datetime.now(datetime.timezone.utc), usegmt=True)
        ET.SubElement(item, S + "version").text = BUILD
        ET.SubElement(item, S + "shortVersionString").text = VERSION
        ET.SubElement(item, S + "minimumSystemVersion").text = "26.0"
        ET.SubElement(item, "enclosure", {"url": DOWNLOAD, "length": str(archive.stat().st_size),
                                        "type": "application/octet-stream", S + "edSignature": sign(archive)})
    ET.indent(rss)
    ET.ElementTree(rss).write(path, encoding="utf-8", xml_declaration=True)
    sign(path)
    verify_feed(path, archive)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["check", "version", "sign", "verify", "advance"])
    parser.add_argument("--app", type=Path)
    parser.add_argument("--release", action="store_true")
    parser.add_argument("--feed", type=Path)
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--signer", type=Path)
    args = parser.parse_args()
    seed = os.environ.pop("SPARKLE_PRIVATE_KEY", "").strip().encode()
    validate_config(INFO)
    if args.app:
        validate_app(args.app)
    if args.release:
        require(args.app, "--release requires --app")
        reject_sample(args.app)
    if args.command == "version":
        print(VERSION, BUILD, TAG, ARCHIVE)
    elif args.command == "sign":
        create_feed(args.feed, args.signer, args.archive, seed)
    elif args.command == "verify":
        verify_feed(args.feed, args.archive)
    elif args.command == "advance":
        for item in read_feed(args.feed).findall("item"):
            require(int(item.findtext(S + "version")) < int(BUILD), "Build number must increase")


if __name__ == "__main__":
    main()
