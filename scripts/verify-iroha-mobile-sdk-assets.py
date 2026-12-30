"""Verify an Apple Iroha SDK distribution without extracting or loading the libraries."""
import hashlib
import json
import plistlib
import re
import stat
import sys
import zipfile
from pathlib import Path, PurePosixPath

SLICES = {
    "ios-arm64": ("ios", None, ["arm64"]),
    "ios-arm64_x86_64-simulator": ("ios", "simulator", ["arm64", "x86_64"]),
    "macos-arm64": ("macos", None, ["arm64"]),
}
LIB = "libNoritoBridge.a"
HEADERS = ("NoritoBridge.h", "connect_norito_bridge.h", "module.modulemap")
CONFIG = Path(__file__).resolve().parent.parent / "config/iroha-production-send-readiness.json"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique_object(entries):
    result = {}
    for key, value in entries:
        require(key not in result, f"duplicate JSON field {key}")
        result[key] = value
    return result


def load(path):
    require(path.stat().st_size <= 4 * 1024**2, f"oversize metadata {path.name}")
    return json.loads(path.read_bytes(), object_pairs_hook=unique_object)


def sha(stream):
    digest = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(chunk)
    return digest.hexdigest()


def checksum_table(path):
    require(path.stat().st_size <= 4 * 1024**2, "oversize checksum list")
    result = {}
    for line in path.read_text().splitlines():
        if not line.strip():
            continue
        m = re.fullmatch(r"([a-f0-9]{64}) [ *](.+)", line)
        require(m, "invalid SHA-256 list")
        name = PurePosixPath(m[2]).name
        require(name not in result, f"duplicate checksum for {name}")
        result[name] = m[1]
    return result


def check_archive(archive, hashes):
    with zipfile.ZipFile(archive) as bundle:
        entries = bundle.infolist()
        require(0 < len(entries) <= 1024, "invalid XCFramework entry count")
        require(sum(i.file_size for i in entries) <= 2 * 1024**3, "expanded XCFramework too large")
        names = set()
        for entry in entries:
            name = entry.filename
            parts = name.removesuffix("/").split("/")
            require(name == entry.orig_filename and "\\" not in name and
                    parts[0] == "NoritoBridge.xcframework" and
                    not any(part in ("", ".", "..") for part in parts), "invalid XCFramework path")
            key = name.rstrip("/").casefold()
            require(key not in names, f"duplicate ZIP member {name}")
            names.add(key)
            kind = stat.S_IFMT(entry.external_attr >> 16)
            require(kind in (0, stat.S_IFDIR if entry.is_dir() else stat.S_IFREG)
                    and not (entry.flag_bits & 1), f"invalid ZIP member {name}")
            require(entry.file_size <= 1024**3, f"oversize ZIP member {name}")
        prefix = "NoritoBridge.xcframework/"
        info = bundle.getinfo(prefix + "Info.plist")
        require(info.file_size <= 1024**2, "oversize XCFramework Info.plist")
        rows = plistlib.loads(bundle.read(info))["AvailableLibraries"]
        require(isinstance(rows, list) and len(rows) == len(SLICES), "unexpected slice count")
        libraries = {row["LibraryIdentifier"]: row for row in rows}
        require(libraries.keys() == hashes.keys() == SLICES.keys(), "XCFramework slice set mismatch")
        checked = {}
        for name, (platform, variant, architectures) in SLICES.items():
            row = libraries[name]
            require(row.get("LibraryPath") == LIB and row.get("BinaryPath", LIB) == LIB
                    and row.get("HeadersPath") == "Headers" and row.get("SupportedPlatform") == platform
                    and row.get("SupportedPlatformVariant") == variant
                    and sorted(row.get("SupportedArchitectures", [])) == architectures,
                    f"invalid platform or architecture for {name}")
            directory = prefix + name + "/"
            for header in HEADERS:
                member = bundle.getinfo(directory + "Headers/" + header)
                require(0 < member.file_size <= 16 * 1024**2, f"invalid {name}/{header}")
                bundle.read(member)  # Force the ZIP CRC check.
            binary = bundle.getinfo(directory + LIB)
            require(binary.file_size > 0, f"empty {name} binary")
            with bundle.open(binary) as stream:
                checked[name] = sha(stream)
            require(checked[name] == hashes[name], f"wrong library SHA-256 for {name}")
        return checked


