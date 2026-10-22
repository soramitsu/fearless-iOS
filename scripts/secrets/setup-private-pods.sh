#!/usr/bin/env bash
set -euo pipefail

# Helper script that lets CocoaPods/SPM fetch private dependencies
# (FearlessKeys, SSFAssetManagmentStorage, etc.) on a developer machine.
# The token is stored with your git credential helper (the login keychain on
# macOS), never in git config, and it is never printed.
# Usage:
#   GH_PAT_READ=ghp_xxx scripts/secrets/setup-private-pods.sh
# or run without GH_PAT_READ to be prompted without echo.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="$ROOT_DIR/.env.private"

info()  { echo "[private-pods] $*"; }
error() { echo "[private-pods][error] $*" >&2; }

if ! git config --get-all credential.helper >/dev/null 2>&1; then
  error "No git credential helper is configured to keep the token."
  error "On macOS run: git config --global credential.helper osxkeychain"
  exit 1
fi

TOKEN="${GH_PAT_READ:-}"
if [[ -z "$TOKEN" ]]; then
  read -rsp "GitHub Personal Access Token (with repo read access): " TOKEN
  echo
fi

if [[ -z "$TOKEN" ]]; then
  error "Token is empty. Aborting."
  exit 1
fi

info "Storing the token with your git credential helper for https://github.com"
printf 'protocol=https\nhost=github.com\nusername=x-access-token\npassword=%s\n\n' "$TOKEN" | git credential approve
unset TOKEN

info "Writing local env helper to $ENV_FILE (adds INCLUDE_FEARLESS_KEYS=1)"
cat > "$ENV_FILE" <<'EOF'
# Source this file (e.g. `source .env.private`) before running pod install/dev-setup.
export INCLUDE_FEARLESS_KEYS=1
EOF

info "Done. Next steps:"
info "  1) source $ENV_FILE (or add it to your shell init)"
info "  2) run: pod install"
info "  3) run: scripts/dev-setup.sh"
info "You can remove the stored token by running:"
info "  printf 'protocol=https\\nhost=github.com\\nusername=x-access-token\\n\\n' | git credential reject"
info "Older versions of this script put the token in ~/.gitconfig; scripts/ci/fix-git-url-rewrite.sh removes it."
