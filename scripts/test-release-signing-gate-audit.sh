#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AUDIT="$ROOT_DIR/scripts/audit-release-signing-gate.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
WORKFLOW="$TMP_DIR/fixture/.github/workflows/codecov.yml"
ARCHIVE_SCRIPT="$TMP_DIR/fixture/scripts/ci/build-unsigned-release-archive.sh"
GATE_SCRIPT="$TMP_DIR/fixture/scripts/ci/run-release-signing-gate.sh"
BOOTSTRAP_SCRIPT="$TMP_DIR/fixture/scripts/ci/run-release-signing-ci.sh"
DSYM_SCRIPT="$TMP_DIR/fixture/scripts/ci/materialize-embedded-framework-dsyms.sh"

fail() {
  echo "[release-signing-gate-audit-test][error] $*" >&2
  exit 1
}

reset_fixture() {
  rm -rf "$TMP_DIR/fixture"
  mkdir -p "$TMP_DIR/fixture/scripts/ci" "$TMP_DIR/fixture/.github/workflows" \
    "$TMP_DIR/fixture/fearless.xcodeproj/xcshareddata/xcschemes"
  cp "$ROOT_DIR/fearless.xcodeproj/xcshareddata/xcschemes/fearless.xcscheme" \
    "$TMP_DIR/fixture/fearless.xcodeproj/xcshareddata/xcschemes/fearless.xcscheme"
  cp "$ROOT_DIR/.github/workflows/codecov.yml" "$WORKFLOW"
  cp "$ROOT_DIR/scripts/ci/run-pr.sh" "$TMP_DIR/fixture/scripts/ci/run-pr.sh"
  cp "$ROOT_DIR/scripts/ci/build-unsigned-release-archive.sh" "$ARCHIVE_SCRIPT"
  cp "$ROOT_DIR/scripts/ci/run-release-signing-gate.sh" "$GATE_SCRIPT"
  cp "$ROOT_DIR/scripts/ci/run-release-signing-ci.sh" "$BOOTSTRAP_SCRIPT"
  cp "$ROOT_DIR/scripts/ci/materialize-embedded-framework-dsyms.sh" "$DSYM_SCRIPT"
  cp "$ROOT_DIR/scripts/test-release-signing-bootstrap.sh" \
    "$TMP_DIR/fixture/scripts/test-release-signing-bootstrap.sh"
}

run_audit() {
  IOS_RELEASE_GATE_AUDIT_SCHEME_FILE="$TMP_DIR/fixture/fearless.xcodeproj/xcshareddata/xcschemes/fearless.xcscheme" \
  IOS_RELEASE_GATE_AUDIT_WORKFLOW_FILE="$WORKFLOW" \
  IOS_RELEASE_GATE_AUDIT_RUN_PR_FILE="$TMP_DIR/fixture/scripts/ci/run-pr.sh" \
  IOS_RELEASE_GATE_AUDIT_ARCHIVE_FILE="$ARCHIVE_SCRIPT" \
  IOS_RELEASE_GATE_AUDIT_GATE_FILE="$GATE_SCRIPT" \
  IOS_RELEASE_GATE_AUDIT_BOOTSTRAP_FILE="$BOOTSTRAP_SCRIPT" \
  IOS_RELEASE_GATE_AUDIT_BOOTSTRAP_TEST_FILE="$TMP_DIR/fixture/scripts/test-release-signing-bootstrap.sh" \
  IOS_RELEASE_GATE_AUDIT_DSYM_FILE="$DSYM_SCRIPT" \
    "$AUDIT" >/dev/null 2>&1
}

# Applies one perl substitution to a fixture file and expects the audit to
# reject the result; a substitution that changes nothing is a broken test.
mutate() {
  local label="$1"
  local file="$2"
  local expression="$3"
  reset_fixture
  cp "$file" "$TMP_DIR/before"
  perl -0pi -e "$expression" "$file"
  if cmp -s "$TMP_DIR/before" "$file"; then
    fail "mutation did not apply: $label"
  fi
  if run_audit; then
    fail "$label was accepted"
  fi
}

