# frozen_string_literal: true

require "zip"
require "tmpdir"
require "fileutils"

# Local fixtures only: validate the library used by Fastlane without credentials,
# downloaded archives, signing, or publication actions.
raise "patched rubyzip required" if Gem::Version.new(Zip::VERSION) < Gem::Version.new("3.4.0")

Dir.mktmpdir("fearless-zip-regression-") do |root|
  archive = File.join(root, "fixture.zip")
  destination = File.join(root, "extract")
  sibling = File.join(root, "extract-sibling")
  FileUtils.mkdir_p([destination, sibling])
  contents = {
    "valid.txt" => "ordinary archive content",
    "../outside.txt" => "must not escape",
    "../extract-sibling/outside.txt" => "must not pass a shared-prefix boundary"
  }
  Zip::OutputStream.open(archive) do |stream|
    contents.each do |name, body|
      stream.put_next_entry(name)
      stream.write(body)
    end
  end
  Zip::File.open(archive) do |zip|
    # Explicit names are the path that older rubyzip versions did not confine.
    zip.each { |entry| entry.extract(entry.name, destination_directory: destination) }
    raise "valid archive read changed" unless zip.read("valid.txt") == contents.fetch("valid.txt")
  end
  raise "valid extraction failed" unless File.read(File.join(destination, "valid.txt")) == contents.fetch("valid.txt")
  raise "parent traversal escaped" if File.exist?(File.join(root, "outside.txt"))
  raise "prefix traversal escaped" if File.exist?(File.join(sibling, "outside.txt"))
end

puts "Archive dependency regression passed: valid read/extraction, parent and shared-prefix traversal rejection"
