# `cybertrain generate task feeds rebuild prune`: writes lib/tasks/feeds.rake
# (`namespace :feeds` with a `desc` and an empty `task` per action, as
# Rails' `generate task` does) and test/tasks/feeds_test.rb (one test per
# action, running it with Cybertrain::Tasks.invoke). `spin run gen` turns
# the .rake file into gen/tasks/feeds.rb (Gen::TaskScan, docs/design.md
# D141), and the binary runs a task as `./<app> feeds:rebuild ARGS...`.
require "cybertrain/generator/inflector"
require "cybertrain/cli/templates"
require "cybertrain/cli/helper"

module Cybertrain
  module CLI
    module Task
      USAGE = "usage: cybertrain generate task NAMESPACE [action ...] [--force]"

      # Returns the paths written.
      def self.generate(root, name, actions, force = false)
        GeneratedFiles.require_app!(root)

        namespace = Inflector.underscore(name)
        raise InvalidArgument, "bad task namespace '#{name}'" unless Templates.identifier?(namespace)

        actions.each do |a|
          raise InvalidArgument, "bad task name '#{a}'" unless Templates.identifier?(a)
        end
        seen = Array.new(0) { "" }
        actions.each do |a|
          raise InvalidArgument, "task #{a} is given twice" if seen.include?(a)

          seen << a
        end
        files = [
          ["lib/tasks/#{namespace}.rake", rake_source(namespace, actions)],
          ["test/tasks/#{namespace}_test.rb", test_source(namespace, actions)]
        ]
        GeneratedFiles.write_all(root, files, force)
      end

      def self.rake_source(namespace, actions)
        out = +""
        out << "namespace :#{namespace} do\n"
        if actions.empty?
          out << "  # desc \"What `./<app> #{namespace}:NAME` does\"\n"
          out << "  # task :NAME, [:arg] do |t, args|\n"
          out << "  # end\n"
        end
        actions.each_with_index do |a, k|
          out << "\n" if k > 0
          out << "  desc \"TODO\"\n"
          out << "  task :#{a} do |t, args|\n"
          out << "  end\n"
        end
        out << "end\n"
        out
      end

      def self.test_source(namespace, actions)
        klass = "#{Inflector.camelize(namespace)}TasksTest"
        out = +""
        out << "require \"test_helper\"\n"
        out << "\n"
        out << "# lib/tasks/#{namespace}.rake. Cybertrain::Tasks.invoke runs a task (its\n"
        out << "# prerequisites first) in the test's process and answers its exit status.\n"
        out << "class #{klass} < ActiveSupport::TestCase\n"
        if actions.empty?
          out << "  # test \"#{namespace}:NAME\" do\n"
          out << "  #   assert_equal 0, Cybertrain::Tasks.invoke(\"#{namespace}:NAME\", [\"an argument\"])\n"
          out << "  # end\n"
        end
        actions.each_with_index do |a, k|
          out << "\n" if k > 0
          out << "  test \"#{namespace}:#{a}\" do\n"
          out << "    assert_equal 0, Cybertrain::Tasks.invoke(\"#{namespace}:#{a}\")\n"
          out << "  end\n"
        end
        out << "end\n"
        out
      end
    end
  end
end
