"""Local integrity regressions using synthetic XCFramework data only."""
import copy
import hashlib
import importlib.util
import json
import plistlib
import stat
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("verifier", HERE / "verify-iroha-mobile-sdk-assets.py")
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)
VERSION = "v0.1.0"


def digest(data):
    return hashlib.sha256(data).hexdigest()


class AppleDistributionTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.archive = self.root / f"NoritoBridge-{VERSION}.xcframework.zip"
        self.bridge = self.root / f"NoritoBridge-{VERSION}.artifacts.json"
        self.contents = {}
        self.hashes = {}
        self.rows = []
        for name, (platform, variant, architectures) in verifier.SLICES.items():
            row = dict(LibraryIdentifier=name, SupportedPlatform=platform,
                       SupportedArchitectures=architectures, HeadersPath="Headers",
                       LibraryPath=verifier.LIB)
            if variant:
                row["SupportedPlatformVariant"] = variant
            self.rows.append(row)
            directory = f"NoritoBridge.xcframework/{name}/"
            data = name.encode()
            self.contents[directory + verifier.LIB] = data
            self.hashes[name] = digest(data)
            for header in verifier.HEADERS:
                self.contents[directory + "Headers/" + header] = b"header"
        self.config = {"upstream": {"tag": VERSION},
                       "artifact": {"publishedSliceSha256": self.hashes.copy()},
                       "integrationAssessment": {"taggedSwiftLoaderExpectedSliceSha256": self.hashes.copy()}}
        self.write()

    def write(self, mode="apple", mutate=None):
        with zipfile.ZipFile(self.archive, "w") as bundle:
            for name, data in self.contents.items():
                bundle.writestr(name, data)
            bundle.writestr("NoritoBridge.xcframework/Info.plist",
                            plistlib.dumps({"AvailableLibraries": self.rows}))
        self.config["artifact"].update(name=self.archive.name, bytes=self.archive.stat().st_size,
                                       sha256=digest(self.archive.read_bytes()))
        self.bridge.write_text(json.dumps({"version": "0.1.0", "hashes": self.hashes}))
        self.metadata = self.root / f"mobile-sdk-{mode}-{VERSION}.artifacts.json"
        self.checksums = self.root / f"SHA256SUMS-{mode}-{VERSION}.txt"
        records = [dict(name=f.name, kind=kind, path="dist/mobile-sdk/" + f.name,
                        bytes=f.stat().st_size, sha256=digest(f.read_bytes()))
                   for f, kind in ((self.archive, "apple-xcframework"), (self.bridge, "apple-manifest"))]
        if mutate:
            mutate(records)
        self.metadata.write_text(json.dumps({"version": VERSION, "mode": mode, "artifacts": records}))
        self.checksums.write_text("".join(f"{digest(f.read_bytes())}  dist/mobile-sdk/{f.name}\n"
                                          for f in (self.archive, self.bridge, self.metadata)))

    def verify(self):
        return verifier.review(self.root, VERSION, self.config)

    def test_exact_match_and_shell_inference(self):
        self.assertEqual(self.verify()["identityMismatches"], [])
        subprocess.run(["bash", HERE / "check-iroha-mobile-sdk-release-assets.sh", "--release-dir", self.root],
                       check=True, stdout=subprocess.DEVNULL)

    def test_combined_release(self):
        self.metadata.unlink()
        self.checksums.unlink()
        self.write("all")
        self.assertEqual(self.verify()["libraries"], self.hashes)

    def test_manifest_mode_must_match_pair(self):
        before = digest(self.metadata.read_bytes())
        self.metadata.write_text(self.metadata.read_text().replace('"apple"', '"all"'))
        self.checksums.write_text(self.checksums.read_text().replace(before, digest(self.metadata.read_bytes())))
        with self.assertRaisesRegex(ValueError, "mode mismatch"):
            self.verify()

    def test_mixed_manifest_and_checksum_modes(self):
        self.checksums.rename(self.root / f"SHA256SUMS-all-{VERSION}.txt")
        with self.assertRaisesRegex(ValueError, "missing matching"):
            self.verify()

    def test_combined_release_with_orphaned_apple_checksum_file(self):
        self.metadata.unlink()
        self.checksums.write_text("orphan")
        self.write("all")
        self.assertEqual(self.verify()["libraries"], self.hashes)

    def test_archive_review_is_independent_of_distributor(self):
        self.config["artifact"]["sha256"] = "0" * 64
        self.assertEqual(self.verify()["identityMismatches"], ["reviewed archive"])

    def test_all_loader_and_reviewed_slices_must_match(self):
        for name in self.hashes:
            with self.subTest(name=name):
                config = copy.deepcopy(self.config)
                config["integrationAssessment"]["taggedSwiftLoaderExpectedSliceSha256"][name] = "0" * 64
                config["artifact"]["publishedSliceSha256"][name] = "1" * 64
                mismatches = verifier.review(self.root, VERSION, config)["identityMismatches"]
                self.assertCountEqual(mismatches, [f"reviewed {name}", f"Swift loader {name}"])

    def test_changed_binary_with_recomputed_archive_digest(self):
        self.contents["NoritoBridge.xcframework/ios-arm64/" + verifier.LIB] = b"changed"
        self.write()
        with self.assertRaisesRegex(ValueError, "library SHA-256"):
            self.verify()

    def test_missing_simulator(self):
        self.rows = [r for r in self.rows if r.get("SupportedPlatformVariant") != "simulator"]
        self.write()
        with self.assertRaisesRegex(ValueError, "slice count"):
            self.verify()

    def test_missing_hash(self):
        del self.hashes["macos-arm64"]
        self.write()
        with self.assertRaisesRegex(ValueError, "slice set"):
            self.verify()

    def test_wrong_platform(self):
        self.rows[0]["SupportedPlatform"] = "tvos"
        self.write()
        with self.assertRaisesRegex(ValueError, "platform"):
            self.verify()

    def test_wrong_manifest_size_or_digest(self):
        for field, value in [("bytes", 1), ("sha256", "0" * 64)]:
            self.write(mutate=lambda entries: entries[0].update({field: value}))
            with self.assertRaisesRegex(ValueError, "artifact manifest mismatch"):
                self.verify()

    def test_duplicate_manifest_kind(self):
        self.write(mutate=lambda entries: entries.append(entries[0]))
        with self.assertRaisesRegex(ValueError, "expected one"):
            self.verify()

    def test_missing_checksums(self):
        self.checksums.unlink()
        with self.assertRaisesRegex(ValueError, "missing"):
            self.verify()

    def test_ambiguous_checksum_names(self):
        self.checksums.write_text(self.checksums.read_text() * 2)
        with self.assertRaisesRegex(ValueError, "duplicate checksum"):
            self.verify()

    def test_wrong_checksum_target(self):
        self.checksums.write_text(self.checksums.read_text().replace(self.archive.name, self.archive.name + ".old"))
        with self.assertRaisesRegex(ValueError, "checksum mismatch"):
            self.verify()

    def test_nonregular_member(self):
        link = zipfile.ZipInfo("NoritoBridge.xcframework/link")
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        self.contents[link] = b"elsewhere"
        self.write()
        with self.assertRaisesRegex(ValueError, "invalid ZIP member"):
            self.verify()

    def test_path_confusion(self):
        self.contents["NoritoBridge.xcframework/../other"] = b"other"
        self.write()
        with self.assertRaisesRegex(ValueError, "invalid XCFramework path"):
            self.verify()

    def replaced(self):
        """A release whose archive is not the reviewed one but matches the recorded replacement."""
        size = self.archive.stat().st_size
        self.config["releaseEnabled"] = False
        self.config["integrationAssessment"]["sdkLinkageApproved"] = False
        self.config["artifact"]["unapprovedReplacement"] = dict(
            sha256=digest(self.archive.read_bytes()), bytes=size, publishedSliceSha256=self.hashes.copy())
        self.config["artifact"]["sha256"] = "0" * 64
        result = self.verify()
        self.assertEqual(result["identityMismatches"], ["reviewed archive"])
        return result, size

    def test_recorded_replacement_is_known_only_while_unlinked(self):
        result, size = self.replaced()
        self.assertTrue(verifier.is_recorded_replacement(result, size, self.config))
        for path, value in ((("releaseEnabled",), True),
                            (("integrationAssessment", "sdkLinkageApproved"), True)):
            config = copy.deepcopy(self.config)
            target = config
            for key in path[:-1]:
                target = target[key]
            target[path[-1]] = value
            self.assertFalse(verifier.is_recorded_replacement(result, size, config), path)

    def test_any_other_replacement_is_unknown(self):
        result, size = self.replaced()
        self.assertFalse(verifier.is_recorded_replacement(result, size + 1, self.config))
        self.assertFalse(verifier.is_recorded_replacement({**result, "archiveSHA256": "1" * 64}, size, self.config))
        for name in self.hashes:
            libraries = {**result["libraries"], name: "1" * 64}
            self.assertFalse(verifier.is_recorded_replacement({**result, "libraries": libraries}, size, self.config))
        self.assertFalse(verifier.is_recorded_replacement({**result, "matchesReviewedTag": False}, size, self.config))
        del self.config["artifact"]["unapprovedReplacement"]
        self.assertFalse(verifier.is_recorded_replacement(result, size, self.config))

    def test_duplicate_json_fields(self):
        self.bridge.write_text('{"version":"a","version":"b"}')
        with self.assertRaisesRegex(ValueError, "duplicate JSON field"):
            verifier.load(self.bridge)


if __name__ == "__main__":
    unittest.main(verbosity=2)