# Adds a step to the signing job, just before the signed archive gate.
signing_step() {
  local label="$1"
  INJECTED_STEP="$2" mutate "$label" "$WORKFLOW" \
    's{(      - name: Signed Release archive gate\n)}{      - name: Injected step\n$ENV{INJECTED_STEP}\n\n$1}'
}

reset_fixture
run_audit || fail "valid release-signing gate was rejected"

mutate "fail-open archive preaction" \
  "$TMP_DIR/fixture/fearless.xcodeproj/xcshareddata/xcschemes/fearless.xcscheme" \
  's/; then\n  echo \\&quot;error:/ || true; then\n  echo \\&quot;error:/'
mutate "non-strict archive dependency patching" \
  "$TMP_DIR/fixture/fearless.xcodeproj/xcshareddata/xcschemes/fearless.xcscheme" \
  's/export STRICT_REQUIRED_PATCHES=1/export STRICT_REQUIRED_PATCHES=0/'
mutate "non-Release archive action" \
  "$TMP_DIR/fixture/fearless.xcodeproj/xcshareddata/xcschemes/fearless.xcscheme" \
  's/(<ArchiveAction\s+buildConfiguration = )"Release"/$1"Dev"/'

mutate "workflow without real signed archive gate" "$WORKFLOW" \
  's/bash \.\/scripts\/ci\/run-release-signing-ci\.sh/echo removed-release-gate/'
mutate "signing untrusted pull requests" "$WORKFLOW" \
  's/if: github\.event_name == '\''push'\''/if: always()/'
mutate "optional trusted-push signing" "$WORKFLOW" \
  "s/IOS_RELEASE_SIGNING_REQUIRED: '1'/IOS_RELEASE_SIGNING_REQUIRED: '0'/"
mutate "workflow missing provisioning-profile secret" "$WORKFLOW" \
  's/secrets\.IOS_RELEASE_PROVISIONING_PROFILE_BASE64/secrets.REMOVED_PROFILE/'
mutate "workflow bypassing ephemeral bootstrap" "$WORKFLOW" \
  's/bash \.\/scripts\/ci\/run-release-signing-ci\.sh/bash .\/scripts\/ci\/run-release-signing-gate.sh/'
mutate "signing step without the recorded archive digest" "$WORKFLOW" \
  's{          IOS_RELEASE_UNSIGNED_ARCHIVE_SHA256: [^\n]*\n}{}'
mutate "signing job outside the protected environment" "$WORKFLOW" \
  's{    environment: ios-release-signing\n}{}'
mutate "signing job open to pull requests" "$WORKFLOW" \
  's{(  release-signing:\n(?:    .*\n)*?)    if: [^\n]*\n}{$1    if: always()\n}'
mutate "signing before the build passed" "$WORKFLOW" \
  's{(  release-signing:\n(?:    .*\n)*?)    needs: \[build, release-archive\]\n}{$1    needs: release-archive\n}'
mutate "signing without the unsigned archive job" "$WORKFLOW" \
  's{(  release-signing:\n(?:    .*\n)*?)    needs: \[build, release-archive\]\n}{$1    needs: build\n}'
mutate "OIDC token in the signing job" "$WORKFLOW" \
  's{(    environment: ios-release-signing\n    permissions:\n      contents: read\n)}{$1      id-token: write\n}'
mutate "OIDC token in the dependency build job" "$WORKFLOW" \
  's{(  build:\n    runs-on: macOS-latest\n    permissions:\n      contents: read\n)}{$1      id-token: write\n}'
mutate "signing secret exposed to the dependency build" "$WORKFLOW" \
  's{(      - name: Bootstrap Dependencies\n)}{$1        env:\n          LEAKED: \$\{\{ secrets.IOS_RELEASE_CERTIFICATE_PASSWORD \}\}\n}'
mutate "dependency code in the OIDC job" "$WORKFLOW" \
  's{(      - name: Upload coverage to Codecov\n)}{      - name: Bootstrap beside the OIDC token\n        run: bash scripts/ci/bootstrap.sh\n\n$1}'
mutate "dynamic secret expansion" "$WORKFLOW" \
  's{(      - name: Signed Release archive gate\n)}{$1        env:\n          ALL_SECRETS: \$\{\{ toJSON(secrets) \}\}\n}'

