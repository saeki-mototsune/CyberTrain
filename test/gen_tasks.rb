require "tmpdir"
require "fileutils"
require "cybertrain/test"
require "cybertrain/generator"
require "cybertrain/generator/task_scan"
require "cybertrain/generator/manifest"
require_relative "support/file_tree"

# The tasks' rewrite as text (CRuby-portable, no database): Gen::TaskScan
# reads lib/tasks/**/*.rake (Rake's namespace, desc and task) and writes
# gen/tasks/<path>.rb, line for line, with each task line a
# Cybertrain::Tasks.define call (docs/design.md D141); gen/app.rb requires
# the copies last. Small app trees written to a temporary directory
# (test/main_tasks.rb runs defined tasks through the binary's Main.run).
TMP = Dir.mktmpdir("cybertrain-gen-tasks")

at_exit { FileTree.remove(TMP) }

# A fresh app tree under TMP with `files` ({ "lib/tasks/x.rake" => source }).
def app_tree(files)
  root = Dir.mktmpdir("app", TMP)
  files.each do |rel, source|
    path = File.join(root, rel)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, source)
  end
  root
end

def outputs(files)
  Cybertrain::Gen::TaskScan.outputs(app_tree(files))
end

# The message of the TaskScan::Error reading these files raises.
def refusal(files)
  outputs(files)
  "read"
rescue Cybertrain::Gen::TaskScan::Error => e
  e.message
end

USER_RAKE = <<~RUBY
  # The users.
  module UserHelp
    def self.hi(email) = "hi \#{email}"
  end

  desc "Create a user"
  task :user, [:email, :password] => :environment do |t, args|
    puts UserHelp.hi(args[:email])
  end

  namespace :user do
    desc 'Make EMAIL an admin'
    task :admin, [:email] => [:user] do |_, args|
      puts args[:email]
    end

    task unadmin: :environment do
      puts "unadmin"
    end

    namespace :report do
      task(:weekly) do
      end

      task all: [:weekly, "user:admin"]
    end
  end

  task default: ["user:admin", :user]
RUBY

test "a .rake file is rewritten line for line" do
  out = outputs({ "lib/tasks/user.rake" => USER_RAKE })
  assert_equal ["gen/tasks/user.rb"], out.keys
  source = out["gen/tasks/user.rb"]
  print source
  assert_equal USER_RAKE.lines.size + 1, source.lines.size
end

test "a file in a directory of lib/tasks keeps its path" do
  out = outputs({ "lib/tasks/admin/reports.rake" => "task :reports do\nend\n",
                  "lib/tasks/zz.rake" => "task :zz do\nend\n" })
  assert_equal ["gen/tasks/admin/reports.rb", "gen/tasks/zz.rb"], out.keys.sort
  print out["gen/tasks/admin/reports.rb"]
end

test "a prerequisite in another file resolves; one inside the namespace wins over a top-level one" do
  out = outputs({ "lib/tasks/a.rake" => "task :clean do\nend\n",
                  "lib/tasks/b.rake" => "namespace :db do\n  task :clean do\n  end\n\n  task seed: :clean do\n  end\nend\n\ntask build: :clean do\nend\n" })
  print out["gen/tasks/b.rb"]
end

test "the manifest requires the copies last" do
  root = app_tree({ "lib/tasks/user.rake" => "task :user do\nend\n", "lib/tasks/admin/reports.rake" => "task :r do\nend\n" })
  lines = Cybertrain::Gen::Manifest.emit(root).lines
  assert_equal "require_relative \"concerns\"\n", lines[lines.size - 3]
  assert_equal "require_relative \"tasks/admin/reports\"\n", lines[lines.size - 2]
  assert_equal "require_relative \"tasks/user\"\n", lines[lines.size - 1]
end

test "refusals name the file and line" do
  puts refusal({ "lib/tasks/x.rake" => "task :db do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "task \"8080\" do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "namespace :ns do\n  task :server do\n  end\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "task :a do\nend\n", "lib/tasks/y.rake" => "\ntask :a do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "task b: :missing do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "desc \"\#{1}\"\ntask :a do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "desc \"lonely\"\n\nputs 1\n" })
  puts refusal({ "lib/tasks/x.rake" => "desc \"at the end\"\n" })
  puts refusal({ "lib/tasks/x.rake" => "task(:a) { puts 1 }\n" })
  puts refusal({ "lib/tasks/x.rake" => "task :a do |t, args, more|\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "task :a, :b do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "task \"a b\" do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "task NAME do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "namespace :ns do\n  task :a do\n  end\n" })
  puts refusal({ "lib/tasks/x.rake" => "task :a do\n  puts 1\n" })
  puts refusal({ "lib/tasks/x.rake" => "namespace ns do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "task \"-T\" do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "desc \"\#@x\"\ntask :a do\nend\n" })
  puts refusal({ "lib/tasks/x.rake" => "task a: :b do\nend\n\ntask b: :c do\nend\n\ntask c: :a do\nend\n" })
end

test "comments after a declaration, escaped quotes and \#@ outside a double-quoted desc are read" do
  out = outputs({ "lib/tasks/x.rake" => "namespace :ns do # the namespace\n" \
                                        "  desc \"Delete \\\"old\\\" rows # not a comment\" # a comment\n" \
                                        "  task :a, [:n] do |t, args| # why\n" \
                                        "  end # done\n\n" \
                                        "  desc 'costs #@ nothing'\n" \
                                        "  task :b do\n  end\nend # ns\n" })
  print out["gen/tasks/x.rb"]
end

Cybertrain::Test.run!
