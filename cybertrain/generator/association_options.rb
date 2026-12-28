module Cybertrain
  module Gen
    # The options of `has_many`, `has_one` and `belongs_to`: which gen
    # follows, which it takes only with the value Rails has without them,
    # and what to write in place of the others.
    module AssociationOptions
      HAS_MANY = %w[dependent class_name foreign_key primary_key through source as foreign_type inverse_of].freeze
      BELONGS_TO = %w[class_name foreign_key primary_key optional required default dependent counter_cache polymorphic
                      foreign_type touch inverse_of].freeze

      REFUSED = "-"

      # The options gen follows, in the order the messages list them.
      def self.followed(kind) = kind == "belongs_to" ? BELONGS_TO : HAS_MANY

      # The value Rails uses without the option, which says nothing new; ""
      # for an option that gen follows or does not know, REFUSED for one it
      # takes with no value.
      def self.default_of(kind, key)
        case key
        when "validate" then kind == "has_many" ? "true" : "false"
        when "autosave", "strict_loading" then "false"
        when "touch", "required" then kind == "has_one" ? "false" : ""
        when "index_errors", "counter_cache" then kind == "has_many" ? "false" : ""
        when "disable_joins" then kind == "belongs_to" ? "" : "false"
        when "source_type", "query_constraints", "ensuring_owner_was" then REFUSED
        when "before_add", "after_add", "before_remove", "after_remove", "extend", "join_table"
          kind == "has_many" ? REFUSED : ""
        else ""
        end
      end

      # What a line that gives such an option another value is told.
      def self.instead(kind, name, key)
        case key
        when "validate"
          return "gen's has_many keeps no records to leave out of the validation; remove it" if kind == "has_many"

          "write validates_associated :#{name}"
        when "autosave" then "save the records themselves, or write accepts_nested_attributes_for :#{name}"
        when "strict_loading" then "a reader always queries; load the records with includes(:#{name})"
        when "touch" then "write touch: true on the belongs_to that leads back"
        when "required" then "write validates :#{name}, presence: true"
        when "counter_cache" then "write counter_cache: true on the belongs_to that leads back"
        when "source_type" then "a through reads no polymorphic association; write a method with a query"
        when "disable_joins" then "a through is one query with a subquery"
        when "index_errors" then "the errors of nested records have no index"
        when "query_constraints" then "gen reads one key column; write foreign_key: and primary_key:"
        when "ensuring_owner_was" then "it goes with dependent: :destroy_async, which gen does not have"
        when "join_table" then "write class_name: and foreign_key:"
        when "extend" then "write the methods as scopes or class methods of the other model"
        else "write a callback in the other model"
        end
      end
    end
  end
end
