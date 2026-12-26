#!/usr/bin/env bash
set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly REHEARSAL="$SCRIPT_DIR/ci/run-coredata-simulator-rehearsal.sh"
readonly TEMPORARY_DIR="$(mktemp -d "${TMPDIR:-/private/tmp}/fearless-simulator-rehearsal-tests.XXXXXX")"
readonly SIMULATOR_UDID="11111111-2222-3333-4444-555555555555"
readonly BUNDLE_ID="jp.co.soramitsu.fearlesswallet"

CASE_NUMBER=0
CASE_DIR=""
APP_DIR=""
FIXTURE_DIR=""
ARTIFACTS_DIR=""
CRASH_DIR=""
COMMAND_LOG=""
INSTALL_STATE=""
PID_FILE=""
CASE_ENV=()
CASE_ARGS=()

cleanup() {
  # An EXIT trap's own success can hide a crash, so only reaching the end passes.
  local status=$?
  local pid

  if [[ -f "$TEMPORARY_DIR/all-pids" ]]; then
    while IFS= read -r pid; do
      if [[ "$pid" =~ ^[1-9][0-9]*$ ]]; then
        kill "$pid" >/dev/null 2>&1 || true
      fi
    done <"$TEMPORARY_DIR/all-pids"
  fi
  chmod -R u+w "$TEMPORARY_DIR" >/dev/null 2>&1 || true
  rm -r "$TEMPORARY_DIR"
  if [[ "$COMPLETED" != "1" && "$status" == "0" ]]; then
    status=1
  fi
  exit "$status"
}

COMPLETED=0
trap cleanup EXIT

fail() {
  printf '%s\n' "[coredata-simulator-rehearsal-test][error] $*" >&2
  exit 1
}

assert_contains() {
  local expected="$1"
  local path="$2"
  grep -Fq -- "$expected" "$path" ||
    fail "expected '$expected' in $(basename "$path")"
}

assert_command_count() {
  local expected="$1"
  local count="$2"
  local actual

  actual="$(grep -Fxc -- "$expected" "$COMMAND_LOG" || true)"
  [[ "$actual" == "$count" ]] ||
    fail "expected command '$expected' $count time(s), found $actual"
}

canonical_directory() {
  local directory="$1"
  (cd "$directory" && pwd -P)
}

