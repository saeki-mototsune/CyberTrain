require "cybertrain/test"
require "tmpdir"
require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/scan/ruby"
require_relative "support/port_marks"

# What `cybertrain port` says about plain Ruby. A line of the application
# below ends in `#> rule` for each rule that must be found on it, and every
# other line must stay silent.

PORT_RUBY = {
  "app/models/plain.rb" => <<~'RUBY',
    class Plain
      class Names < Array #> ruby.core_subclass
      end

      Point = Data.define(:x, :y) #> ruby.data_define
      Pair = Struct.new(:left, :right)

      NAMES = %i[a b].freeze
      delegate :name, *NAMES, to: :owner, prefix: true
      delegate(:title,
               to: :class)
      delegate :name, to: target(1) #> ruby.delegate
      delegate(*OTHERS, to: :owner) #> ruby.delegate
      delegate_missing_to :owner #> ruby.delegate
      class_attribute :limit, default: 5
      mattr_accessor :count, default: 0
      mattr_accessor(:lazy) { 1 } #> ruby.class_macro
      thread_mattr_accessor :mine #> ruby.class_macro

      def self.build(names)
        names.reject(&:blank?).map { it.strip } #> ruby.block_it
        names.map(&:titleize)
        names.select(&:past?)
        names.map(&:with_indifferent_access) #> ruby.core_extension
        names.map { _1.strip } #> ruby.block_it
        names.map { |name| name.strip }
        names.first(2).include?("a")
      end

      def extensions(value)
        value.in?([1, 2])
        value.try(:name) || value.try(:[], "name") || value.try { |v| v.name }
        value.try(:each) { |v| v } #> ruby.try
        value.try(field) #> ruby.try
        value.try(:sum, *names) #> ruby.try
        value.try!(:find, limit: 1) #> ruby.try
        5.megabytes
        2.days.ago
        3.months.ago
        1.year.ago.past?
        date.year
        summarize(value)
        value.squish
        value.with_indifferent_access #> ruby.core_extension
        value.symbolize_keys! #> ruby.core_extension
        value.truncate_bytes(9)
        value.truncate_bytes(9, omission: "")
      end

      # The application's own method of that name.
      def humanize = "x"
      def label = humanize
      def other = self.humanize

      def by_name(name)
        send(name) #> ruby.computed_send
        public_send(:title)
        "Post".constantize #> ruby.metaprogramming
        eval("1") #> ruby.eval
        method(:label) #> ruby.method_object
        request.method
        defined?(@name) #> ruby.defined_variable
        defined?(Rails)
      end

      def text(name)
        name =~ /(a)/
        $1 #> ruby.match_globals
        name.match?(/(?<!a)b/) #> ruby.lookbehind
        name.match?(/(?<word>a)b/)
        name.unicode_normalize(:nfkc) #> ruby.unicode_normalize
        out = "" #> ruby.frozen_literal
        out << name
        fresh = +""
        fresh << name
      end

      def times
        Time.zone.now
        Time.zone.parse("2026-03-01").beginning_of_day
        Time.zone.today.year
        Time.zone.now.hour #> ruby.zoned_time
        Time.zone.now.to_date #> ruby.zoned_time
        Time.zone.name #> ruby.zoned_time
        Time.use_zone("Asia/Tokyo") { Time.current } #> ruby.use_zone
        ::Time.use_zone("Asia/Tokyo") { Time.current } #> ruby.use_zone
        Time.zone = "Asia/Tokyo" #> ruby.use_zone
        Clock.use_zone("Asia/Tokyo") { 1 }
        Time.now
        starts_at.in_time_zone("UTC").beginning_of_day
        starts_at.in_time_zone("UTC").advance(days: -1)
        starts_at.in_time_zone("UTC").beginning_of_week(:sunday) #> ruby.zoned_time
        starts_at.in_time_zone("UTC") + 60 #> ruby.zoned_time
        starts_at.in_time_zone("UTC").strftime("%H")
        starts_at.in_time_zone("UTC").change(hour: 9)
        starts_at.in_time_zone("UTC").beginning_of_day.hour #> ruby.zoned_time
        starts_at.in_time_zone("UTC").end_of_day.advance(days: 1) #> ruby.zoned_time
        starts_at.in_time_zone("UTC").end_of_day.advance(days: 1, zone: "UTC")
        starts_at.in_time_zone("UTC").end_of_day.to_i
        starts_at.beginning_of_day
      end

      def libraries
        URI.parse("http://a.example") #> ruby.uri
        Tempfile.create("x") #> ruby.tempfile
        Timeout.timeout(1) { true } #> ruby.timeout
        IPAddr.new("::1") #> ruby.ipaddr
        YAML.load("a: 1") #> ruby.yaml
        CSV.generate { |csv| csv << [1] } #> ruby.csv
        [1, 2].to_csv #> ruby.csv
        Cybertrain::Csv.generate { |out| out << [1] }
        `ls` #> ruby.process
        ActiveSupport::JSON.decode("1") #> ruby.active_support
      rescue URI::InvalidURIError
        nil
      end
    end
  RUBY
  "lib/patches.rb" => <<~'RUBY',
    module Patches
      refine String do #> ruby.refinement
        def shout = upcase
      end

      class << self #> ruby.class_self
        def x = 1
      end
    end

    ActiveSupport.on_load(:active_record) { nil } #> ruby.rails_patch
    ActionView::Base.prepend Patches #> ruby.rails_patch
  RUBY
  "app/models/concerns/named.rb" => <<~'RUBY',
    module Named
      extend ActiveSupport::Concern
    end
  RUBY
  "app/views/posts/show.html.erb" => "<%= name.blank? %>\n"
}.freeze

test "each line of plain Ruby gets the rules it is marked with, and no other line gets one" do
  PortMarks.with_application(PORT_RUBY) do |source|
    found = PortMarks.of_findings(Cybertrain::CLI::Port::RubyScan.new(source).run)
    marked = PortMarks.of_files(PORT_RUBY)
    assert_equal [], marked - found
    assert_equal [], found - marked
    assert_equal({}, source.unread)
  end
end

# ruby.rails_name is what the other scans leave: test/cruby/port_report.rb.
test "every rule about plain Ruby has a line in the application above" do
  assert_equal ["ruby.rails_name"], PortMarks.missing("ruby.", PORT_RUBY)
end

Cybertrain::Test.run!
