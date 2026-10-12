# I1 review continuation — 2026-10-12

The contained I1 review fixes are implemented through `96ec39cdd`. The 16
reported findings include duplicates: 13 are resolved, one is partially
mitigated, and two remain open for IK-4. This is not release approval. The
original review covered `08a595f26..eda040dc4`; twelve subsequent commits
contain the fixes, and this continuation adds a history recovery UI regression
test and makes the outstanding release gate explicit.

## Finding dispositions

Numbers preserve the order of the original I1 workflow report.

| # | Finding | Disposition and evidence |
| --- | --- | --- |
| 1 | Drive backup treats Solana as a replaced chain account | Resolved in `59657c5fd`: classify phrase-derived Solana and check whether the actual backup derives its public key. `GoogleDriveWalletBackupTests` covers matching and omitted accounts. |
| 2 | First Substrate migration failure silently sets aside saved contacts and sessions | Partially mitigated in `5fcdbcd66` and `d6f290b91`: retry readable failures once before setting aside the original store. `SubstrateStorageMigrationSafetyTests` proves retry success keeps the contacts and creates no archive. Retained-data restoration and reevaluation remain IK-4. |
| 3 | Replacing a per-network account loses the previous account's index | Resolved in `feea27283`: retain the previous row as a selectable alternative. `StoredChainAccountRecordsTests` imports a second account, switches back and exports the original key. |
| 4 | Native-TON and EVM-only wallets get unusable BTC/SOL setup rows | Resolved in `ac03298df`: only eligible wallets get setup; other wallets receive a localized route to wallet management. `ChainAssetListTests` and `PortfolioVisibilityPolicyTests` cover these wallet types. |
| 5 | Direct upgrades change the previously displayed per-chain address | Resolved in `8288ce247` and `96ec39cdd`: preserve the pre-ecosystem interpretation when migrating a store that never ran the ecosystem release line. `PerChainAccountUpgradeContinuityTests` and `HistoricalUserStoreUpgradeTests` cover shipped store models. |
| 6 | Solana causes a false replaced-key warning on Backup | Resolved; duplicate of #1. |
| 7 | BTC/SOL setup remains visible after an unsupported-wallet error | Resolved; duplicate of #4, with a working wallet-list action and the contract's zero-row rule. |
| 8 | SOL/BTC history has no working explorer fallback | Resolved in `5479edf61`: use the address explorer for each network and suppress futile Retry when history is unsupported. `WalletTransactionHistoryTests` covers explorer identity and the transition back to a retryable provider failure. |
| 9 | Setup and recovery dialogs are hard-coded English | Resolved in `ac03298df`: route copy through localized resources in all nine shipped locales. `testUniversalSetupCopyIsTranslatedInEveryShippedLocale` checks parity. |
| 10 | Solana recovery opens the unrestricted chain import form | Resolved in `7ac4575f6`: use the wallet phrase flow, including the network-issues entry. `AccountImportTests` covers both routes. |
| 11 | Unshown-wallet notice lacks authenticated raw emergency export | Open: IK-4, addendum U0.4. Ordinary import is insufficient. |
| 12 | Exporting only some seeds marks the whole wallet backed up | Resolved in `c6497b873`: report omitted accounts, offer JSON export, and never set the backup flag for an incomplete export. `VerifiedSeedExportReaderTests` covers partial and complete exports. |
| 13 | Drive restore omits Solana without identifying it | Resolved; duplicate of #1, including the Solana name and Base58 address in the omission notice. |
| 14 | Saving a stale wallet copy reverses an explicit account switch | Resolved in `feea27283`: return and publish the account currently in use. `testStaleWalletCopy_whenSavedAfterAnExplicitSwitch_thenTheSaveReturnsTheSwitchedAccount` covers the persisted and returned values. |
| 15 | SPL send always selects an underfunded associated token account | Resolved in `31d21bab6`: prefer a token account that covers the amount; explain a balance split across accounts. `SolanaSendServiceTests` verifies a send from the funded secondary account. |
| 16 | Retained records have no U0.3/U0.4 restoration or export exit | Open: duplicate of the remaining portion of #2 and #11. IK-4 owns the exits. |

## Validation

- Recovered final iOS 27.0 Debug run at `96ec39cdd`: 2,347 unit tests,
  59 skipped, zero failures. The separate integration target ran 20 tests,
  all skipped. The result ended with `EXIT 0`; skipped cases are not evidence
  of device or live-network qualification.
- The I1 integration before review fixes had also passed 18 local-chain BTC/SOL
  cases. No transaction was submitted to a real network during this continuation.
- Continuation on iOS 26.5 Debug: 852 tests across the 23 review and MainTabBar
  classes, two fixture-gated skips, zero failures. The build was limited to two
  compile jobs to share the host with other projects.
- The added history recovery UI regression and MainTabBar suite passed on
  iOS 27.0: 99 tests, no failures or skips.
- The iOS 18.1 check was attempted on a fresh dedicated simulator, but no tests
  started. Simulator boot/spawn services became unresponsive on the shared
  host; the run was interrupted after 204 seconds. This older-runtime UI gate
  remains pending and must be rerun before release.
- Local continuation logs and result bundles are under
  `build/reports/i1-review-20261012/`. `evidence.json` records source identities,
  log hashes, counts and the interrupted run; generated logs remain untracked.

## Next iOS package: IK-4

Complete the retained-data and emergency-key-access paths before claiming I1
recovery acceptance. The registered `RetainedDataRestore` module and
`RetainedSubstrateContactSalvage` are still placeholders.

1. Replace startup's install/update dead ends with localized recovery actions;
   healthy wallets must remain usable when another record cannot open.
2. Gate access to the exact stored recovery material with the existing PIN or
   biometrics, including records that current validators cannot interpret.
3. Reevaluate retained archives on startup, offer reversible restoration under
   Profile, and salvage contacts with read-only access to the original archive.
4. Prove crash recovery, authentication, byte-preserving archive/restore and
   startup behavior with shipped-store fixtures. Preserve every archived key.

IK-13 separately still requires the sr25519 known-answer suite on a physical
iPhone. Release-configuration, distribution-signed upgrade and final release
qualification remain separate gates in the release checklist.
