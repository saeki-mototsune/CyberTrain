module Cybertrain
  # `assign_attributes`, which every generated model includes, and in
  # ClassMethods the class methods that make a record, which it extends
  # (docs/design.md D222). What names the model's columns (`initialize`,
  # `load_row`, `write_attribute`) stays in gen/models.
  #
  # Modules, not methods of Model: Spinel compiles a module's methods once
  # per class that includes or extends it, typed for that class, so
  # `Post.create(...)` and `post.assign_attributes(...)` answer a Post. A
  # method of the base class that returned `self` would be typed as the base
  # (spikes/NOTES.md rule 5).
  module TypedRecord
    # write_attribute for each pair, String or Symbol keys. Answers self.
    def assign_attributes(attrs)
      PermittedParams.assignable(attrs).each { |k, v| write_attribute(k.to_s.to_sym, v) }
      self
    end

    # Extended by the model of a table. An STI subclass (D164) has these
    # three written out by gen: Ruby does not extend a class with a module
    # its superclass has, so a `from_row` or an overridden `create` of the
    # superclass would come first.
    module ClassMethods
      # new, then save: the record, saved or not (its errors say why).
      def create(attrs = {})
        rec = new(attrs)
        rec.save
        rec
      end

      # new, then save!.
      def create!(attrs = {})
        rec = new(attrs)
        rec.save!
        rec
      end

      # The record a token of `purpose` (Model.generates_token_for) was made
      # for, while it holds; nil for any other token.
      def find_by_token_for(purpose, token)
        text = token.to_s
        id = Cybertrain::Token.id_from(text)
        return nil if id == 0

        rec = find_by(id: id)
        return nil if rec.nil?
        return nil unless rec.token_for__secure?(purpose.to_s, text)

        rec
      end

      # find_by_token_for, raising Cybertrain::InvalidToken for nil.
      def find_by_token_for!(purpose, token)
        rec = find_by_token_for(purpose, token)
        raise Cybertrain::InvalidToken, "invalid #{purpose} token" if rec.nil?

        rec
      end

      # A persisted record from a row of the table.
      def from_row(row)
        # The shared empty Hash, not the `{}` default: one Hash less per row.
        rec = new(Cybertrain::Model::NO_ATTRIBUTES)
        rec.load_row(row)
        rec
      end
    end
  end
end
