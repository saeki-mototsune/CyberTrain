require "tmpdir"
require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator"
require_relative "support/file_tree"

# What gen writes for an application's own SQL, and what of a default_scope
# it refuses (docs/design.md D278). test/raw_sql.rb runs the generated models
# of test/fixtures/gen_raw_sql. Text only: CRuby-portable.
require_relative "fixtures/gen_raw_sql/db/schema"

SQL_ROOT = "test/fixtures/gen_raw_sql".freeze
SQL_SCHEMA = Cybertrain::Schema.current
SqlUse = Cybertrain::Gen::SqlUse
SQL_ROOTS = Array.new(0) { "" }
at_exit { SQL_ROOTS.each { |root| FileTree.remove(root) if File.directory?(root) } }

def sql_outputs(definition, root)
  Cybertrain::Gen::QueryRewrite.use_root(root)
  infos = Cybertrain::Gen::ModelScan.scan_dir("#{root}/app/models")
  validated = Cybertrain::Gen::ModelValidation.validate_all(definition, infos, Cybertrain::Gen::SchemaPlaces.absent)
  SqlUse.mark(validated, SqlUse.sources(root))
  Cybertrain::Gen::ModelsEmitter.outputs_for(validated)
end

# What gen says of app/models/note.rb with this body, and of its subclass.
def sql_refusal(body, sub = "")
  definition = Cybertrain::Schema.define do |d|
    d.create_table("notes") do |t|
      t.string "type"
      t.boolean "gone"
    end
  end
  root = Dir.mktmpdir("cybertrain-gen-sql")
  SQL_ROOTS << root
  %w[app app/models].each { |dir| Dir.mkdir("#{root}/#{dir}") }
  File.write("#{root}/app/models/note.rb", "class Note < ApplicationRecord\n  #{body}\nend\n")
  File.write("#{root}/app/models/memo.rb", "class Memo < Note\n  #{sub}\nend\n") unless sub == ""
  begin
    sql_outputs(definition, root)
    "none"
  rescue ArgumentError, Cybertrain::Gen::ModelScan::Error => e
    e.message.gsub("#{root}/", "")
  end
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  outputs = sql_outputs(SQL_SCHEMA, SQL_ROOT)
  outputs.each { |path, source| assert_equal File.read("#{SQL_ROOT}/#{path}"), source }
  assert_equal 7, outputs.size
end

test "an application loads the parts of the framework that its SQL names, and no others" do
  assert_equal %w[cybertrain/arel cybertrain/association_handle cybertrain/raw_connection],
               SqlUse.framework_specs(SqlUse.sources(SQL_ROOT))
  none = Array.new(0) { "" }
  assert_equal none, SqlUse.framework_specs(["Post.order(Arel.sql(\"score + 1\"))", "@connection = connect"])
  assert_equal ["cybertrain/arel"], SqlUse.framework_specs(["Post.order(Arel.sql(\"score + 1\").desc)"])
  assert_equal ["cybertrain/raw_connection"], SqlUse.framework_specs(["ApplicationRecord.connection.execute(sql)"])
  assert_equal ["cybertrain/association_handle"], SqlUse.framework_specs(["post.association(:author).loaded?"])
end

test "a name of a SELECT that the application calls gets a reader" do
  select = "Post.select(Arel.sql(\"posts.*, COUNT(*) AS total, MAX(id) AS newest\"))"
  assert_equal ["total"], SqlUse.selected_names([select, "post.total"])
  assert_equal ["shown"], SqlUse.selected_names(["Post.select(Post.arel_table[:title].as(\"shown\"))", "post.shown"])
  # A table's name, and one that every model answers.
  none = Array.new(0) { "" }
  assert_equal none, SqlUse.selected_names(["Post.find_by_sql(\"SELECT * FROM posts AS p\")", "post.p"])
  assert_equal none, SqlUse.selected_names(["Post.find_by_sql(\"SELECT 1 AS id\")", "post.id"])
  assert_equal "", SqlUse.readers(none)
  assert SqlUse.readers(["total"]).include?("  def total = selected_cell__sql(\"total\")\n")
end

test "a default_scope is a block or a lambda without arguments, one for a model" do
  assert_equal "none", sql_refusal("default_scope { where(gone: false) }")
  assert_equal "none", sql_refusal("default_scope -> { where(gone: false) }")
  assert_equal "app/models/note.rb:3: a model has one default_scope here, and there is one at app/models/note.rb:2",
               sql_refusal("default_scope { where(gone: false) }\n  default_scope { order(:id) }").split(";")[0]
  assert_equal "app/models/note.rb:2: a default_scope takes no arguments",
               sql_refusal("default_scope ->(x) { where(gone: x) }")
  assert_equal "app/models/note.rb:2: a default_scope with group or limit is not supported; write it as a scope",
               sql_refusal("default_scope { where(gone: false).limit(3) }")
  assert sql_refusal("default_scope where(gone: false)").include?("write it as default_scope { ... }")
end

test "a subclass on its parent's table takes the parent's default_scope and has none of its own" do
  assert_equal "app/models/memo.rb:2: Memo: a single table inheritance subclass takes the default_scope of Note and has " \
               "none of its own; write it as a scope",
               sql_refusal("default_scope { where(gone: false) }", "default_scope { order(:id) }")
end

test "a job finds its record argument without the default_scope" do
  root = Dir.mktmpdir("cybertrain-gen-sql")
  SQL_ROOTS << root
  %w[app app/jobs].each { |dir| Dir.mkdir("#{root}/#{dir}") }
  File.write("#{root}/app/jobs/sweep_job.rb", "class SweepJob < Cybertrain::Job::Base\n  def perform(book)\n  end\nend\n")
  jobs = Cybertrain::Gen::JobScan.scan_dir("#{root}/app/jobs")
  source = Cybertrain::Gen::JobsEmitter.emit(jobs, %w[Book Writer], false, ["Book"])
  assert source.include?("    when \"Book\" then ::Book.unscoped.find(id)\n    when \"Writer\" then ::Writer.find(id)\n")
end

Cybertrain::Test.run!
