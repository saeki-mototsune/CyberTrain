require "cybertrain/check/render_sites"
require "cybertrain/check/types/inference"

module Cybertrain
  module Check
    # Which queries run once per record: the application followed as it runs,
    # request by request, with what each list of records was loaded with.
    #
    # Every action that a route leads to is read from its callbacks to its
    # templates and layout, and then each method that none of them reached.
    # A value is a record or a list of them, with the Source it comes from, or
    # nil: not known. Of what is not known nothing is said, so whatever is not
    # followed may hide a query here and never makes one up.
    #
    # Loads::Code reads the Ruby, Loads::Pages the templates; this file has the
    # values, and what a read of them costs.
    class Loads
      # Lists of a literal limit up to this are left alone.
      FEW = 5
      # The expressions read before it gives up, and the methods inside another.
      MOST_STEPS = 600_000
      MOST_DEEP = 30

      # Where a list of records is made. pre: the paths it is loaded with
      # ("comments.user"); filled: those some code read or set since; open:
      # whether that may be more. at: the Span; edit: where `.includes(...)`
      # may be written, nil without such a place; under: the conditions it was
      # made under.
      Source = Struct.new(:model, :at, :edit, :pre, :filled, :open, :under) do
        def key = [at.file, at.from.line, at.from.column]

        # Whether its records hold what the path leads to.
        def holds?(path)
          full = path.join(".")
          open || filled.include?(full) || pre.any? { |each| each == full || each.start_with?("#{full}.") }
        end
      end

      # A record: path leads to it from those of its Source, loop is the Loop
      # that hands it on, nil for a single one; back: the name of the
      # association that is set to the record it was read from, and that record.
      Rec = Struct.new(:model, :source, :path, :loop, :back) do
        # Whether there is one for each turn of a loop that is going on.
        def many? = !loop.nil? && loop.active && !loop.small
      end

      # A relation or an Array of records. A chain method answers another one
      # (chained), as the runtime's does. own, name: the record and its association it
      # is; narrowed: whether that has a condition or an order of its own; by:
      # the record of a loop its conditions name; loaded: whether it is in
      # memory; small: whether it has few items or may; made: its own Source;
      # query: its Query, nil when that is not known; picked: whether Ruby took
      # these from more of them.
      List = Struct.new(:model, :source, :path, :own, :name, :narrowed, :by, :loaded, :small, :made, :query, :picked)

      # The rows a relation asks for. equal, ranges: the columns its conditions
      # hold for, by the Span of each; orders: [column, Span] in turn; limited:
      # whether it takes the first few of them.
      Query = Struct.new(:equal, :ranges, :orders, :limited) do
        def self.all = new({}, {}, [], false)
        def with(**changes) = Query.new(*to_h.merge(changes).values)
        def columns = equal.keys | ranges.keys
      end

      # One that ran: asked is its Query, action the routed action that ran it
      # ("ArticlesController#index"), nil for another method.
      Asked = Struct.new(:model, :query, :action)

      # A value of a record's column; a number; what gives nothing (nil, []);
      # a Hash of lists by some key.
      Column = Struct.new(:record, :name)
      Number = Struct.new(:value)
      Groups = Struct.new(:list)
      NONE = :none

      # wrote: whether a turn of it writes; held: what is reported if none does;
      # some: whether it may not come to every record of the source.
      Loop = Struct.new(:active, :small, :wrote, :held, :some)

      # A condition that what follows stands under. about: what it asks the
      # presence of, each the key of a Source and a path from it, nil when it
      # asks more; record: whether it depends on the record of a loop.
      class Condition
        attr_reader :about, :record

        def initialize(about = nil, record = false)
          @about = about
          @record = record
        end

        # Whether it holds wherever there is something to read at the path.
        def of?(source, path)
          !about.nil? && about.all? { |key, start| key == source.key && path.first(start.size) == start }
        end

        def with(other) = Condition.new(about && other.about && (about + other.about), record || other.record)
      end
      SOMETIMES = Condition.new

      # The value of `x.nil?`, `list.any?`, and the size of a list: about, as a
      # Condition's.
      There = Struct.new(:about)
      Sized = Struct.new(:about)

      # A query once per record. kind: :missing (an association that is not
      # preloaded), :some (the same, of which it reads a part: its size, its
      # first), :counted (`count`, which asks for one that is all the same),
      # :narrowed (a condition on it, or some of its columns) or :query (another
      # query by the record's columns). path: from the source; at: the Span of
      # the read; name: the method that asks; sure: whether each record of the
      # list comes to it.
      Found = Struct.new(:kind, :source, :path, :model, :at, :name, :sure) do
        # Of what is found of one association, which says most.
        def weight = kind == :some ? 0 : (sure ? 2 : 1)
      end

      # The methods that need no more than a part of an association, and ask for
      # that alone when it is not loaded.
      PARTS = %w[size length empty? any? none? one? many? first first! last last! second third fourth fifth forty_two
                 second_to_last third_to_last second! third! fourth! fifth! forty_two! second_to_last! third_to_last!
                 sole include? member? exclude? blank? present? presence count
                 exists? take take!].to_set.freeze

      # The methods that ask even when the list is in memory.
      COUNTS = %w[count exists?].freeze
      OWN_QUERY = /\A(?:ids|pick|find|find_by!?|find_sole_by|(?:pluck|sum|minimum|maximum|average|count_by)(?:_\w+)?)\z/
      # Those that write, and so cost a query each anyway.
      WRITES = %w[save save! create create! update update! update_attribute update_columns update_all update_all_sql
                  update_counters destroy destroy! destroy_all delete delete_all delete_by increment! decrement! toggle! touch
                  find_or_create_by find_or_create_by! create_or_find_by create_or_find_by! first_or_create
                  first_or_create! destroy_by touch_all insert insert! upsert insert_all insert_all! upsert_all
                  execute << push append concat replace clear attach purge transaction with_lock deliver_now deliver_later perform_later perform_now].to_set.freeze

      # @return [Array<Found>]
      def found = @found.values

      # @return [Array<Asked>] every query whose rows are known
      attr_reader :asked
      # The action being run.
      attr_accessor :action
      # Whether it gave up before the end.
      attr_reader :cut

      # @param app [App]
      def initialize(app)
        @app = app
        @classes = app.classes
        @types = app.types
        @models = @types.models
        @sites = app.render_sites
        @found = {}
        @asked = Set.new
        @shared = Set.new
        @loops = []
        @conditions = [].freeze
        @touched = false
        @left = nil
        @quiet = 0
        @steps = 0
        @cut = false
        return if @models.unread

        @code = Code.new(self, app)
        @pages = Pages.new(self, app)
        Entries.new(self, app).run
        # A record's list that is read for each record of another list too:
        # it is that one that loads what is read here.
        @found.reject! { |_, found| @shared.include?(found.source.key) }
      end

      attr_reader :code, :pages, :models, :types, :loops

      # Counts one more expression; whether to go on.
      def step
        @cut ||= (@steps += 1) > MOST_STEPS
        !@cut
      end

      # Runs the block without reporting what it reads: it runs once, or
      # seldom, or what it reads is kept.
      def quietly(quiet = true)
        @quiet += 1 if quiet
        yield
      ensure
        @quiet -= 1 if quiet
      end

      # --- conditions -------------------------------------------------------------

      # The Condition whose value the block reads.
      def asked_by
        before = @touched
        @touched = false
        value = yield
        Condition.new(there(value)&.about, @touched)
      ensure
        @touched ||= before
      end

      # Runs the block under a condition.
      def under(condition)
        before = @conditions
        @conditions = [*before, condition].freeze if condition
        yield
      ensure
        @conditions = before
      end

      # `return`, `next` and `break`: what follows runs when that did not.
      def leave = @left = SOMETIMES

      # The condition under which the block left, nil when it did not.
      def leaving(condition = nil)
        before = @left
        @left = nil
        yield
        @left && (condition ? (@left.equal?(SOMETIMES) ? condition : condition.with(@left)) : @left)
      ensure
        @left = before
      end

      # What follows in the method or the block stands under it as well.
      def left(condition) = condition && (@left = @left ? @left.with(condition) : condition)

      # A value that a condition reads.
      def touch(value)
        case value
        when Rec then @touched ||= value.many?
        when Column then @touched ||= value.record.many?
        when List then @touched ||= !value.own.nil? && value.own.many?
        end
        value
      end

      # What a condition of this value asks the presence of, nil when it asks
      # more than that.
      # @return [There, nil]
      def there(value)
        case value
        when There then value
        when Sized then There.new(value.about)
        when Rec then There.new([[value.source.key, value.path]])
        when List
          return There.new([[value.source.key, value.path]]) if value.own.nil?

          There.new([[value.own.source.key, [*value.own.path, value.name]]]) unless value.narrowed
        when Column
          # `comment.user_id` is there when `comment.user` is.
          record = value.record
          plans = @models.table(record.model).plans.select { |plan| plan.kind == :belongs_to }
          plan = plans.find { |each| each.foreign_key == value.name }
          plan && There.new([[record.source.key, [*record.path, plan.name]]])
        end
      end

      # What sets a read here of the source's records apart from others.
      def standing(source)
        more = @conditions.reject { |each| source.under.any? { |other| other.equal?(each) } }
        more.map { |each| [each.about, each.record] }
      end

      # How surely each record of the source comes to a read of the path that
      # stands here: :always, :sometimes, or nil when a condition on a record of
      # a loop picks those that do.
      def reaches(record, path)
        more = @conditions.reject do |each|
          record.source.under.any? { |other| other.equal?(each) } || each.of?(record.source, path)
        end
        return nil if more.any? { |each| each.record && each.about.nil? }

        more.empty? && !record.loop.some ? :always : :sometimes
      end

      # --- values -----------------------------------------------------------------

      def source(model, at, edit: nil, open: false)
        Source.new(model, at, edit, Set.new, Set.new, open, @conditions)
      end

      # A new relation of all the model's records.
      def all(model, at, edit = nil)
        List.new(model, source(model, at, edit: edit), [], nil, nil, false, nil, false, false, nil, Query.all)
      end

      # A record of which nothing else is known.
      def stranger(model, at) = Rec.new(model, source(model, at, open: true), [], nil)

      # What either of two values may be, nil when one is not known.
      def join(one, other)
        return other if one == NONE
        return one if other == NONE || one.equal?(other)
        return nil if one.nil? || other.nil? || one.class != other.class

        case one
        when Rec then join_records(one, other)
        when List then join_lists(one, other)
        else one == other ? one : nil
        end
      end

      def join_records(one, other)
        return nil unless one.model == other.model
        return one if one.source.equal?(other.source) && one.path == other.path && one.loop.equal?(other.loop)

        Rec.new(one.model, both(one, other), one.path == other.path ? one.path : [], one.many? ? one.loop : other.loop)
      end

      def join_lists(one, other)
        return nil unless one.model == other.model
        return one if one.source.equal?(other.source) && one.path == other.path && one.name == other.name

        origins = [one, other].map { |list| (list.made || list.source).key }
        return join_chained(one, other) if origins.uniq.one? && one.own.equal?(other.own)

        # Lists of two origins: `includes` belongs to both, so it is not
        # written for the reader.
        List.new(one.model, both(one, other), [], nil, nil, false, nil, one.loaded && other.loaded,
                 one.small || other.small, nil, nil, one.picked || other.picked)
      end

      # `list = list.where(...) if some`: a list and what was chained from it.
      def join_chained(one, other)
        size = ->(list) { list.query ? list.query.columns.size + list.query.orders.size : 0 }
        more = one.narrowed == other.narrowed ? [one, other].max_by(&size) : [one, other].find(&:narrowed)
        more.dup.tap do |list|
          list.source = both(one, other)
          list.source.edit = more.source.edit
          list.by = one.by || other.by
          list.loaded = one.loaded && other.loaded
          list.small = one.small || other.small
          list.picked = one.picked || other.picked
          list.query = nil if one.query.nil? || other.query.nil?
        end
      end

      def both(one, other)
        return one.source if one.source.equal?(other.source)

        paths = ->(which) { [one, other].map { |each| below(each.source[which], each.path) }.reduce(:|) }
        made = Source.new(one.model, one.source.at, nil, paths.(:pre), paths.(:filled),
                          one.source.open || other.source.open, one.source.under & other.source.under)
        made
      end

      # Those of the paths that lead on from one, from it on.
      def below(held, path)
        return held if path.empty?

        start = "#{path.join(".")}."
        held.select { |path| path.start_with?(start) }.to_set { |path| path.delete_prefix(start) }
      end

      # --- reads ------------------------------------------------------------------

      # A record's association, by a call that stands at `at`.
      # @return [Rec, List, nil]
      def association(record, plan, at, edit = nil)
        return record.back.last if record.back&.first == plan.name

        path = [*record.path, plan.name]
        if plan.kind == :has_many && !plan.singular?
          kept = record.many? || record.source.holds?(path)
          own = source(plan.model, at, edit: edit)
          @shared << own.key if record.many?
          return List.new(plan.model, kept ? record.source : own, kept ? path : [], record, plan.name, false, nil,
                          false, false, own, child_query(plan, at))
        end
        report(:missing, record, plan.name, at) unless record.source.holds?(path)
        record.source.filled << path.join(".") if !record.many? || reaches(record, path) == :always
        return if plan.polymorphic? || !@models.model?(plan.model)

        Rec.new(plan.model, record.source, path, record.loop, back(record, plan, record.source, path))
      end

      # A record of the list, of the loop if there is one.
      def one_of(list, loop = nil)
        plan = list.own && @models.association(list.own.model, list.name)
        Rec.new(list.model, list.source, list.path, loop, plan && back(list.own, plan, list.source, list.path))
      end

      # What the runtime sets on the records an association gives, unless the
      # query loads it anew.
      def back(owner, plan, source, path)
        found = plan.inverse_ones.to_h[plan.model] || plan.inverse_belongs_to
        [found, owner] unless found == "" || source.holds?([*path, found])
      end

      # Of a `has_many`, but for one through another table.
      def child_query(plan, at)
        return nil if plan.foreign_key.to_s.empty?

        columns = [plan.foreign_key, plan.type_column].reject { |column| column.to_s.empty? }
        Query.all.with(equal: columns.to_h { |column| [column, at] })
      end

      # The list's rows are asked for by the method name; whole: whether all of
      # them are read; cells: whether it is a `pluck` or a `pick` that the
      # records answer once they are loaded.
      def ask(list, name, at, whole: !PARTS.include?(name), cells: false)
        return if list.loaded || WRITES.include?(name)

        @asked << Asked.new(list.model, list.query, action) if list.query
        own = list.own
        if own&.many?
          if list.narrowed || (OWN_QUERY.match?(name) && !cells) then hold(:narrowed, own, list.name, at, name)
          elsif own.source.holds?([*own.path, list.name])
            hold(:counted, own, list.name, at, name) if COUNTS.include?(name)
          elsif whole then report(:missing, own, list.name, at, name)
          else hold(:some, own, list.name, at, name)
          end
        elsif list.by&.many? then hold(:query, list.by, list.model, at, name)
        end
      end

      # The list in memory, as `to_a` gives it: a relation asks each time.
      def rows(list, name, at, whole: true)
        return list if list.loaded

        ask(list, name, at, whole: whole)
        list.dup.tap { |copy| copy.loaded = true }
      end

      # The relation a chain method answers, before what the method does to it:
      # what it is given to load is its own. An association's is loaded with
      # its record until it is narrowed.
      def chained(list)
        apart = ->(source) { source&.dup&.tap { |copy| copy.pre, copy.filled = source.pre.dup, Set.new } }
        list.dup.tap do |copy|
          copy.made = apart.(list.made)
          copy.source = apart.(list.source) unless list.own && list.source.equal?(list.own.source)
        end
      end

      # A condition, an order or a limit: no association any longer that
      # `includes` could load.
      def narrow(list)
        list.narrowed = true
        return if list.own.nil? || !list.source.equal?(list.own.source)

        list.source = list.made
        list.path = []
      end

      # Runs the block for each item of a list, with one of them.
      # @param some [Boolean] whether it may stop before the last
      def each(list, some: false)
        some ||= list.picked || (!list.own.nil? && list.own.many? && list.own.loop.some)
        turn = Loop.new(true, list.small, false, [], some)
        @loops.push(turn)
        yield one_of(list, turn)
      ensure
        turn.active = false
        @loops.pop
        turn.held.each { |found| keep(found) } unless turn.wrote
      end

      # Runs the block as the body of a loop over things that are no records.
      def turning(&) = each(List.new("", source("", nil, open: true), [], nil, nil, false, nil, true, true), &)

      def wrote = @loops.each { |turn| turn.wrote = true }

      def report(kind, record, name, at, method = name)
        found_at(kind, record, name, at, method) { |found| keep(found) }
      end

      # The same for a query that is no fault beside a write.
      def hold(kind, record, name, at, method)
        found_at(kind, record, name, at, method) { |found| record.loop.held << found }
      end

      private

      def found_at(kind, record, name, at, method)
        return unless @quiet.zero? && record.many? && !record.source.open
        # `includes` does not take every association.
        return if kind == :missing && !@models.included(record.model).include?(name)

        path = [*record.path, name]
        sure = reaches(record, path)
        yield Found.new(kind, record.source, path, record.model, at, method, sure == :always) if sure
      end

      def keep(found)
        place = %i[missing some].include?(found.kind) ? :missing : [found.at.file, found.at.from]
        key = [place, found.source.key, found.path]
        known = @found[key]
        @found[key] = found if known.nil? || known.weight < found.weight
      end
    end
  end
end

require "cybertrain/check/loads/code"
require "cybertrain/check/loads/pages"
require "cybertrain/check/loads/entries"
