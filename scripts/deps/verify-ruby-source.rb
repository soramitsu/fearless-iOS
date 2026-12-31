#!/usr/bin/env ruby
# Verify the reviewed local Core copy before Bundler evaluates its gemspec.
require 'digest'
require 'json'
require 'pathname'

module FearlessRubySource
  def self.verify(root)
    directory = Pathname.new(root).join('vendor/cocoapods-core')
    manifest = JSON.parse(directory.join('fearless-source.json').read)
    unless manifest['schemaVersion'] == 1 && manifest['version'] == '1.17.0' &&
           manifest['repository'] == 'https://github.com/CocoaPods/Core.git' &&
           manifest['revision'] == 'f14b9a21f3aacd771c1eb9b099910d33a6d2cce0' &&
           manifest['upstreamGemSha256'] == 'a9e3d0dd36ab1b48935236d77a15cad9171217f13c6010c8e2ae3c0f455daf5b'
      raise 'CocoaPods Core source identity differs from the reviewed contract'
    end
    files = manifest.fetch('files')
    actual = directory.glob('**/*', File::FNM_DOTMATCH).reject(&:directory?)
    raise 'CocoaPods Core contains a symbolic link' if directory.glob('**/*', File::FNM_DOTMATCH).any?(&:symlink?)
    names = actual.map { |path| path.relative_path_from(directory).to_s }.sort
    raise 'CocoaPods Core file inventory differs' unless names == (files.keys + ['fearless-source.json']).sort
    files.each do |name, digest|
      raise "CocoaPods Core contents differ: #{name}" unless digest.match?(/\A[0-9a-f]{64}\z/) && Digest::SHA256.file(directory.join(name)).hexdigest == digest
    end
    files.length
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    count = FearlessRubySource.verify(ARGV.fetch(0, File.expand_path('../..', __dir__)))
    puts "[ruby-source] Verified #{count} CocoaPods Core files"
  rescue StandardError => error
    warn "[ruby-source] #{error.message}"
    exit 1
  end
end
