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
      # may be written, nil without such a place.
      Source = Struct.new(:model, :at, :edit, :pre, :filled, :open) do
        def key = [at.file, at.from.line, at.from.column]

        # Whether its records hold what the path leads to.
        def holds?(path)
          full = path.join(".")
          open || filled.include?(full) || pre.any? { |each| each == full || each.start_with?("#{full}.") }
        end
      end

      # A record: path leads to it from those of its Source, loop is the Loop
      # that hands it on, nil for a single one.
      Rec = Struct.new(:model, :source, :path, :loop) do
        # Whether there is one for each turn of a loop that is going on.
        def many? = !loop.nil? && loop.active && !loop.small
      end

      # A relation or an Array of records; as a relation it changes in place,
      # as the runtime's does. own, name: the record and its association it
      # is; narrowed: whether that has a condition or an order of its own; by:
      # the record of a loop its conditions name; loaded: whether it is in
      # memory; small: whether it has few items or may; made: its own Source;
      # query: its Query, nil when that is not known.
      List = Struct.new(:model, :source, :path, :own, :name, :narrowed, :by, :loaded, :small, :made, :query)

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

      # wrote: whether a turn of it writes; held: what is reported if none does.
      Loop = Struct.new(:active, :small, :wrote, :held)

      # A query once per record. kind: :missing (an association that is not
      # preloaded), :counted (`count`, which asks for one that is all the same),
      # :narrowed (a condition on it, or some of its columns) or :query (another query by the record's
      # columns). path: from the source; at: the Span of the read; name: the
      # method that asks.
      Found = Struct.new(:kind, :source, :path, :model, :at, :name)

      # The methods that ask even when the list is in memory.
      COUNTS = %w[count exists?].freeze
      PLUCKS = %w[pluck pluck_int pluck_str pluck_float ids sum_int sum_float].freeze
      # Those that write, and so cost a query each anyway.
      WRITES = %w[save save! create create! update update! update_attribute update_columns update_all update_all_sql
                  update_counters destroy destroy! destroy_all delete delete_all increment! decrement! toggle! touch
                  find_or_create_by insert_all upsert_all execute << attach purge transaction with_lock
                  deliver_now deliver_later perform_later perform_now].to_set.freeze

      # @return [Array<Found>]
      attr_reader :found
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
        @found = []
        @asked = Set.new
        @seen = Set.new
        @shared = Set.new
        @loops = []
        @quiet = 0
        @steps = 0
        @cut = false
        return if @models.unread

        @code = Code.new(self, app)
        @pages = Pages.new(self, app)
        Entries.new(self, app).run
        # A record's list that is read for each record of another list too:
        # it is that one that loads what is read here.
        @found.reject! { |found| @shared.include?(found.source.key) }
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

      # --- values -----------------------------------------------------------------

      def source(model, at, edit: nil, open: false) = Source.new(model, at, edit, Set.new, Set.new, open)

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

        # Lists of two origins: `includes` belongs to both, so it is not
        # written for the reader.
        List.new(one.model, both(one, other), [], nil, nil, false, nil, one.loaded && other.loaded,
                 one.small || other.small)
      end

      def both(one, other)
        return one.source if one.source.equal?(other.source)

        made = Source.new(one.model, one.source.at, nil, below(one) | below(other), Set.new,
                          one.source.open || other.source.open)
        made.filled.merge(below(one, :filled) | below(other, :filled))
        made
      end

      # The paths a value's source holds from it on.
      def below(value, which = :pre)
        held = value.source[which]
        return held if value.path.empty?

        start = "#{value.path.join(".")}."
        held.select { |path| path.start_with?(start) }.to_set { |path| path.delete_prefix(start) }
      end

      # --- reads ------------------------------------------------------------------

      # A record's association, by a call that stands at `at`.
      # @return [Rec, List, nil]
      def association(record, plan, at, edit = nil)
        path = [*record.path, plan.name]
        if plan.kind == :has_many && !plan.singular?
          kept = record.many? || record.source.holds?(path)
          own = source(plan.model, at, edit: edit)
          @shared << own.key if record.many?
          return List.new(plan.model, kept ? record.source : own, kept ? path : [], record, plan.name, false, nil,
                          false, false, own, child_query(plan, at))
        end
        report(:missing, record, plan.name, at) unless record.source.holds?(path)
        record.source.filled << path.join(".")
        Rec.new(plan.model, record.source, path, record.loop) if !plan.polymorphic? && @models.model?(plan.model)
      end

      # Of a `has_many`, but for one through another table.
      def child_query(plan, at)
        return nil if plan.foreign_key.to_s.empty?

        columns = [plan.foreign_key, plan.type_column].reject { |column| column.to_s.empty? }
        Query.all.with(equal: columns.to_h { |column| [column, at] })
      end

      # The list's rows are asked for by the method name.
      def ask(list, name, at)
        return if list.loaded

        query = list.query
        query = query.with(limited: true) if query && %w[first last find_by find_by! find].include?(name)
        @asked << Asked.new(list.model, query, action) if query
        own = list.own
        if own&.many?
          held = own.source.holds?([*own.path, list.name])
          if list.narrowed then hold(:narrowed, own, list.name, at, name)
          elsif COUNTS.include?(name) then hold(:counted, own, list.name, at, name)
          elsif PLUCKS.include?(name) then hold(:narrowed, own, list.name, at, name)
          elsif !held then report(:missing, own, list.name, at, name)
          end
        elsif list.by&.many? then hold(:query, list.by, list.model, at, name)
        end
      end

      # The list in memory, as `to_a` gives it: a relation asks each time.
      def rows(list, name, at)
        return list if list.loaded

        ask(list, name, at)
        list.dup.tap { |copy| copy.loaded = true }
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
      def each(list)
        turn = Loop.new(true, list.small, false, [])
        @loops.push(turn)
        yield Rec.new(list.model, list.source, list.path, turn)
      ensure
        turn.active = false
        @loops.pop
        turn.held.each { |found| keep(found) } unless turn.wrote
      end

      # Runs the block as the body of a loop over things that are no records.
      def turning(&) = each(List.new("", source("", nil, open: true), [], nil, nil, false, nil, true, true), &)

      def wrote = @loops.each { |turn| turn.wrote = true }

      def report(kind, record, name, at, method = name)
        return unless @quiet.zero? && record.many? && !record.source.open
        # `includes` does not take every association.
        return if kind == :missing && !@models.included(record.model).include?(name)

        keep(Found.new(kind, record.source, [*record.path, name], record.model, at, method))
      end

      # The same for a query that is no fault beside a write.
      def hold(kind, record, name, at, method)
        return unless @quiet.zero? && record.many? && !record.source.open

        record.loop.held << Found.new(kind, record.source, [*record.path, name], record.model, at, method)
      end

      private

      def keep(found)
        key = [found.kind == :missing ? :missing : [found.at.file, found.at.from], found.source.key, found.path]
        @found << found if @seen.add?(key)
      end
    end
  end
end

require "cybertrain/check/loads/code"
require "cybertrain/check/loads/pages"
require "cybertrain/check/loads/entries"
