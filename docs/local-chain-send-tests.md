# Local-chain send tests

`SendLocalChainE2ETests` (in `fearlessTests/Modules/WalletSend/SendDependencyGateTests.swift`)
drives the app's real Bitcoin and Solana transfer services against private local chains. The
chains hold no value, and every request is confined to `127.0.0.1`: the Bitcoin indexer
transport refuses any URL other than the testnet Esplora base it rewrites, and the Solana RPC
URL must be a loopback `http` address. Nothing here can broadcast to mainnet or testnet.

## Run

```sh
scripts/test-local-chain-sends.sh <work-dir> \
  -workspace fearless.xcworkspace -scheme fearless.tests -configuration Debug \
  -destination 'platform=iOS Simulator,id=<udid>' -derivedDataPath build/DerivedData \
  test-without-building
```

Build first (`build-for-testing`). The runner starts, on free loopback ports under
`<work-dir>`:

- `bitcoind -regtest` (`/opt/homebrew/bin/bitcoind`, Bitcoin Core 31.1) with a mature miner
  wallet, behind `scripts/local-chains/esplora_regtest_shim.py`, a small Esplora-compatible
  HTTP server for the endpoints the wallet calls (address stats, UTXOs, fee estimates,
  broadcast, transaction, status, outspend) plus `/regtest/fund`, `/regtest/mine` and
  `/regtest/mempool` for the tests;
- `solana-test-validator` (`/opt/homebrew/bin`), funded through its faucet with
  `requestAirdrop`.

It passes the endpoints as `TEST_RUNNER_FEARLESS_E2E_ESPLORA_URL` and
`TEST_RUNNER_FEARLESS_E2E_SOLANA_RPC_URL`, runs only the local-chain suite, and stops every
process on exit. Without those variables the suite skips, so the regular test run never needs
local chains.

The wallet's Bitcoin code knows mainnet and testnet. Regtest shares testnet's BIP84 coin type
and differs only in the bech32 prefix, so the tests use the Bitcoin testnet chain and the shim
maps `tb1...` addresses onto regtest `bcrt1...` scripts. The signed bytes are identical.

## What is asserted

- Bitcoin, sending enabled by default: the transfer reaches the mempool, confirms, spends the
  funded UTXO, pays the recipient the exact amount, returns the exact change to the wallet's
  own address and pays exactly the quoted fee.
- Bitcoin, a remote veto delivered through the real feature_toggle decoding after the fee
  quote: `submit` throws `bitcoinSendPaused`, the mempool is unchanged and the UTXO is unspent.
- Solana, sending enabled by default: the transfer confirms; the recipient gains the exact
  lamports and the sender pays the amount plus exactly the quoted fee.
- Solana, vetoed: `submit` throws `solanaSendPaused`; no new signature for the sender and an
  unchanged balance.

The Solana balance check in these tests reads `getBalance` from the validator in place of the
indexer, which only serves public clusters; transfers still use the app's own RPC client,
transaction builder, signer, simulation and broadcast.
