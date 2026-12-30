"""Offline tests for the Mac-to-GitHub release handoff."""

import hashlib
import os
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

import appcast
import release_bridge as bridge

TAG = "v0.21.1"
COMMIT = "a" * 40
SHA = hashlib.sha256(b"tested bytes").hexdigest()
FEED = hashlib.sha256(b"signed feed").hexdigest()
IMAGE = bridge.asset(TAG)
STABLE = [{"tagName": "v0.20.0", "isDraft": False, "isPrerelease": False}]


class AppcastTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.image = self.root / IMAGE
        self.image.write_bytes(b"tested bytes")
        self.info = self.root / "Info.plist"
        self.info.write_bytes(plistlib.dumps(dict(
            CFBundleIdentifier="com.toolbox.app", CFBundleVersion=TAG[1:], CFBundleShortVersionString=TAG[1:],
            LSMinimumSystemVersion="14.0", SUPublicEDKey="public",
            SUFeedURL="https://github.com/stozo04/Mac-Toolbox/releases/latest/download/appcast.xml",
            SURequireSignedFeed=True, SUSignedFeedFailureExpirationInterval=0, SURequireFeedBundleIdentifier=True,
            SUVerifyUpdateBeforeExtraction=True, SUAllowsKeyRotationBeforeExtraction=False,
            SUEnableAutomaticChecks=False, SUAllowsAutomaticUpdates=False)))

    def test_signed_feed_targets_this_image_and_embeds_the_notes(self):
        notes = "### 0.21.1\n- **New** Pick <one> & install."
        with patch.object(appcast.subprocess, "check_output", side_effect=["public", "signature"]), \
             patch.object(appcast.subprocess, "run") as run:
            appcast.create(self.info, self.image, notes, self.root)
        feed = self.root / "appcast.xml"
        sign = [self.root / "sign_update", "--account", appcast.ACCOUNT]
        run.assert_any_call([*sign, "--verify", self.image, "signature"], check=True)
        run.assert_any_call([*sign, feed], check=True)
        run.assert_called_with([*sign, "--verify", feed], check=True)
        channel = ET.parse(feed).find("channel")
        ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
        self.assertEqual(channel.findtext(ns + "bundleIdentifier"), "com.toolbox.app")
        item = channel.find("item")
        self.assertEqual(item.findtext(ns + "version"), TAG[1:])
        self.assertEqual(item.findtext("description"), notes)
        enclosure = item.find("enclosure")
        self.assertEqual(enclosure.get("url"), f"https://github.com/stozo04/Mac-Toolbox/releases/download/{TAG}/{IMAGE}")
        self.assertEqual(enclosure.get(ns + "edSignature"), "signature")
        self.assertEqual(int(enclosure.get("length")), self.image.stat().st_size)

    def test_wrong_key_stops_release(self):
        with patch.object(appcast.subprocess, "check_output", return_value="other"), self.assertRaisesRegex(SystemExit, "key"):
            appcast.create(self.info, self.image, "Notes", self.root)
        self.assertFalse((self.root / "appcast.xml").exists())

    def test_disabled_verification_stops_release(self):
        info = plistlib.loads(self.info.read_bytes())
        info["SUVerifyUpdateBeforeExtraction"] = False
        self.info.write_bytes(plistlib.dumps(info))
        with self.assertRaisesRegex(SystemExit, "SUVerifyUpdateBeforeExtraction"):
            appcast.create(self.info, self.image, "Notes", self.root)


