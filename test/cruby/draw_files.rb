require "cybertrain/test"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# The files `draw(:name)` draws (docs/design.md D271) in a gen that CRuby
# runs, as `cybertrain gen`, the CRuby tests and the development server start
# it: each run is a process of its own, so what one run left behind is seen.

ROOT = File.expand_path("../..", __dir__)

class DrawFilesTest < Cybertrain::Test::Case
  # What bin/gen.rb of an application is up to its routes, then the table.
  GEN = <<~RUBY.freeze
    require "cybertrain/generator"
    require_relative "../gen/route_files"
    require_relative "../config/routes"
    Cybertrain::Routes.specs.each { |spec| puts "\#{spec.verb} \#{spec.pattern}" }
  RUBY

  def self.application(files)
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        { "bin/gen.rb" => GEN, "config/routes.rb" => "Rails.application.routes.draw { draw :admin }\n" }
          .merge(files).each { |path, text| write(path, text) }
        yield
      end
    end
  end

  def self.write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  def self.gen
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-EUTF-8", "-I#{ROOT}", "bin/gen.rb")
    [out, err, status.exitstatus]
  end

  GOOD = "get \"a\", to: \"x#a\"\n".freeze

  test "a clone without gen/ draws" do
    application("config/routes/admin.rb" => GOOD) { assert_equal ["GET /a\n", "", 0], gen }
  end

  test "a file that is broken is named with its line, and draws once it is corrected" do
    ["get \"a\", to: (\n", "FOO = \"z\"\n", "class Foo\nend\n", "end\n"].each do |broken|
      application("config/routes/admin.rb" => GOOD) do
        assert_equal 0, gen[2]
        write("config/routes/admin.rb", "#{GOOD}#{broken}")
        _out, err, status = gen
        assert_equal 1, status
        assert_includes err, "config/routes/admin.rb:2: "
        write("config/routes/admin.rb", GOOD)
        assert_equal ["GET /a\n", "", 0], gen
      end
    end
  end

  test "a broken copy in gen/ stops nothing, nor does a broken file that nobody draws" do
    files = { "config/routes/admin.rb" => GOOD, "config/routes/old-admin.rb" => "get (\n",
              "gen/route_files.rb" => "(\n", "gen/routes/admin.rb" => "(\n" }
    application(files) { assert_equal ["GET /a\n", "", 0], gen }
  end

  test "a file's own paths are those of config/routes" do
    admin = "require_relative \"words/list\"\nget File.basename(__dir__), to: \"x#\#{WORD}\"\n"
    files = { "config/routes/admin.rb" => admin,
              "config/routes/words/list.rb" => "WORD = \"a\"\n" }
    application(files) { assert_equal ["GET /routes\n", "", 0], gen }
  end
end

Cybertrain::Test.run!
