import plistlib
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ACCOUNT = "com.toolbox.app.sparkle"
RELEASES = "https://github.com/stozo04/Mac-Toolbox/releases"


def create(app_info, image, notes, tools):
    info = plistlib.loads(app_info.read_bytes())
    version = info["CFBundleShortVersionString"]
    required = {
        "CFBundleIdentifier": "com.toolbox.app",
        "CFBundleVersion": version,
        "SUFeedURL": f"{RELEASES}/latest/download/appcast.xml",
        "SURequireSignedFeed": True,
        "SUSignedFeedFailureExpirationInterval": 0,
        "SURequireFeedBundleIdentifier": True,
        "SUVerifyUpdateBeforeExtraction": True,
        "SUAllowsKeyRotationBeforeExtraction": False,
        "SUEnableAutomaticChecks": False,
        "SUAllowsAutomaticUpdates": False,
    }
    for key, value in required.items():
        if info.get(key) != value:
            raise SystemExit(f"Unexpected {key} in the packaged app")
    if image.name != f"Toolbox-{version}-macOS-Apple-Silicon.dmg" or not notes.strip():
        raise SystemExit("Wrong update image or missing release notes")

    public_key = subprocess.check_output([tools / "generate_keys", "--account", ACCOUNT, "-p"], text=True).strip()
    if not public_key or public_key != info["SUPublicEDKey"]:
        raise SystemExit("The release Mac’s Sparkle key does not match Toolbox.app")

    sign = [tools / "sign_update", "--account", ACCOUNT]
    signature = subprocess.check_output([*sign, "-p", image], text=True).strip()
    subprocess.run([*sign, "--verify", image, signature], check=True)
    feed = image.parent / "appcast.xml"
    rss = ET.Element("rss", {"version": "2.0", "xmlns:sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Toolbox"
    ET.SubElement(channel, "sparkle:bundleIdentifier").text = info["CFBundleIdentifier"]
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Toolbox {version}"
    ET.SubElement(item, "sparkle:version").text = version
    ET.SubElement(item, "sparkle:minimumSystemVersion").text = info["LSMinimumSystemVersion"]
    ET.SubElement(item, "description", {"sparkle:format": "markdown"}).text = notes.strip()
    ET.SubElement(item, "enclosure", {
        "url": f"{RELEASES}/download/v{version}/{image.name}",
        "length": str(image.stat().st_size),
        "type": "application/octet-stream",
        "sparkle:edSignature": signature,
    })
    ET.ElementTree(rss).write(feed, encoding="utf-8", xml_declaration=True)
    subprocess.run([*sign, feed], check=True)
    subprocess.run([*sign, "--verify", feed], check=True)


if __name__ == "__main__":
    create(Path(sys.argv[1]), Path(sys.argv[2]), sys.stdin.read(), Path(sys.argv[3]))