create_sqlite_fixture() {
  local directory="$1"

  python3 - "$directory" <<'PY'
import os
import sqlite3
import sys

directory = sys.argv[1]
definitions = {
    "CacheDataModel.sqlite": (
        "CREATE TABLE ZCACHE (Z_PK INTEGER PRIMARY KEY, ZVALUE TEXT)",
        "INSERT INTO ZCACHE (ZVALUE) VALUES ('opaque')",
    ),
    "SubstrateDataModel.sqlite": (
        """
        CREATE TABLE Z_PRIMARYKEY (
          Z_ENT INTEGER PRIMARY KEY,
          Z_NAME TEXT
        )
        """,
        """
        CREATE TABLE ZCDCHAIN (
          Z_PK INTEGER PRIMARY KEY,
          ZCHAINID TEXT,
          ZSELECTEDNODE INTEGER
        )
        """,
        """
        CREATE TABLE ZCDCHAINNODE (
          Z_PK INTEGER PRIMARY KEY,
          ZCHAIN INTEGER,
          Z2CUSTOMNODES INTEGER,
          ZNAME TEXT,
          ZURL TEXT,
          ZAPIKEYNAME TEXT,
          ZAPIQUERYNAME TEXT
        )
        """,
        "CREATE TABLE ZCDRUNTIMEMETADATAITEM (Z_PK INTEGER PRIMARY KEY)",
        "INSERT INTO Z_PRIMARYKEY (Z_ENT, Z_NAME) VALUES (2, 'CDChain')",
        "INSERT INTO Z_PRIMARYKEY (Z_ENT, Z_NAME) VALUES (3, 'CDChainNode')",
        "INSERT INTO ZCDCHAIN (Z_PK, ZCHAINID, ZSELECTEDNODE) VALUES (1, 'chain-a', 102)",
        "INSERT INTO ZCDCHAIN (Z_PK, ZCHAINID, ZSELECTEDNODE) VALUES (2, 'chain-custom-only', 103)",
        """
        INSERT INTO ZCDCHAINNODE
          (Z_PK, ZCHAIN, Z2CUSTOMNODES, ZNAME, ZURL, ZAPIKEYNAME, ZAPIQUERYNAME)
        VALUES (101, 1, NULL, 'default-a', 'wss://default.example', NULL, NULL)
        """,
        """
        INSERT INTO ZCDCHAINNODE
          (Z_PK, ZCHAIN, Z2CUSTOMNODES, ZNAME, ZURL, ZAPIKEYNAME, ZAPIQUERYNAME)
        VALUES (102, NULL, 1, 'custom-selected-a', 'wss://custom-a.example', 'key', 'apiKey')
        """,
        """
        INSERT INTO ZCDCHAINNODE
          (Z_PK, ZCHAIN, Z2CUSTOMNODES, ZNAME, ZURL, ZAPIKEYNAME, ZAPIQUERYNAME)
        VALUES (103, NULL, 2, 'custom-only-selected', 'wss://custom-only.example', NULL, NULL)
        """,
        """
        INSERT INTO ZCDCHAINNODE
          (Z_PK, ZCHAIN, Z2CUSTOMNODES, ZNAME, ZURL, ZAPIKEYNAME, ZAPIQUERYNAME)
        VALUES (104, NULL, NULL, 'orphan', 'wss://orphan.example', NULL, NULL)
        """,
        "INSERT INTO ZCDRUNTIMEMETADATAITEM DEFAULT VALUES",
        "INSERT INTO ZCDRUNTIMEMETADATAITEM DEFAULT VALUES",
    ),
    "UserDataModel.sqlite": (
        """
        CREATE TABLE ZCDMETAACCOUNT (
          Z_PK INTEGER PRIMARY KEY,
          ZMETAID TEXT,
          ZSUBSTRATEACCOUNTID TEXT,
          ZSUBSTRATEPUBLICKEY BLOB,
          ZSUBSTRATECRYPTOTYPE INTEGER,
          ZETHEREUMADDRESS TEXT,
          ZETHEREUMPUBLICKEY BLOB,
          ZTONADDRESS BLOB,
          ZTONPUBLICKEY BLOB
        )
        """,
        """
        CREATE TABLE ZCDCHAINACCOUNT (
          Z_PK INTEGER PRIMARY KEY,
          ZACCOUNTID TEXT,
          ZCHAINID TEXT,
          ZPUBLICKEY BLOB,
          ZCRYPTOTYPE INTEGER,
          ZMETAACCOUNT INTEGER
        )
        """,
        """
        INSERT INTO ZCDMETAACCOUNT (
          ZMETAID, ZSUBSTRATEACCOUNTID, ZSUBSTRATEPUBLICKEY,
          ZSUBSTRATECRYPTOTYPE, ZETHEREUMADDRESS, ZETHEREUMPUBLICKEY,
          ZTONADDRESS, ZTONPUBLICKEY
        ) VALUES (
          'wallet-a', 'substrate-a', X'0102', 0, 'ethereum-a', X'0304',
          X'0506', X'0708'
        )
        """,
        """
        INSERT INTO ZCDMETAACCOUNT (
          ZMETAID, ZSUBSTRATEACCOUNTID, ZSUBSTRATEPUBLICKEY,
          ZSUBSTRATECRYPTOTYPE, ZETHEREUMADDRESS, ZETHEREUMPUBLICKEY,
          ZTONADDRESS, ZTONPUBLICKEY
        ) VALUES (
          'wallet-b', 'substrate-b', X'1112', 1, 'ethereum-b', X'1314',
          X'1516', X'1718'
        )
        """,
        """
        INSERT INTO ZCDCHAINACCOUNT (
          ZACCOUNTID, ZCHAINID, ZPUBLICKEY, ZCRYPTOTYPE, ZMETAACCOUNT
        ) VALUES ('account-a', 'chain-a', X'2122', 0, 1)
        """,
        """
        INSERT INTO ZCDCHAINACCOUNT (
          ZACCOUNTID, ZCHAINID, ZPUBLICKEY, ZCRYPTOTYPE, ZMETAACCOUNT
        ) VALUES ('account-b', 'chain-b', X'3132', 1, 2)
        """,
    ),
}

for filename, statements in definitions.items():
    connection = sqlite3.connect(os.path.join(directory, filename))
    try:
        for statement in statements:
            connection.execute(statement)
        connection.commit()
    finally:
        connection.close()

    open(os.path.join(directory, filename + "-shm"), "wb").close()
    open(os.path.join(directory, filename + "-wal"), "wb").close()
PY
}

