require "tmpdir"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/active_model"
require "cybertrain/core_ext"
require "cybertrain/generator"
require_relative "support/file_tree"
require_relative "support/schema_tables"

# Active Support's delegate, class_attribute and mattr_accessor, which gen
# writes out as methods in the copy of the file (docs/design.md D284), run
# from the checked-in gen/ files of test/fixtures/gen_class_macros. SQLite is
# FFI, so the snapshot comes from the compiled binary (spikes/NOTES.md
# rule 23).
# cybertrain-test: standalone -- it defines ApplicationRecord before requiring its fixture; a bundle requires every file first (D143)
class ApplicationRecord < Cybertrain::Model
end

require_relative "fixtures/gen_class_macros/db/schema"
require_relative "fixtures/gen_class_macros/gen/models/cm_board"
require_relative "fixtures/gen_class_macros/gen/models/cm_card"
require_relative "fixtures/gen_class_macros/gen/lifted/validators/cm_word_validator"
require_relative "fixtures/gen_class_macros/gen/concerns/models/concerns/cm_limited"
require_relative "fixtures/gen_class_macros/app/models/cm_board"
require_relative "fixtures/gen_class_macros/gen/lifted/models/cm_card"
require_relative "fixtures/gen_class_macros/gen/lifted/services/cm_step"
require_relative "fixtures/gen_class_macros/gen/concerns"

MACROS_FIXTURE = "test/fixtures/gen_class_macros"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def card_on(name, owner = "ann")
  board = CmBoard.new(name: name, owner_name: owner)
  board.save!
  card = CmCard.new(title: "first", cm_board_id: board.id)
  card.save!
  CmCard.find(card.id)
end

def expand(line)
  Cybertrain::Gen::ClassMacros.expand("app/models/x.rb", "class X\n  #{line}\nend\n").lines[1].to_s.strip
end

def refusal(line)
  expand(line)
  "none"
rescue ArgumentError => e
  e.message
end

test "the checked-in gen files match the generator (fixture stale otherwise)" do
  Cybertrain::Gen::ControllerScan.use_root(MACROS_FIXTURE)
  concerns = Cybertrain::Gen::FormScan.concerns(MACROS_FIXTURE)
  infos = Cybertrain::Gen::ModelScan.scan_dir("#{MACROS_FIXTURE}/app/models", concerns)
  out = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  out["gen/concerns.rb"] = Cybertrain::Gen::Runner.concerns_source(MACROS_FIXTURE)
  Cybertrain::Gen::Runner.concern_modules(MACROS_FIXTURE).each { |rel, source| out[rel] = source }
  controllers = Cybertrain::Gen::ControllerScan.scan_dir("#{MACROS_FIXTURE}/app/controllers")
  loaded = Cybertrain::Gen::LiftedFiles.sources(MACROS_FIXTURE, controllers, infos, concerns)
  copies = Cybertrain::Gen::LiftedFiles.copies_by_path(loaded, concerns)
  copies.each { |rel, source| out[rel] = source }
  out.each { |rel, source| assert_equal [rel, File.read("#{MACROS_FIXTURE}/#{rel}")], [rel, source] }
  assert_equal %w[models/cm_card services/cm_counter services/cm_step validators/cm_word_validator],
               copies.keys.map { |rel| rel.delete_prefix("gen/lifted/").delete_suffix(".rb") }.sort
  app = Cybertrain::Gen::Manifest.emit(MACROS_FIXTURE)
  assert_includes app, "require_relative \"lifted/validators/cm_word_validator\"\n"
  assert_includes app, "require_relative \"lifted/models/cm_card\"\n"
  assert_includes app, "require_relative \"../app/models/cm_board\"\n"
end

test "every line but the macros' keeps its number" do
  source = File.read("#{MACROS_FIXTURE}/app/models/cm_card.rb").lines
  copy = File.read("#{MACROS_FIXTURE}/gen/lifted/models/cm_card.rb").lines
  at = source.index("  def line_here = __LINE__\n").to_i
  assert at > 0
  assert_equal source[at], copy[at]
  assert_equal at + 1, CmCard.new.line_here
end