signing_step "signing job running the dependency bootstrap" '        run: bash scripts/ci/bootstrap.sh'
signing_step "signing job running CocoaPods" '        run: pod install --repo-update'
signing_step "signing job running CocoaPods through Bundler" '        run: bundle exec pod install'
signing_step "signing job running xcodebuild" \
  '        run: xcodebuild -resolvePackageDependencies -workspace fearless.xcworkspace -scheme fearless'
signing_step "signing job running SwiftPM" '        run: swift package resolve'
signing_step "signing job running a dependency build phase" '        run: bash Pods/Target\ Support\ Files/frameworks.sh'
signing_step "signing job running an unreviewed command" '        run: echo unreviewed'
signing_step "signing job using another action" \
  '        uses: ruby/setup-ruby@0123456789abcdef0123456789abcdef01234567 # v1'
mutate "signing job downloading the archive by name" "$WORKFLOW" \
  's{          artifact-ids: \$\{\{ needs\.release-archive\.outputs\.artifact-id \}\}\n}{          name: unsigned-release-archive\n}'
mutate "signing job downloading every artifact" "$WORKFLOW" \
  's{          artifact-ids: [^\n]*\n}{}'
mutate "second job behind the protected environment" "$WORKFLOW" \
  's{(  release-archive:\n(?:    .*\n)*?)    runs-on: macOS-latest\n}{$1    runs-on: macOS-latest\n    environment: ios-release-signing\n}'

mutate "unsigned archive open to pull requests" "$WORKFLOW" \
  's{(  release-archive:\n(?:    .*\n)*?)    if: [^\n]*\n}{$1    if: always()\n}'
mutate "unsigned archive before the build passed" "$WORKFLOW" \
  's{(  release-archive:\n(?:    .*\n)*?)    needs: build\n}{$1}'
mutate "OIDC token in the unsigned archive job" "$WORKFLOW" \
  's{(  release-archive:\n(?:    .*\n)*?    permissions:\n      contents: read\n)}{$1      id-token: write\n}'
mutate "secret in the unsigned archive job" "$WORKFLOW" \
  's{(          GOOGLE_URL_SCHEME: [^\n]*\n)}{$1          LEAKED: \$\{\{ secrets.GITHUB_TOKEN \}\}\n}'
mutate "unsigned archive without the Google sign-in settings" "$WORKFLOW" \
  's{          GOOGLE_CLIENT_ID: [^\n]*\n}{}'
mutate "unsigned archive without its recorded digest" "$WORKFLOW" \
  's{      archive-sha256: [^\n]*\n}{}'
mutate "unsigned archive built outside the release-archive job" "$WORKFLOW" \
  's{(      - name: Export Xcode coverage reports\n)}{      - name: Archive in the build job\n        run: bash ./scripts/ci/build-unsigned-release-archive.sh --output-dir "\$RUNNER_TEMP/a"\n\n$1}'

mutate "Debug archive substitution" "$ARCHIVE_SCRIPT" 's/-configuration Release/-configuration Debug/'
mutate "simulator archive substitution" "$ARCHIVE_SCRIPT" \
  "s/generic\/platform=iOS/platform=iOS Simulator,name=iPhone 16/"
mutate "archive resolving packages" "$ARCHIVE_SCRIPT" 's/    -disableAutomaticPackageResolution \\\n//'
mutate "signed archive in the dependency job" "$ARCHIVE_SCRIPT" 's/    CODE_SIGNING_ALLOWED=NO \\/    CODE_SIGNING_ALLOWED=YES \\/'
mutate "archive that leaves signing to the project" "$ARCHIVE_SCRIPT" 's/    CODE_SIGNING_ALLOWED=NO \\\n//'
mutate "archive selecting a signing identity" "$ARCHIVE_SCRIPT" \
  's{(    CODE_SIGNING_ALLOWED=NO \\\n)}{$1    "CODE_SIGN_IDENTITY=Apple Distribution" \\\n}'
mutate "archive job reading signing material" "$ARCHIVE_SCRIPT" \
  's{(\nmkdir -p "\$output_dir"\n)}{\n: "\${IOS_RELEASE_CERTIFICATE_P12_BASE64:-}"$1}'
