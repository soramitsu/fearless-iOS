# TonAPI

The tonapi.io REST client used for TON balances, jettons, history, emulation and sending.
It is generated in this repository and replaces `tonkeeper/ton-api-swift` 0.1.7, which has no
licence file (all rights reserved). Owner's order, 2026-11-07: "don't use any closed source
libraries. make everything you need here in this repo, open source".

## Sources

- `openapi/openapi.yml`: the tonapi OpenAPI specification from
  [tonkeeper/opentonapi](https://github.com/tonkeeper/opentonapi) `api/openapi.yml`, MIT
  (`openapi/LICENSE`). SHA-256 `e3f4f6af412fe28e4b7d2ef889a703beaa4c7f929a39b8631f237552b7227c88`.
  ton-api-swift 0.1.7 generated from the same file with one more `enum` list, the one of
  `JettonVerificationType` (`0fc4985f…de752`). Content:
  - opentonapi `57f3549abe6e39376fa3f325250bde723bfcf644` (2023-12-22) as the base;
  - definitions opentonapi added later: `/v2/status` and `ServiceStatus` (`8e84bfb3ed`, `df80dae3e9`,
    2024-02-08), `ReducedBlock` (`3b5624c599`, 2024-06-24), and the jetton transfer payload
    endpoint, `JettonTransferPayload` and the jetton balance `extensions`/`lock` fields
    (`6cae372466`, 2024-07-31);
  - six string fields without their `enum` lists (`auction_type` twice, `dex`, the inscription
    `type`, `compiler` and `JettonVerificationType`), so a value tonapi adds later still decodes.
    `JettonVerificationType` lost its list on 2026-12-31: tonapi.io had added "graylist", and one
    jetton with that label made the whole jetton answer unreadable.
- `Sources/TonAPI/Client.swift` and `Types.swift`: output of Apple's
  [swift-openapi-generator](https://github.com/apple/swift-openapi-generator) 0.3.1 (Apache-2.0)
  with `--mode types --mode client`, built at the dependency revisions in
  `scripts/deps/tonapi-generator/Package.resolved`. `scripts/deps/tonapi-generator/postprocess.py`
  then drops the required `Action._type` property, so an action kind tonapi adds later cannot
  fail a whole history page.

## Verification (2026-12-31)

The regenerated `Client.swift` (SHA-256 `f19c75bb…301c1`) is byte-identical to the file in
ton-api-swift 0.1.7. The post-processed `Types.swift` (SHA-256 `14ddabfa…c2dd`) was byte-identical
too (`9bd3f098…61514`, checked on 2026-11-07) until `JettonVerificationType` became a plain string.
That type is the only difference.

Rerun the check with `scripts/deps/regenerate-tonapi.sh`. It downloads the generator and its
dependencies from GitHub and fails if the committed sources differ from fresh output.
