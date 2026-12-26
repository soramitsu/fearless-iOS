#!/usr/bin/env ruby
require 'minitest/autorun'
require 'cocoapods'
require 'tmpdir'
require 'fileutils'
require 'open3'
require_relative 'deps/verify-ruby-source'

class RubyToolchainTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)

  def test_reviewed_versions_and_actual_local_core_are_loaded
    assert_equal '1.17.0', Pod::VERSION
    assert_equal '8.1.4.1', ActiveSupport::VERSION::STRING
    assert_equal File.join(ROOT, 'vendor/cocoapods-core'), Gem.loaded_specs.fetch('cocoapods-core').full_gem_path
    assert_equal 45, FearlessRubySource.verify(ROOT)
  end

  def test_source_mutations_extra_files_and_symlinks_are_rejected
    Dir.mktmpdir('fearless-ruby-source-') do |temporary|
      FileUtils.mkdir_p(File.join(temporary, 'vendor'))
      FileUtils.cp_r(File.join(ROOT, 'vendor/cocoapods-core'), File.join(temporary, 'vendor'))
      target = File.join(temporary, 'vendor/cocoapods-core/lib/cocoapods-core.rb')
      original = File.binread(target)
      File.write(target, original + "\n# unexpected edit\n")
      assert_raises(RuntimeError) { FearlessRubySource.verify(temporary) }
      File.binwrite(target, original)
      extra = File.join(File.dirname(target), 'unexpected.rb')
      File.write(extra, 'raise "unexpected source"')
      assert_raises(RuntimeError) { FearlessRubySource.verify(temporary) }
      File.unlink(extra)
      File.unlink(target)
      assert_raises(RuntimeError) { FearlessRubySource.verify(temporary) }
      File.binwrite(target, original)
      File.symlink(target, extra)
      assert_raises(RuntimeError) { FearlessRubySource.verify(temporary) }
      File.unlink(extra)
      manifest_path = File.join(temporary, 'vendor/cocoapods-core/fearless-source.json')
      manifest = JSON.parse(File.read(manifest_path))
      manifest['revision'] = '0' * 40
      File.write(manifest_path, JSON.generate(manifest))
      assert_raises(RuntimeError) { FearlessRubySource.verify(temporary) }
    end
  end

  def test_real_podfile_and_lock_retain_the_dependency_contract
    podfile = Pod::Podfile.from_file(Pathname.new(File.join(ROOT, 'Podfile')))
    lock = Pod::Lockfile.from_file(Pathname.new(File.join(ROOT, 'Podfile.lock')))
    assert_equal '1.17.0', lock.cocoapods_version.to_s
    assert_equal lock.dependencies.map(&:root_name).uniq.sort, podfile.dependencies.map(&:root_name).uniq.sort
    assert_includes podfile.dependencies.map(&:root_name), "R.swift.Library"
    refute_includes podfile.dependencies.map(&:root_name), "SwiftFormat"
    assert_equal '121f5a82bf8d999b5954019ea06811c0922c08c4', lock.checkout_options_for_pod_named('SoraKeystore').fetch(:commit)
    assert_equal lock, Pod::Lockfile.new(lock.to_hash)
  end

  def test_specification_round_trip_and_indifferent_metadata
    spec = Pod::Specification.new do |value|
      value.name = 'Fixture'
      value.version = '1.2.3'
      value.summary = 'Local fixture'
      value.source = { git: 'https://example.invalid/Fixture.git', tag: '1.2.3' }
      value.dependency 'Dependency', '~> 2.0'
    end
    restored = Pod::Specification.from_json(spec.to_json)
    assert_equal spec.to_hash, restored.to_hash
    assert_equal ['Dependency'], restored.dependencies.map(&:name)
    metadata = Pod::Source::Metadata.new(min: '1.17.0', prefix_lengths: [1, 1, 1])
    assert_equal metadata.to_hash[:min], metadata.to_hash['min']
    assert metadata.compatible?('1.17.0')
    refute metadata.compatible?('1.16.2')
    assert_equal ['2', '2', '2', 'DfPodTest', '4.0.1'], metadata.path_fragment('DfPodTest', '4.0.1')
  end

  def test_wrapper_ignores_external_gemfile_and_forces_frozen_mode
    environment = { 'BUNDLE_GEMFILE' => '/nonexistent/foreign/Gemfile', 'BUNDLE_FROZEN' => 'false' }
    output, error, status = Bundler.with_original_env do
      Open3.capture3(environment, 'bash', File.join(ROOT, 'scripts/ruby-bundle.sh'),
        'exec', 'ruby', '-e', 'puts ENV.fetch("BUNDLE_GEMFILE"); puts ENV.fetch("BUNDLE_FROZEN"); puts Bundler::VERSION')
    end
    assert status.success?, error
    assert_equal [File.join(ROOT, 'Gemfile'), 'true', '4.0.23'], output.lines.map(&:strip)
  end

  def test_macos_system_ruby_is_rejected_before_dependency_execution
    skip 'macOS system Ruby is not installed' unless File.executable?('/usr/bin/ruby')
    _output, error, status = Open3.capture3({ 'PATH' => '/usr/bin:/bin', 'RUBYOPT' => nil },
      'bash', File.join(ROOT, 'scripts/ruby-bundle.sh'), 'exec', 'pod', '--version')
    refute status.success?
    assert_includes error, 'Use maintained Ruby 3.4 or 4.0'
  end

  def test_frozen_wrapper_rejects_changed_dependencies_without_rewriting_lock
    Dir.mktmpdir('fearless-ruby-frozen-') do |temporary|
      %w[scripts/deps vendor].each { |name| FileUtils.mkdir_p(File.join(temporary, name)) }
      %w[Gemfile Gemfile.lock scripts/ruby-bundle.sh scripts/deps/verify-ruby-source.rb].each do |name|
        FileUtils.cp(File.join(ROOT, name), File.join(temporary, name))
      end
      FileUtils.cp_r(File.join(ROOT, 'vendor/cocoapods-core'), File.join(temporary, 'vendor'))
      File.open(File.join(temporary, 'Gemfile'), 'a') { |file| file.puts 'gem "logger", "0.0.0"' }
      lock = File.binread(File.join(temporary, 'Gemfile.lock'))
      output, error, status = Bundler.with_original_env do
        Open3.capture3({ 'BUNDLE_FROZEN' => 'false' }, 'bash',
          File.join(temporary, 'scripts/ruby-bundle.sh'), 'install')
      end
      refute status.success?
      assert_match(/frozen/i, output + error)
      assert_equal lock, File.binread(File.join(temporary, 'Gemfile.lock'))
    end
  end
end
