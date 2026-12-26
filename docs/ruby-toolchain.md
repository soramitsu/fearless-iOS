# Maintained Ruby build tooling

Use Ruby **4.0.7** (`.ruby-version`) and Bundler **4.0.23**. The Gemfiles also
permit the maintained Ruby 3.4 series. Install the reviewed Bundler once in that
interpreter's gem home, then run:

```sh
gem install bundler -v 4.0.23 --no-document
scripts/ruby-bundle.sh install
scripts/ruby-bundle.sh exec ruby scripts/test-ruby-toolchain.rb
scripts/ruby-bundle.sh exec pod install --deployment
scripts/ruby-bundle.sh --fastlane install
scripts/fastlane.sh --version
```

The wrapper selects the repository's root or Fastlane Gemfile, requires the
exact Bundler, verifies the vendored source, and enforces frozen resolution.
It rejects macOS system Ruby and never chooses a global CocoaPods installation.
An explicit `BUNDLE_PATH` may relocate the gems; otherwise they live in ignored
`vendor/bundle`. Local development and CI use this same entry point. GitHub
Actions pins the Ruby setup action by commit; Jenkins agents must provision the
interpreter and Bundler before bootstrap.

## CocoaPods Core compatibility patch

CocoaPods 1.17.0 still requires Core 1.17.0, whose published gem constrains
ActiveSupport below 8. Rails 7.2 is no longer maintained. We retain all **44**
upstream runtime/license/documentation files byte for byte and carry only two
gemspec constraint changes in `vendor/cocoapods-core`:

- ActiveSupport `>= 8.1.4, < 8.2` instead of `>= 5.0, < 8`.
- Ruby `>= 3.4` instead of `>= 2.6`.

The app locks ActiveSupport **8.1.4.1** and CocoaPods **1.17.0**. Both Ruby bundles lock Addressable **2.10.0**. This is a
repository-maintained compatibility fork, not an upstream claim of support.
The MIT license is included. `fearless-source.json` records the exact source
commit, upstream gem SHA-256 and every vendored file hash. The verifier rejects
changed, missing, additional and symlinked files before evaluating the gemspec.
Registry gems in both lockfiles carry Bundler checksums.

Upstream source: [Core 1.17.0](https://github.com/CocoaPods/Core/tree/f14b9a21f3aacd771c1eb9b099910d33a6d2cce0).
Maintenance policies: [Ruby](https://www.ruby-lang.org/en/downloads/branches/)
and [Rails/ActiveSupport](https://rubyonrails.org/maintenance).

## Qualification and updates

The Core 1.17.0 upstream suite passed all 1,314 specifications / 2,400
requirements with ActiveSupport 8.1.4 under Ruby 4.0.7. Its fixture Git
repositories were initialized as required by its own CI; only the test HTTP
server bind was restricted to loopback. The reviewed runtime source is
unchanged. The actual wallet's 12 Podfile dependencies / 15 installed pods
complete installation and repeat deployment-mode installation. Pod versions,
source pins and checksums are unchanged; only the CocoaPods generator version
changes in `Podfile.lock`.

Keep the source manifest, exact dependency constraints and lockfiles together
when upgrading. Compare the vendored runtime bytes with the official gem,
rerun upstream specs and local contract tests, run the real pod deployment
install, then build/test the consuming wallet. Retire this compatibility fork
when upstream accepts a maintained ActiveSupport line. Do not reinstall the
legacy Ruby 2.6/ActiveSupport 6.1/Bundler 1.17 graph as a rollback; revert an
individual tool update only to a still-maintained, qualified graph.
