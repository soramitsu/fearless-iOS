#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
FIXTURE="$(mktemp -d)"
trap 'rm -rf "$FIXTURE"' EXIT
mkdir -p "$FIXTURE/bin"
cat > "$FIXTURE/bin/ruby" <<'RUBY'
#!/usr/bin/env bash
exit "${TEST_RUBY_STATUS:-0}"
RUBY
cat > "$FIXTURE/bin/bundle" <<'BUNDLE'
#!/usr/bin/env bash
printf '%s\n' "$BUNDLE_GEMFILE" "$BUNDLE_PATH" "$BUNDLE_FROZEN" "$@" > "$TEST_BUNDLE_RECORD"
BUNDLE
chmod +x "$FIXTURE/bin/ruby" "$FIXTURE/bin/bundle"
export PATH="$FIXTURE/bin:$PATH"
export TEST_BUNDLE_RECORD="$FIXTURE/record"
export BUNDLE_GEMFILE="$FIXTURE/untrusted/Gemfile"
export BUNDLE_PATH="$FIXTURE/untrusted/gems"
export BUNDLE_FROZEN=false
cd "$FIXTURE"
for tooling in pods fastlane; do
  bash "$REPO_ROOT/scripts/bundle.sh" "$tooling" exec test-command 'argument with spaces'
  if [[ "$tooling" == pods ]]; then
    expected_root="$REPO_ROOT"
  else
    expected_root="$REPO_ROOT/fastlane"
  fi
  printf '%s\n' "$expected_root/Gemfile" "$expected_root/.bundle/gems" true _2.5.23_ exec test-command 'argument with spaces' > "$FIXTURE/expected"
  diff -u "$FIXTURE/expected" "$TEST_BUNDLE_RECORD"
done
rm "$TEST_BUNDLE_RECORD"
if TEST_RUBY_STATUS=1 bash "$REPO_ROOT/scripts/bundle.sh" pods exec pod > "$FIXTURE/old-ruby.log" 2>&1; then
  printf '%s\n' 'Unsupported Ruby must fail before Bundler executes' >&2
  exit 1
fi
[[ ! -e "$TEST_BUNDLE_RECORD" ]]
if bash "$REPO_ROOT/scripts/bundle.sh" unknown exec pod > "$FIXTURE/unknown.log" 2>&1; then
  printf '%s\n' 'Unknown tooling bundle must fail closed' >&2
  exit 1
fi
[[ ! -e "$TEST_BUNDLE_RECORD" ]]
printf '%s\n' '[ruby-bundle-contract] PASS: frozen locks, caller isolation, argument preservation, old Ruby rejection'
