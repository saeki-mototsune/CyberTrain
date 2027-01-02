# Cybertrain::Relation, continued: what a relation answers as a list of
# its records, Enumerable's and Array's methods (`posts.map { }`,
# `posts.group_by(&:author_id)`, `posts[0]`). Required at the end of
# cybertrain/relation.rb, after relation/finders.rb.
module Cybertrain
  # Each reads the records as `to_a` does, so it queries, or takes the
  # preloaded ones, and gives them to the Array's method of the same name:
  # docs/design.md D137. None answers a relation, so they are the base
  # class's and compiled once, not once for each model; what answers one, or
  # asks a query of its own, is TypedRelation's.
  #
  # `to_a.map(&blk)` and not a loop of its own: Spinel then types the block
  # and its answer at each call (spikes/NOTES.md rule 136). A method that no
  # application calls is not compiled.
  class Relation
    # The records: TypedRelation#to_a, which every generated Relation has.
    def to_a = raise(NotImplementedError, "#{self.class} has no records: cybertrain gen writes the relations")

    # --- with a block for each record ---------------------------------------

    def map(&blk) = to_a.map(&blk)
    def collect(&blk) = to_a.map(&blk)
    def flat_map(&blk) = to_a.flat_map(&blk)
    def collect_concat(&blk) = to_a.flat_map(&blk)
    def filter_map(&blk) = to_a.filter_map(&blk)
    def filter(&blk) = to_a.select(&blk)
    def find_all(&blk) = to_a.select(&blk)
    def reject(&blk) = to_a.reject(&blk)
    def partition(&blk) = to_a.partition(&blk)
    def group_by(&blk) = to_a.group_by(&blk)
    def sort_by(&blk) = to_a.sort_by(&blk)
    def sort(&blk) = to_a.sort(&blk)
    def min_by(&blk) = to_a.min_by(&blk)
    def max_by(&blk) = to_a.max_by(&blk)
    def min(&blk) = to_a.min(&blk)
    def max(&blk) = to_a.max(&blk)
    def minmax(&blk) = to_a.minmax(&blk)
    def minmax_by(&blk) = to_a.minmax_by(&blk)
    def detect(&blk) = to_a.detect(&blk)
    def take_while(&blk) = to_a.take_while(&blk)
    def drop_while(&blk) = to_a.drop_while(&blk)
    def all?(&blk) = to_a.all?(&blk)
    def uniq(&blk) = to_a.uniq(&blk)
    def to_h(&blk) = to_a.to_h(&blk)
    def each_with_index(&blk) = to_a.each_with_index(&blk)
    def each_with_object(memo, &blk) = to_a.each_with_object(memo, &blk)
    def each_entry(&blk) = to_a.each(&blk)
    def reverse_each(&blk) = to_a.reverse_each(&blk)
    def each_slice(count, &blk) = to_a.each_slice(count, &blk)
    def each_cons(count, &blk) = to_a.each_cons(count, &blk)
    def chunk_while(&blk) = to_a.chunk_while(&blk)
    def slice_when(&blk) = to_a.slice_when(&blk)
    def cycle(count = nil, &blk) = to_a.cycle(count, &blk)

    # The place of the record, or of the first the block is true for.
    def index(record = nil, &blk) = blk.nil? ? to_a.index(record) : to_a.index(&blk)
    def find_index(record = nil, &blk) = blk.nil? ? to_a.index(record) : to_a.index(&blk)
    def rindex(record = nil, &blk) = blk.nil? ? to_a.rindex(record) : to_a.rindex(&blk)

    # `inject(0) { |sum, post| }`; without a first value the first record is
    # it, as Ruby has it.
    def inject(*first, &blk)
      return to_a.inject(&blk) if first.empty?

      to_a.inject(first[0], &blk)
    end

    def reduce(*first, &blk) = inject(*first, &blk)

    # ActiveSupport's: a Hash of the records by what the block says of each,
    # the last one where two agree.
    def index_by(&blk)
      raise ArgumentError, "index_by takes a block" if blk.nil?

      out = {}
      to_a.each { |rec| out[blk.call(rec)] = rec }
      out
    end

    # ActiveSupport's: a Hash from each record to what the block says of it,
    # or to one value for all, `index_with(0)`.
    def index_with(*default, &blk)
      raise ArgumentError, "index_with takes a block or a value" if blk.nil? && default.size != 1

      out = {}
      if blk.nil?
        to_a.each { |rec| out[rec] = default[0] }
      else
        to_a.each { |rec| out[rec] = blk.call(rec) }
      end
      out
    end

    # ActiveSupport's: Arrays of `count` records, the last filled up with
    # `fill_with`, or left short for false; a block gets each.
    def in_groups_of(count, fill_with = nil, &blk)
      raise ArgumentError, "in_groups_of: the count must be positive" if count < 1

      out = []
      to_a.each_slice(count) do |found|
        group = []
        found.each { |rec| group << rec }
        group << fill_with while fill_with != false && group.size < count
        out << group
      end
      out.each(&blk) unless blk.nil?
      out
    end

    # --- one record or some of them -----------------------------------------

    # `posts[0]`, `posts[-1]`, `posts[0, 5]`, `posts[1..3]`.
    def [](at, count = nil) = count.nil? ? to_a[at] : to_a[at, count]
    def slice(at, count = nil) = count.nil? ? to_a[at] : to_a[at, count]
    def drop(count) = to_a.drop(count)
    def sample(count = nil) = count.nil? ? to_a.sample : to_a.sample(count)
    def shuffle = to_a.shuffle
    def reverse = to_a.reverse
    def rotate(count = 1) = to_a.rotate(count)

    # --- with other lists -----------------------------------------------------

    def +(other) = to_a + other.to_a
    def -(other) = to_a - other.to_a
    def &(other) = to_a & other.to_a
    def |(other) = to_a | other.to_a
    def including(*others) = to_a + others.flatten
    def intersect?(other) = !(to_a & other.to_a).empty?
    # nil with a block, which gets each Array, as Ruby's.
    def zip(*others, &blk)
      found = to_a.zip(*others.map { |other| other.to_a })
      return found if blk.nil?

      found.each(&blk)
      nil
    end

    # Whether the other, a relation or an Array, has the same records in the
    # same order. As a Hash's key a relation is itself alone.
    def ==(other)
      case other
      when Relation then equal?(other) || to_a == other.to_a
      when Array then to_a == other
      else false
      end
    end

    # --- as a list ------------------------------------------------------------

    # No to_set: it would bring Ruby's Set into every program.

    def entries = to_a
    def to_ary = to_a
    def records = to_a
    def join(separator = "") = to_a.join(separator)
    def tally = to_a.tally
    def compact = to_a
    def compact_blank = to_a

    # Each record's as_json, its model's own too, with the options given.
    def as_json(options = nil, **given)
      unless options.nil? || options.is_a?(Hash)
        raise ArgumentError, "as_json takes a Hash of options, not #{options.class.name}"
      end

      asked = Model.json_options__render(options, given)
      to_a.map { |rec| rec.as_json_with__render(asked) }
    end

    # As Model#to_json: `{ posts: posts }.to_json` raises. A record is written
    # as `render json:` writes it in a list, by its own as_json or to_json.
    def to_json(options = nil, **given)
      Model.check_json_state(options)
      asked = Model.json_options__render(options, given)
      JSON.generate(to_a.map { |rec| rec.json_listed__render(asked, given) })
    end
  end

  module TypedRelation
    # Reads the records now and keeps them: what reads the records of this
    # relation after it asks the database nothing.
    def load
      preloaded(to_a) unless records_preloaded?
      self
    end

    # load: there is no second thread for the query.
    def load_async = load
    def loaded? = records_preloaded?

    # Forgets the records, so that the next read asks the database. An
    # association's owner forgets what it holds of it too, a record that
    # `build` made among them, as in Rails.
    def reset
      drop_preloaded
      association_owner.forget_target__assoc(association_name) if whole__assoc?
      self
    end

    def reload = reset.load

    def length = size

    # Whether the record is one of these: asked by its id, unless the
    # records are loaded or the relation picks some of its rows.
    def include?(record)
      return false unless record.is_a?(Cybertrain::Model)
      return to_a.include?(record) if records_preloaded? || cut__find?
      return false if record.no_key__id? || record.class.table_name != @table

      where(id: record.id).row_found__sql?
    end

    def member?(record) = include?(record)
    def exclude?(record) = !include?(record)

    def blank? = empty?
    def present? = !empty?
    def presence = empty? ? nil : self
  end
end
