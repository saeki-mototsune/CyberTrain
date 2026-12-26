require "tmpdir"
require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/router"
require "cybertrain/generator"
require_relative "support/file_tree"

# What a package adds to `spin run gen` (Gen::Extension): an extension
# registered from outside, on a scratch application. The lines gen prints
# are part of the snapshot. Text only (no database): CRuby-portable.
GEN_EXTENSION_ROOT = Dir.mktmpdir("cybertrain-gen-extension")
at_exit { FileTree.remove(GEN_EXTENSION_ROOT) }

# Writes gen/note.rb while it is wanted, refuses with the text it is given,
# and keeps what it saw of the application.
class GenExtensionNote < Cybertrain::Gen::Extension
  attr_accessor :note_wanted, :note_refusal
  attr_reader :refusal_calls, :seen_by_refusal, :seen_by_outputs

  def initialize
    @note_wanted = true
    @note_refusal = ""
    @refusal_calls = 0
    @seen_by_refusal = ""
    @seen_by_outputs = ""
  end

  def extension_name = "note"

  def extension_refusal(tree)
    @refusal_calls += 1
    @seen_by_refusal = seen_in(tree)
    @note_refusal
  end

  def extension_outputs(tree)
    @seen_by_outputs = seen_in(tree)
    out = Array.new(0) { ["", ""] }
    out << ["gen/note.rb", "# Generated note.\nNOTE = 1\n"] if @note_wanted
    out
  end

  def extension_files = [["gen/note.rb", "# Generated note.\n"]]

  def extension_requires(root)
    out = Array.new(0) { "" }
    out << "note/runtime" if @note_wanted
    out
  end

  def extension_loads(root)
    out = Array.new(0) { "" }
    out << "note" if @note_wanted
    out
  end

  private

  def seen_in(tree)
    out = +"#{File.basename(tree.tree_root).start_with?("cybertrain-gen-extension")}"
    tree.tree_specs.each { |spec| out << " #{spec.verb}:#{spec.pattern}" }
    tree.tree_controllers.each { |info| out << " #{info.class_name}" }
    tree.tree_concerns.each { |info| out << " #{info.concern_name}" }
    tree.tree_models.each { |model| out << " #{model.model}:#{model.source_table.name}" }
    out
  end
end

# A second one, whose lines come after the first's.
class GenExtensionLater < Cybertrain::Gen::Extension
  attr_accessor :later_refusal

  def initialize
    @later_refusal = ""
  end

  def extension_name = "later"
  def extension_refusal(tree) = @later_refusal
  def extension_files = [["gen/later.rb", ""]]
  def extension_requires(root) = ["later/runtime"]
  def extension_loads(root) = ["../lib/later"]
end

def write_app(rel, source)
  FileTree.make_dirs(File.dirname("#{GEN_EXTENSION_ROOT}/#{rel}"))
  File.write("#{GEN_EXTENSION_ROOT}/#{rel}", source)
  nil
end

def generated(name) = File.read("#{GEN_EXTENSION_ROOT}/gen/#{name}")

def run_gen(args = [""])
  Cybertrain::Gen::Runner.run(GEN_EXTENSION_ROOT, args.reject { |arg| arg == "" })
end

# Every file below the application with its text.
def tree_text(dir = GEN_EXTENSION_ROOT)
  out = +""
  Dir.children(dir).sort.each do |name|
    path = "#{dir}/#{name}"
    out << (File.directory?(path) ? tree_text(path) : "#{path}\n#{File.read(path)}\n")
  end
  out
end

write_app("app/controllers/application_controller.rb",
          "class ApplicationController < Cybertrain::Controller\nend\n")
write_app("app/controllers/concerns/stamped.rb", "module Stamped\n  extend ActiveSupport::Concern\nend\n")
write_app("app/controllers/notes_controller.rb",
          "class NotesController < ApplicationController\n  include Stamped\n\n  def index\n  end\nend\n")
write_app("app/models/note.rb", "class Note < ApplicationRecord\nend\n")
write_app("app/mailers/note_mailer.rb", "class NoteMailer < Cybertrain::Mailer::Base\nend\n")
write_app("lib/tasks/notes.rake", "task :notes do\n  puts 1\nend\n")

Cybertrain::Routes.reset!
Cybertrain::Routes.draw { resources :notes, only: [:index] }

def define_gen_extension_schema
  Cybertrain::Schema.reset!
  Cybertrain::Schema.define(version: "1") do |s|
    s.create_table("notes") { |t| t.string "title", null: false }
  end
end

define_gen_extension_schema

NOTE_EXTENSION = GenExtensionNote.new
LATER_EXTENSION = GenExtensionLater.new

test "an extension that overrides nothing adds nothing" do
  plain = Cybertrain::Gen::Extension.new
  models = Array.new(0) { Cybertrain::Gen::ValidatedModel.placeholder }
  tree = Cybertrain::Gen::AppTree.new(GEN_EXTENSION_ROOT, Cybertrain::Routes.specs,
                                      Cybertrain::Gen::ControllerScan.scan_dir("#{GEN_EXTENSION_ROOT}/app/controllers"),
                                      Cybertrain::Gen::ConcernScan.scan_dir("#{GEN_EXTENSION_ROOT}/app/controllers"),
                                      models)
  assert_equal "", plain.extension_name
  assert_equal "", plain.extension_refusal(tree)
  assert_equal 0, plain.extension_outputs(tree).size
  assert_equal 0, plain.extension_files.size
  assert_equal 0, plain.extension_requires(GEN_EXTENSION_ROOT).size
  assert_equal 0, plain.extension_loads(GEN_EXTENSION_ROOT).size