mutate "archive without its commit" "$ARCHIVE_SCRIPT" 's{    "FEARLESS_GIT_COMMIT=\$source_commit" \\\n}{}'
mutate "archive packed with extended attributes" "$ARCHIVE_SCRIPT" 's{ --no-mac-metadata --no-xattrs --no-acls --no-fflags}{}'
mutate "archive without a published digest" "$ARCHIVE_SCRIPT" 's{printf .sha256=%s\\n. "\$digest" >>"\$GITHUB_OUTPUT"}{:}'

mutate "gate running xcodebuild" "$GATE_SCRIPT" 's{(\nbash "\$ROOT_DIR/scripts/ci/materialize)}{\nxcodebuild -version >/dev/null$1}'
mutate "gate running CocoaPods" "$GATE_SCRIPT" 's{(\nbash "\$ROOT_DIR/scripts/ci/materialize)}{\npod install$1}'
mutate "gate running the dependency bootstrap" "$GATE_SCRIPT" 's{(\nbash "\$ROOT_DIR/scripts/ci/materialize)}{\nbash "\$ROOT_DIR/scripts/ci/bootstrap.sh"$1}'
mutate "gate running SwiftPM" "$GATE_SCRIPT" 's{(\nbash "\$ROOT_DIR/scripts/ci/materialize)}{\nxcrun swift build$1}'
mutate "bootstrap running xcodebuild" "$BOOTSTRAP_SCRIPT" 's{(\numask 077\n)}{\nxcodebuild -version$1}'
mutate "bootstrap running the dependency bootstrap" "$BOOTSTRAP_SCRIPT" 's{(\numask 077\n)}{\nbash scripts/ci/bootstrap.sh$1}'
mutate "dSYM materializer running xcodebuild" "$DSYM_SCRIPT" 's{(\npending_paths=\(\)\ntrap - EXIT)}{\nxcodebuild -version$1}'

mutate "gate without an internal trusted-event guard" "$GATE_SCRIPT" \
  's/\[\[ "\$\{GITHUB_EVENT_NAME:-\}" == "push" \]\]/true/'
mutate "gate without a release-branch guard" "$GATE_SCRIPT" 's/refs\/heads\/develop\|refs\/heads\/master/refs\/heads\/*/'
mutate "gate without the commit binding" "$GATE_SCRIPT" 's{EXPECTED_GIT_COMMIT="\$\{GITHUB_SHA:-\}"}{EXPECTED_GIT_COMMIT=""}'
mutate "gate without the archive digest check" "$GATE_SCRIPT" \
  's{\[\[ "\$actual_archive_sha256" == "\$UNSIGNED_ARCHIVE_SHA256" \]\]}{true}'
mutate "gate checking the digest after unpacking" "$GATE_SCRIPT" \
  's{(\[\[ "\$actual_archive_sha256" == "\$UNSIGNED_ARCHIVE_SHA256" \]\] \|\| fail \\\n  "[^"]*"\n)(.*?)(\ntop_level_count=)}{$2$1$3}s'
mutate "gate unpacking absolute paths" "$GATE_SCRIPT" 's{/usr/bin/tar -x }{/usr/bin/tar -x -P }'
mutate "gate unpacking extended attributes" "$GATE_SCRIPT" 's{ --no-xattrs --no-acls}{ --xattrs --no-acls}'
mutate "gate accepting links in the archive" "$GATE_SCRIPT" 's{\\\( -type l -o \\\( ! -type f ! -type d \\\)}{\\( -name never-matches}'
mutate "gate accepting extensions" "$GATE_SCRIPT" "s{-name '\\*\\.appex'}{-name 'never-matches'}"
mutate "gate signing with other entitlements" "$GATE_SCRIPT" \
  's{RELEASE_ENTITLEMENTS_FILE="\$ROOT_DIR/fearless/WalletConnect.entitlements"}{RELEASE_ENTITLEMENTS_FILE="\$ROOT_DIR/fearless/WalletConnect.dev.entitlements"}'
mutate "gate accepting unreviewed capabilities" "$GATE_SCRIPT" \
  's{The release entitlements file declares an unreviewed capability\.}{Unreviewed capabilities accepted.}'