class ReleaseTests(unittest.TestCase):
    def test_only_new_versions_in_order(self):
        self.assertIsNone(bridge.next_tag(STABLE, ["v0.21.0", "other"]))
        self.assertEqual(bridge.next_tag(STABLE, ["v0.22.0", TAG, "v0.21.10"]), TAG)
        with self.assertRaises(SystemExit):
            bridge.next_tag(STABLE + [{"tagName": TAG, "isDraft": True}], [TAG])

    def test_download_integrity(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / IMAGE).write_bytes(b"tested bytes")
            checksum = root / (IMAGE + ".sha256")
            checksum.write_text(f"{SHA}  {IMAGE}\n")
            (root / "appcast.xml").write_bytes(b"signed feed")
            bridge.verify_files(root, IMAGE, SHA, FEED)
            checksum.write_text(f"{SHA}  other.dmg\n")
            with self.assertRaises(SystemExit):
                bridge.verify_files(root, IMAGE, SHA, FEED)

    def setUp(self):
        self.record = dict(id=42, author={"id": bridge.OWNER_ID}, draft=True, prerelease=False, tag_name=TAG, target_commitish=COMMIT,
                           name="Toolbox 0.21.1", body="notes", assets=[
                               dict(uploader={"id": bridge.OWNER_ID}, name=IMAGE, id=1, digest=SHA, state="uploaded"),
                               dict(uploader={"id": bridge.OWNER_ID}, name=IMAGE + ".sha256", id=2, digest="checksum", state="uploaded"),
                               dict(uploader={"id": bridge.OWNER_ID}, name="appcast.xml", id=3, digest=FEED, state="uploaded")])
        self.published = False
        self.corrupt = False
        self.feed = b"signed feed"

    def api(self, path, *args):
        if path == "releases/latest":
            return {"id": 42}
        if path == "git/ref/tags/" + TAG:
            return {"object": {"sha": COMMIT}}
        self.assertEqual(path, "releases/42")
        if args:
            self.assertIn("draft=false", args)
            self.published = True
            return {"html_url": "https://example.org/release"}
        return self.record

    def fetch(self, command, stdout, check):
        self.assertTrue(check)
        if command[2].endswith("/1"):
            stdout.write(b"changed" if self.corrupt else b"tested bytes")
        elif command[2].endswith("/3"):
            stdout.write(self.feed)
        else:
            stdout.write(f"{SHA}  {IMAGE}\n".encode())

    def run_command(self, *args):
        if args[:3] == ("gh", "release", "download"):
            root = Path(args[-1])
            root.mkdir()
            (root / IMAGE).write_bytes(b"tested bytes")
            (root / "appcast.xml").write_bytes(b"signed feed")
            (root / (IMAGE + ".sha256")).write_text(f"{SHA}  {IMAGE}\n")
        return "notes"

    def publish(self):
        env = dict(GITHUB_ACTIONS="true", GITHUB_REF="refs/heads/main", GITHUB_REPOSITORY=bridge.REPO,
                   GITHUB_ACTOR_ID=str(bridge.OWNER_ID))
        with patch.dict(os.environ, env), patch.object(bridge, "check_tag"), \
             patch.object(bridge, "api", self.api), patch.object(bridge, "releases", return_value=STABLE), \
             patch.object(bridge, "run", self.run_command), patch.object(bridge.subprocess, "run", self.fetch):
            bridge.publish(TAG, COMMIT, SHA, FEED, "42")

    def test_tampered_feed_blocks_publish(self):
        self.feed = b"changed"
        with self.assertRaisesRegex(SystemExit, "Update feed differs"):
            self.publish()
        self.assertFalse(self.published)

    def test_missing_feed_blocks_publish(self):
        self.record["assets"].pop()
        with self.assertRaisesRegex(SystemExit, "Unexpected draft"):
            self.publish()
        self.assertFalse(self.published)

    def test_wrong_uploader_blocks_publish(self):
        self.record["assets"][0]["uploader"]["id"] = 1
        with self.assertRaises(SystemExit):
            self.publish()
        self.assertFalse(self.published)

    def test_retry_dispatch_preserves_the_draft(self):
        with tempfile.TemporaryDirectory() as tmp:
            pending = Path(tmp) / "pending.json"
            pending.write_text('{"draft":"42","tag":"v0.21.1"}')
            with patch.object(bridge, "api", self.api), patch.object(bridge, "run") as dispatch:
                dispatch.side_effect = OSError("offline")
                with self.assertRaises(OSError):
                    bridge.dispatch(pending)
                self.assertTrue(pending.exists())
                dispatch.side_effect = None
                bridge.dispatch(pending)
                self.assertTrue((Path(tmp) / "v0.21.1.sent").exists())

    def test_publish_matching_draft(self):
        self.publish()
        self.assertTrue(self.published)

    def test_corrupt_download_blocks_publish(self):
        self.corrupt = True
        with self.assertRaises(SystemExit):
            self.publish()
        self.assertFalse(self.published)

    def test_existing_release_blocks_publish(self):
        self.record["draft"] = False
        with self.assertRaises(SystemExit):
            self.publish()
        self.assertFalse(self.published)


if __name__ == "__main__":
    unittest.main()