test "a template may read the public methods a macro makes" do
  concerns = Cybertrain::Gen::FormScan.concerns(MACROS_FIXTURE)
  infos = Cybertrain::Gen::ModelScan.scan_dir("#{MACROS_FIXTURE}/app/models", concerns)
  names = infos.find { |info| info.class_name == "CmCard" }.view_methods
  %w[name board_name words cap cap? note owner_name].each { |name| assert_includes names, name }
  ["secret_name", "note?", "board_owner_name="].each { |name| refute names.include?(name), name }
end

test "delegate hands on arguments, keywords and a block" do
  card = card_on("blue sky")
  assert_equal "blue sky", card.name
  assert card.open_to?("ann")
  refute card.open_to?("ann", loud: true)
  assert card.open_to?("ANN", loud: true)
  asked = Array.new(0) { "" }
  card.open_to?("bob") { |word| asked << word }
  assert_equal ["asked"], asked
  assert_equal ["blue sky"], [card].map(&:name)
end

test "delegate with a prefix, a writer, an operator, a list and a path" do
  card = card_on("blue sky")
  assert_equal ["blue sky", "ann"], [card.board_name, card.board_owner_name]
  card.board_owner_name = "bob"
  assert_equal ["bob", "bob"], [card.cm_board&.owner_name, card.owner_name]
  assert_equal "f", card[0]
  assert_equal ["blue", 2], [card.word_first, card.word_size]
  assert_equal %w[blue sky], card.words
  assert_equal 8, card.secret_size
end

test "delegate to a class and to the object's own class" do
  card = card_on("b")
  before = CmCounter.total
  card.count_up
  card.count_up(2)
  assert_equal before + 3, CmCounter.total
  assert_equal "at most 7", card.cap_text
end

test "delegate to nil raises, answers nil with allow_nil, and asks nil what nil answers" do
  card = CmCard.new(title: "alone")
  message = assert_raises(Cybertrain::DelegationError) { card.name }
  assert_equal "name delegated to cm_board, but cm_board is nil", message
  assert_nil card.board_name
  assert_nil card.owner_name
  assert_equal "", card.cm_board_to_s
end

test "class_attribute: a subclass reads the value above it until it has one" do
  assert_equal [3, 9, 9], [CmStep.retries, CmSlowStep.retries, CmSlowerStep.retries]
  assert_equal [3, 3], [CmStep.queue, CmSlowerStep.queue]
  assert_equal [[], %w[slow late], %w[slow late]], [CmStep.tags, CmSlowStep.tags, CmSlowerStep.tags]
  assert_equal [nil, "ann"], [CmSlowStep.owner, CmSlowerStep.owner]
  assert_equal [false, true], [CmStep.owner?, CmSlowerStep.owner?]
  CmStep.queue = 4
  assert_equal 4, CmSlowerStep.queue
  CmStep.queue = 3
end

test "class_attribute: an instance has its class's value or its own" do
  step = CmSlowerStep.new(nil)
  assert_equal [9, "ann", true], [step.retries, step.owner, step.owner?]
  step.retries = 1
  assert_equal [1, 9, 9], [step.retries, CmSlowerStep.retries, CmSlowerStep.new(nil).retries]
  refute step.respond_to?(:icons=)
  assert_equal "o", CmCard.new.icons[:open]
end

test "a concern's macros are the class's, and a line of the class below may set them" do
  assert_equal 7, CmCard.cap
  card = CmCard.new
  assert card.over?(8)
  card.cap = 10
  refute card.over?(8)
  assert_nil CmCard.note
  CmCard.note = "x"
  assert_equal "x", CmCard.new.note
  CmCard.note = nil
end

test "delegate in a class of its own, to an instance variable and to a list" do
  card = card_on("b")
  step = CmSlowStep.new(card)
  assert_equal ["first", "first"], [step.title, step.card_title]
  step.title = "second"
  assert_equal "second", card.title
  assert_equal [2, "slow", ["slow"]], [step.size, step.first, step.first(1)]
  seen = Array.new(0) { "" }
  step.each { |tag| seen << tag }
  assert_equal %w[slow late], seen
end

test "mattr_accessor and its kin" do
  CmCounter.total = 5
  assert_equal [5, "yes"], [CmCounter.new.total, CmCounter.started]
  CmCounter.new.total = 6
  assert_equal 6, CmCounter.total
  CmCounter.hidden = "four"
  assert_equal 4, CmCounter.hidden_size
  assert_equal %w[no never], CmWordValidator.words
