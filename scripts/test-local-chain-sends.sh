#!/usr/bin/env bash
set -euo pipefail

# Drives the app's real Bitcoin and Solana send code against local private chains:
# `bitcoind -regtest` behind scripts/local-chains/esplora_regtest_shim.py, and
# `solana-test-validator`. These chains hold no value and the tests refuse any
# endpoint that is not on 127.0.0.1, so nothing here can reach mainnet or testnet.
#
# Usage:
#   scripts/test-local-chain-sends.sh <work-dir> <xcodebuild arguments...>
#
# The xcodebuild arguments select an already built `fearless.tests` target, for example:
#   scripts/test-local-chain-sends.sh /tmp/fearless-chains \
#     -workspace fearless.xcworkspace -scheme fearless.tests \
#     -destination 'platform=iOS Simulator,id=<udid>' -derivedDataPath build/DerivedData \
#     test-without-building
# The script appends `-only-testing` for the local-chain suites and passes the chain
# endpoints as TEST_RUNNER_FEARLESS_E2E_* variables. Without those variables the
# suites skip, so the regular test run never needs local chains.
#
# Overrides: FEARLESS_BITCOIND, FEARLESS_BITCOIN_CLI, FEARLESS_SOLANA_TEST_VALIDATOR,
# FEARLESS_LOCAL_CHAIN_SUITES (space separated -only-testing identifiers).