prepare_case() {
  local label="$1"

  CASE_NUMBER=$((CASE_NUMBER + 1))
  CASE_DIR="$TEMPORARY_DIR/case-${CASE_NUMBER}-${label}"
  APP_DIR="$CASE_DIR/fearless.app"
  FIXTURE_DIR="$CASE_DIR/disposable-fixture"
  ARTIFACTS_DIR="$CASE_DIR/artifacts"
  CRASH_DIR="$CASE_DIR/DiagnosticReports"
  COMMAND_LOG="$CASE_DIR/commands"
  INSTALL_STATE="$CASE_DIR/installed"
  PID_FILE="$CASE_DIR/running-pid"

  mkdir -p "$APP_DIR" "$FIXTURE_DIR" "$CRASH_DIR"
  : >"$COMMAND_LOG"
  : >"$PID_FILE"
  create_sqlite_fixture "$FIXTURE_DIR"

  cat >"$APP_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key>
  <string>fearless</string>
  <key>CFBundleShortVersionString</key>
  <string>4.2.5</string>
  <key>CFBundleVersion</key>
  <string>2026.7.28</string>
  <key>FearlessBuildConfiguration</key>
  <string>Release</string>
  <key>FearlessSwiftOptimizationLevel</key>
  <string>-O</string>
  <key>FearlessEnableTestability</key>
  <string>NO</string>
  <key>FearlessGitCommit</key>
  <string>7a819cb01e92920e5444151392df54245acdd4c8</string>
</dict>
</plist>
PLIST
  cat >"$APP_DIR/fearless" <<'APP'
#!/usr/bin/env bash
exit 0
APP
  chmod +x "$APP_DIR/fearless"
  local executable_sha
  executable_sha="$(shasum -a 256 "$APP_DIR/fearless" | awk '{print $1}')"
  mkdir -p \
    "$APP_DIR/FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd" \
    "$APP_DIR/SubstrateDataModel.momd"
  local resource
  local -a resources=(
    "CompatibleUserDataModel_v13.mom"
    "LegacyEcosystemUserDataModel_v12.mom"
    "LegacyPublicSubstrateDataModel_v8.mom"
    "LegacyPublicSubstrateDataModel_v9.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/UserDataModel.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v2.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v3.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v4.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v5.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v6.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v7.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v8.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v9.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v10.mom"
    "FearlessNative_SSFAccountManagmentStorage.bundle/UserDataModel.momd/MultiassetUserDataModel_v11.mom"
    "SubstrateDataModel.momd/SubstrateDataModel.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v2.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v3.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v4.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v5.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v6.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v7.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v8.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v10.mom"
    "SubstrateDataModel.momd/SubstrateDataModel_v10.omo"
    "SubstrateDataModel.momd/VersionInfo.plist"
    "SingleToMultiasset.cdm"
    "MultiassetV2.cdm"
    "MultiassetV9.cdm"
    "UserDataModelV10toV11.cdm"
    "SubstrateV2Mapping.cdm"
    "SubstrateV2toV4.cdm"
    "SubstrateV3toV4.cdm"
  )
  for resource in "${resources[@]}"; do
    : >"$APP_DIR/$resource"
  done
  python3 - "$APP_DIR/SubstrateDataModel.momd/VersionInfo.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "wb") as destination:
    plistlib.dump(
        {
            "NSManagedObjectModel_CurrentVersionName": "SubstrateDataModel_v10",
            "NSManagedObjectModel_VersionChecksums": {
                "SubstrateDataModel_v10":
                    "Qyb9lyHRxl1FB0CHQeMaajp812iiqKqtSLJ0U/U120A="
            },
        },
        destination,
    )
PY

  CASE_ENV=()
  CASE_ARGS=(
    --simulator-udid "$SIMULATOR_UDID"
    --app "$APP_DIR"
    --bundle-id "$BUNDLE_ID"
    --expected-git-sha 7a819cb01e92920e5444151392df54245acdd4c8
    --expected-build 2026.7.28
    --expected-executable-sha256 "$executable_sha"
    --fixture-dir "$FIXTURE_DIR"
    --artifacts-dir "$ARTIFACTS_DIR"
    --crash-report-dir "$CRASH_DIR"
    --alive-seconds 1
    --confirm-disposable-fixture
  )
}

run_case() {
  local label="$1"

  env \
    FEARLESS_REHEARSAL_TEST_HARNESS=1 \
    FEARLESS_REHEARSAL_XCRUN_BIN="$TEMPORARY_DIR/bin/xcrun" \
    FEARLESS_REHEARSAL_CODESIGN_BIN="$TEMPORARY_DIR/bin/codesign" \
    FEARLESS_REHEARSAL_PROCESS_CHECK_BIN="$TEMPORARY_DIR/bin/process-check" \
    FAKE_SIMULATOR_UDID="$SIMULATOR_UDID" \
    FAKE_BUNDLE_ID="$BUNDLE_ID" \
    FAKE_CORE_SIM_ROOT="$CASE_DIR/Library/Developer" \
    FAKE_COMMAND_LOG="$COMMAND_LOG" \
    FAKE_INSTALL_STATE="$INSTALL_STATE" \
    FAKE_PID_FILE="$PID_FILE" \
    FAKE_ALL_PIDS="$TEMPORARY_DIR/all-pids" \
    FAKE_CRASH_DIR="$CRASH_DIR" \
    FAKE_FIXTURE_DIR="$FIXTURE_DIR" \
    ${CASE_ENV[@]+"${CASE_ENV[@]}"} \
    bash "$REHEARSAL" \
      "${CASE_ARGS[@]}" \
      >"$CASE_DIR/stdout" 2>"$CASE_DIR/stderr"
}

expect_failure() {
  local label="$1"
  local expected="$2"

  if run_case "$label"; then
    fail "$label unexpectedly passed"
  fi
  assert_contains "$expected" "$CASE_DIR/stderr"
  printf '%s\n' "[coredata-simulator-rehearsal-test] PASS (rejected): $label"
}

mkdir -p "$TEMPORARY_DIR/bin"
: >"$TEMPORARY_DIR/all-pids"

cat >"$TEMPORARY_DIR/bin/codesign" <<'CODESIGN'
#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" == "--verify" ]]; then
  [[ "${FAKE_CODESIGN_VERIFY_FAIL:-0}" != "1" ]]
  exit
fi

[[ "${1:-}" == "-dv" && "${2:-}" == "--verbose=4" ]] ||
  exit 64

identifier="$FAKE_BUNDLE_ID"
case "${FAKE_CODESIGN_IDENTIFIER_MODE:-valid}" in
  valid)
    ;;
  missing)
    identifier=""
    ;;
  spoofed)
    identifier="evil${FAKE_BUNDLE_ID}"
    ;;
  duplicate)
    printf '%s\n' "Identifier=$FAKE_BUNDLE_ID"
    ;;
  *)
    exit 64
    ;;
esac

printf '%s\n' "Executable=/private/tmp/fearless.app/fearless"
if [[ -n "$identifier" ]]; then
  printf '%s\n' "Identifier=$identifier"
fi
printf '%s\n' "Signature=adhoc"
CODESIGN

cat >"$TEMPORARY_DIR/bin/process-check" <<'CHECKER'
#!/usr/bin/env bash
set -euo pipefail

