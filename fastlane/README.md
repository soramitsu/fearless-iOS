# Fearless TestFlight release lanes

This configuration publishes only a pre-audited production archive and then
verifies the exact build's internal TestFlight assignment. It does not create
or modify external groups, public links, testers, signing assets, or API keys.

## One-time authentication

Preferred: create an App Store Connect API key with App Manager or Admin access,
keep its `.p8` file outside this repository, and copy `.env.example` to the
ignored `fastlane/.env`. Fill in the key ID, optional issuer ID, key path, and
tester email. The tester email is never written to a receipt; only its SHA-256
digest is retained.

An Apple-ID session is supported as a fallback by setting both `FASTLANE_USER`
and `FASTLANE_SESSION`. Generate the session with `fastlane spaceauth`. A future
binary upload also requires `FASTLANE_APPLE_APPLICATION_SPECIFIC_PASSWORD` for
Transporter; that password alone cannot perform or verify group assignment.
Xcode's signed-in session is not reusable by Fastlane.
Set `FASTLANE_ITC_TEAM_ID` as well when the Apple account belongs to multiple
App Store Connect teams, so unattended runs cannot stop at a team prompt.

The wrapper uses the separate, frozen `fastlane/Gemfile.lock` and requires
reviewed Fastlane **2.241.1**. Use Ruby **4.0.7** from `.ruby-version` (Ruby 3.4
is also permitted) and Bundler **4.0.23**. The system Ruby and global Homebrew
Fastlane are not selected implicitly.

```sh
gem install bundler -v 4.0.23 --no-document
scripts/ruby-bundle.sh --fastlane install
scripts/fastlane.sh --version
```

The root CocoaPods and Fastlane bundles share the maintained interpreter and
Bundler policy but retain separate lockfiles. `scripts/ruby-bundle.sh` fixes the
Gemfile and frozen mode; `scripts/fastlane.sh` checks the actual Fastlane version
before forwarding a lane. An explicit `FASTLANE_BIN` can select an independently
reviewed executable or adapter; its version must still match. See
[`docs/ruby-toolchain.md`](../docs/ruby-toolchain.md) for bootstrap and source
verification.

Fastlane 2.241.1 supports rubyzip 3.4 or newer; the lock resolves **3.7.0**, fixing
[GHSA-47m2-wp7j-p9vc](https://github.com/rubyzip/rubyzip/security/advisories/GHSA-47m2-wp7j-p9vc).
Downgrading Fastlane to 2.238.0 restores its rubyzip `< 3` constraint and reopens
the archive traversal finding. See the [upstream Fastlane release](https://github.com/fastlane/fastlane/releases/tag/2.241.1).

## Finish the already uploaded build

Use this after an accepted upload of `4.2.0 (2026.10.1)` if finalization needs
retry. It waits for that exact build, rejects invalid
processing state or any existing external assignment, resolves an exact
internal group that already contains the configured tester, assigns the build,
re-reads App Store Connect, and writes a mode-0600 publication receipt.

```sh
scripts/fastlane.sh ios finalize_existing \
  version:4.2.0 \
  build:2026.10.1
```

If the tester belongs to more than one internal group, set
`TESTFLIGHT_INTERNAL_GROUP_ID` to the exact internal group ID. Group names are
never accepted as identifiers.

## Publish a new audited archive

The lane refuses to upload if the exact version/build already exists. It checks
the archive tree against the signed audit, exports and verifies the IPA identity,
uploads without Pilot group matching, immediately records Apple's accepted
upload, waits for processing, then invokes the same strict internal finalizer.

```sh
TESTFLIGHT_ARCHIVE=/absolute/path/fearless.xcarchive \
TESTFLIGHT_SIGNED_AUDIT=/absolute/path/signed-archive-audit.json \
scripts/fastlane.sh ios publish_archive \
  version:4.2.0 \
  build:2026.10.1
```

Receipts live under `build/upload/<version>-<build>-<commit>/`. The original
signed-archive and upload receipts remain immutable; finalization writes a
separate receipt containing their SHA-256 digests.

## Contract tests

```sh
bash scripts/test-fastlane-testflight-contract.sh
```

The contract script uses Minitest from the root bundle and the reviewed Fastlane
bundle (or explicit `FASTLANE_BIN` adapter). It checks the version guard and lists lanes
without invoking them. Run the archive regression in the separate locked bundle:

```sh
scripts/ruby-bundle.sh --fastlane exec ruby fastlane/spec/archive_dependency_test.rb
```

On 2026-10-23, the bundle installed frozen under Ruby 4.0.7; Fastlane/Spaceship/IPA
analyser loading, wrapper version checks, lane listing, and the local archive
regression passed. These checks do not qualify a signed archive or an upload.
