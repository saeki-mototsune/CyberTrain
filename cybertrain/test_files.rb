# Which files of an application are its tests (docs/design.md D83): shared by gen
# (Gen::TestScan) and `cybertrain test`, so the two never disagree. No
# requires: the CLI loads it without the generator.
module Cybertrain
  module TestFiles
    HELPER = "test/test_helper.rb".freeze
    # The base class of the system tests (Rails' file): loaded with the
    # support files, never run as a test file of its own.
    SYSTEM_BASE = "test/application_system_test_case.rb".freeze
    # The system tests' directory: `cybertrain test` runs its files only
    # when they are named (`bin/rails test` leaves them to test:system).
    SYSTEM_DIR = "test/system/".freeze

    # "test/models/article_test.rb", ... under root: every
    # test/**/*_test.rb and every test/*.rb except test/test_helper.rb and
    # test/application_system_test_case.rb, never a file under
    # test/support/ or test/fixtures/; sorted.
    def self.list(root)
      out = Array.new(0) { "" }
      walk(root, "test", out)
      picked = Array.new(0) { "" }
      out.each do |rel|
        next if rel == HELPER || rel == SYSTEM_BASE
        next if rel.start_with?("test/support/") || rel.start_with?("test/fixtures/")

        top = rel.index("/", 5).nil?
        picked << rel if top || rel.end_with?("_test.rb")
      end
      picked.sort
    end

    # test/support/**/*.rb under root, sorted, then
    # test/application_system_test_case.rb when there is one.
    def self.support_files(root)
      out = Array.new(0) { "" }
      walk(root, "test/support", out)
      sorted = out.sort
      sorted << SYSTEM_BASE if File.file?("#{root}/#{SYSTEM_BASE}")
      sorted
    end

    # Appends every .rb file under root/rel (as "rel/..."), depth first.
    def self.walk(root, rel, out)
      dir = "#{root}/#{rel}"
      return nil unless File.directory?(dir)

      Dir.children(dir).sort.each do |entry|
        child = "#{rel}/#{entry}"
        if File.directory?("#{root}/#{child}")
          walk(root, child, out)
        elsif entry.end_with?(".rb")
          out << child
        end
      end
      nil
    end
  end
end