if [[ "${FAKE_PROCESS_CHECK_FAIL:-0}" == "1" ]]; then
  exit 1
fi
kill -0 "$1" 2>/dev/null
CHECKER

cat >"$TEMPORARY_DIR/bin/xcrun" <<'XCRUN'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >>"$FAKE_COMMAND_LOG"

if [[ "${1:-}" == "dyld_info" ]]; then
  [[ "$#" == "3" && "${2:-}" == "-objc" ]] || exit 64
  [[ "${FAKE_OBJC_INSPECTION_FAIL:-0}" != "1" ]] || exit 1
  classes=(
    CDAsset CDChain CDChainNode CDChainStorageItem CDChainXcmConfig
    CDContact CDContactItem CDExternalApi CDPhishingItem CDPolkaswapDex
    CDPolkaswapRemoteSettings CDPriceData CDPriceProvider
    CDRuntimeMetadataItem CDScamInfo CDStashItem CDTonConnectedApp CDTonDapp
    CDTransactionHistoryItem
    CDXcmAvailableAsset CDXcmAvailableDestination CDAccountInfo
    CDAssetVisibility CDChainAccount CDChainSettings CDCurrency
    CDCustomChainNode CDMetaAccount
  )
  for class_name in "${classes[@]}"; do
    if [[ "$class_name" == "${FAKE_MISSING_MANAGED_CLASS:-}" ]]; then
      continue
    elif [[ "$class_name" == "${FAKE_UNDEFINED_MANAGED_CLASS:-}" ]]; then
      printf '%s\n' "(undefined) external _OBJC_CLASS_\$_$class_name"
    elif [[ "$class_name" == "${FAKE_REFERENCE_ONLY_MANAGED_CLASS:-}" ]]; then
      printf '%s\n' "objc-class-ref: _OBJC_CLASS_\$_$class_name"
    elif [[ "$class_name" == "${FAKE_LOOKALIKE_MANAGED_CLASS:-}" ]]; then
      printf '        @interface %sSuffix : NSManagedObject\n' "$class_name"
    else
      printf '        @interface %s : NSManagedObject\n' "$class_name"
    fi
  done
  exit 0
fi

if [[ "${1:-}" == "vtool" ]]; then
  if [[ "${FAKE_APP_PLATFORM:-simulator}" == "device" ]]; then
    printf '%s\n' "platform IOS"
  else
    printf '%s\n' "platform IOSSIMULATOR"
  fi
  exit 0
fi

[[ "${1:-}" == "simctl" ]] || exit 64
shift

case "${1:-}" in
  list)
    state="${FAKE_SIMULATOR_STATE:-Booted}"
    available="${FAKE_SIMULATOR_AVAILABLE:-true}"
    name="${FAKE_SIMULATOR_NAME:-Wallet Rehearsal}"
    device_type="${FAKE_SIMULATOR_TYPE-com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro}"
    cat <<JSON
{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{
  "udid":"$FAKE_SIMULATOR_UDID",
  "isAvailable":$available,
  "name":"$name",
  "deviceTypeIdentifier":"$device_type",
  "state":"$state"
}]}}
JSON
    ;;
  get_app_container)
    if [[ ! -e "$FAKE_INSTALL_STATE" ]]; then
      printf '%s\n' "No such app" >&2
      exit 2
    fi
    container="$FAKE_CORE_SIM_ROOT/CoreSimulator/Devices/$FAKE_SIMULATOR_UDID/data/Containers/Data/Application/APP-DATA"
    mkdir -p "$container"
    if [[ "${4:-}" == "data" ]]; then
      printf '%s\n' "$container"
    else
      printf '%s\n' "$container/Installed.app"
    fi
    ;;
  install)
    if [[ "${FAKE_MUTATE_FIXTURE:-0}" == "1" ]]; then
      printf '%s\n' "mutation" >>"$FAKE_FIXTURE_DIR/UserDataModel.sqlite"
    fi
    : >"$FAKE_INSTALL_STATE"
    container="$FAKE_CORE_SIM_ROOT/CoreSimulator/Devices/$FAKE_SIMULATOR_UDID/data/Containers/Data/Application/APP-DATA"
    mkdir -p "$container"
    ;;
  terminate)
    if [[ -s "$FAKE_PID_FILE" ]]; then
      pid="$(cat "$FAKE_PID_FILE")"
      kill "$pid" >/dev/null 2>&1 || true
      : >"$FAKE_PID_FILE"
      exit 0
    fi
    printf '%s\n' "found nothing to terminate; app is not running" >&2
    exit 3
    ;;
  launch)
    sleep 300 &
    pid=$!
    printf '%s\n' "$pid" >"$FAKE_PID_FILE"
    printf '%s\n' "$pid" >>"$FAKE_ALL_PIDS"
    if [[ "${FAKE_CREATE_CRASH:-0}" == "1" ]]; then
      cat >"$FAKE_CRASH_DIR/fearless-test.ips" <<CRASH
{"bundleID":"$FAKE_BUNDLE_ID","device":"$FAKE_SIMULATOR_UDID","procName":"fearless"}
CRASH
    fi
    if [[ "${FAKE_CREATE_CRASH_WITHOUT_DEVICE:-0}" == "1" ]]; then
      cat >"$FAKE_CRASH_DIR/fearless-test-no-device.ips" <<CRASH
{"bundleID":"$FAKE_BUNDLE_ID","procName":"fearless"}
CRASH
    fi
    container="$FAKE_CORE_SIM_ROOT/CoreSimulator/Devices/$FAKE_SIMULATOR_UDID/data/Containers/Data/Application/APP-DATA"
    core_data="$container/Documents/CoreData"
    if [[ "${FAKE_MUTATE_USER_KEY:-0}" == "1" ]]; then
      python3 - "$core_data/UserDataModel.sqlite" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(sys.argv[1])