def review(directory, version, config):
    require(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]*", version), "invalid release version")
    archive = directory / f"NoritoBridge-{version}.xcframework.zip"
    bridge = directory / f"NoritoBridge-{version}.artifacts.json"
    for mode in ("apple", "all"):
        metadata = directory / f"mobile-sdk-{mode}-{version}.artifacts.json"
        checksums = directory / f"SHA256SUMS-{mode}-{version}.txt"
        if metadata.is_file() and checksums.is_file():
            break
    else:
        raise ValueError("missing matching SDK manifest and checksums")
    for target in (checksums, metadata, archive, bridge):
        require(target.is_file() and not target.is_symlink(), f"missing or indirect {target.name}")
    require(archive.stat().st_size <= 1024**3, "oversize XCFramework archive")
    expected = checksum_table(checksums)
    actual = {}
    for target in (metadata, bridge, archive):
        with target.open("rb") as stream:
            actual[target.name] = sha(stream)
        require(actual[target.name] == expected.get(target.name), f"checksum mismatch for {target.name}")
    manifest = load(metadata)
    require(manifest["version"] == version and manifest["mode"] == mode,
            "SDK manifest version or mode mismatch")
    for target, kind in ((archive, "apple-xcframework"), (bridge, "apple-manifest")):
        entries = [item for item in manifest["artifacts"]
                   if item["name"] == target.name or item["kind"] == kind]
        require(len(entries) == 1, f"expected one {kind} entry")
        row = entries[0]
        require(row["name"] == target.name and row["kind"] == kind
                and PurePosixPath(row["path"]).name == target.name
                and row["sha256"] == actual[target.name]
                and type(row["bytes"]) is int and row["bytes"] == target.stat().st_size,
                f"artifact manifest mismatch for {target.name}")
    data = load(bridge)
    require(isinstance(data["version"], str) and data["version"].strip(), "missing bridge version")
    checked = check_archive(archive, data["hashes"])
    mismatches = []
    if version == config["upstream"]["tag"]:
        reviewed = config["artifact"]
        if (reviewed["name"], reviewed["bytes"], reviewed["sha256"]) != (
                archive.name, archive.stat().st_size, actual[archive.name]):
            mismatches.append("reviewed archive")
        for name, digest in checked.items():
            if reviewed["publishedSliceSha256"][name] != digest:
                mismatches.append(f"reviewed {name}")
            if config["integrationAssessment"]["taggedSwiftLoaderExpectedSliceSha256"][name] != digest:
                mismatches.append(f"Swift loader {name}")
    return {"version": version, "archiveSHA256": actual[archive.name],
            "libraries": checked, "matchesReviewedTag": version == config["upstream"]["tag"],
            "identityMismatches": mismatches}


def is_recorded_replacement(result, size, config):
    """Whether this is exactly the replaced archive on record, while the app may not link any of it."""
    record = config["artifact"].get("unapprovedReplacement")
    return bool(record and result["matchesReviewedTag"]
                and config["releaseEnabled"] is False
                and config["integrationAssessment"]["sdkLinkageApproved"] is False
                and (record["sha256"], record["bytes"]) == (result["archiveSHA256"], size)
                and record["publishedSliceSha256"] == result["libraries"])


def main():
    try:
        require(sys.argv[3:] in ([], ["--unlinked"]), "unexpected option")
        result = review(Path(sys.argv[1]), sys.argv[2], load(CONFIG))
        print(json.dumps(result, sort_keys=True))
        size = (Path(sys.argv[1]) / f"NoritoBridge-{sys.argv[2]}.xcframework.zip").stat().st_size
        if sys.argv[3:] and result["identityMismatches"] and is_recorded_replacement(result, size, load(CONFIG)):
            print("[iroha-sdk-assets] NOT APPROVED: the release still serves the recorded replacement archive. "
                  "The app does not link it, and it must not be linked.")
            return
        require(not result["identityMismatches"], "reviewed release identity mismatch: " +
                ", ".join(result["identityMismatches"]))
        print("[iroha-sdk-assets] Package integrity verified. SDK linkage requires independent review.")
    except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError, zipfile.BadZipFile,
            plistlib.InvalidFileException) as error:
        sys.exit(f"[iroha-sdk-assets] ERROR: {error}")


if __name__ == "__main__":
    main()
