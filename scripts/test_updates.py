import base64
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import updates


class FeedTests(unittest.TestCase):
    def test_release_check_detects_sample_controls_and_data(self):
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp)
            executable = app / "Contents/MacOS/DeskSkiff"
            executable.parent.mkdir(parents=True)
            executable.write_bytes(b"Open Site Manager")
            updates.reject_sample(app)
            for marker in (b"Offline Sample", b"Demo Studio", b"Sample desktops", b"data-sample-viewer"):
                executable.write_bytes(b"\x00" + marker + b"\x00")
                with self.subTest(marker=marker), self.assertRaises(ValueError):
                    updates.reject_sample(app)

    def test_app_configuration_is_bound_to_this_channel(self):
        updates.validate_config(updates.INFO)
        for field, wrong in [("SURequireSignedFeed", False), ("SURequireFeedBundleIdentifier", False),
                             ("SUVerifyUpdateBeforeExtraction", False), ("SUAllowsPackageUpdates", True),
                             ("SUFeedURL", "https://example.org/appcast.xml")]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                updates.validate_config({**updates.INFO, field: wrong})

    def test_truncated_feed_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            feed = Path(temp) / "appcast.xml"
            feed.write_bytes(b"<rss/>")
            with self.assertRaises(ValueError):
                updates.read_feed(feed)

    @unittest.skipUnless("SPARKLE_BIN" in os.environ, "Requires Sparkle tools and OpenSSL 3+")
    def test_signed_channel_and_download_with_ephemeral_key(self):
        signer = Path(os.environ["SPARKLE_BIN"]) / "sign_update"
        seed = os.urandom(32)
        pair = bytes.fromhex("302e020100300506032b657004220420") + seed
        public = subprocess.run(["openssl", "pkey", "-inform", "DER", "-pubout", "-outform", "DER"],
                                input=pair, capture_output=True, check=True).stdout[-32:]
        with tempfile.TemporaryDirectory() as temp, patch.dict(
                updates.INFO, {"SUPublicEDKey": base64.b64encode(public).decode()}):
            folder = Path(temp)
            feed = folder / "appcast.xml"
            archive = folder / updates.ARCHIVE
            updates.create_feed(feed, signer, None, base64.b64encode(seed))
            updates.verify_feed(feed)
            archive.write_bytes(b"local fixture")
            updates.create_feed(feed, signer, archive, base64.b64encode(seed))
            updates.verify_feed(feed, archive)
            archive.write_bytes(b"changed bytes")
            with self.assertRaises(subprocess.CalledProcessError):
                updates.verify_feed(feed, archive)
            feed.write_bytes(feed.read_bytes().replace(b"DeskSkiff", b"DeskShelf"))
            with self.assertRaises(subprocess.CalledProcessError):
                updates.read_feed(feed)


if __name__ == "__main__":
    unittest.main()
