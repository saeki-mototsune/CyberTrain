require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require "cybertrain/generator/concerns_emitter"
require_relative "support/schema_tables"

# Callbacks as a Rails model declares them, by method name (docs/design.md
# D264): the checked-in gen/ of test/fixtures/gen_model_callbacks with its
# app/models files, driven against SQLite. The order and the answers are
# those of Rails 8.0. SQLite is FFI, so the snapshot comes from the compiled
# binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_model_callbacks/db/schema"
require_relative "fixtures/gen_model_callbacks/gen/concerns/models/concerns/cb_tracked"
require_relative "fixtures/gen_model_callbacks/gen/models/cb_post"
require_relative "fixtures/gen_model_callbacks/gen/models/cb_note"
require_relative "fixtures/gen_model_callbacks/gen/models/cb_order"
require_relative "fixtures/gen_model_callbacks/gen/models/cb_plain"
require_relative "fixtures/gen_model_callbacks/app/models/cb_post"
require_relative "fixtures/gen_model_callbacks/app/models/cb_guide"
require_relative "fixtures/gen_model_callbacks/app/models/cb_note"
require_relative "fixtures/gen_model_callbacks/app/models/cb_order"
require_relative "fixtures/gen_model_callbacks/app/models/cb_plain"
require_relative "fixtures/gen_model_callbacks/gen/concerns"

CB_FIXTURE = "test/fixtures/gen_model_callbacks"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# What each outermost transaction ended with.
CB_ENDS = Array.new(0) { true }
Cybertrain::DB.after_transaction { |committed| CB_ENDS << committed }

# The ends of the transactions the block opens: "commit rollback".
def transactions
  CB_ENDS.clear
  yield
  CB_ENDS.map { |committed| committed ? "commit" : "rollback" }.join(" ")
end

def reset_all
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM cb_notes; DELETE FROM cb_posts; DELETE FROM cb_orders; DELETE FROM cb_plains;") }
  CB_LOG.clear
end

# What the block logs.
def logged
  CB_LOG.clear
  yield
  CB_LOG.join(" ")
end

def saved_post(title, body)
  post = CbPost.new(title: title, body: body)
  post.save!
  CB_LOG.clear
  post
end