connection.execute("UPDATE ZCDMETAACCOUNT SET ZSUBSTRATEPUBLICKEY = X'FFFF' WHERE Z_PK = 1")
connection.commit()
connection.close()
PY
    fi
    if [[ "${FAKE_MUTATE_USER_RELATIONSHIP:-0}" == "1" ]]; then
      python3 - "$core_data/UserDataModel.sqlite" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(sys.argv[1])
connection.execute("UPDATE ZCDCHAINACCOUNT SET ZMETAACCOUNT = 2 WHERE Z_PK = 1")
connection.commit()
connection.close()
PY
    fi
    if [[ "${FAKE_DROP_ONE_SUBSTRATE_ROW:-0}" == "1" ]]; then
      python3 - "$core_data/SubstrateDataModel.sqlite" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(sys.argv[1])
connection.execute("DELETE FROM ZCDCHAINNODE WHERE Z_PK IN (101, 102)")
connection.execute("DELETE FROM ZCDCHAIN WHERE Z_PK = 1")
connection.commit()
connection.close()
PY
    fi
    if [[ "${FAKE_MUTATE_CUSTOM_NODE:-0}" == "1" ]]; then
      python3 - "$core_data/SubstrateDataModel.sqlite" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(sys.argv[1])
connection.execute("UPDATE ZCDCHAINNODE SET ZURL = 'wss://mutated.example' WHERE Z_PK = 102")
connection.commit()
connection.close()
PY
    fi
    if [[ "${FAKE_MUTATE_CUSTOM_MEMBERSHIP:-0}" == "1" ]]; then
      python3 - "$core_data/SubstrateDataModel.sqlite" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(sys.argv[1])
connection.execute("UPDATE ZCDCHAINNODE SET Z2CUSTOMNODES = 1 WHERE Z_PK = 104")
connection.execute("UPDATE ZCDCHAINNODE SET Z2CUSTOMNODES = NULL WHERE Z_PK = 102")
connection.commit()
connection.close()
PY
    fi
    if [[ "${FAKE_MUTATE_SELECTED_NODE:-0}" == "1" ]]; then
      python3 - "$core_data/SubstrateDataModel.sqlite" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(sys.argv[1])
connection.execute("UPDATE ZCDCHAIN SET ZSELECTEDNODE = 101 WHERE Z_PK = 1")
connection.commit()
connection.close()
PY
    fi
    printf '%s: %s\n' "$FAKE_BUNDLE_ID" "$pid"
    ;;
  spawn)
    printf '%s\n' "${FAKE_LOG_CONTENT:-FEARLESS_STARTUP_READY}"
    ;;
  *)
    exit 64
    ;;
esac
XCRUN

chmod +x \
  "$TEMPORARY_DIR/bin/codesign" \
  "$TEMPORARY_DIR/bin/xcrun" \
  "$TEMPORARY_DIR/bin/process-check"

# A dry-run validates all immutable inputs and copied SQLite stores without any
# install, launch, termination, or container mutation.
prepare_case "dry-run"
CASE_ARGS+=(--dry-run)
if ! run_case "dry-run"; then
  sed -n '1,120p' "$CASE_DIR/stderr" >&2
  fail "valid dry-run was rejected"
fi
assert_contains "DRY RUN PASSED" "$CASE_DIR/stdout"
assert_command_count "simctl install $SIMULATOR_UDID $APP_DIR" "0"
assert_command_count "simctl launch $SIMULATOR_UDID $BUNDLE_ID" "0"
cmp -s "$ARTIFACTS_DIR/source-before.sha256" "$ARTIFACTS_DIR/source-after-run.sha256" ||
  fail "dry-run source manifests differ"
printf '%s\n' "[coredata-simulator-rehearsal-test] PASS: immutable dry-run"

# The fully stubbed happy path exercises install, first launch, bounded liveness,
# sanitized logs/crash scans, terminate, copied SQLite inspection, and relaunch.
prepare_case "full-rehearsal"
if ! run_case "full-rehearsal"; then
  sed -n '1,160p' "$CASE_DIR/stderr" >&2
  fail "valid full rehearsal was rejected"
fi
assert_contains "PASSED: first launch and relaunch each reached a usable startup route" "$CASE_DIR/stdout"
canonical_app_dir="$(canonical_directory "$APP_DIR")"
assert_command_count "simctl install $SIMULATOR_UDID $canonical_app_dir" "1"
assert_command_count "simctl launch $SIMULATOR_UDID $BUNDLE_ID" "2"
[[ "$(grep -c '^simctl terminate ' "$COMMAND_LOG")" == "3" ]] ||
  fail "full rehearsal did not terminate before seeding and after both launches"
[[ "$(grep -c '^simctl uninstall ' "$COMMAND_LOG" || true)" == "0" ]] ||
  fail "rehearsal attempted an uninstall"