mutate "gate signing with unchecked entitlements" "$GATE_SCRIPT" \
  's{entitlements_match_release_contract "\$release_entitlements"}{true}'
mutate "gate not checking signed entitlements key by key" "$GATE_SCRIPT" \
  's{entitlements_match_release_contract "\$signed_entitlements"}{true}'
mutate "gate taking the identity from any keychain" "$GATE_SCRIPT" \
  's{find-identity -v -p codesigning "\$SIGNING_KEYCHAIN"}{find-identity -v -p codesigning}'
mutate "gate signing outside the ephemeral keychain" "$GATE_SCRIPT" \
  's{--force --sign "\$identity_sha1" --keychain "\$SIGNING_KEYCHAIN" \\\n  --timestamp=none --entitlements}{--force --sign "\$identity_sha1" \\\n  --timestamp=none --entitlements}'
mutate "gate not checking the profile certificate" "$GATE_SCRIPT" \
  's{The provisioning profile does not list the signing certificate\.}{Certificate not checked.}'
mutate "gate accepting expired profiles" "$GATE_SCRIPT" 's{The provisioning profile has expired\.}{Expiry not checked.}'
mutate "gate signing outside-in" "$GATE_SCRIPT" 's{find "\$app_path" -mindepth 1 -depth}{find "\$app_path" -mindepth 1}'
mutate "gate signing the app before its frameworks" "$GATE_SCRIPT" \
  's{(for code_path in [^\n]*; do\n  "\$CODESIGN_BIN" --force .*?\ndone\n)(.*?)("\$CODESIGN_BIN" --force [^\n]*\n  --timestamp=none --entitlements [^\n]*\n[^\n]*signing_failed "application"\n)}{$3$2$1}s'
mutate "gate keeping nested entitlements from the build" "$GATE_SCRIPT" \
  's{--preserve-metadata=identifier}{--preserve-metadata=identifier,entitlements}'
mutate "gate not requiring the release certificate" "$GATE_SCRIPT" \
  's{release_requirement="=anchor apple generic and certificate leaf = H\\"\$identity_sha1\\""}{release_requirement="=anchor apple generic"}'
mutate "gate not comparing the embedded profile" "$GATE_SCRIPT" \
  's{/usr/bin/cmp -s "\$PROVISIONING_PROFILE" "\$app_path/embedded.mobileprovision"}{true}'
mutate "weakened signature verification" "$GATE_SCRIPT" 's/--verify --deep --strict/--verify/'
mutate "removed embedded-profile validation" "$GATE_SCRIPT" \
  's/profile_matches_release_contract "\$embedded_profile"/true # removed profile validation/'
mutate "removed wildcard-aware profile authorization" "$GATE_SCRIPT" \
  's{profile_supports_value \\}{profile_supports_value_removed \\}g'
mutate "removed Apple string-wildcard authorization" "$GATE_SCRIPT" \
  's/"\$value" == "\*" \|\| "\$value" == "\$expected"/"\$value" == "\$expected"/'
mutate "removed Apple array-wildcard authorization" "$GATE_SCRIPT" \
  's/plist_array_contains "\$profile" "\$key_path" "\*"/false/'
mutate "development profile accepted" "$GATE_SCRIPT" \
  's/\[\[ "\$signed_get_task_allow" == "false" && "\$profile_get_task_allow" == "false" \]\]/true/'
mutate "profile beta-report entitlement removed" "$GATE_SCRIPT" \
  "s/'Entitlements\\.beta-reports-active'/'Entitlements.removed-beta-reporting'/g"
mutate "dSYM materialization removed" "$GATE_SCRIPT" 's{bash "\$ROOT_DIR/scripts/ci/materialize-embedded-framework-dsyms.sh"}{true}'
mutate "world-readable signing log" "$GATE_SCRIPT" 's/chmod 600 "\$sign_log"/chmod 644 "\$sign_log"/'
mutate "removed signing-identity redaction" "$GATE_SCRIPT" 's/s\/\(Signing Identity:\)\.\*\/\\1 \[REDACTED\]\///'
mutate "direct signing-identity output" "$GATE_SCRIPT" 's{\z}{\necho "\$identity_output"\n}'
mutate "signing certificate digest output" "$GATE_SCRIPT" 's{\z}{\nprintf "%s\\n" "\$identity_sha1"\n}'
mutate "signing environment dump" "$GATE_SCRIPT" 's{\z}{\nset -x\nprintenv\n}'