end

test "what is not Active Support's is left alone" do
  ["delegate [:a] => :@x", "delegate a: :b", "delegate x, to: user",
   "def delegate(a, to:) = a", "delegated :a, to: :b"].each do |line|
    assert_equal line, expand(line)
  end
end

test "a job has them beside its own declarations, and a concern of the jobs takes delegate alone" do
  root = Dir.mktmpdir("cybertrain-job-macros")
  Cybertrain::Gen::SourceText.make_dirs("#{root}/app/jobs/concerns")
  File.write("#{root}/app/jobs/a_job.rb", "class AJob < ApplicationJob\n  queue_as { :low }\n" \
                                          "  delegate :size, to: :list\nend\n")
  concern = "#{root}/app/jobs/concerns/listed.rb"
  File.write(concern, "module Listed\n  extend ActiveSupport::Concern\n  included do\n" \
                      "    delegate :first, to: :list\n  end\nend\n")
  sources = Array.new(0) { Cybertrain::Gen::LiftedFiles::LiftedSource.new("", "", false) }
  Cybertrain::Gen::LiftedFiles.add_jobs(sources, "#{root}/app/jobs")
  assert_equal %w[app/jobs/a_job.rb app/jobs/concerns/listed.rb], sources.map { |s| s.source_path }
  assert_equal [true, true], sources.map { |s| s.source_changed }
  assert sources[0].source_text.include?("queue_as block: :")
  assert sources[0].source_text.lines[2].to_s.start_with?("  def size(*args")
  assert sources[1].source_text.lines[3].to_s.start_with?("    def first(*args")
  File.write(concern, "module Listed\n  included do\n    class_attribute :limit\n  end\nend\n")
  message = assert_raises(ArgumentError) { Cybertrain::Gen::LiftedFiles.add_jobs(sources, "#{root}/app/jobs") }
  assert_equal "app/jobs/concerns/listed.rb:3: gen does not read class_attribute in a concern of app/jobs: write it " \
               "in the class of the job", message
  FileTree.remove(root)
end

test "a mailer has them beside its own declarations, and a concern of the mailers takes delegate alone" do
  root = Dir.mktmpdir("cybertrain-mailer-macros")
  Cybertrain::Gen::SourceText.make_dirs("#{root}/app/mailers/concerns")
  File.write("#{root}/app/mailers/a_mailer.rb", "class AMailer < ApplicationMailer\n  default from: -> { sender }\n" \
                                                "  delegate :size, to: :list\nend\n")
  concern = "#{root}/app/mailers/concerns/listed.rb"
  File.write(concern, "module Listed\n  delegate :first, to: :list\nend\n")
  sources = Array.new(0) { Cybertrain::Gen::LiftedFiles::LiftedSource.new("", "", false) }
  Cybertrain::Gen::LiftedFiles.add_mailers(sources, "#{root}/app/mailers")
  assert_equal %w[app/mailers/a_mailer.rb app/mailers/concerns/listed.rb], sources.map { |s| s.source_path }
  assert_equal [true, true], sources.map { |s| s.source_changed }
  assert sources[0].source_text.lines[2].to_s.start_with?("  def size(*args")
  assert sources[1].source_text.lines[1].to_s.start_with?("  def first(*args")
  File.write(concern, "module Listed\n  class_attribute :limit\nend\n")
  message = assert_raises(ArgumentError) { Cybertrain::Gen::LiftedFiles.add_mailers(sources, "#{root}/app/mailers") }
  assert_equal "app/mailers/concerns/listed.rb:2: gen does not read class_attribute in a concern of app/mailers: " \
               "write it in the class of the mailer", message
  FileTree.remove(root)
end

test "what gen cannot read is refused with its line" do
  ["delegate :a, to: target(1)", "delegate :a, *names, to: :b", "delegate :a, to: :b if ready?",
   "delegate :a, to: Foo, prefix: true", "delegate :a, to: :b, allow: true", "delegate :a, to: :b, private: x",
   "class_attribute :a, readonly: true", "class_attribute :a?", "mattr_accessor :a do"].each do |line|
    puts "     #{refusal(line)}"
  end
end

Cybertrain::Test.run!
