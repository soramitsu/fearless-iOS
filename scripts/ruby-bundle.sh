#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
gemfile="$ROOT/Gemfile"
if [[ "${1:-}" == --fastlane ]]; then
  gemfile="$ROOT/fastlane/Gemfile"
  shift
fi

# Never fall back to macOS system Ruby, a global pod, or a different lockfile.
unset RUBYOPT RUBYLIB BUNDLER_SETUP BUNDLE_BIN_PATH BUNDLER_VERSION RUBYGEMS_GEMDEPS
export BUNDLE_GEMFILE="$gemfile"
ruby -rrubygems -e 'abort "[ruby-bundle] Use maintained Ruby 3.4 or 4.0; see .ruby-version." unless Gem::Requirement.new(">= 3.4.0", "< 4.1").satisfied_by?(Gem::Version.new(RUBY_VERSION))'
ruby "$ROOT/scripts/deps/verify-ruby-source.rb" "$ROOT" >&2
export BUNDLE_FROZEN=true
export BUNDLE_VERSION=4.0.23
export BUNDLE_PATH="${BUNDLE_PATH:-$ROOT/vendor/bundle}"
cd "$ROOT"
exec ruby -rrubygems -e '
  version = "4.0.23"
  begin
    executable = Gem.bin_path("bundler", "bundle", version)
  rescue Gem::GemNotFoundException
    abort "[ruby-bundle] Install reviewed Bundler with: gem install bundler -v #{version} --no-document"
  end
  load executable
' -- "$@"
