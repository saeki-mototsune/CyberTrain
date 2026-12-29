module Cybertrain
  module Gen
    # The options of `has_many`, `has_one`, `belongs_to` and
    # `has_and_belongs_to_many`: which gen
    # follows, which it takes only with the value Rails has without them,
    # and what to write in place of the others.
    module AssociationOptions
      HAS_MANY = %w[dependent class_name foreign_key primary_key through source source_type as foreign_type
                    inverse_of].freeze
      BELONGS_TO = %w[class_name foreign_key primary_key optional required default dependent counter_cache polymorphic
                      foreign_type touch inverse_of].freeze

      HABTM = %w[class_name join_table foreign_key association_foreign_key].freeze

      REFUSED = "-"

      # The options gen follows, in the order the messages list them.
      def self.followed(kind)
        return HABTM if kind == "has_and_belongs_to_many"

        kind == "belongs_to" ? BELONGS_TO : HAS_MANY
      end

      # The value Rails uses without the option, which says nothing new; ""
      # for an option that gen follows or does not know, REFUSED for one it
      # takes with no value.
      def self.default_of(kind, key)
        many = kind == "has_many" || kind == "has_and_belongs_to_many"
        case key
        when "validate" then many ? "true" : "false"
        when "autosave", "strict_loading" then "false"
        when "touch", "required" then kind == "has_one" ? "false" : ""
        when "index_errors", "counter_cache" then kind == "has_many" ? "false" : ""
        when "disable_joins" then kind == "has_many" || kind == "has_one" ? "false" : ""
        when "query_constraints", "ensuring_owner_was" then REFUSED
        when "before_add", "after_add", "before_remove", "after_remove", "extend" then many ? REFUSED : ""
        when "join_table" then kind == "has_many" ? REFUSED : ""
        when "dependent", "through" then kind == "has_and_belongs_to_many" ? REFUSED : ""
        else ""
        end
      end

      # What a line that gives such an option another value is told.
      def self.instead(kind, name, key)
        case key
        when "validate"
          return "gen's #{kind} keeps no records to leave out of the validation; remove it" unless kind == "has_one"

          "write validates_associated :#{name}"
        when "autosave"
          return "save the records themselves" if kind == "has_and_belongs_to_many"

          "save the records themselves, or write accepts_nested_attributes_for :#{name}"
        when "dependent" then "the rows of the join table go with the record; remove it"
        when "through" then "write has_many :#{name}, through:"
        when "strict_loading" then "a reader always queries; load the records with includes(:#{name})"
        when "touch" then "write touch: true on the belongs_to that leads back"
        when "required" then "write validates :#{name}, presence: true"
        when "counter_cache" then "write counter_cache: true on the belongs_to that leads back"
        when "disable_joins" then "a through is one query with joins"
        when "index_errors" then "the errors of nested records have no index"
        when "query_constraints" then "gen reads one key column; write foreign_key: and primary_key:"
        when "ensuring_owner_was" then "it goes with dependent: :destroy_async, which gen does not have"
        when "join_table" then "write has_and_belongs_to_many :#{name}"
        when "extend" then "write the methods as scopes or class methods of the other model"
        else
          return "write has_many :#{name}, through: a model of the join table, with a callback there" if
            kind == "has_and_belongs_to_many"

          "write a callback in the other model"
        end
      end
    end
  end
end
