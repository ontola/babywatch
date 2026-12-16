import plistlib
import tempfile
import unittest
import zipfile
from pathlib import Path

from tools import store


class StoreTests(unittest.TestCase):
    def test_build_numbers(self):
        for number in ("-1", "0", "01", "1.1", "1\n2", "2000000", "99999999"):
            with self.assertRaises(ValueError):
                store.validate("phone", "sign", number)
        self.assertEqual(store.validate("phone", "sign", "1999999"), 1999999)
        self.assertEqual(store.validate("wear", "internal", "17"), 2000017)
        self.assertEqual(store.validate("watchface", "internal", "17"), 17)
        with self.assertRaises(ValueError):
            store.validate("ios", "production", "17")
        with self.assertRaises(ValueError):
            store.validate("other", "sign", "17")

    def test_wear_reads_the_same_build(self):
        original = (store.APP / "pubspec.yaml").read_text()
        updated = store.set_version(original, "16")
        self.assertNotIn("  integration_test:", updated)
        self.assertIn("  flutter_test:", updated)
        self.assertRegex(updated, r"(?m)^version: \d+\.\d+\.\d+\+16$")
        with self.assertRaises(ValueError):
            store.set_version("name: babywatch", "16")

    def test_properties(self):
        self.assertEqual(store.property_value(" A\\"), r"\u0020\u0041\u005c")
        self.assertEqual(store.property_value("🔑"), r"\ud83d\udd11")

    def test_reject_wrong_bundle_and_build(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "app.ipa"
            for app in ("nl.ontola.babywatch", "example.other"):
                with zipfile.ZipFile(path, "w") as archive:
                    archive.writestr("Payload/Runner.app/Info.plist", plistlib.dumps({
                        "CFBundleIdentifier": app, "CFBundleVersion": "91",
                    }))
                if app == store.BUNDLE:
                    store.verify_ipa(path, "91")
                else:
                    with self.assertRaises(ValueError):
                        store.verify_ipa(path, "91")
                with self.assertRaises(ValueError):
                    store.verify_ipa(path, "92")