if [[ $# -lt 2 ]]; then
  sed -n '3,22p' "$0" >&2
  exit 64
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="$1"
shift

BITCOIND="${FEARLESS_BITCOIND:-$(command -v bitcoind || echo /opt/homebrew/bin/bitcoind)}"
BITCOIN_CLI="${FEARLESS_BITCOIN_CLI:-$(command -v bitcoin-cli || echo /opt/homebrew/bin/bitcoin-cli)}"
SOLANA_TEST_VALIDATOR="${FEARLESS_SOLANA_TEST_VALIDATOR:-$(command -v solana-test-validator || echo /opt/homebrew/bin/solana-test-validator)}"
SUITES="${FEARLESS_LOCAL_CHAIN_SUITES:-fearlessTests/SendLocalChainE2ETests fearlessTests/BitcoinLocalChainE2ETests}"

mkdir -p "$WORK_DIR"
WORK_DIR="$(cd "$WORK_DIR" && pwd)"
rm -rf "$WORK_DIR/bitcoind" "$WORK_DIR/solana"
mkdir -p "$WORK_DIR/bitcoind" "$WORK_DIR/solana"

free_ports() {
  python3 -I - "$1" <<'PY'
import socket, sys
sockets = []
for _ in range(int(sys.argv[1])):
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    sockets.append(s)
print(" ".join(str(s.getsockname()[1]) for s in sockets))
for s in sockets:
    s.close()
PY
}

free_port_range() {
  python3 -I - "$1" <<'PY'
import random, socket, sys
size = int(sys.argv[1])
for _ in range(200):
    start = random.randrange(20000, 60000 - size)
    sockets = []
    try:
        for port in range(start, start + size):
            s = socket.socket()
            s.bind(("127.0.0.1", port))
            sockets.append(s)
    except OSError:
        continue
    finally:
        for s in sockets:
            s.close()
    print(start)
    sys.exit(0)
sys.exit("no free port range")
PY
}

read -r BTC_RPC_PORT BTC_P2P_PORT SHIM_PORT SOL_RPC_PORT SOL_FAUCET_PORT SOL_GOSSIP_PORT <<<"$(free_ports 6)"
SOL_DYNAMIC_START="$(free_port_range 30)"
BTC_RPC_USER="fearless"
BTC_RPC_PASSWORD="$(python3 -I -c 'import secrets; print(secrets.token_hex(16))')"

PIDS=()
cleanup() {
  local pid
  for pid in "${PIDS[@]:-}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  for pid in "${PIDS[@]:-}"; do
    [[ -n "$pid" ]] && wait "$pid" 2>/dev/null || true
  done
}
trap cleanup EXIT

btc_cli() {
  "$BITCOIN_CLI" -regtest -datadir="$WORK_DIR/bitcoind" -rpcport="$BTC_RPC_PORT" \
    -rpcuser="$BTC_RPC_USER" -rpcpassword="$BTC_RPC_PASSWORD" "$@"
}

echo "[local-chains] starting bitcoind -regtest (rpc 127.0.0.1:$BTC_RPC_PORT)"
"$BITCOIND" -regtest -datadir="$WORK_DIR/bitcoind" -rpcport="$BTC_RPC_PORT" -port="$BTC_P2P_PORT" \
  -rpcbind=127.0.0.1 -rpcallowip=127.0.0.1 -rpcuser="$BTC_RPC_USER" -rpcpassword="$BTC_RPC_PASSWORD" \
  -listen=0 -dnsseed=0 -fixedseeds=0 -txindex=1 -fallbackfee=0.0002 -printtoconsole=0 \
  2>"$WORK_DIR/bitcoind.stderr" &
PIDS+=("$!")

for _ in $(seq 1 120); do
  btc_cli getblockchaininfo >/dev/null 2>&1 && break
  sleep 0.5
done
btc_cli getblockchaininfo >/dev/null
btc_cli createwallet miner >/dev/null
MINER_ADDRESS="$(btc_cli -rpcwallet=miner getnewaddress)"
btc_cli generatetoaddress 101 "$MINER_ADDRESS" >/dev/null

echo "[local-chains] starting the Esplora shim (http://127.0.0.1:$SHIM_PORT)"
python3 -I "$ROOT_DIR/scripts/local-chains/esplora_regtest_shim.py" \
  --rpc-url "http://127.0.0.1:$BTC_RPC_PORT" --rpc-user "$BTC_RPC_USER" --rpc-password "$BTC_RPC_PASSWORD" \
  --port "$SHIM_PORT" --miner-wallet miner 2>"$WORK_DIR/esplora-shim.stderr" &
PIDS+=("$!")

echo "[local-chains] starting solana-test-validator (rpc 127.0.0.1:$SOL_RPC_PORT)"
"$SOLANA_TEST_VALIDATOR" --ledger "$WORK_DIR/solana/ledger" --reset --quiet --bind-address 127.0.0.1 \
  --rpc-port "$SOL_RPC_PORT" --faucet-port "$SOL_FAUCET_PORT" --gossip-port "$SOL_GOSSIP_PORT" \
  --dynamic-port-range "$SOL_DYNAMIC_START-$((SOL_DYNAMIC_START + 29))" \
  >"$WORK_DIR/solana-test-validator.stdout" 2>"$WORK_DIR/solana-test-validator.stderr" &
PIDS+=("$!")

wait_http() {
  local url="$1" body="$2"
  for _ in $(seq 1 180); do
    if curl -sf -H 'content-type: application/json' ${body:+-d "$body"} "$url" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.5
  done
  echo "[local-chains] $url did not become ready" >&2
  return 1
}

wait_http "http://127.0.0.1:$SHIM_PORT/fee-estimates" ""
wait_http "http://127.0.0.1:$SOL_RPC_PORT" '{"jsonrpc":"2.0","id":1,"method":"getHealth"}'

ONLY_TESTING=()
for suite in $SUITES; do
  ONLY_TESTING+=("-only-testing:$suite")
done

echo "[local-chains] running ${SUITES}"
set +e
TEST_RUNNER_FEARLESS_E2E_ESPLORA_URL="http://127.0.0.1:$SHIM_PORT" \
TEST_RUNNER_FEARLESS_E2E_SOLANA_RPC_URL="http://127.0.0.1:$SOL_RPC_PORT" \
  xcodebuild "${ONLY_TESTING[@]}" "$@"
STATUS=$?
set -e

echo "[local-chains] bitcoind height $(btc_cli getblockcount), mempool $(btc_cli getmempoolinfo | tr -d '\n ' )"
exit "$STATUS"
