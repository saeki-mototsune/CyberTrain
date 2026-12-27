require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# after_commit / after_rollback (docs/design.md D139): the checked-in
# gen/models files of test/fixtures/gen_commit with the fixture's app/models
# files, driven against SQLite. CommitMessage declares every kind of transaction
# callback and logs each to COMMIT_LOG; CommitNote a before_save alone. SQLite is FFI,
# so the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_commit/db/schema"
require_relative "fixtures/gen_commit/gen/models/commit_message"
require_relative "fixtures/gen_commit/gen/models/commit_note"
require_relative "fixtures/gen_commit/app/models/commit_message"
require_relative "fixtures/gen_commit/app/models/commit_note"

COMMIT_FIXTURE = "test/fixtures/gen_commit"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def reset_messages
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM commit_messages; DELETE FROM commit_notes; DELETE FROM sqlite_sequence;") }
  COMMIT_LOG.clear
  NOTE_LOG.clear
end

def message_count
  CommitMessage.where(body: "a").size + CommitMessage.where_sql("body != ?", ["a"]).size
end

def committed_message(body)
  message = CommitMessage.new(body: body)
  message.save!
  COMMIT_LOG.clear
  message
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(COMMIT_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  assert_equal ["gen/models/commit_message.rb", "gen/models/commit_note.rb"], outputs.keys.sort
  outputs.each do |path, source|
    Cybertrain::Test.count_assertion
    flunk("fixture stale: #{path}") unless File.read(COMMIT_FIXTURE + "/" + path) == source
  end
end

test "a save outside a transaction runs in one of its own, and the commit callbacks after it, in declared order" do
  reset_messages
  message = CommitMessage.new(body: "a")
  assert message.save
  assert_equal ["before_save in_transaction=true", "commit a open=false", "create_commit a id>0=true saved=true",
                "save_commit a"], COMMIT_LOG
  COMMIT_LOG.clear
  message.body = "b"
  message.save!
  assert_equal ["before_save in_transaction=true", "commit b open=false", "update_commit b", "save_commit b",
                "update_or_destroy_commit b"], COMMIT_LOG
  COMMIT_LOG.clear
  assert message.destroy
  assert_equal ["commit b open=false", "destroy_commit b persisted=false", "update_or_destroy_commit b"], COMMIT_LOG
end

test "a model with other callbacks alone saves in a transaction too, as in Rails" do
  reset_messages
  note = CommitNote.new(body: "n")
  note.save!
  assert_equal ["before_save in_transaction=true"], NOTE_LOG
end

test "inside a transaction the callbacks wait for its outermost COMMIT" do
  reset_messages
  seen = Array.new(0) { "" }
  CommitMessage.transaction do |_c|
    CommitMessage.new(body: "a").save!
    CommitMessage.transaction { |_c2| CommitMessage.new(body: "b").save! }
    seen.concat(COMMIT_LOG)
  end
  assert_equal ["before_save in_transaction=true", "before_save in_transaction=true"], seen
  assert_equal ["before_save in_transaction=true", "before_save in_transaction=true",
                "commit a open=false", "create_commit a id>0=true saved=true", "save_commit a",
                "commit b open=false", "create_commit b id>0=true saved=true", "save_commit b"], COMMIT_LOG
end

test "a rollback runs after_rollback, not after_commit, then puts a created record back to new" do
  reset_messages
  message = CommitMessage.new(body: "a")
  raised = false
  begin
    CommitMessage.transaction do |_c|
      message.save!
      raise ArgumentError, "stop"
    end
  rescue ArgumentError
    raised = true
  end
  assert raised
  assert_equal ["before_save in_transaction=true", "rollback a id>0=true open=false"], COMMIT_LOG
  refute message.persisted?
  assert_equal 0, message.id
  assert message.body_changed?
  assert_equal 0, message_count
  COMMIT_LOG.clear
  assert message.save
  assert message.id > 0
  assert_equal 1, message_count
end

test "a rolled-back update runs after_rollback(on: :update) and keeps its changes pending" do
  reset_messages
  message = committed_message("a")
  message.body = "b"
  begin
    CommitMessage.transaction do |_c|
      message.save!
      raise ArgumentError, "stop"
    end
  rescue ArgumentError
    nil
  end
  assert_equal ["before_save in_transaction=true", "rollback b id>0=true open=false", "update_rollback b"], COMMIT_LOG
  assert message.persisted?
  assert message.body_changed?
  assert_equal "a", CommitMessage.find(message.id).body
end

test "a rolled-back destroy leaves the record persisted" do
  reset_messages
  message = committed_message("a")
  begin
    CommitMessage.transaction do |_c|
      message.destroy
      raise ArgumentError, "stop"
    end
  rescue ArgumentError
    nil
  end
  assert_equal ["rollback a id>0=true open=false"], COMMIT_LOG
  assert message.persisted?
  assert_equal 1, message_count
end

test "an after_save that raises rolls the save's own transaction back" do
  reset_messages
  message = CommitMessage.new(body: "boom")
  raised = false
  begin
    message.save
  rescue ArgumentError
    raised = true
  end
  assert raised
  assert_equal ["before_save in_transaction=true", "rollback boom id>0=true open=false"], COMMIT_LOG
  refute message.persisted?
  assert_equal 0, message_count
end

test "created then updated in one transaction counts as created" do
  reset_messages
  CommitMessage.transaction do |_c|
    message = CommitMessage.new(body: "a")
    message.save!
    message.body = "b"
    message.save!
  end
  assert_equal ["before_save in_transaction=true", "before_save in_transaction=true",
                "commit b open=false", "create_commit b id>0=true saved=true", "save_commit b"], COMMIT_LOG
end

test "created then destroyed in one transaction counts as destroyed" do
  reset_messages
  CommitMessage.transaction do |_c|
    message = CommitMessage.new(body: "a")
    message.save!
    message.destroy
  end
  assert_equal ["before_save in_transaction=true",
                "commit a open=false", "destroy_commit a persisted=false", "update_or_destroy_commit a"], COMMIT_LOG
end

test "a row saved through two instances runs the callbacks once, on the last one saved" do
  reset_messages
  id = committed_message("a").id
  CommitMessage.transaction do |_c|
    first = CommitMessage.find(id)
    second = CommitMessage.find(id)
    first.body = "first"
    first.save!
    second.body = "second"
    second.save!
  end
  assert_equal ["before_save in_transaction=true", "before_save in_transaction=true",
                "commit second open=false", "update_commit second", "save_commit second",
                "update_or_destroy_commit second"], COMMIT_LOG
end

test "an instance that updates a row created by another in the transaction runs the create callbacks" do
  reset_messages
  CommitMessage.transaction do |_c|
    created = CommitMessage.new(body: "a")
    created.save!
    again = CommitMessage.find(created.id)
    again.body = "b"
    again.save!
  end
  assert_equal ["before_save in_transaction=true", "before_save in_transaction=true",
                "commit b open=false", "create_commit b id>0=true saved=true", "save_commit b"], COMMIT_LOG
end

test "an after_commit that raises propagates after the COMMIT" do
  reset_messages
  message = CommitMessage.new(body: "commit boom")
  raised = false
  begin
    message.save
  rescue ArgumentError => e
    raised = true
    assert_equal "after_commit boom", e.message
  end
  assert raised
  assert message.persisted?
  assert_equal 1, message_count
  COMMIT_LOG.clear
  CommitMessage.new(body: "a").save!
  assert_equal ["before_save in_transaction=true", "commit a open=false", "create_commit a id>0=true saved=true",
                "save_commit a"], COMMIT_LOG
end

test "update_columns runs no transaction callback" do
  reset_messages
  message = committed_message("a")
  message.update_columns(body: "b")
  assert_equal [], COMMIT_LOG
end

test "touch runs the update commit callbacks, in a transaction of its own" do
  reset_messages
  message = committed_message("a")
  message.touch
  assert_equal ["commit a open=false", "update_commit a", "save_commit a", "update_or_destroy_commit a"], COMMIT_LOG
end

test "a destroy that finds no row runs no after_commit, and a rollback puts the record back" do
  reset_messages
  message = committed_message("a")
  other = CommitMessage.find(message.id)
  assert message.destroy
  COMMIT_LOG.clear
  assert other.destroy
  refute other.persisted?
  assert_equal [], COMMIT_LOG
  third = committed_message("b")
  fourth = CommitMessage.find(third.id)
  third.destroy
  COMMIT_LOG.clear
  begin
    CommitMessage.transaction do
      fourth.destroy
      raise ArgumentError, "undo"
    end
  rescue ArgumentError
    COMMIT_LOG << "undone"
  end
  assert fourth.persisted?
  assert_equal ["rollback b id>0=true open=false", "undone"], COMMIT_LOG
end

test "on: refuses anything but :create, :update and :destroy" do
  assert_raises(ArgumentError) { CommitNote.after_commit(on: :save) { |_n| nil } }
  assert_raises(ArgumentError) { CommitNote.after_rollback(on: [:create, :touch]) { |_n| nil } }
  # A refused line declares nothing: the before_save alone is left.
  assert_equal 1, Cybertrain::Model::CALLBACK_LINES["CommitNote"].size
end

test "a record created and destroyed in a rolled-back transaction is new again" do
  reset_messages
  message = CommitMessage.new(body: "a")
  begin
    CommitMessage.transaction do |_c|
      message.save!
      message.destroy
      raise ArgumentError, "stop"
    end
  rescue ArgumentError
    nil
  end
  assert_equal ["before_save in_transaction=true", "rollback a id>0=true open=false"], COMMIT_LOG
  refute message.persisted?
  assert_equal 0, message.id
end

test "the instance that wrote a row last runs its callbacks, also when it wrote first" do
  reset_messages
  id = committed_message("a").id
  CommitMessage.transaction do |_c|
    first = CommitMessage.find(id)
    second = CommitMessage.find(id)
    first.body = "first"
    first.save!
    second.body = "second"
    second.save!
    first.body = "first again"
    first.save!
  end
  assert_equal ["before_save in_transaction=true", "before_save in_transaction=true", "before_save in_transaction=true",
                "commit first again open=false", "update_commit first again", "save_commit first again",
                "update_or_destroy_commit first again"], COMMIT_LOG
end

test "an after_commit that raises after a destroy leaves the record destroyed" do
  reset_messages
  message = committed_message("destroy boom")
  raised = false
  begin
    message.destroy
  rescue ArgumentError
    raised = true
  end
  assert raised
  refute message.persisted?
  assert_equal 0, message_count
end

Cybertrain::Test.run!
