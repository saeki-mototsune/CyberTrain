module Cybertrain
  module Check
    module Types
      # What the methods of the framework and of Ruby give: the part of it that
      # leads on to a model, or that a template can go wrong with. A name that
      # is not here gives an unknown value.
      class Results
        RECORD = %w[new build create create! find_by! find_or_create_by find_or_create_by! find_or_initialize_by
                    create_or_find_by create_or_find_by! first_or_create first_or_create! first_or_initialize
                    first! last! second! third! fourth! fifth! forty_two! second_to_last! third_to_last! take! sole
                    find_sole_by].freeze
        MAYBE_RECORD = %w[first last second third fourth fifth forty_two second_to_last third_to_last find_by].freeze
        RECORDS = %w[to_a destroy_all destroy_by find_by_sql].freeze
        # Those that hand the block the new record.
        MAKING = %w[find_or_create_by find_or_create_by! find_or_initialize_by create_or_find_by create_or_find_by!
                    first_or_create first_or_create! first_or_initialize].freeze
        # A relation's, and its model's class.
        QUERY = {
          integer: %w[count size length delete_all delete_by update_all update_all_sql increment update_counters touch_all
                      sum_int count_by_sql],
          float: %w[sum_float], bool: %w[exists? empty? any? none? one? many? include? member? exclude?],
          hash: %w[count_by sum_int_by sum_float_by]
        }.flat_map { |kind, names| names.map { |name| [name, kind] } }.to_h.freeze
        # The kinds of value that are one id.
        ONE_ID = %i[integer float string symbol].freeze
        ID_NAME = /\A(?:\w+_)?id\z/
        LISTS = { "ids" => :integer, "pluck_int" => :integer, "pluck_str" => :string, "pluck_float" => :float }.freeze

        RECORD_SELF = %w[reload lock! increment decrement toggle assign_attributes dup clone].freeze
        RECORD_PLAIN = {
          bool: %w[save save! update valid? invalid? validate! persisted? new_record? destroyed?
                   marked_for_destruction? changed_for_autosave? changed? toggle! update_columns update_attribute],
          string: %w[to_param cache_key], hash: %w[attributes as_json], errors: %w[errors]
        }.flat_map { |kind, names| names.map { |name| [name, kind] } }.to_h.freeze

        # What a column's reader gives.
        COLUMNS = { integer: :integer, bigint: :integer, float: :float, decimal: :float, string: :string, text: :string,
                    boolean: :bool, datetime: :time, date: :date, exact_decimal: :decimal }.freeze

        # The methods of an Array that give one of its items, or as many of
        # them.
        ITEM = %w[first last sample min max pop shift find detect min_by max_by second third fourth fifth
                  second_to_last third_to_last sole].freeze
        SAME = %w[select filter reject sort sort_by reverse take drop take_while drop_while uniq compact shuffle rotate
                  to_a each each_with_index dup itself freeze first last min max sample compact_blank compact_blank! without
                  excluding].freeze
        # A relation's that an Array has not, or by another name.
        LISTED = %w[entries records to_ary compact_blank find_all each_entry reverse_each - &].freeze
        # Those that hand each item to their block, as its first parameter.
        ITEM_BLOCKS = %w[each map collect flat_map collect_concat filter_map find_all many? index rindex
                         index_by index_with minmax_by select filter reject find detect find_index sort_by
                         min_by max_by group_by partition any? all? none? one? count sum each_with_index
                         each_with_object to_h take_while drop_while uniq reverse_each each_entry].to_set.freeze

        # Those that give an Enumerator without a block.
        NEED_BLOCK = %w[each each_with_index map collect select filter reject find detect sort_by min_by max_by
                        find_all each_entry reverse_each group_by take_while drop_while partition].to_set.freeze

        # Ruby's classes, by name and method.
        CONSTANTS = {
          "Time" => { "now" => :time, "current" => :time, "at" => :time },
          "Date" => { "today" => :date, "current" => :date }
        }.freeze

        # What every value answers alike.
        ALWAYS = { "to_s" => :string, "inspect" => :string, "nil?" => :bool, "==" => :bool, "!=" => :bool, "!" => :bool,
                   "is_a?" => :bool, "respond_to?" => :bool, "present?" => :bool, "blank?" => :bool,
                   "in?" => :bool }.freeze
        # A String's that give a String (cybertrain/core_ext/string).
        TEXTS = %w[squish squish! truncate truncate_words truncate_bytes pluralize singularize camelize camelcase underscore
                   dasherize demodulize deconstantize tableize classify humanize titleize titlecase parameterize
                   upcase_first downcase_first strip_heredoc to_query].to_h { |name| [name, :string] }.freeze
        PLAIN = {
          string: TEXTS.merge("upcase" => :string, "downcase" => :string, "strip" => :string, "capitalize" => :string,
                              "to_i" => :integer, "size" => :integer, "length" => :integer, "empty?" => :bool,
                              "starts_with?" => :bool, "ends_with?" => :bool),
          time: { "to_fs" => :string, "strftime" => :string, "iso8601" => :string, "to_i" => :integer,
                  "to_date" => :date },
          date: { "to_fs" => :string, "strftime" => :string, "iso8601" => :string },
          integer: { "to_fs" => :string, "ordinalize" => :string, "to_i" => :integer, "to_f" => :float,
                     "abs" => :integer },
          float: { "to_fs" => :string, "to_i" => :integer, "to_f" => :float, "round" => nil }
        }.freeze

        # @param inference [Inference]
        def initialize(inference)
          @inference = inference
          @models = inference.models
        end

        # The Type of a call's block parameter.
        # @param node [Prism::CallNode]
        def block_item(node, place)
          name = node.name.to_s
          return UNKNOWN if node.receiver.nil?

          on = @inference.type_of(node.receiver, place)
          return UNKNOWN if on.unknown? || on.present.nothing?
          return on if name == "tap"

          Types.join(on.present.atoms.map { |atom| item(atom, name) })
        end

        # A value that is no model's.
        def plain(atom, name, node, place)
          return Types.plain(ALWAYS[name]) if ALWAYS.key?(name)
          return array(atom.of, name, node, place) if atom.kind == :array && !enumerator?(name, node)

          kind = PLAIN.dig(atom.kind, name)
          kind ? Types.plain(kind) : UNKNOWN
        end

        # A record, a relation or a class, by a method of gen's or of the
        # framework's.
        def model(atom, name, node, place)
          return Types.plain(ALWAYS[name]) if ALWAYS.key?(name)

          return Types.of(atom.kind, atom.of) if %w[tap itself freeze].include?(name)
          return UNKNOWN if name == "each" && enumerator?(name, node)

          case atom.kind
          when :record then record(atom.of, name)
          when :class then of_class(atom.of, name, node, place)
          else relation(atom.of, name, node, place)
          end
        end

        # What a column of a record holds, whatever method the application
        # writes over its reader.
        def column(model, name)
          column = @models.column_of(model, name) or return UNKNOWN
          table = @models.table(model)
          named = table.attribute_decls.map(&:name) + table.enums.map(&:enum_attr)
          kind = COLUMNS[@models.columns(model)[column]]
          kind.nil? || named.include?(column) ? UNKNOWN : Types.maybe(Types.plain(kind))
        end

        # Whether a block gives a value by `next`, or ends its call.
        def leaves?(node, returns: false)
          return false if node.nil?

          node.is_a?(Prism::NextNode) || node.is_a?(Prism::BreakNode) || (returns && node.is_a?(Prism::ReturnNode)) ||
            node.compact_child_nodes.any? { |child| leaves?(child, returns: returns) }
        end

        # A call the block of which is missing.
        def enumerator?(name, node) = NEED_BLOCK.include?(name) && node&.block.nil?

        # The record a declaration in a model's class hands its block, one of
        # any model below in an abstract class.
        def record_given(place)
          atom = place.self_type&.only
          return Types.of(:record, atom.of) if atom && %i[class record].include?(atom.kind)

          @inference.any_below(place.owner, :record) || UNKNOWN
        end

        private

        def item(atom, name)
          case atom.kind
          when :array then ITEM_BLOCKS.include?(name) ? atom.of : UNKNOWN
          when :relation, :class
            listed?(name, atom) ? Types.of(:record, atom.of) : of_query(atom, name)
          when :record then name == "then" ? Types.of(:record, atom.of) : UNKNOWN
          else UNKNOWN
          end
        end

        # Whether a relation, or a model's class that hands the name to `all`,
        # gives each of its records to a block of the name.
        def listed?(name, atom)
          ITEM_BLOCKS.include?(name) && (atom.kind == :relation || Framework.delegated.include?(name))
        end

        def of_query(atom, name)
          case name
          when "find_each", *MAKING then Types.of(:record, atom.of)
          when "find_in_batches" then Types.array(Types.of(:record, atom.of))
          when "in_batches" then Types.of(:relation, atom.of)
          else UNKNOWN
          end
        end

        def of_class(model, name, node, place)
          return Types.of(:record, model) if %w[new create create!].include?(name)
          return Types.of(:relation, model) if name == "all"

          Framework.delegated.include?(name) ? relation(model, name, node, place) : UNKNOWN
        end

        def relation(model, name, node, place)
          record = Types.of(:record, model)
          return in_memory(record, name, node, place) if in_memory?(name, node)
          return Types.maybe(Types.of(:relation, model)) if name == "presence"
          return one_or_several(model, name, node, place) if %w[find take].include?(name)
          return Types.of(:relation, model) if Framework.chained.include?(name) || %w[all dup unscoped].include?(name)
          return Types.of(:record, model) if RECORD.include?(name)
          return Types.maybe(Types.of(:record, model)) if MAYBE_RECORD.include?(name)
          return Types.array(Types.of(:record, model)) if RECORDS.include?(name) || name == "each"
          return Types.array(Types.plain(@models.columns(model)["id"])) if name == "ids"
          return Types.array(Types.plain(LISTS[name])) if LISTS.key?(name)
          return Types.plain(:page) if name == "page"
          return Types.plain(:keyset_page) if name == "keyset_page"

          QUERY.key?(name) ? Types.plain(QUERY[name]) : UNKNOWN
        end

        # Whether a call on a relation is read from the Array of its records:
        # `map { }`, `reverse`, `first(3)`, and `select` and `find` with a
        # block.
        def in_memory?(name, node)
          return true if Framework.listing.include?(name)
          return !node&.block.nil? if %w[select find].include?(name)

          %w[first last].include?(name) && !node&.arguments.nil?
        end

        def in_memory(record, name, node, place)
          return UNKNOWN if enumerator?(name, node)
          return Types.array(record) if LISTED.include?(name)

          array(record, name, node, place)
        end

        # `find(id)` and `take` give a record, `find(ids)`, `find(1, 2)` and
        # `take(5)` an Array. An argument that is not clearly one id leaves
        # it unknown: a list of ids may come from anywhere.
        def one_or_several(model, name, node, place)
          record = Types.of(:record, model)
          given = node&.arguments&.arguments.to_a
          return UNKNOWN if given.any?(Prism::SplatNode)
          # The loads ask by the name alone.
          return record if node.nil? && name == "find"
          return given.empty? ? Types.maybe(record) : Types.array(record) if name == "take"
          return Types.array(record) if given.size > 1 || given.first.is_a?(Prism::ArrayNode)
          return UNKNOWN if given.empty?

          type = @inference.type_of(given.first, place)
          return Types.array(record) if type.only&.kind == :array

          one_id?(given.first, type) ? record : UNKNOWN
        end

        # Whether an argument of `find` can be one id alone: a number or a
        # text, or by its name (`article.id`, `message.user_id`, a variable
        # `id`, `params[:id]`, `params.expect(:article_id)`,
        # `Cybertrain::Cast.int(...)`).
        def one_id?(node, type)
          unless type.unknown?
            kinds = type.present.atoms.map(&:kind)
            return kinds.any? && (kinds - ONE_ID).empty?
          end
          return node.name.match?(ID_NAME) if node.is_a?(Prism::LocalVariableReadNode)
          return false unless node.is_a?(Prism::CallNode)

          keys = node.arguments&.arguments.to_a
          return node.name.match?(ID_NAME) if keys.empty? && node.block.nil?
          return true if node.name == :int && node.receiver&.slice == "Cybertrain::Cast"
          return false unless %i[[] fetch expect require required].include?(node.name) && params?(node.receiver)

          key = keys.first
          (key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)) && key.unescaped.match?(ID_NAME)
        end

        def params?(node) = node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == :params

        def record(model, name)
          return Types.of(:record, model) if RECORD_SELF.include?(name)
          return Types.plain(RECORD_PLAIN[name]) if RECORD_PLAIN.key?(name)

          plan = @models.association(model, name)
          return association(plan) if plan

          column(model, name)
        end

        def association(plan)
          return UNKNOWN if plan.polymorphic? || !@models.model?(plan.model)

          many = plan.kind == :has_many && !plan.singular?
          many ? Types.of(:relation, plan.model) : Types.maybe(Types.of(:record, plan.model))
        end

        # --- arrays -----------------------------------------------------------------

        def array(items, name, node, place)
          given = node&.arguments&.arguments.to_a
          # `sample(random: x)`.
          return UNKNOWN if given.any? { |each| each.is_a?(Prism::KeywordHashNode) || each.is_a?(Prism::SplatNode) }
          return Types.maybe(items) if ITEM.include?(name) && given.empty?
          return index(items, given) if %w[[] at].include?(name)
          return Types.array(name == "compact" ? items.present : items) if SAME.include?(name)

          case name
          when "map", "collect" then mapped(items, node, place)
          when "+" then added(items, given, place)
          when "size", "length", "count" then Types.plain(:integer)
          when "empty?", "any?", "all?", "none?", "include?", "exclude?", "many?" then Types.plain(:bool)
          when "join" then Types.plain(:string)
          when "presence" then Types.maybe(Types.array(items))
          when "group_by", "to_h", "tally", "index_by", "index_with" then Types.plain(:hash)
          else UNKNOWN
          end
        end

        def index(items, given)
          return UNKNOWN unless given.size == 1

          given.first.is_a?(Prism::IntegerNode) ? Types.maybe(items) : UNKNOWN
        end

        def added(items, given, place)
          other = given.size == 1 ? @inference.type_of(given.first, place) : UNKNOWN
          return UNKNOWN if other.unknown? || !other.atoms.all? { |atom| atom.kind == :array }

          Types.array(Types.join([items, other.items]))
        end

        # `map(&:author)` and `map { |post| post.author }`.
        def mapped(items, node, place)
          block = node&.block
          if block.is_a?(Prism::BlockArgumentNode) && block.expression.is_a?(Prism::SymbolNode)
            return Types.array(@inference.result(items, block.expression.unescaped))
          end
          return Types.array(UNKNOWN) unless block.is_a?(Prism::BlockNode) && !leaves?(block.body)

          Types.array(@inference.type_of(block.body, place))
        end
      end
    end
  end
end
