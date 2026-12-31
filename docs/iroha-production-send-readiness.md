# Iroha Production Send Readiness (iOS)

Status: **BLOCKED / fail closed**. This is not an implemented production-send
claim. SORA Nexus remains `enabledByDefault: false`, and
`IrohaTransferService` defaults to `UnavailableIrohaTransferSigner()`. This
review does not link or materialize the SDK and does not approve changing the
wallet's minimum iOS version.

## Nexus wallet-smoke metadata boundary

The reviewed signing request now has an inert, value-typed transaction metadata
slot. Ordinary transfers always carry `.none`, which a future codec must omit
from the transaction. The only non-empty constructor is the operator evidence
hook `submitNexusWalletSmokeEvidence`; it takes an immutable snapshot and accepts
exactly these four string fields:

```json
{
  "evidence_role": "wallet-smoke",
  "route_governance_action_hash": "sha256:<64 lowercase nonzero hex characters>",
  "wallet_platform": "ios",
  "wallet_commit": "<40 lowercase nonzero git hex characters>"
}
```

Missing, extra, case-shifted, control-character, non-ASCII, malformed, and
all-zero placeholder values fail before signer or Torii invocation. The hook is
restricted to the exact canonical `sora:nexus:global` chain identity and the
exact canonical
`https://minamoto.sora.org` Torii endpoint. It is not part of
`TransferServiceProtocol`, does not enable Nexus, and does not install or link a
signer. The production default remains `UnavailableIrohaTransferSigner`, so even
valid evidence metadata fails closed before Torii until the independent SDK,
secret-lifecycle, hash-equality, finality, and funded-live gates below pass.

## Pinned archive evidence

