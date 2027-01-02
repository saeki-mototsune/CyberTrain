# Cybertrain::Model, continued: a model whose primary key is a String
# (`id: :uuid`, `id: :string`; docs/design.md D277). Required at the end of
# cybertrain/model.rb.
module Cybertrain
  # The generated model of such a table includes this after TypedRecord and
  # sets @key__id and @kept_key__id, both "", in its initialize. The id is a
  # variable of its own beside Model's Integer @id, which stays 0: one
  # variable with both would have Spinel box the ids of every model
  # (spikes/NOTES.md rule 5). A record that has none yet has the id "".
  # @api private
  module TextKey
    def id = @key__id

    def id=(value)
      @key__id = value.to_s
    end

    # The number the database gave the row is not the key.
    def set_id(_number) = nil

    def no_key__id? = @key__id == ""
    def key_value__id = @key__id

    # Whether a new record is given a UUID when it has no id. Of any other
    # String the application sets it before the INSERT.
    def uuid_key__id? = false

    def make_key__id
      return nil unless @key__id == ""

      if uuid_key__id?
        @key__id = Cybertrain::Crypto.uuid
        return nil
      end
      raise ArgumentError, "#{model_name} has no #{key_name__id}: a String key is set before the record is saved"
    end

    def keep_key__id
      @kept_key__id = @key__id
      nil
    end

    def restore_key__id
      @key__id = @kept_key__id
      nil
    end

    def drop_key__id
      @key__id = ""
      @kept_key__id = ""
      nil
    end

    def issue_token__secure(label, lifetime, binding)
      Cybertrain::Token.issue_text(label, @key__id, lifetime, binding)
    end

    # What the model class extends itself with, after TypedRecord's.
    module ClassMethods
      def token_record__secure(text)
        id = Cybertrain::Token.text_id_from(text)
        id == "" ? nil : find_by(id: id)
      end
    end
  end
end
