require "fileutils"
require "tmpdir"
require "zip"

# Regression for CVE-2026-85396: a shared path prefix is not containment.
Dir.mktmpdir("fearless-zip-security-") do |root|
  destination = File.join(root, "upload")
  sibling = File.join(root, "upload_backup")
  FileUtils.mkdir_p([destination, sibling])
  archive = File.join(root, "fixture.zip")
  Zip::File.open(archive, create: true) do |zip|
    zip.get_output_stream("inside.txt") { |stream| stream.write("safe fixture") }
    zip.get_output_stream("../upload_backup/owned.txt") { |stream| stream.write("escaped") }
  end
  Zip::File.open(archive) do |zip|
    zip.each { |entry| entry.extract(destination_directory: destination) }
  end
  abort "Safe archive entry was not extracted" unless File.read(File.join(destination, "inside.txt")) == "safe fixture"
  abort "Archive escaped to a sibling directory" if File.exist?(File.join(sibling, "owned.txt"))
end
puts "[zip-extraction-security] PASS: legitimate entries extract; sibling traversal is rejected"
