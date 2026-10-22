#!/usr/bin/env bash
set -euo pipefail

# Fix global Git URL rewrites that break fetches or leak credentials:
# - keys added with unexpanded bash expressions, e.g.
#   url."${GH_PAT_READ:+https://${GH_PAT_READ}@github.com/}".insteadOf "https://github.com/"
#   which cause: fatal: protocol '${GH_PAT_READ:+https' is not supported
# - keys that embed a token, e.g. url."https://<token>@github.com/".insteadOf,
#   which older CI bootstrap and private-pod scripts wrote in plain text
# Everything shown passes through redact, so no credential is printed.

redact() {
  sed -E 's#([A-Za-z][A-Za-z0-9+.-]*://)[^/@[:space:]]+@#\1[REDACTED]@#g'
}

list_rewrites() {
  /usr/bin/git config --global --get-regexp '^url\..*\.insteadOf$' 2>/dev/null || true
}

echo "==> Inspecting global Git URL rewrites (url.*.insteadOf, credentials redacted)"
list_rewrites | redact

echo "==> Removing any rewrite keys that contain unexpanded \${...} patterns"
while read -r key val; do
  if [[ "$key" =~ \$\{ ]]; then
    echo "Removing broken rewrite: $(printf '%s -> %s' "$key" "$val" | redact)"
    /usr/bin/git config --global --unset-all "$key" || true
  fi
done < <(list_rewrites)

echo "==> Removing rewrites that embed credentials"
while read -r key val; do
  if [[ "$key" =~ ^url\.[A-Za-z][A-Za-z0-9+.-]*://[^/]*@ ]]; then
    echo "Removing credential-bearing rewrite: $(printf '%s -> %s' "$key" "$val" | redact)"
    /usr/bin/git config --global --unset-all "$key" || true
  fi
done < <(list_rewrites)

echo "==> Removing rewrites that blindly map https://github.com/ when not needed"
while read -r key val; do
  if [[ "$val" == "https://github.com/" ]]; then
    echo "Removing rewrite: $(printf '%s -> %s' "$key" "$val" | redact)"
    /usr/bin/git config --global --unset-all "$key" || true
  fi
done < <(list_rewrites)

echo "==> Final global URL rewrites (credentials redacted):"
remaining="$(list_rewrites | redact)"
if [[ -n "$remaining" ]]; then
  printf '%s\n' "$remaining"
else
  echo "(none)"
fi

cat <<'NOTE'

Keep GitHub tokens out of git config. For private pods on a developer machine,
run scripts/secrets/setup-private-pods.sh, which stores the token with your git
credential helper. In CI, scripts/ci/bootstrap.sh hands GH_PAT_READ to git for
its own process only.

Avoid using Bash parameter expansion in a rewrite key (e.g., ${VAR:+...}); Git
treats it as a literal protocol.

NOTE
