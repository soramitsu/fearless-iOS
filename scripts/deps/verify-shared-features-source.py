#!/usr/bin/env python3
"""Read-only verification of the shared SDK and guarded transport used by the build."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

DELTA_IDS = {
    "web3-mirror-normalization", "ssfmodels-explicit-dependencies",
    "ssfpolkaswap-explicit-dependencies", "sorakeystore-runtime-namespace",
    "ethereum-private-key-data-array", "addressfactory-compatibility-cleanup",
    "scrypt-simulator-arch-guard", "native-crypto-sidecar-pruning",
    "ssfpools-public-initializers", "native-crypto-contract-reapply",
    "strict-required-patch-accounting",
}
RESOLVED_PATHS = [
    "fearless.xcworkspace/xcshareddata/swiftpm/Package.resolved",
    "fearless.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved",
]


def load_json(path):
    def unique_fields(pairs):
        value = {}
        for key, item in pairs:
            if key in value:
                raise ValueError(f"Duplicate JSON field: {key}")
            value[key] = item
        return value
    return json.loads(path.read_text(), object_pairs_hook=unique_fields)


def git(checkout, *arguments):
    return subprocess.check_output(
        ["git", "--no-replace-objects", "-C", str(checkout), *arguments],
        stderr=subprocess.PIPE,
        env={**os.environ, "GIT_OPTIONAL_LOCKS": "0"},
    )


def checked_artifact(root, reference):
    if not isinstance(reference, dict) or set(reference) != {"path", "sha256"}:
        raise ValueError("Invalid local review artifact reference")
    name, digest = reference["path"], reference["sha256"]
    if not isinstance(name, str) or not isinstance(digest, str) or not re.fullmatch(r"[a-f0-9]{64}", digest):
        raise ValueError("Invalid local review artifact identity")
    relative = Path(name)
    if (relative.is_absolute() or relative.as_posix() != name or ".." in relative.parts
            or "\\" in name or relative.parts[:2] != ("docs", "dependency-reviews")):
        raise ValueError("Local review artifact is outside the review directory")
    path = root
    for part in relative.parts:
        path = path / part
        if path.is_symlink():
            raise ValueError("Local review artifacts cannot contain symlinks")
    if not stat.S_ISREG(path.lstat().st_mode):
        raise ValueError("Local review artifact is not a regular file")
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError("Local review artifact hash mismatch: " + name)
    return path


def review_url_pattern(repository):
    return re.escape(repository.removesuffix(".git")) + r"/pull/[1-9][0-9]*"


def local_review(root, identity):
    manifest = load_json(checked_artifact(root, identity["localReview"]))
    fields = {"schema", "kind", "publication", "repository", "revision", "tree", "baseRevision",
              "baseTree", "baseReviewUrl", "patch", "review", "validation"}
    if not isinstance(manifest, dict) or set(manifest) != fields:
        raise ValueError("Unexpected local review manifest fields")
    if type(manifest["schema"]) is not int or manifest["schema"] != 1:
        raise ValueError("Unsupported local review manifest")
    if manifest["kind"] != "local-source-review" or manifest["publication"] != "unpublished":
        raise ValueError("Local dependency source must be explicitly unpublished")
    for name in ["repository", "revision", "tree", "baseRevision"]:
        if manifest[name] != identity[name]:
            raise ValueError("Local review source identity mismatch: " + name)
    if (not isinstance(manifest["baseTree"], str) or not re.fullmatch(r"[a-f0-9]{40}", manifest["baseTree"])
            or manifest["baseRevision"] == manifest["revision"]):
        raise ValueError("Invalid local review baseline")
    if (not isinstance(manifest["baseReviewUrl"], str)
            or not re.fullmatch(review_url_pattern(identity["repository"]), manifest["baseReviewUrl"])):
        raise ValueError("Invalid baseline review URL")
    patch = checked_artifact(root, manifest["patch"]).read_bytes()
    if not patch:
        raise ValueError("Local review patch is empty")
    review = load_json(checked_artifact(root, manifest["review"]))
    expected = {"schema": 1, "status": "reviewed-local-source", "repository": identity["repository"],
                "revision": identity["revision"], "tree": identity["tree"],
                "baseRevision": identity["baseRevision"], "baseTree": manifest["baseTree"],
                "patchSha256": manifest["patch"]["sha256"]}
    if not isinstance(review, dict) or review != expected or type(review.get("schema")) is not int:
        raise ValueError("Independent local review does not bind the exact source and patch")
    evidence = manifest["validation"]
    if not isinstance(evidence, list) or not evidence:
        raise ValueError("Local validation evidence is required")
    references = [identity["localReview"], manifest["patch"], manifest["review"], *evidence]
    for reference in evidence:
        checked_artifact(root, reference)
    if len({reference["path"] for reference in references}) != len(references):
        raise ValueError("Duplicate local review artifact path")
    return manifest


def source_contract(root, path, repository, has_deltas):
    value = load_json(root / path)
    if not isinstance(value, dict) or type(value.get("schema")) is not int or value["schema"] not in [1, 2]:
        raise ValueError("Unsupported dependency source contract")
    fields = {"schema", "repository", "revision", "tree", "baseRevision"}
    fields.add("reviewUrl" if value["schema"] == 1 else "localReview")
    if has_deltas:
        fields.add("carriedDeltas")
    if set(value) != fields:
        raise ValueError("Unexpected dependency source contract fields")
    for name in ["revision", "tree", "baseRevision"]:
        if not isinstance(value[name], str) or not re.fullmatch(r"[a-f0-9]{40}", value[name]):
            raise ValueError("Invalid source identity: " + name)
    if value["repository"] != repository:
        raise ValueError("Unexpected dependency source repository")
    if value["schema"] == 1:
        if not isinstance(value["reviewUrl"], str) or not re.fullmatch(review_url_pattern(repository), value["reviewUrl"]):
            raise ValueError("Invalid dependency review URL")
    else:
        local_review(root, value)
    if has_deltas:
        deltas = value["carriedDeltas"]
        if not isinstance(deltas, list) or len(deltas) != 11 or set(deltas) != DELTA_IDS:
            raise ValueError("Expected all eleven unique carried deltas")
    return value


def contract(root):
    return source_contract(root, "config/shared-features-source.json",
                           "https://github.com/soramitsu/shared-features-spm.git", True)


def transport_contract(root):
    return source_contract(root, "config/starscream-source.json",
                           "https://github.com/soramitsu/fearless-starscream", False)


def reviewed_patch(checkout, base, revision):
    return git(checkout, "-c", "core.quotePath=true", "diff", "--no-ext-diff", "--no-textconv",
               "--no-renames", "--binary", "--full-index", "--no-color", "--no-relative",
               "--diff-algorithm=myers", "--no-indent-heuristic", "--src-prefix=a/", "--dst-prefix=b/",
               "--ignore-submodules=none", "-U3", base, revision, "--")


def verify_local_review_checkout(root, checkout, identity):
    if identity["schema"] == 1:
        return
    manifest = local_review(root, identity)
    base = identity["baseRevision"]
    if git(checkout, "cat-file", "-t", base).strip() != b"commit":
        raise ValueError("Local review baseline is not a commit")
    if git(checkout, "rev-parse", base + "^{tree}").decode().strip() != manifest["baseTree"]:
        raise ValueError("Local review baseline tree mismatch")
    git(checkout, "merge-base", "--is-ancestor", base, identity["revision"])
    if reviewed_patch(checkout, base, identity["revision"]) != checked_artifact(root, manifest["patch"]).read_bytes():
        raise ValueError("Dependency commit differs from the exact reviewed patch")


def verify_resolved_pins(root, identity, package_identity):
    for name in RESOLVED_PATHS:
        pins = load_json(root / name)["pins"]
        matches = [pin for pin in pins if pin["identity"] == package_identity]
        if len(matches) != 1:
            raise ValueError(f"Expected one {package_identity} pin in {name}")
        pin = matches[0]
        if pin.get("kind") != "remoteSourceControl" or pin["location"] != identity["repository"] or pin["state"] != {"revision": identity["revision"]}:
            raise ValueError(f"Mismatched {package_identity} pin in {name}")


def verify_pins(root, identity):
    verify_resolved_pins(root, identity, "shared-features-spm")
    package = (root / "Packages/FearlessUtilsCompat/Package.swift").read_text()
    references = re.findall(r'\.package\(url:\s*"https://github.com/soramitsu/shared-features-spm.git",\s*revision:\s*"([a-f0-9]+)"\)', package)
    if references != [identity["revision"]]:
        raise ValueError("FearlessUtilsCompat source pin mismatch")
    project = (root / "fearless.xcodeproj/project.pbxproj").read_text()
    references = re.findall(r'repositoryURL = "https://github.com/soramitsu/shared-features-spm.git";\s*requirement = \{\s*kind = revision;\s*revision = ([a-f0-9]+);\s*\};', project)
    if references != [identity["revision"]]:
        raise ValueError("Xcode project source pin mismatch")


def verify_checkout(checkout, identity):
    checkout = checkout.resolve(strict=True)
    if Path(os.fsdecode(git(checkout, "rev-parse", "--show-toplevel")).strip()).resolve() != checkout:
        raise ValueError("Dependency path is not its own Git checkout")
    for expression, expected in [("HEAD", identity["revision"]), ("HEAD^{tree}", identity["tree"])]:
        if git(checkout, "rev-parse", expression).decode().strip() != expected:
            raise ValueError(f"Dependency {expression} does not match the pinned source")
    if git(checkout, "diff", "--no-ext-diff", "--cached", "--name-only", "HEAD"):
        raise ValueError("Dependency index contains staged changes")
    entries = git(checkout, "ls-tree", "-rz", "--full-tree", "HEAD").split(b"\0")
    expected_paths = set()
    # Hash every tracked byte. Git status alone can miss assume-unchanged files,
    # changed stat caches and ignored Swift sources that SwiftPM still compiles.
    for entry in entries:
        if not entry:
            continue
        metadata, raw_path = entry.split(b"\t", 1)
        mode, kind, expected_hash = metadata.split()
        name = os.fsdecode(raw_path)
        if kind != b"blob" or mode not in [b"100644", b"100755", b"120000"]:
            raise ValueError(f"Unsupported dependency entry: {name}")
        expected_paths.add(name)
        path = checkout / name
        information = path.lstat()
        if mode == b"120000":
            if not stat.S_ISLNK(information.st_mode) or not path.resolve().is_relative_to(checkout):
                raise ValueError(f"Invalid dependency symlink: {name}")
            data = os.fsencode(os.readlink(path))
        else:
            if not stat.S_ISREG(information.st_mode):
                raise ValueError(f"Dependency file type mismatch: {name}")
            if bool(information.st_mode & stat.S_IXUSR) != (mode == b"100755"):
                raise ValueError(f"Dependency executable mode mismatch: {name}")
            data = path.read_bytes()
        actual_hash = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
        if actual_hash != expected_hash.decode():
            raise ValueError(f"Dependency contents differ from pinned source: {name}")
    actual_paths = set()
    for directory, directories, files in os.walk(checkout, followlinks=False):
        if Path(directory) == checkout:
            directories[:] = [name for name in directories if name != ".git"]
            files = [name for name in files if name != ".git"]
        for name in [*files, *[name for name in directories if (Path(directory) / name).is_symlink()]]:
            actual_paths.add(str((Path(directory) / name).relative_to(checkout)))
    if actual_paths != expected_paths:
        raise ValueError("Dependency contains missing or additional files: " + ", ".join(sorted(actual_paths ^ expected_paths)[:5]))
    return len(expected_paths)


def verify_dependency_graph(root, source_packages=None):
    identity = contract(root)
    transport = transport_contract(root)
    verify_pins(root, identity)
    verify_resolved_pins(root, transport, "fearless-starscream")
    counts = {}
    if source_packages is not None:
        shared_checkout = source_packages / "checkouts/shared-features-spm"
        counts["shared-features-spm"] = verify_checkout(shared_checkout, identity)
        counts["fearless-starscream"] = verify_checkout(source_packages / "checkouts/fearless-starscream", transport)
        verify_local_review_checkout(root, shared_checkout, identity)
        verify_local_review_checkout(root, source_packages / "checkouts/fearless-starscream", transport)
        package = (shared_checkout / "Package.swift").read_text()
        references = re.findall(r'\.package\(url:\s*"https://github.com/soramitsu/fearless-starscream",\s*\.revision\("([a-f0-9]+)"\)\)', package)
        if references != [transport["revision"]]:
            raise ValueError("Shared SDK guarded transport source pin mismatch")
    return {"sharedFeatures": identity, "transport": transport, "verifiedFileCounts": counts}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", type=Path, default=Path.cwd())
    parser.add_argument("--pins-only", action="store_true")
    args = parser.parse_args()
    try:
        directory = None if args.pins_only else Path(os.environ.get("SOURCE_PACKAGES_DIR", args.root / "SourcePackages"))
        result = verify_dependency_graph(args.root, directory)
        identity = result["sharedFeatures"]
        transport = result["transport"]
        if args.pins_only:
            print(f"[shared-features-source] Pins match SDK {identity['revision']} and transport {transport['revision']}")
        else:
            print(f"[shared-features-source] Verified SDK {identity['revision']} and transport {transport['revision']} ({sum(result['verifiedFileCounts'].values())} exact source files)")
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
        print(f"[shared-features-source] Rejected: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