end

test "a name is registered once" do
  assert !Cybertrain::Gen::Extensions.extension_loaded?("note")
  assert Cybertrain::Gen::Extensions.register_extension(NOTE_EXTENSION)
  assert Cybertrain::Gen::Extensions.extension_loaded?("note")
  assert !Cybertrain::Gen::Extensions.register_extension(GenExtensionNote.new)
  assert Cybertrain::Gen::Extensions.register_extension(LATER_EXTENSION)
end

test "a refusal is the one line printed, and nothing is written" do
  before = tree_text
  NOTE_EXTENSION.note_refusal = "config/routes.rb: notes need a pen"
  LATER_EXTENSION.later_refusal = "not reached"
  assert_equal 1, run_gen
  assert_equal 1, run_gen(["--check"])
  NOTE_EXTENSION.note_refusal = ""
  LATER_EXTENSION.later_refusal = "the second one's"
  assert_equal 1, run_gen
  LATER_EXTENSION.later_refusal = ""
  assert_equal before, tree_text
  assert !File.exist?("#{GEN_EXTENSION_ROOT}/gen")
end

test "its file is written, and gen/app.rb requires and loads what it names" do
  calls = NOTE_EXTENSION.refusal_calls
  assert_equal 0, run_gen
  assert_equal calls + 1, NOTE_EXTENSION.refusal_calls
  assert_equal "# Generated note.\nNOTE = 1\n", generated("note.rb")
  app = generated("app.rb")
  assert_includes app, "require \"cybertrain/mailer/base\"\nrequire \"note/runtime\"\nrequire \"later/runtime\"\n" \
                       "require_relative \"models/note\"\n"
  assert app.end_with?("require_relative \"concerns\"\nrequire_relative \"note\"\nrequire_relative \"../lib/later\"\n" \
                       "require_relative \"tasks/notes\"\n"), app
end

test "the tree has the routes, the controllers, their concerns and the validated models" do
  drawn = "true GET:/notes ApplicationController NotesController Stamped"
  assert_equal drawn, NOTE_EXTENSION.seen_by_refusal
  assert_equal "#{drawn} Note:notes", NOTE_EXTENSION.seen_by_outputs
end

test "--check passes on the fresh tree and names an edited file" do
  assert_equal 0, run_gen(["--check"])
  File.write("#{GEN_EXTENSION_ROOT}/gen/note.rb", "# Generated note.\nNOTE = 2\n")
  assert_equal 1, run_gen(["--check"])
  assert_equal "# Generated note.\nNOTE = 2\n", generated("note.rb")
  assert_equal 0, run_gen
  assert_equal "# Generated note.\nNOTE = 1\n", generated("note.rb")
end

test "a refusal leaves files that are out of date" do
  write_app("gen/note.rb", "# Generated note.\nold\n")
  write_app("gen/mailboxes.rb", "#{Cybertrain::Gen::MailboxesEmitter::HEADER}# stale\n")
  before = tree_text
  NOTE_EXTENSION.note_refusal = "config/routes.rb: notes need a pen"
  assert_equal 1, run_gen
  NOTE_EXTENSION.note_refusal = ""
  assert_equal before, tree_text
  assert_equal 0, run_gen
  assert !File.exist?("#{GEN_EXTENSION_ROOT}/gen/mailboxes.rb")
end

test "a file it no longer wants goes, one without the header stays" do
  NOTE_EXTENSION.note_wanted = false
  assert_equal 1, run_gen(["--check"])
  assert File.exist?("#{GEN_EXTENSION_ROOT}/gen/note.rb")
  assert_equal 0, run_gen
  assert !File.exist?("#{GEN_EXTENSION_ROOT}/gen/note.rb")
  assert !generated("app.rb").include?("\"note"), generated("app.rb")
  write_app("gen/note.rb", "# mine\n")
  # Listed with no header: gen cannot tell whose it is.
  write_app("gen/later.rb", "# mine too\n")
  assert_equal 0, run_gen(["--check"])
  assert_equal 0, run_gen
  assert_equal "# mine\n", generated("note.rb")
  assert File.exist?("#{GEN_EXTENSION_ROOT}/gen/later.rb")
  File.delete("#{GEN_EXTENSION_ROOT}/gen/note.rb")
  File.delete("#{GEN_EXTENSION_ROOT}/gen/later.rb")
end

test "without a schema the tree has no models, and the file is written all the same" do
  NOTE_EXTENSION.note_wanted = true
  Cybertrain::Schema.reset!
  assert_equal 0, run_gen
  assert_equal "true GET:/notes ApplicationController NotesController Stamped", NOTE_EXTENSION.seen_by_outputs
  assert_equal "# Generated note.\nNOTE = 1\n", generated("note.rb")
  assert_equal 0, run_gen(["--check"])
  define_gen_extension_schema
end

Cybertrain::Test.run!
