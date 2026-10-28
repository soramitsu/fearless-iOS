#!/usr/bin/env bash
set -euo pipefail

# Run either tooling bundle with its reviewed lock, regardless of caller cwd.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
case "${1:-}" in
  pods)
    export BUNDLE_GEMFILE="$REPO_ROOT/Gemfile"
    export BUNDLE_PATH="$REPO_ROOT/.bundle/gems"
    ;;
  fastlane)
    export BUNDLE_GEMFILE="$REPO_ROOT/fastlane/Gemfile"
    export BUNDLE_PATH="$REPO_ROOT/fastlane/.bundle/gems"
    ;;
  *) printf '%s\n' 'Usage: scripts/bundle.sh {pods|fastlane} <bundle arguments>' >&2; exit 1 ;;
esac
shift
if ! ruby -e 'exit(Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("3.2") ? 0 : 1)'; then
  printf '%s\n' 'Ruby 3.2+ is required for patched iOS build dependencies; select it in PATH.' >&2
  exit 1
fi
export BUNDLE_FROZEN=true
exec bundle _2.5.23_ "$@"
