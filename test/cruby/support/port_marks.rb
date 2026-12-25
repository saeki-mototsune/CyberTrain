require "tmpdir"
require "fileutils"
require "cybertrain/cli/port/source"

# Applications for the tests of `cybertrain port` that say on each line which
# rules it falls under: `delegate :name, to: :user #> ruby.delegate`.
module PortMarks
  MARK = /#>(.*)$/

  # Writes +files+ (path => text) and gives the block a Source over them.
  def self.with_application(files)
    Dir.mktmpdir do |root|
      files.each do |path, text|
        full = File.join(root, path)
        FileUtils.mkdir_p(File.dirname(full))
        File.write(full, text)
      end
      yield Cybertrain::CLI::Port::Source.new(root)
    end
  end

  # ["app/models/a.rb:3 ruby.delegate", ...], sorted.
  def self.of_files(files)
    files.flat_map do |path, text|
      text.each_line.with_index(1).flat_map do |line, number|
        line[MARK, 1].to_s.split.map { |rule| "#{path}:#{number} #{rule}" }
      end
    end.sort
  end

  def self.of_findings(findings)
    findings.map { |finding| "#{finding.path}:#{finding.line} #{finding.rule.id}" }.uniq.sort
  end

  # The rules whose id begins with +area+ that no line of +applications+ has.
  def self.missing(area, *applications)
    marked = applications.flat_map { |files| of_files(files).map { |mark| mark.split.last } }
    Cybertrain::CLI::Port::Rules::ALL.keys.select { |id| id.start_with?(area) } - marked
  end
end