mutate "ephemeral keychain cleanup removed" "$BOOTSTRAP_SCRIPT" 's/delete-keychain "\$keychain_path"/true # keychain deletion removed/'
mutate "partial signing configuration guard removed" "$BOOTSTRAP_SCRIPT" \
  's/Release-signing secrets are only partially configured/Partial signing material accepted/'
mutate "extractable signing key import" "$BOOTSTRAP_SCRIPT" 's{-x -T /usr/bin/codesign}{-T /usr/bin/codesign}'
mutate "security tool trusted with the signing key" "$BOOTSTRAP_SCRIPT" \
  's{-x -T /usr/bin/codesign}{-x -T /usr/bin/codesign -T /usr/bin/security}'
mutate "decoded certificate kept while signing" "$BOOTSTRAP_SCRIPT" 's{rm -f -- "\$certificate_file"\n}{}'
mutate "profile installed where Xcode looks for it" "$BOOTSTRAP_SCRIPT" \
  's{(\n# The profile stays)}{\n/usr/bin/install -m 600 "\$profile_file" "\$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/release.mobileprovision"$1}'
mutate "gate not given the ephemeral keychain" "$BOOTSTRAP_SCRIPT" 's{IOS_RELEASE_SIGNING_KEYCHAIN="\$keychain_path" \\\n}{}'
mutate "gate not given the decoded profile" "$BOOTSTRAP_SCRIPT" 's{IOS_RELEASE_PROVISIONING_PROFILE="\$profile_file" \\\n}{}'
mutate "tool override honoured inside GitHub Actions" "$BOOTSTRAP_SCRIPT" \
  's{SECURITY_BIN="/usr/bin/security"}{SECURITY_BIN="\${IOS_RELEASE_SECURITY_BIN:-/usr/bin/security}"}'
mutate "archive path override honoured inside GitHub Actions" "$BOOTSTRAP_SCRIPT" \
  's{  UNSIGNED_ARCHIVE="\$\{RUNNER_TEMP:-\}/unsigned-release-archive/unsigned-release-archive.tar.gz"}{  UNSIGNED_ARCHIVE="\${IOS_RELEASE_UNSIGNED_ARCHIVE:-}"}'
mutate "gate overrides kept inside GitHub Actions" "$BOOTSTRAP_SCRIPT" 's{      unset "\$override_name"\n}{}'
mutate "signing-keychain override kept inside GitHub Actions" "$BOOTSTRAP_SCRIPT" \
  's{ IOS_RELEASE_SIGNING_KEYCHAIN IOS_RELEASE_PROVISIONING_PROFILE IOS_RELEASE_UNSIGNED_ARCHIVE}{ IOS_RELEASE_PROVISIONING_PROFILE IOS_RELEASE_UNSIGNED_ARCHIVE}'
mutate "self-test switch accepting real signing material" "$BOOTSTRAP_SCRIPT" \
  's{\[\[ "\$certificate_base64" == "\$SELF_TEST_MATERIAL_PREFIX"\* && "\$profile_base64" == "\$SELF_TEST_MATERIAL_PREFIX"\* \]\]}{true}'
mutate "synthetic-fixture check after the signing tools ran" "$BOOTSTRAP_SCRIPT" \
  'my $check; s{(if \[\[ "\$\{GITHUB_ACTIONS:-false\}" != "true" \]\]; then\n.*?\nfi\n)}{}s and $check = $1; s{(\necho "\$PREFIX PASSED)}{\n$check$1}'
mutate "bootstrap self-test without the missing-archive case" \
  "$TMP_DIR/fixture/scripts/test-release-signing-bootstrap.sh" 's{missing unsigned Release archive}{removed case}g'

mutate "PR CI without behavioral gate tests" "$TMP_DIR/fixture/scripts/ci/run-pr.sh" \
  's/bash "\$WORKSPACE_DIR\/scripts\/test-release-signing-gate\.sh"/echo removed-behavioral-test/'

echo "[release-signing-gate-audit-test] all adversarial fixtures passed"