The assessed integration target is the official Hyperledger Iroha release
[`v2.0.0-rc.2.1-fearless-mobile-sdk.3`](https://github.com/hyperledger/iroha/releases/tag/v2.0.0-rc.2.1-fearless-mobile-sdk.3),
commit `4f8cfbdd17aa6a3b049e619f23ec02501e5297b6`, published on
2026-06-25. Its Apple bridge delivery is:

- artifact: `NoritoBridge-v2.0.0-rc.2.1-fearless-mobile-sdk.3.xcframework.zip`
- SHA-256: `dc944af3dc98d37d349b9f95fe25b9e4a920f095db58adbcccc6354fc28ada4b`
- release-manifest size: `392660196` bytes
- 20 ZIP entries, `1396110349` expanded bytes, maximum entry `704780504`
  bytes, and expansion ratio `3.556`
- published slice hashes: iOS arm64
  `508b36e1ddc08d3c7488dfbb932d0e37f883908747296b6edab8465efbc3b77c`,
  simulator arm64/x86_64
  `b4ec44590205d173259f97a424702ace5d1fa70b469df578fc54a68fd2263b56`,
  and macOS arm64
  `3f13ce287c168b7103b368a67fbf22d1e1d8de0b1b345c8187fae1c206faa60a`

Independent ZIP path, entry-type, encryption, CRC, and size/ratio checks
passed. That proves bounded archive integrity only. The archive is larger than
the repository's `350000000`-byte mandatory review threshold and contains a
broad general-purpose native bridge, not a transfer-only boundary. It bundles
no LICENSE/NOTICE, SBOM, build provenance, or artifact attestation, and its Git
tag has no cryptographic signature. Source-to-binary reproducibility is not
proven.

### Release recheck on 13 December 2026

The [published SDK](https://github.com/hyperledger-iroha/iroha/releases/tag/v2.0.0-rc.2.1-fearless-mobile-sdk.3)
now serves a different archive under the same name. Its size is 393295676 bytes
and its SHA-256 is
`475035c7173fa6a3ea660ceae2c3f524089826dcfc78b2f74273aff43965919e`.
The download agrees with the distributor's current checksums and manifests.
All three libraries differ from both the original assessment above and the
tagged loader below. The original review stays pinned. Keep linkage disabled.

Run `bash scripts/check-iroha-mobile-sdk-release-assets.sh --release-dir <dir>`
on the complete download. The checker reads the ZIP without loading the bridge
and reports the archive and library hashes. A mismatch with either set of
reviewed identities fails the command. For other tags the command only checks
distribution integrity. CI adds `--unlinked`: it accepts exactly the replacement
archive recorded in `artifact.unapprovedReplacement`, only while linkage is
disabled, and says that it is not approved. Any other archive still fails. Use `--self-test` to exercise the checker offline.

## Package, platform, and binary-identity blockers

The app and the assessed `IrohaSwift` binary now both require iOS `15.0`. This
approved product-minimum alignment removes only the platform mismatch; it does
not approve SDK linkage or relax any remaining production-send blocker.

At the official tag, `IrohaSwift/Package.swift` uses a path binary target at
`../dist/NoritoBridge.xcframework`, calls `fatalError` when it is absent, and
the tag contains only a symlink placeholder rather than a remote checksum
binary target. The package therefore cannot resolve directly from the tag.
After separate materialization, a tagged source compile with Xcode 26.5 / Swift
6.3.2 still fails because public default arguments in
`SorafsReferenceValidators.swift` call the private `currentEpochSeconds()`.

The tag's `NativeBridge.swift` hard-codes these expected slice hashes:

- iOS arm64: `26bb800e9dce021ef38306caef70dbba7928dd99c6612801fb1bbc520b52b7a9`
- simulator: `d0f651e6dc837bff7e92b05c9bf1e3a2988fc6995cabee6e3aaa269a01ecd1b5`
- macOS arm64: `d1dc2069532ff760e03ebf66fdd17811d8d7fa520dcd9f9048b61bbcbcffc3e2`

None matches the corresponding published release slice. The static-linked
package path also does not establish runtime digest enforcement. A checksum
valid outer ZIP therefore cannot establish that tagged Swift source and the
loaded native objects are the same reviewed build.

## Transaction hash parity blocker

For the tagged 576-byte `swift_transfer_asset_basic` fixture, the current
native compact External-entrypoint framing produces
`9756355bec7ca04a9e95025a0f24296a02118a5bf5989cc9c2cec0612bf76201`.
Fixed-width `u64` length framing instead produces
`c072426bffe62e12fc6b94a0c37ecf4eb2a805965964ce999e5183bddc9a1ce7`,
while the official tag's Swift parity manifest still records the raw signed
bytes hash
`6cc8aa66faa4b067c44831deaf225d8637ffd6daba05b11857b69a06a6b4279b`.
Those three values are intentionally distinct.

The active local Iroha worktree contains an unpublished correction that moves
the Swift entrypoint encoders and parity tests to compact framing. It is useful
diagnostic evidence only: it is not in the official tag, does not repair the
published XCFramework's provenance, and has not produced a reviewed release.

## Protocol and live-state blockers

Taira transaction envelopes and public registry entries use the protocol UUID
`fc56984b-2be7-431d-840e-21514d1883f0`. The ledger reset configuration pins this
value in `crates/iroha_cli/src/taira_public_reset.rs` at Iroha commit
`eea7925c0634f020d37b0db2d748c6a484ddeffb`. Local wallet accounts and balances
retain their `iroha3-taira` storage key. The app accepts the UUID and `taira-testnet` as
aliases for those records. Iroha Connect v1 uses the genesis block hash for its
network ID. `https://taira.sora.org` answers for the ledger of 22 October 2026, on data
model 4, with genesis
`hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774`
(`GET /v1/accounts/capabilities` and `GET /v1/node/capabilities`, 25 December 2026).
On 23 December 2026 the same host answered for a ledger that a reset had founded the day
before, on data model 5, with genesis `hash:2536F596…EE5B#21F5`. That ledger now has its own
names under `sorafs.taira.sora.org`, and the app does not use it.
SORA Nexus runs data model 4 with genesis
`hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85`.

`IrohaPinnedLedger` pins the genesis, address prefix and data model of each network
together. The data model decides the account ID and the shape of the transaction:

- Data model 4: the address holds the public key (`testuﾛ1…`, `sorauﾛ1…`).
- Data model 5, which no pinned ledger uses yet: the address is a digest of the key (`testQ…`), so nothing can read a key
  from it, and a signed transaction carries the signer's key in `authority_witness`.

The app reads both capability routes before it shows a balance, sends an address or signs,
and stops when any of the three values differs. A payment also stops when the node reports an
unknown transaction schema; balances and history do not. One network's format is never signed for the
other. An address in the other format is refused as a recipient with its own message, and a
payment in progress keeps its record when both addresses change format.

After a network reset or migration, change `IrohaPinnedLedger` once: the genesis, and the
data model if it changed. Then run `IrohaAccountIDTests`, `IrohaPaymentFormatTests` and the
Connect vectors. The tests of a first payment on data model 5 skip themselves until a pinned
ledger uses it.

The canonical public XOR definition is
`6TEAJqbb8oEPmLncoNiMRbLEK6tw`, alias `xor#universal`, with fixed scale `9`.
The registry and canonical-XOR balance validation now agree with the read-only
public catalogue response. Missing or different canonical XOR scales are
rejected. The other definition `61CtjvNd9T3THAR65GsMVHr82Bjc` remains a distinct
asset; the old tagged send fixture is not evidence for sending canonical XOR.

The wallet uses the pinned Torii REST origin. Its no-redirect transport
rejects partial routed responses before decoding balances or status. The
independent public verification tools use native MCP.

The read-only catalogue was rechecked on 2026-10-28 through native Torii MCP
`iroha.assets.definitions` at `https://taira.sora.org/v1/mcp`, filtering the exact
canonical definition. It returned one item, `next_cursor: null`, alias
`xor#universal` and `spec.scale: 9`. The complete JSON-RPC response SHA-256 is
`42e299356c14e4621c5d940bb609ace2c43f6723ab0809fc1bd6461e09268913`.
The manifest's `historicalReadOnlySDK*` and `historicalLiveTairaNodeCommit`
fields retain the 2026-08-20 SDK/node assessment; they are not current deployment
identity or approval. Live signing-chain compatibility remains unproven,
regardless of the now-correct configured UUID and read-only asset scale.

Production Send remains disabled. An unavailable fee now raises a typed
estimation error. The injected Taira adapter verifies the live deployment,
definition, scale and fee parameters. On data model 5 it also reads whether the
ledger holds the sender's key (`controller.status` of `GET /v1/accounts/{id}`).
An account's first transaction writes the key and pays 143 gas more, so its fee
is 0.01715 XOR instead of 0.01, and the node refuses a lower limit. Before
accessing the selected key it
checks paginated global XOR holdings against the amount plus the fee.
A repeated cursor, another owner or duplicate global balance fails closed.
The Torii transport rejects partial routed pages. Wallet balance and history
still require independent checks of cursor pagination and account binding.
Authoritative fee resolution and SDK transaction compatibility remain unproven.
None of these transport fixes approves the blocked signing SDK or release.

## Secret and submission-integrity blockers

`IrohaTransferSigningRequest` carries only public payment data. Fee estimation
and disabled signers require no wallet secret. The staged Taira adapter checks
the fee policy, re-decodes the payload and requests a signature over its hash.
The selected key must match that request. The existing mnemonic provider still
returns a Swift `String` whose copies cannot be reliably zeroized. A production
adapter needs a reviewed, minimal-lifetime secret boundary, local key/account
binding, best-effort cleanup of every mutable copy, and explicit acceptance of
any provider-owned residual copy.

The disabled submission path checks the canonical ledger origin, genesis and
prefix before an injected signer may sign. The locally supplied hash must match
both receipt hashes and any legacy alias. Only a matching global, state-resolved
`Applied` result above height zero returns success. Ambiguous writes stay pending
across retries, and the wallet reconciles them before unlocking a key or
repeating a payment. Before posting, the client writes a protected reservation keyed
by the payment digest. A matching response adds the receipt hashes to that
reservation. Settlement rechecks those hashes on both initial and resumed
requests. A lost or conflicting receipt, including older records containing
only a local hash, cannot turn into a successful payment on a later status
check. A globally applied payment with no verified receipt stays reserved for
manual review, even if a later response contradicts that status. For payments
outside that hold, only a verified application or a definitive state rejection
or expiry clears the reservation. The client never resubmits to recover a receipt.

These checks cannot prove that a signer computed the canonical
hash of the signed bytes. Production still requires independent parity, receipt
agreement, and separately recorded accepted plus finalized status.

The December 12 simulator funded Taira broadcast at block 21708 exercised
the injected adapter before these additional checks. It cannot certify the
published SDK. The production manifest tracks the SDK separately. Its
accepted plus finalized status evidence, mainnet broadcast, provenance and
hardware review are still required before release.

## Enforced blocker

The machine-readable state is
`config/iroha-production-send-readiness.json`. The blocker code remains
`apple_xcframework_review_and_materialization_required`. Run the executable
gates directly:

```bash
./scripts/test-iroha-production-send-readiness-audit.sh
./scripts/audit-iroha-production-send-readiness.sh
```

The audit fails if the manifest changes without review, Nexus becomes enabled
by default, the unavailable signer is replaced or bypassed, the enforced iOS
15 product minimum drifts, an IrohaSwift or NoritoBridge dependency/binary is
added, the
configured canonical chain/asset contract, secret-lifetime, fee or settlement checks regress,
negative signer tests disappear, the exact four-field wallet-smoke metadata
boundary weakens, or exact evidence markers drift.

`check-iroha-mobile-sdk-release-assets.sh` proves release-asset integrity only.
It does **not** make Iroha send production-ready. The unavailable signer and
disabled Nexus default must remain until every manifest exit criterion and the
funded live evidence gates pass in a newly reviewed release.