test "the checked-in gen files match the emitters (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir("#{CB_FIXTURE}/app/models")
  concerns = Cybertrain::Gen::ConcernScan.scan_dir("#{CB_FIXTURE}/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  controllers = Cybertrain::Gen::ControllerScan.scan_dir("#{CB_FIXTURE}/app/controllers")
  outputs["gen/concerns.rb"] = Cybertrain::Gen::ConcernsEmitter.emit(controllers, concerns.first(0), infos, concerns)
  outputs.each do |path, source|
    Cybertrain::Test.count_assertion
    flunk("fixture stale: #{path}") unless File.read("#{CB_FIXTURE}/#{path}") == source
  end
end

test "a create runs every kind in Rails' order, private methods and blocks alike" do
  reset_all
  post = CbPost.new(title: "One", body: "trace")
  log = logged { assert post.save }
  assert_equal "v_before v_create v_after errors=0 s_block s_before s_around< s_inside twice c_before c_around< " \
               "c_around> c_after id=true s_around> s_after s_after_block s_noted twice x_before in=true " \
               "x_commit in=false x_created", log
end

test "an update, a destroy and a touch run theirs" do
  reset_all
  post = saved_post("One", "trace")
  log = logged { assert post.update(title: "Two") }
  assert_equal "v_before v_create v_update v_after errors=0 s_block s_before s_around< s_inside twice u_before " \
               "u_around< u_around> u_after true s_around> s_after s_after_block s_noted twice x_before in=true " \
               "x_commit in=false x_changed", log
  assert_equal "t_after x_before in=true x_commit in=false x_changed", logged { post.touch }
  log = logged { assert post.destroy }
  assert_equal "d_before d_around< d_around> d_after persisted=false x_before in=true x_commit in=false x_changed", log
  assert_equal 0, CbPost.count
end

test "on: narrows a validation callback to its contexts, if: takes several names" do
  reset_all
  post = CbPost.new(title: "", body: "x")
  assert_equal "", logged { post.valid?(:create) }
  assert_equal "v_context", logged { post.valid?(:publish) }
  assert_equal "v_context", logged { post.valid?(:archive) }
  untitled = CbPost.new(title: "", body: "trace")
  # :titled? is false, :trace? alone true.
  assert_equal "v_before v_create", logged { untitled.valid? }
end

test "after_validation runs for an invalid record, and its errors count" do
  reset_all
  long = CbPost.new(title: "One", body: "trace")
  long.body = "x" * 21
  refute long.valid?
  late = CbPost.new(title: "late", body: "")
  refute late.valid?
  assert_equal ["Title is late"], late.errors.full_messages
  refute late.save
  assert_equal 0, CbPost.count
end

test "throw :abort in before_validation: invalid, with no errors" do
  reset_all
  post = CbPost.new(title: "stop validation", body: "trace")
  log = logged do
    refute post.valid?
    refute post.save
  end
  # after_validation does not run.
  assert_equal "v_before v_create v_before v_create", log
  assert post.errors.empty?
  assert_raises("Cybertrain::RecordInvalid") { post.save! }
  assert_equal 0, CbPost.count
end

test "throw :abort in before_save: nothing later runs, and what the callback wrote is undone" do
  reset_all
  post = CbPost.new(title: "stop save", body: "trace")
  log = logged { refute post.save }
  assert_equal "v_before v_create v_after errors=0 s_block s_before init new from s_stop", log
  assert post.new_record?
  assert_equal 0, CbPost.count
  assert_equal 0, CbNote.count
  assert_raises("Cybertrain::RecordNotSaved") { post.save! }
  assert_raises("Cybertrain::RecordNotSaved") { CbPost.create!(title: "stop save") }
  refute CbPost.create(title: "stop save").persisted?
  begin
    post.save!
  rescue Cybertrain::RecordNotSaved => e
    assert_equal "Failed to save the record", e.message
  end
end

# The exception the block raises; nil for none.
def raised_error
  yield
  nil
rescue Cybertrain::RecordError, NoMethodError => e
  e
end

test "an exception carries the record, the model and the id, or the attribute, as Rails' does" do
  reset_all
  post = CbPost.new(title: "stop save")
  assert raised_error { post.save! }.record.equal?(post)
  late = CbPost.new(title: "late")
  e = raised_error { late.save! }
  assert e.record.equal?(late)
  assert_equal ["Title is late"], e.record.errors.full_messages
  assert_equal "late", raised_error { CbPost.create!(title: "late") }.record.title
  # Raised by the application, with the record or with a message.
  e = raised_error { raise Cybertrain::RecordInvalid.new(late) }
  assert_equal "Validation failed: Title is late", e.message
  assert e.record.equal?(late)
  e = raised_error { raise Cybertrain::RecordInvalid, "no" }
  assert_equal "no", e.message
  assert_nil e.record
  assert_equal "Record invalid", raised_error { raise Cybertrain::RecordInvalid }.message

  kept = saved_post("keep", "trace")
  assert raised_error { kept.destroy! }.record.equal?(kept)

  e = raised_error { CbPost.find("99") }
  assert_equal ["CbPost", "id", 99], [e.model, e.primary_key, e.id]
  e = raised_error { CbPost.find(98, 99) }
  assert_equal ["CbPost", "id"], [e.model, e.primary_key]
  assert_nil e.id
  assert_equal 99, raised_error { CbPost.find([99]) }.id
  assert_equal 99, raised_error { CbPost.find("99-a-title") }.id
  # No 0 for what is no number: Rails has the text here.
  assert_nil raised_error { CbPost.find("abc") }.id
  assert_nil raised_error { CbPost.find(["abc"]) }.id
  assert_nil raised_error { CbPost.find("99999999999999999999") }.id
  [raised_error { CbPost.find_by!(title: "none") }, raised_error { CbPost.where(title: "none").first! },
   raised_error { CbPost.where(title: "none").take! }, raised_error { CbPost.where(title: "none").sole }].each do |none|
    assert_equal ["CbPost", "id"], [none.model, none.primary_key]
    assert_nil none.id
  end
  e = raised_error { raise Cybertrain::RecordNotFound }
  assert_equal "Cybertrain::RecordNotFound", e.message
  assert_nil e.model

  e = raised_error { kept.assign_attributes({ "titel" => "x" }) }
  assert_equal ["titel", kept.id], [e.attribute, e.record.id]
end

test "the exceptions take Rails' arguments, or a message where Rails takes none" do
  post = CbPost.new(title: "a")
  e = raised_error { raise Cybertrain::UnknownAttributeError.new(post, :zip) }
  assert_equal ["unknown attribute 'zip' for CbPost.", "zip"], [e.message, e.attribute]
  assert e.record.equal?(post)
  e = raised_error { raise Cybertrain::UnknownAttributeError, "no such name" }
  assert_equal "no such name", e.message
  assert_nil e.record
  assert_nil e.attribute

  assert_equal "Wanted only one CbPost", raised_error { raise Cybertrain::SoleRecordExceeded.new(CbPost) }.message
  assert_equal "Wanted only one CbPost", raised_error { raise Cybertrain::SoleRecordExceeded.new(CbPost.all) }.message
  assert_equal "Wanted only one record", raised_error { raise Cybertrain::SoleRecordExceeded }.message
  assert_equal "two of them", raised_error { raise Cybertrain::SoleRecordExceeded, "two of them" }.message

  assert_equal "Cannot delete record because of dependent posts",
               raised_error { raise Cybertrain::DeleteRestrictionError.new(:posts) }.message
  assert_equal "Delete restriction error.", raised_error { raise Cybertrain::DeleteRestrictionError }.message
end

test "throw :abort in before_create or before_update, inside around_save: its rest runs, after_save does not" do
  reset_all
  post = CbPost.new(title: "stop create", body: "trace")
  log = logged { refute post.save }
  assert_equal "v_before v_create v_after errors=0 s_block s_before s_around< s_inside twice c_before s_around>", log
  assert_equal 0, CbPost.count

  post = saved_post("One", "trace")
  post.title = "stop update"
  log = logged { refute post.save }
  assert_equal "v_before v_create v_update v_after errors=0 s_block s_before s_around< s_inside twice u_before s_around>",
               log
  assert_equal "One", CbPost.find(post.id).title
  assert post.title_changed?
end

test "throw :abort in before_destroy: false, or RecordNotDestroyed" do
  reset_all
  post = saved_post("keep", "trace")
  assert_equal "d_before", logged { refute post.destroy }
  assert post.persisted?
  assert_raises("Cybertrain::RecordNotDestroyed") { post.destroy! }
  assert_equal 1, CbPost.count
end

test "a dependent: :destroy child that keeps itself keeps its parent, and its sisters" do
  reset_all
  post = saved_post("parent", "")
  CbNote.create!(text: "goes", cb_post_id: post.id)
  CbNote.create!(text: "keep", cb_post_id: post.id)
  refute post.destroy
  assert post.persisted?
  assert_equal 1, CbPost.count
  assert_equal 2, CbNote.count
  assert_raises("Cybertrain::RecordNotDestroyed") { post.destroy! }
  assert_equal 2, CbNote.count
end

test "an abort inside an open transaction leaves the rest of it" do
  reset_all
  CbPost.transaction do
    CbPost.create!(title: "kept")
    refute CbPost.new(title: "stop save").save
    CbPost.create!(title: "kept too")
  end
  assert_equal 2, CbPost.count
  # As in Rails, what the callback wrote first is the outer transaction's.
  assert_equal ["from s_stop"], CbNote.pluck_str(:text)
end

test "a throw through a transaction the callback opened leaves the outer one whole" do
  reset_all
  ends = transactions do
    CbPost.transaction do
      refute CbPost.new(title: "stop inside").save
      CbPost.create!(title: "after it")
    end
  end
  assert_equal "commit", ends
  assert_equal ["after it"], CbPost.pluck_str(:title)
  refute Cybertrain::DB.in_transaction?
  # On its own too.
  assert_equal "rollback", transactions { refute CbPost.new(title: "stop inside").save }
end

test "a model with callbacks saves in one transaction, one without opens none" do
  reset_all
  plain = CbPlain.new(title: "x")
  assert_equal "", transactions { plain.save! }
  assert_equal 24, plain.token.to_s.size
  assert_equal "", transactions { plain.update!(title: "y") }
  assert_equal "", transactions { refute CbPlain.new(title: "").save }
  post = CbPost.new(title: "x")
  assert_equal "commit", transactions { post.save! }
  assert_equal "commit", transactions { post.update!(title: "y") }
  assert_equal "commit", transactions { post.touch }
  assert_equal "commit", transactions { post.destroy }
end

test "an exception out of a callback rolls the write back and puts the record back" do
  reset_all
  post = CbPost.new(title: "raise", body: "")
  log = logged { assert_raises("ArgumentError") { post.save } }
  assert_equal "x_rollback raise", log
  assert post.new_record?
  assert_equal 0, post.id
  assert_equal 0, CbPost.count

  post = saved_post("One", "")
  post.title = "raise"
  assert_raises("ArgumentError") { post.save }
  assert post.title_changed?
  assert_equal "One", CbPost.find(post.id).title
end

test "an exception out of after_touch undoes the touch" do
  reset_all
  post = saved_post("One", "")
  post.update_columns(title: "raise", updated_at: "2020-01-01 00:00:00")
  assert_raises("ArgumentError") { post.touch }
  assert_equal 2020, CbPost.find(post.id).updated_at.year
end

test "an exception out of before_commit rolls back" do
  reset_all
  post = CbPost.new(title: "raise before commit", body: "trace")
  assert_raises("ArgumentError") { post.save }
  assert_equal 0, CbPost.count
  assert post.new_record?
end

test "a callback that saves the record again runs each save's callbacks, and after_commit once" do
  reset_all
  post = CbPost.new(title: "again", body: "trace")
  log = logged { post.save! }
  assert_equal 2, CbPost.find(post.id).saves
  assert_equal 1, CB_LOG.count("x_commit in=false")
  assert_equal 1, CB_LOG.count("x_before in=true")
  assert_equal 1, CB_LOG.count("c_before")
  assert_equal 2, CB_LOG.count("u_before")
  assert_includes log, "s_again 0"
  assert_includes log, "s_again 1"
  # Created in this transaction, whatever saved it last.
  assert_equal 1, CB_LOG.count("x_created")
  assert_equal 0, CB_LOG.count("x_changed")
end

test "in an outer transaction commit callbacks run once a record, after its COMMIT" do
  reset_all
  log = logged do
    CbPost.transaction do
      post = CbPost.create!(title: "One", body: "trace")
      post.update!(title: "Two")
      CB_LOG.clear
    end
  end
  assert_equal "x_before in=true x_commit in=false x_created", log
end

test "an around callback that does not yield stops a save; around_create alone lets it answer true" do
  reset_all
  order = CbOrder.new(title: "no yield")
  log = logged { refute order.save }
  assert_equal "r_first< r_first> r_first ensure a_block a_named", log
  assert_raises("Cybertrain::RecordNotSaved") { order.save! }
  post = CbPost.new(title: "silent", body: "trace")
  assert post.save
  refute post.persisted?
  assert_equal 0, CbPost.count
end

test "blocks, names, prepend and a name declared again take Rails' places" do
  reset_all
  log = logged { assert CbOrder.new(title: "x").save }
  assert_equal "r_first< r_outer< b_two r_block< b_one r_block> r_outer> a_outside a_inside a_last r_first> " \
               "r_first ensure a_block a_named", log
end

# How many callbacks a chain has after `before_save name` twice.
def declared_twice(name)
  none = Cybertrain::Model.no_names__callbacks
  list = Cybertrain::ModelCallback.none
  2.times { list << Cybertrain::ModelCallback.new(:before, name, nil, none, none, none) }
  table = Cybertrain::ModelCallbacks.new
  table.apply_line(Cybertrain::ModelCallbackLine.new(:append, :save, list, true, false, false))
  table.callback_chain(:save).size
end

test "the names gen gives to closures are added like blocks, never replaced" do
  assert_equal 1, declared_twice(:strip_title)
  assert_equal 1, declared_twice(:before_save_l12)
  assert_equal 2, declared_twice(Cybertrain::ModelCallback::BLOCK_NAME)
  assert_equal 2, declared_twice(:before_save_l12__post)
  assert_equal 2, declared_twice(:after_create_commit_l7_2__admin_post)
end

test "an around callback that rescues what it runs around: the save failed, and is undone" do
  reset_all
  order = CbOrder.new(title: "raise")
  log = logged { refute order.save }
  assert_equal "r_first< r_outer< b_two r_block< b_one rescued after_create a_outside a_inside a_last r_first> " \
               "r_first ensure a_block a_named", log
  assert order.new_record?
  assert_equal 0, CbOrder.count
end

test "a concern's callbacks run where it is included, once in a subclass that includes it too" do
  reset_all
  post = CbPost.new(title: "One", body: "tracked")
  assert_equal "track_first track_second tracked One", logged { post.save! }
  guide = CbGuide.new(title: "G", body: "tracked")
  assert_equal "g_before track_first track_second tracked G g_after", logged { guide.save! }
end

test "a subclass has its parent's callbacks, skips, narrows and moves them, and leaves the parent's alone" do
  reset_all
  guide = CbGuide.new(title: "plain", body: "trace")
  log = logged { guide.save! }
  assert_equal "v_before v_create v_after errors=0 g_before s_block s_around< twice s_before c_before c_around< " \
               "c_around> c_after id=true s_around> s_after_block g_noted twice g_after x_before in=true " \
               "x_commit in=false x_created", log
  other = CbGuide.new(title: "other", body: "trace")
  assert_includes logged { other.save! }, "s_around> s_after s_after_block"
  assert_includes logged { CbPost.new(title: "p", body: "trace").save! }, "s_inside"
end

test "after_find, then after_initialize, on every way a record is read; neither for pluck" do
  reset_all
  note = nil
  assert_equal "init new ", logged { note = CbNote.new }
  assert_equal "default", note.text
  assert_equal "init new a", logged { note = CbNote.create!(text: "a") }
  id = note.id
  both = "found #{id} a init #{id} a"
  assert_equal both, logged { CbNote.find(id) }
  assert_equal both, logged { CbNote.find_by(text: "a") }
  assert_equal both, logged { CbNote.first }
  assert_equal both, logged { CbNote.where(text: "a").to_a }
  assert_equal both, logged { CbNote.where(text: "a").find_each { |_n| nil } }
  assert_equal both, logged { note.reload }
  assert_equal "", logged { CbNote.pluck(:id, :text) }
  assert_equal "", logged { CbNote.pluck_str(:text) }
  assert_equal "", logged { CbNote.count + CbNote.ids.size }
  post = saved_post("One", "")
  note.update_columns(cb_post_id: post.id)
  assert_equal both, logged { CbPost.find(post.id).cb_notes.to_a }
  assert_equal both, logged { CbPost.where(id: post.id).includes(:cb_notes).to_a }
end

test "a subclass's after_find runs whichever class reads the row, and not for its parent's rows" do
  reset_all
  assert_equal "g_init new=true G g_before g_after", logged { CbGuide.create!(title: "G") }
  saved_post("P", "")
  assert_equal "g_found G g_init new=false G", logged { CbPost.order(:id).to_a }
  assert_equal "g_found G g_init new=false G", logged { CbGuide.all.to_a }
end

test "a record without a row, and validate: false" do
  reset_all
  assert_equal "", logged { refute CbPost.new(title: "x", body: "trace").destroy }
  post = CbPost.new(title: "late", body: "")
  assert post.save(validate: false)
end

test "the package cybertrain-agent asks which callbacks come before a write" do
  assert Cybertrain::Model.callbacks_for("CbOrder", "before_save").size > 2
  refute Cybertrain::Model.callbacks_for("CbOrder", "before_save").include?(:a_outside)
  assert_equal [], Cybertrain::Model.callbacks_for("CbOrder", "before_create")
  assert_equal [], Cybertrain::Model.callbacks_for("CbPlain", "before_validation")
end

class CbMacros < Cybertrain::Model
  def model_name = "CbMacros"
end

test "what the macros refuse when the program loads" do
  assert_raises("ArgumentError") { CbMacros.before_save(->(record) { record }) }
  assert_raises("ArgumentError") { CbMacros.before_save(:x, if: ->(record) { record }) }
  assert_raises("ArgumentError") { CbMacros.before_save(:x, unless: "x") }
  assert_raises("ArgumentError") { CbMacros.after_commit(:x, on: :save) }
  assert_raises("ArgumentError") { CbMacros.skip_callback(:load, :before, :x) }
end

test "a name gen has not written a table for, and a skip of nothing, say so" do
  CbMacros.before_validation(:unheard_of)
  assert_raises("ArgumentError") { CbMacros.new.valid? }
  CbMacros.skip_callback(:save, :before, :missing, raise: false)
  CbMacros.skip_callback(:validation, :before, :unheard_of)
  assert CbMacros.new.valid?
  CbMacros.skip_callback(:save, :before, :missing)
  begin
    CbMacros.new.valid?
    flunk("no error")
  rescue ArgumentError => e
    assert_equal "Before save callback :missing has not been defined", e.message
  end
end
Cybertrain::Test.run!
