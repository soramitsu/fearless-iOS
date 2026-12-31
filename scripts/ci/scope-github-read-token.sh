# shellcheck shell=bash
# Sourced by CI scripts. Lets git use a GitHub read token in the sourcing
# process and its children only. Nothing is written to a git config file, the
# token never appears in a URL or on a command line, and git hands it over only
# when GitHub asks for authentication.

scope_github_read_token() {
  local token="$1"
  local index="${GIT_CONFIG_COUNT:-0}"
  [[ -n "$token" && "$index" =~ ^[0-9]+$ ]] || return 1
  export FEARLESS_GITHUB_READ_TOKEN="$token"
  # The empty helper drops the helpers from git config files for github.com,
  # such as a keychain entry holding other credentials, so this token is used.
  export "GIT_CONFIG_KEY_${index}=credential.https://github.com.helper"
  export "GIT_CONFIG_VALUE_${index}="
  export "GIT_CONFIG_KEY_$((index + 1))=credential.https://github.com.helper"
  export "GIT_CONFIG_VALUE_$((index + 1))="'!f() { test "$1" = get || exit 0; echo username=x-access-token; echo "password=$FEARLESS_GITHUB_READ_TOKEN"; }; f'
  export GIT_CONFIG_COUNT=$((index + 2))
}
