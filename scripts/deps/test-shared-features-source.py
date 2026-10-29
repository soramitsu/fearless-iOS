#!/usr/bin/env python3
"""Exercise source substitution, dirty-tree and pin-confusion rejection."""

import copy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
SPEC = importlib.util.spec_from_file_location("source_verifier", Path(__file__).with_name("verify-shared-features-source.py"))
VERIFIER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VERIFIER)
AUDIT_SPEC = importlib.util.spec_from_file_location("source_audit", Path(__file__).with_name("audit-pinned-shared-features.py"))
AUDIT = importlib.util.module_from_spec(AUDIT_SPEC)
AUDIT_SPEC.loader.exec_module(AUDIT)


class SourceVerificationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="fearless-source-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.transport_checkout = self.root / "SourcePackages/checkouts/fearless-starscream"
        self.transport_checkout.mkdir(parents=True)
        for arguments in [("init", "--quiet"), ("config", "user.email", "fixture@example.invalid"), ("config", "user.name", "Transport fixture")]:
            self.transport_git(*arguments)
        (self.transport_checkout / "Transport.swift").write_text("let guarded = true\n")
        (self.transport_checkout / ".gitignore").write_text("*.ignored\n")
        self.transport_git("add", ".")
        self.transport_git("commit", "--quiet", "-m", "transport fixture")
        self.transport_identity = {
            "schema": 1, "repository": "https://github.com/soramitsu/fearless-starscream",
            "revision": self.transport_git("rev-parse", "HEAD").strip(),
            "tree": self.transport_git("rev-parse", "HEAD^{tree}").strip(),
            "baseRevision": "b" * 40, "reviewUrl": "https://github.com/soramitsu/fearless-starscream/pull/5",
        }
        self.checkout = self.root / "SourcePackages/checkouts/shared-features-spm"
        self.checkout.mkdir(parents=True)
        self.run_git("init", "--quiet")
        self.run_git("config", "user.email", "fixture@example.invalid")
        self.run_git("config", "user.name", "Source fixture")
        self.write("source.swift", "let value = 1\n")
        self.write(".gitignore", "*.ignored\n")
        self.write("Package.swift", f'.package(url: "{self.transport_identity["repository"]}", .revision("{self.transport_identity["revision"]}"))\n')
        self.run_git("add", ".")
        self.run_git("commit", "--quiet", "-m", "fixture")
        self.identity = {
            "schema": 1, "repository": "https://github.com/soramitsu/shared-features-spm.git",
            "revision": self.run_git("rev-parse", "HEAD").strip(),
            "tree": self.run_git("rev-parse", "HEAD^{tree}").strip(),
            "baseRevision": "a" * 40, "reviewUrl": "https://github.com/soramitsu/shared-features-spm/pull/82",
            "carriedDeltas": sorted(VERIFIER.DELTA_IDS),
        }
        self.prepare_pins()

    def run_git(self, *arguments):
        return subprocess.check_output(["git", "-C", str(self.checkout), *arguments], text=True, stderr=subprocess.PIPE)

    def transport_git(self, *arguments):
        return subprocess.check_output(["git", "-C", str(self.transport_checkout), *arguments], text=True, stderr=subprocess.PIPE)

    def write(self, name, text):
        (self.checkout / name).write_text(text)

    def prepare_pins(self):
        files = {
            "config/shared-features-source.json": json.dumps(self.identity),
            "config/starscream-source.json": json.dumps(self.transport_identity),
            "Packages/FearlessUtilsCompat/Package.swift": f'.package(url: "{self.identity["repository"]}", revision: "{self.identity["revision"]}")',
            "fearless.xcodeproj/project.pbxproj": f'repositoryURL = "{self.identity["repository"]}"; requirement = {{ kind = revision; revision = {self.identity["revision"]}; }};',
        }
        for name in ["fearless.xcworkspace/xcshareddata/swiftpm/Package.resolved", "fearless.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"]:
            files[name] = json.dumps({"pins": [
                {"identity": "shared-features-spm", "kind": "remoteSourceControl", "location": self.identity["repository"], "state": {"revision": self.identity["revision"]}},
                {"identity": "fearless-starscream", "kind": "remoteSourceControl", "location": self.transport_identity["repository"], "state": {"revision": self.transport_identity["revision"]}},
            ]})
        for name, data in files.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(data)

    def verify(self):
        return VERIFIER.verify_checkout(self.checkout, self.identity)

    def test_clean_pinned_tree_and_all_pins_pass(self):
        self.assertEqual(self.verify(), 3)
        self.assertEqual(VERIFIER.contract(self.root), self.identity)
        VERIFIER.verify_pins(self.root, self.identity)
        self.assertEqual(self.run_git("status", "--porcelain"), "")

    def test_complete_graph_verifies_both_actual_sources(self):
        result = VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")
        self.assertEqual(result["verifiedFileCounts"], {"shared-features-spm": 3, "fearless-starscream": 2})
        self.assertEqual(result["transport"], self.transport_identity)

    def test_transport_contract_required_even_for_pins_only(self):
        (self.root / "config/starscream-source.json").unlink()
        with self.assertRaises(OSError): VERIFIER.verify_dependency_graph(self.root)

    def test_transport_contract_rejects_malformed_identity(self):
        for key, value in [("schema", True), ("revision", "develop"), ("tree", "bad"), ("baseRevision", "bad"), ("repository", "https://example.invalid"), ("reviewUrl", "https://example.invalid/pull/5"), ("extra", True)]:
            with self.subTest(key=key):
                wrong = copy.deepcopy(self.transport_identity)
                wrong[key] = value
                (self.root / "config/starscream-source.json").write_text(json.dumps(wrong))
                with self.assertRaises(ValueError): VERIFIER.verify_dependency_graph(self.root)

    def test_duplicate_contract_fields_rejected(self):
        for name in ["config/shared-features-source.json", "config/starscream-source.json"]:
            path = self.root / name
            original = path.read_text()
            path.write_text(original[:-1] + ', "schema": 1}')
            with self.assertRaises(ValueError): VERIFIER.verify_dependency_graph(self.root)
            path.write_text(original)

    def test_transport_resolver_substitution_rejected(self):
        for name in VERIFIER.RESOLVED_PATHS:
            for mutation in ["revision", "branch", "location", "kind", "duplicate", "missing"]:
                with self.subTest(path=name, mutation=mutation):
                    self.prepare_pins()
                    path = self.root / name
                    value = json.loads(path.read_text())
                    pin = value["pins"][1]
                    if mutation == "revision": pin["state"]["revision"] = "0" * 40
                    elif mutation == "branch": pin["state"]["branch"] = "main"
                    elif mutation == "location": pin["location"] = "https://example.invalid"
                    elif mutation == "kind": pin["kind"] = "fileSystem"
                    elif mutation == "duplicate": value["pins"].append(copy.deepcopy(pin))
                    elif mutation == "missing": value["pins"].pop()
                    path.write_text(json.dumps(value))
                    with self.assertRaises(ValueError): VERIFIER.verify_dependency_graph(self.root)

    def test_transport_hidden_source_change_blocks_graph_and_audit(self):
        self.prepare_audit()
        self.transport_git("update-index", "--assume-unchanged", "Transport.swift")
        (self.transport_checkout / "Transport.swift").write_text("let guarded = false\n")
        self.assertEqual(self.transport_git("status", "--porcelain"), "")
        with self.assertRaises(ValueError): VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")
        self.assertEqual(self.report()["removalReadiness"]["status"], "blocked")

    def test_transport_additional_ignored_source_rejected(self):
        (self.transport_checkout / "Injected.ignored").write_text("unexpected")
        with self.assertRaises(ValueError): VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")

    def test_wrong_transport_checkout_revision_rejected(self):
        (self.transport_checkout / "Transport.swift").write_text("let guarded = false\n")
        self.transport_git("commit", "-am", "different implementation", "--quiet")
        with self.assertRaises(ValueError): VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")

    def test_committed_sdk_cannot_select_different_transport(self):
        path = self.checkout / "Package.swift"
        path.write_text(path.read_text().replace(self.transport_identity["revision"], "0" * 40))
        self.run_git("commit", "-am", "wrong transport", "--quiet")
        self.identity["revision"] = self.run_git("rev-parse", "HEAD").strip()
        self.identity["tree"] = self.run_git("rev-parse", "HEAD^{tree}").strip()
        self.prepare_pins()
        with self.assertRaisesRegex(ValueError, "guarded transport source pin"):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")

    def test_dirty_tracked_source_rejected(self):
        self.write("source.swift", "let value = 2\n")
        with self.assertRaises(ValueError): self.verify()

    def test_assume_unchanged_does_not_hide_substitution(self):
        self.run_git("update-index", "--assume-unchanged", "source.swift")
        self.write("source.swift", "let value = 9\n")
        self.assertEqual(self.run_git("status", "--porcelain"), "")
        with self.assertRaises(ValueError): self.verify()

    def test_staged_substitution_rejected_even_if_working_bytes_restored(self):
        self.write("source.swift", "let value = 3\n")
        self.run_git("add", "source.swift")
        self.write("source.swift", "let value = 1\n")
        with self.assertRaises(ValueError): self.verify()

    def test_ignored_additional_source_rejected(self):
        self.write("malicious.ignored", "extra Swift source")
        self.assertEqual(self.run_git("status", "--porcelain"), "")
        with self.assertRaises(ValueError): self.verify()

    def test_untracked_source_rejected(self):
        self.write("additional.swift", "unexpected")
        with self.assertRaises(ValueError): self.verify()

    def test_executable_mode_change_rejected(self):
        (self.checkout / "source.swift").chmod(0o755)
        with self.assertRaises(ValueError): self.verify()

    def test_missing_file_rejected(self):
        (self.checkout / "source.swift").unlink()
        with self.assertRaises(OSError): self.verify()

    def test_symlink_substitution_rejected(self):
        path = self.checkout / "source.swift"
        original = path.read_bytes()
        path.unlink()
        (self.root / "outside.swift").write_bytes(original)
        path.symlink_to(self.root / "outside.swift")
        with self.assertRaises(ValueError): self.verify()

    def test_wrong_revision_and_tree_rejected(self):
        for key in ["revision", "tree"]:
            with self.subTest(key=key):
                wrong = copy.deepcopy(self.identity)
                wrong[key] = "0" * 40
                with self.assertRaises(ValueError): VERIFIER.verify_checkout(self.checkout, wrong)

    def test_nested_directory_is_not_a_checkout(self):
        nested = self.checkout / "nested"
        nested.mkdir()
        with self.assertRaises(ValueError): VERIFIER.verify_checkout(nested, self.identity)

    def test_mutated_source_contract_rejected(self):
        for key, value in [("schema", True), ("revision", "main"), ("repository", "https://example.invalid/replacement"), ("reviewUrl", "https://example.invalid/pull/83"), ("carriedDeltas", ["fake"] * 11), ("unexpected", 1)]:
            with self.subTest(key=key):
                wrong = copy.deepcopy(self.identity)
                wrong[key] = value
                (self.root / "config/shared-features-source.json").write_text(json.dumps(wrong))
                with self.assertRaises(ValueError): VERIFIER.contract(self.root)

    def test_every_pin_source_rejects_mismatch(self):
        for path in ["fearless.xcworkspace/xcshareddata/swiftpm/Package.resolved", "fearless.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", "Packages/FearlessUtilsCompat/Package.swift", "fearless.xcodeproj/project.pbxproj"]:
            with self.subTest(path=path):
                self.prepare_pins()
                file = self.root / path
                file.write_text(file.read_text().replace(self.identity["revision"], "0" * 40))
                with self.assertRaises(ValueError): VERIFIER.verify_pins(self.root, self.identity)

    def test_ambiguous_branch_and_revision_pin_rejected(self):
        path = self.root / "fearless.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        value = json.loads(path.read_text())
        value["pins"][0]["state"]["branch"] = "develop"
        path.write_text(json.dumps(value))
        with self.assertRaises(ValueError): VERIFIER.verify_pins(self.root, self.identity)

    def test_local_package_substitution_rejected(self):
        path = self.root / "fearless.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        value = json.loads(path.read_text())
        value["pins"][0]["kind"] = "fileSystem"
        path.write_text(json.dumps(value))
        with self.assertRaises(ValueError): VERIFIER.verify_pins(self.root, self.identity)

    def prepare_audit(self):
        source_root = Path(__file__).resolve().parents[2]
        files = ["scripts/deps/check-shared-features-fix-wiring.sh",
                 "scripts/spm-shared-features-fixes.sh", "scripts/deps/prepare-native-crypto-checkout.sh",
                 "scripts/deps/apply-native-crypto-package-contract.sh", "scripts/deps/apply-native-crypto-modulemap-contract.sh",
                 "scripts/deps/templates/IrohaCrypto.module.modulemap", "scripts/deps/templates/IrohaCrypto-umbrella.h",
                 "scripts/deps/templates/IrohaCrypto.linker-settings.swiftfrag"]
        for name in files:
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source_root / name, target)
        for name in ["scripts/test-matrix.sh", "scripts/dev-setup.sh", "scripts/ci/bootstrap.sh", "scripts/ci/run-pr.sh", ".github/workflows/codecov.yml"]:
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text('python3 scripts/deps/verify-shared-features-source.py "$ROOT"\n')
        project = self.root / "fearless.xcodeproj/project.pbxproj"
        project.write_text(project.read_text() + '\npython3 scripts/deps/verify-shared-features-source.py "$ROOT"\n')

    def report(self):
        return AUDIT.audit(self.root, self.root / "SourcePackages")

    def test_ready_source_does_not_claim_release_qualification(self):
        self.prepare_audit()
        report = self.report()
        self.assertEqual(report["removalReadiness"]["status"], "ready")
        self.assertFalse(report["mutatesResolvedCheckout"])
        self.assertFalse(report["releaseQualified"])
        self.assertEqual(len(report["carriedDeltas"]), 11)

    def test_dirty_source_blocks_ready_report(self):
        self.prepare_audit()
        self.write("source.swift", "substituted")
        self.assertEqual(self.report()["removalReadiness"]["status"], "blocked")

    def test_missing_build_verification_blocks_report(self):
        self.prepare_audit()
        (self.root / "scripts/ci/run-pr.sh").write_text("echo skipped\n")
        self.assertEqual(self.report()["removalReadiness"]["status"], "blocked")

    def test_ignored_verification_failure_blocks_report(self):
        self.prepare_audit()
        (self.root / "scripts/ci/run-pr.sh").write_text('python3 scripts/deps/verify-shared-features-source.py "$ROOT" || true\n')
        self.assertEqual(self.report()["removalReadiness"]["status"], "blocked")

    def test_restored_patch_call_blocks_report(self):
        self.prepare_audit()
        path = self.root / "scripts/ci/bootstrap.sh"
        path.write_text(path.read_text() + 'bash scripts/spm-shared-features-fixes.sh "$ROOT"\n')
        self.assertEqual(self.report()["removalReadiness"]["status"], "blocked")

    def test_compatibility_helper_cannot_reinstate_mutation(self):
        self.prepare_audit()
        path = self.root / "scripts/deps/apply-native-crypto-package-contract.sh"
        path.write_text(path.read_text() + "touch dependency.swift\n")
        report = self.report()
        self.assertEqual(report["removalReadiness"]["status"], "blocked")
        self.assertTrue(report["mutatesResolvedCheckout"])


    def prepare_local_reviews(self):
        for identity, checkout, run in [
            (self.transport_identity, self.transport_checkout, self.transport_git),
            (self.identity, self.checkout, self.run_git),
        ]:
            base, base_tree = identity["revision"], identity["tree"]
            if checkout == self.transport_checkout:
                (checkout / "Transport.swift").write_text("let guarded = true\nlet reviewedHost = true\n")
            else:
                (checkout / "Package.swift").write_text(
                    f'.package(url: "{self.transport_identity["repository"]}", .revision("{self.transport_identity["revision"]}"))\n')
            run("commit", "-am", "reviewed fixture change", "--quiet")
            base_url = identity.pop("reviewUrl")
            identity.update(schema=2, baseRevision=base, revision=run("rev-parse", "HEAD").strip(),
                            tree=run("rev-parse", "HEAD^{tree}").strip())
            directory = "docs/dependency-reviews/" + checkout.name
            def artifact(name, data):
                path = self.root / directory / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)
                return {"path": str(path.relative_to(self.root)), "sha256": hashlib.sha256(data).hexdigest()}
            patch = artifact("source.patch", VERIFIER.reviewed_patch(checkout, base, identity["revision"]))
            review = {"schema": 1, "status": "reviewed-local-source", "repository": identity["repository"],
                      "revision": identity["revision"], "tree": identity["tree"], "baseRevision": base,
                      "baseTree": base_tree, "patchSha256": patch["sha256"]}
            manifest = {"schema": 1, "kind": "local-source-review", "publication": "unpublished",
                        "repository": identity["repository"], "revision": identity["revision"],
                        "tree": identity["tree"], "baseRevision": base, "baseTree": base_tree,
                        "baseReviewUrl": base_url, "patch": patch,
                        "review": artifact("review.json", json.dumps(review).encode()),
                        "validation": [artifact("validation.json", b'{"fixture": true}\n')]}
            identity["localReview"] = artifact("manifest.json", json.dumps(manifest).encode())
        self.prepare_pins()

    def rewrite_local_manifest(self, manifest, identity=None):
        identity = identity or self.transport_identity
        path = self.root / identity["localReview"]["path"]
        path.write_text(json.dumps(manifest))
        identity["localReview"]["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
        self.prepare_pins()

    def rewrite_local_review(self, manifest):
        path = self.root / manifest["review"]["path"]
        review = json.loads(path.read_text())
        for key in ["repository", "revision", "tree", "baseRevision", "baseTree"]:
            review[key] = manifest[key]
        review["patchSha256"] = manifest["patch"]["sha256"]
        path.write_text(json.dumps(review))
        manifest["review"]["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
        self.rewrite_local_manifest(manifest)

    def test_local_review_verifies_exact_commits_and_reports_unpublished(self):
        self.prepare_local_reviews()
        self.prepare_audit()
        result = VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")
        self.assertEqual(result["transport"]["revision"], self.transport_identity["revision"])
        report = self.report()
        self.assertEqual(report["removalReadiness"]["status"], "ready")
        self.assertIsNone(report["reviewUrl"])
        self.assertEqual(report["sourceReview"]["kind"], "local-unpublished")
        self.assertFalse(report["releaseQualified"])
        self.assertFalse(report["mutatesResolvedCheckout"])

    def test_local_review_manifest_hash_and_duplicate_fields_rejected(self):
        self.prepare_local_reviews()
        ref = self.transport_identity["localReview"]
        path = self.root / ref["path"]
        original = path.read_text()
        path.write_text(original + " ")
        with self.assertRaisesRegex(ValueError, "hash mismatch"):
            VERIFIER.transport_contract(self.root)
        path.write_text(original[:-1] + ', "schema": 1}')
        ref["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
        self.prepare_pins()
        with self.assertRaisesRegex(ValueError, "Duplicate JSON"):
            VERIFIER.transport_contract(self.root)

    def test_local_review_rejects_unsafe_artifact_paths(self):
        self.prepare_local_reviews()
        reference = self.transport_identity["localReview"]
        for name in ["/tmp/review.json", "docs/dependency-reviews/../review.json",
                     "docs/dependency-reviews//review.json", "docs/dependency-reviews/./review.json",
                     "config/other/review.json", "docs/dependency-reviews/a\\b.json"]:
            with self.subTest(path=name), self.assertRaises(ValueError):
                VERIFIER.checked_artifact(self.root, {**reference, "path": name})

    def test_local_review_rejects_symlink_file_and_ancestor(self):
        self.prepare_local_reviews()
        ref = self.transport_identity["localReview"]
        path = self.root / ref["path"]
        outside = self.root / "outside-review.json"
        path.replace(outside)
        path.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, "symlink"):
            VERIFIER.transport_contract(self.root)
        path.unlink()
        outside.replace(path)
        parent = path.parent
        moved = parent.with_name(parent.name + "-moved")
        parent.rename(moved)
        parent.symlink_to(moved, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "symlink"):
            VERIFIER.transport_contract(self.root)

    def test_local_review_rejects_unknown_or_mismatched_manifest_claims(self):
        self.prepare_local_reviews()
        original = VERIFIER.local_review(self.root, self.transport_identity)
        for key, value in [("schema", True), ("publication", "published"), ("kind", "upstream-review"),
                           ("revision", "0" * 40), ("tree", "0" * 40), ("repository", self.identity["repository"]),
                           ("baseTree", "bad"), ("baseReviewUrl", self.identity.get("reviewUrl", "https://example.invalid/pull/1")),
                           ("validation", []), ("unknown", True)]:
            with self.subTest(field=key):
                manifest = copy.deepcopy(original)
                manifest[key] = value
                self.rewrite_local_manifest(manifest)
                with self.assertRaises(ValueError):
                    VERIFIER.transport_contract(self.root)

    def test_local_review_rejects_missing_or_changed_evidence(self):
        self.prepare_local_reviews()
        manifest = VERIFIER.local_review(self.root, self.transport_identity)
        for ref in [manifest["patch"], manifest["review"], *manifest["validation"]]:
            path = self.root / ref["path"]
            original = path.read_bytes()
            path.write_bytes(original + b"tampered")
            with self.assertRaisesRegex(ValueError, "hash mismatch"):
                VERIFIER.transport_contract(self.root)
            path.unlink()
            with self.assertRaises(OSError):
                VERIFIER.transport_contract(self.root)
            path.write_bytes(original)

    def test_local_review_rejects_rehashed_wrong_patch_against_committed_source(self):
        self.prepare_local_reviews()
        manifest = VERIFIER.local_review(self.root, self.transport_identity)
        path = self.root / manifest["patch"]["path"]
        path.write_bytes(path.read_bytes().replace(b"reviewedHost", b"unreviewedHost"))
        manifest["patch"]["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
        self.rewrite_local_review(manifest)
        VERIFIER.transport_contract(self.root)
        with self.assertRaisesRegex(ValueError, "exact reviewed patch"):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")

    def test_local_review_rejects_wrong_baseline_tree_and_nonancestor(self):
        self.prepare_local_reviews()
        manifest = VERIFIER.local_review(self.root, self.transport_identity)
        original_tree = manifest["baseTree"]
        manifest["baseTree"] = "0" * 40
        self.rewrite_local_review(manifest)
        with self.assertRaisesRegex(ValueError, "baseline tree"):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")
        manifest["baseTree"] = original_tree
        unrelated = self.transport_git("commit-tree", original_tree, "-m", "unrelated root").strip()
        manifest["baseRevision"] = unrelated
        self.transport_identity["baseRevision"] = unrelated
        self.rewrite_local_review(manifest)
        with self.assertRaises(subprocess.CalledProcessError):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")

    def test_local_review_rejects_unbound_independent_review(self):
        self.prepare_local_reviews()
        manifest = VERIFIER.local_review(self.root, self.transport_identity)
        path = self.root / manifest["review"]["path"]
        review = json.loads(path.read_text())
        review["patchSha256"] = "0" * 64
        path.write_text(json.dumps(review))
        manifest["review"]["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
        self.rewrite_local_manifest(manifest)
        with self.assertRaisesRegex(ValueError, "exact source and patch"):
            VERIFIER.transport_contract(self.root)

    def test_local_review_keeps_dirty_staged_and_extra_source_rejection(self):
        self.prepare_local_reviews()
        path = self.transport_checkout / "Transport.swift"
        original = path.read_bytes()
        path.write_bytes(original + b"unreviewed\n")
        with self.assertRaises(ValueError):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")
        self.transport_git("add", "Transport.swift")
        path.write_bytes(original)
        with self.assertRaises(ValueError):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")
        self.transport_git("reset", "--quiet", "HEAD", "Transport.swift")
        (self.transport_checkout / "extra.ignored").write_text("extra")
        with self.assertRaises(ValueError):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")

    def test_local_review_cannot_hide_resolver_or_sdk_transport_substitution(self):
        self.prepare_local_reviews()
        resolver = self.root / VERIFIER.RESOLVED_PATHS[0]
        data = json.loads(resolver.read_text())
        data["pins"][1]["state"]["revision"] = "0" * 40
        resolver.write_text(json.dumps(data))
        with self.assertRaises(ValueError):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")
        self.prepare_pins()
        (self.checkout / "Package.swift").write_text("substituted")
        with self.assertRaises(ValueError):
            VERIFIER.verify_dependency_graph(self.root, self.root / "SourcePackages")

    def test_local_review_rejects_ambiguous_schema_and_duplicate_artifact_roles(self):
        self.prepare_local_reviews()
        path = self.root / "config/starscream-source.json"
        identity = copy.deepcopy(self.transport_identity)
        identity["reviewUrl"] = "https://github.com/soramitsu/fearless-starscream/pull/5"
        path.write_text(json.dumps(identity))
        with self.assertRaises(ValueError):
            VERIFIER.transport_contract(self.root)
        self.prepare_pins()
        manifest = VERIFIER.local_review(self.root, self.transport_identity)
        manifest["validation"] = [manifest["review"]]
        self.rewrite_local_manifest(manifest)
        with self.assertRaisesRegex(ValueError, "Duplicate local review"):
            VERIFIER.transport_contract(self.root)


if __name__ == "__main__":
    unittest.main(verbosity=2)
