# after_commit / after_rollback as an app declares them (docs/design.md
# D139); every callback writes a line to COMMIT_LOG, the commit and
# rollback ones with whether a transaction was still open.
COMMIT_LOG = Array.new(0) { "" }

class CommitMessage
  before_save { |m| COMMIT_LOG << "before_save in_transaction=#{Cybertrain::DB.in_transaction?}" }
  after_save { |m| raise ArgumentError, "after_save boom" if m.body == "boom" }

  after_commit { |m| COMMIT_LOG << "commit #{m.body} open=#{Cybertrain::DB.in_transaction?}" }
  after_create_commit { |m| COMMIT_LOG << "create_commit #{m.body} id>0=#{m.id > 0} saved=#{m.saved_change_to_body?}" }
  after_update_commit { |m| COMMIT_LOG << "update_commit #{m.body}" }
  after_destroy_commit { |m| COMMIT_LOG << "destroy_commit #{m.body} persisted=#{m.persisted?}" }
  after_save_commit { |m| COMMIT_LOG << "save_commit #{m.body}" }
  after_commit(on: [:update, :destroy, :update]) { |m| COMMIT_LOG << "update_or_destroy_commit #{m.body}" }
  after_commit(on: :create) do |m|
    raise ArgumentError, "after_commit boom" if m.body == "commit boom"
  end
  after_commit(on: :destroy) do |m|
    raise ArgumentError, "after_destroy_commit boom" if m.body == "destroy boom"
  end
  after_rollback { |m| COMMIT_LOG << "rollback #{m.body} id>0=#{m.id > 0} open=#{Cybertrain::DB.in_transaction?}" }
  after_rollback(on: :update) { |m| COMMIT_LOG << "update_rollback #{m.body}" }
end