cmp -s "$ARTIFACTS_DIR/source-before.sha256" "$ARTIFACTS_DIR/source-after-run.sha256" ||
  fail "full-rehearsal source manifests differ"
printf '%s\n' "[coredata-simulator-rehearsal-test] PASS: full first-launch/relaunch contract"

# The one Core Data complaint the scan accepts. Real logs write it under the
# com.apple.coredata:error category, which the failure pattern matches by itself.
known_complaint='[com.apple.coredata:error] CoreData: fault: Declared Objective-C type "[String]" for attribute named purchaseProviders is not valid'

prepare_case "full-rehearsal-known-model-complaint"
CASE_ENV=("FAKE_LOG_CONTENT=FEARLESS_STARTUP_READY
$known_complaint
${known_complaint/fault: /}
${known_complaint/purchaseProviders/assets}
${known_complaint/purchaseProviders/availableAssets}
${known_complaint/purchaseProviders/availableSources}
${known_complaint/purchaseProviders/forceSmartIds}")
if ! run_case "full-rehearsal-known-model-complaint"; then
  sed -n '1,160p' "$CASE_DIR/stderr" >&2
  fail "the known model complaint was rejected"
fi
assert_contains "PASSED: first launch and relaunch each reached a usable startup route" "$CASE_DIR/stdout"
printf '%s\n' \
  "[coredata-simulator-rehearsal-test] PASS: full rehearsal beside the known model complaint"

prepare_case "missing-acknowledgement"
CASE_ARGS=(
  --simulator-udid "$SIMULATOR_UDID"
  --app "$APP_DIR"
  --bundle-id "$BUNDLE_ID"
  --expected-git-sha 7a819cb01e92920e5444151392df54245acdd4c8
  --expected-build 2026.7.28
  --expected-executable-sha256 "$(shasum -a 256 "$APP_DIR/fearless" | awk '{print $1}')"
  --fixture-dir "$FIXTURE_DIR"
  --artifacts-dir "$ARTIFACTS_DIR"
  --crash-report-dir "$CRASH_DIR"
  --dry-run
)
expect_failure "missing acknowledgement" "--confirm-disposable-fixture is required"

prepare_case "malformed-udid"
CASE_ARGS[1]="not-a-device"
CASE_ARGS+=(--dry-run)
expect_failure "malformed UDID" "must be a canonical UUID"

prepare_case "device-binary"
CASE_ENV=("FAKE_APP_PLATFORM=device")
CASE_ARGS+=(--dry-run)
expect_failure "device binary" "refusing device app"

prepare_case "invalid-signature"
CASE_ENV=("FAKE_CODESIGN_VERIFY_FAIL=1")
CASE_ARGS+=(--dry-run)
expect_failure "invalid signature" "failed strict code-signature verification"

prepare_case "missing-code-signing-identifier"
CASE_ENV=("FAKE_CODESIGN_IDENTIFIER_MODE=missing")
CASE_ARGS+=(--dry-run)
expect_failure "missing code-signing identifier" "does not exactly match the requested bundle"

prepare_case "spoofed-code-signing-identifier"
CASE_ENV=("FAKE_CODESIGN_IDENTIFIER_MODE=spoofed")
CASE_ARGS+=(--dry-run)
expect_failure "spoofed code-signing identifier" "does not exactly match the requested bundle"

prepare_case "duplicate-code-signing-identifiers"
CASE_ENV=("FAKE_CODESIGN_IDENTIFIER_MODE=duplicate")
CASE_ARGS+=(--dry-run)
expect_failure "duplicate code-signing identifiers" "does not exactly match the requested bundle"

prepare_case "debug-configuration"
plutil -replace FearlessBuildConfiguration -string Debug "$APP_DIR/Info.plist"
CASE_ARGS+=(--dry-run)
expect_failure "Debug configuration" "not built with the Release configuration"

prepare_case "unoptimized-swift"
plutil -replace FearlessSwiftOptimizationLevel -json '"-Onone"' "$APP_DIR/Info.plist"
CASE_ARGS+=(--dry-run)
expect_failure "unoptimized Swift" "not built with Swift -O optimization"

prepare_case "testability-enabled"
plutil -replace FearlessEnableTestability -string YES "$APP_DIR/Info.plist"
CASE_ARGS+=(--dry-run)
expect_failure "testability enabled" "built with testability enabled"

prepare_case "wrong-git-commit"
plutil -replace FearlessGitCommit \
  -string aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa "$APP_DIR/Info.plist"
CASE_ARGS+=(--dry-run)
expect_failure "wrong git commit" "git commit does not match"

prepare_case "wrong-marketing-version"
plutil -replace CFBundleShortVersionString -string 4.1.0 "$APP_DIR/Info.plist"
CASE_ARGS+=(--dry-run)
expect_failure "wrong marketing version" "marketing version is not"

prepare_case "wrong-build-number"
plutil -replace CFBundleVersion -string 1 "$APP_DIR/Info.plist"
CASE_ARGS+=(--dry-run)
expect_failure "wrong build number" "build number is not"

prepare_case "wrong-executable-digest"
printf '%s\n' "# post-build mutation" >>"$APP_DIR/fearless"
CASE_ARGS+=(--dry-run)
expect_failure "wrong executable digest" "executable SHA-256 does not match"

prepare_case "missing-managed-class"
CASE_ENV=("FAKE_MISSING_MANAGED_CLASS=CDChain")
CASE_ARGS+=(--dry-run)
expect_failure "missing managed-object runtime class" "missing a required managed-object runtime class"

prepare_case "undefined-managed-class"
CASE_ENV=("FAKE_UNDEFINED_MANAGED_CLASS=CDTonDapp")
CASE_ARGS+=(--dry-run)
expect_failure "undefined managed-object symbol" "missing a required managed-object runtime class"

prepare_case "reference-only-managed-class"
CASE_ENV=("FAKE_REFERENCE_ONLY_MANAGED_CLASS=CDTonConnectedApp")
CASE_ARGS+=(--dry-run)
expect_failure "reference-only managed-object class" "missing a required managed-object runtime class"

prepare_case "lookalike-managed-class"
CASE_ENV=("FAKE_LOOKALIKE_MANAGED_CLASS=CDTonDapp")
CASE_ARGS+=(--dry-run)
expect_failure "lookalike managed-object class" "missing a required managed-object runtime class"

prepare_case "objc-inspection-failure"
CASE_ENV=("FAKE_OBJC_INSPECTION_FAIL=1")
CASE_ARGS+=(--dry-run)
expect_failure "Objective-C metadata inspection failure" "unable to inspect Objective-C metadata"

prepare_case "missing-migration-resource"
rm "$APP_DIR/SubstrateV3toV4.cdm"
CASE_ARGS+=(--dry-run)
expect_failure "missing migration resource" "missing or symlinking a required Core Data migration resource"

prepare_case "missing-v10-optimized-model"
rm "$APP_DIR/SubstrateDataModel.momd/SubstrateDataModel_v10.omo"
CASE_ARGS+=(--dry-run)
expect_failure "missing v10 optimized model" "missing or symlinking a required Core Data migration resource"

prepare_case "missing-substrate-version-info"
rm "$APP_DIR/SubstrateDataModel.momd/VersionInfo.plist"
CASE_ARGS+=(--dry-run)
expect_failure "missing Substrate VersionInfo" "missing or symlinking a required Core Data migration resource"

prepare_case "stale-substrate-current-version"
plutil -replace NSManagedObjectModel_CurrentVersionName \
  -string SubstrateDataModel_v8 \
  "$APP_DIR/SubstrateDataModel.momd/VersionInfo.plist"
CASE_ARGS+=(--dry-run)
expect_failure "stale Substrate current version" "VersionInfo does not select v10"

prepare_case "wrong-substrate-version-info-v10-checksum"
plutil -replace NSManagedObjectModel_VersionChecksums.SubstrateDataModel_v10 \
  -string AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA= \
  "$APP_DIR/SubstrateDataModel.momd/VersionInfo.plist"
CASE_ARGS+=(--dry-run)
expect_failure "wrong Substrate VersionInfo v10 checksum" "VersionInfo v10 checksum changed"

prepare_case "shutdown-simulator"
CASE_ENV=("FAKE_SIMULATOR_STATE=Shutdown")
CASE_ARGS+=(--dry-run)
expect_failure "shutdown simulator" "must already be Booted"

prepare_case "unavailable-simulator"
CASE_ENV=("FAKE_SIMULATOR_AVAILABLE=false")
CASE_ARGS+=(--dry-run)
expect_failure "unavailable simulator" "Simulator is unavailable"

prepare_case "non-iphone-simulator"
CASE_ENV=("FAKE_SIMULATOR_NAME=iPhone Rehearsal" "FAKE_SIMULATOR_TYPE=com.apple.CoreSimulator.SimDeviceType.iPad-Pro")
CASE_ARGS+=(--dry-run)
expect_failure "non-iPhone simulator" "must be an iPhone"

prepare_case "missing-device-type"
CASE_ENV=("FAKE_SIMULATOR_NAME=iPhone" "FAKE_SIMULATOR_TYPE=")
CASE_ARGS+=(--dry-run)
expect_failure "missing simulator type" "must be an iPhone"

prepare_case "extra-fixture-file"
printf '%s\n' "unexpected" >"$FIXTURE_DIR/notes.txt"
CASE_ARGS+=(--dry-run)
expect_failure "extra fixture file" "exactly the nine expected"

prepare_case "symlink-fixture-component"
mv "$FIXTURE_DIR/UserDataModel.sqlite-wal" "$CASE_DIR/real-wal"
ln -s "$CASE_DIR/real-wal" "$FIXTURE_DIR/UserDataModel.sqlite-wal"
CASE_ARGS+=(--dry-run)
expect_failure "symlink fixture component" "regular non-symlink"

prepare_case "overlapping-artifacts"
ARTIFACTS_DIR="$FIXTURE_DIR/artifacts"
CASE_ARGS=(
  --simulator-udid "$SIMULATOR_UDID"
  --app "$APP_DIR"
  --bundle-id "$BUNDLE_ID"
  --expected-git-sha 7a819cb01e92920e5444151392df54245acdd4c8
  --expected-build 2026.7.28
  --expected-executable-sha256 "$(shasum -a 256 "$APP_DIR/fearless" | awk '{print $1}')"
  --fixture-dir "$FIXTURE_DIR"
  --artifacts-dir "$ARTIFACTS_DIR"
  --crash-report-dir "$CRASH_DIR"
  --confirm-disposable-fixture
  --dry-run
)
expect_failure "overlapping artifacts" "must not overlap"
[[ ! -e "$ARTIFACTS_DIR" ]] ||
  fail "overlap rejection wrote into the source fixture"

prepare_case "already-installed"
: >"$INSTALL_STATE"
expect_failure "already installed" "already has Simulator data"
assert_command_count "simctl install $SIMULATOR_UDID $APP_DIR" "0"

prepare_case "source-mutated"
CASE_ENV=("FAKE_MUTATE_FIXTURE=1")
expect_failure "source mutation" "source fixture changed before Simulator injection"

prepare_case "dead-process"
CASE_ENV=("FAKE_PROCESS_CHECK_FAIL=1")
expect_failure "dead process" "did not remain alive"

prepare_case "missing-startup-ready"
CASE_ENV=("FAKE_LOG_CONTENT=ordinary application log")
expect_failure "missing startup-ready marker" "startup readiness failed"

prepare_case "startup-failure-marker"
CASE_ENV=("FAKE_LOG_CONTENT=FEARLESS_STARTUP_FAILED")
expect_failure "startup-failure marker" "startup readiness failed"

prepare_case "duplicate-startup-ready"
CASE_ENV=("FAKE_LOG_CONTENT=FEARLESS_STARTUP_READY FEARLESS_STARTUP_READY")
expect_failure "duplicate startup-ready marker" "startup readiness failed"

prepare_case "fatal-coredata-log"
CASE_ENV=("FAKE_LOG_CONTENT=CoreData persistent store migration failed with an incompatible model")
expect_failure "fatal Core Data log" "fatal migration/Core Data marker"

prepare_case "model-complaint-other-attribute"
CASE_ENV=("FAKE_LOG_CONTENT=FEARLESS_STARTUP_READY
${known_complaint/purchaseProviders/walletSecret}")
expect_failure "model complaint for another attribute" "fatal migration/Core Data marker"

prepare_case "model-complaint-other-type"
CASE_ENV=("FAKE_LOG_CONTENT=FEARLESS_STARTUP_READY
${known_complaint/\[String\]/NSData}")
expect_failure "model complaint for another type" "fatal migration/Core Data marker"

prepare_case "model-complaint-hides-no-failure"
CASE_ENV=("FAKE_LOG_CONTENT=FEARLESS_STARTUP_READY
$known_complaint
CoreData persistent store migration failed with an incompatible model")
expect_failure "real failure beside the model complaint" "fatal migration/Core Data marker"

prepare_case "wallet-key-mutated"
CASE_ENV=("FAKE_MUTATE_USER_KEY=1")
expect_failure "wallet key mutation" "changed protected wallet identities, keys, or relationships"

prepare_case "wallet-relationship-mutated"
CASE_ENV=("FAKE_MUTATE_USER_RELATIONSHIP=1")
expect_failure "wallet relationship mutation" "changed protected wallet identities, keys, or relationships"

prepare_case "substrate-nonzero-row-loss"
CASE_ENV=("FAKE_DROP_ONE_SUBSTRATE_ROW=1")
expect_failure "nonzero Substrate row loss" "changed the protected ZCDCHAIN row count"

prepare_case "custom-node-payload-mutated"
CASE_ENV=("FAKE_MUTATE_CUSTOM_NODE=1")
expect_failure \
  "custom node payload mutation" \
  "changed protected default/custom/selected/orphan node topology"

prepare_case "custom-node-membership-mutated"
CASE_ENV=("FAKE_MUTATE_CUSTOM_MEMBERSHIP=1")
expect_failure \
  "custom node membership mutation" \
  "changed protected default/custom/selected/orphan node topology"

prepare_case "selected-node-mutated"
CASE_ENV=("FAKE_MUTATE_SELECTED_NODE=1")
expect_failure \
  "selected node mutation" \
  "changed protected default/custom/selected/orphan node topology"

prepare_case "vacuous-custom-topology"
python3 - "$FIXTURE_DIR/SubstrateDataModel.sqlite" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(sys.argv[1])
connection.execute("UPDATE ZCDCHAINNODE SET Z2CUSTOMNODES = NULL")
connection.execute("UPDATE ZCDCHAIN SET ZSELECTEDNODE = NULL")
connection.commit()
connection.close()
PY
CASE_ARGS+=(--dry-run)
expect_failure "vacuous custom topology" "has no custom-node relationships"

prepare_case "matching-crash-report"
CASE_ENV=("FAKE_CREATE_CRASH=1")
expect_failure "matching crash report" "new crash report matched"

prepare_case "matching-crash-without-device-id"
CASE_ENV=("FAKE_CREATE_CRASH_WITHOUT_DEVICE=1")
expect_failure "matching crash report without device ID" "new crash report matched"

prepare_case "override-without-harness"
if env \
  FEARLESS_REHEARSAL_XCRUN_BIN="$TEMPORARY_DIR/bin/xcrun" \
  bash "$REHEARSAL" >"$CASE_DIR/stdout" 2>"$CASE_DIR/stderr"; then
  fail "tool override without explicit harness unexpectedly passed"
fi
assert_contains "accepted only with FEARLESS_REHEARSAL_TEST_HARNESS=1" "$CASE_DIR/stderr"
printf '%s\n' \
  "[coredata-simulator-rehearsal-test] PASS (rejected): override without harness"

printf '%s\n' \
  "[coredata-simulator-rehearsal-test] PASS: 3 positive + 46 negative/adversarial contracts"
COMPLETED=1
