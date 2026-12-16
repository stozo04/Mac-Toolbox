"""Offline tests for the Mac-to-GitHub release handoff."""

import hashlib
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import release_bridge as bridge

TAG = "v0.21.1"
COMMIT = "a" * 40
SHA = hashlib.sha256(b"tested bytes").hexdigest()
IMAGE = bridge.asset(TAG)
STABLE = [{"tagName": "v0.20.0", "isDraft": False, "isPrerelease": False}]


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
            bridge.verify_files(root, IMAGE, SHA)
            checksum.write_text(f"{SHA}  other.dmg\n")
            with self.assertRaises(SystemExit):
                bridge.verify_files(root, IMAGE, SHA)

    def setUp(self):
        self.record = dict(id=42, author={"id": bridge.OWNER_ID}, draft=True, prerelease=False, tag_name=TAG, target_commitish=COMMIT,
                           name="Toolbox 0.21.1", body="notes", assets=[
                               dict(uploader={"id": bridge.OWNER_ID}, name=IMAGE, id=1, digest=SHA, state="uploaded"),
                               dict(uploader={"id": bridge.OWNER_ID}, name=IMAGE + ".sha256", id=2, digest="checksum", state="uploaded")])
        self.published = False
        self.corrupt = False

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
        else:
            stdout.write(f"{SHA}  {IMAGE}\n".encode())

    def run_command(self, *args):
        if args[:3] == ("gh", "release", "download"):
            root = Path(args[-1])
            root.mkdir()
            (root / IMAGE).write_bytes(b"tested bytes")
            (root / (IMAGE + ".sha256")).write_text(f"{SHA}  {IMAGE}\n")
        return "notes"

    def publish(self):
        env = dict(GITHUB_ACTIONS="true", GITHUB_REF="refs/heads/main", GITHUB_REPOSITORY=bridge.REPO,
                   GITHUB_ACTOR_ID=str(bridge.OWNER_ID))
        with patch.dict(os.environ, env), patch.object(bridge, "check_tag"), \
             patch.object(bridge, "api", self.api), patch.object(bridge, "releases", return_value=STABLE), \
             patch.object(bridge, "run", self.run_command), patch.object(bridge.subprocess, "run", self.fetch):
            bridge.publish(TAG, COMMIT, SHA, "42")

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
