# A model with no transaction callbacks, but a before_save.
NOTE_LOG = Array.new(0) { "" }

class CommitNote
  before_save { |n| NOTE_LOG << "before_save in_transaction=#{Cybertrain::DB.in_transaction?}" }
end
