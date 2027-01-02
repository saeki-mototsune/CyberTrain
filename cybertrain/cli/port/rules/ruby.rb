require "cybertrain/cli/port/rule"

module Cybertrain
  module CLI
    module Port
      # Plain Ruby that Spinel compiles in another way or that this framework
      # has never compiled, and Active Support's core extensions.
      module Rules
        compiled = "keep it, and run `cybertrain test --compiled`: Spinel lists it, but CyberTrain itself " \
                   "never compiles it"

        define "ruby.core_extension", :rewrite, :S,
               found: "`with_indifferent_access`, `extract_options!` and other core extensions",
               write: "keys of one kind (`hash = hash.symbolize_keys`), a `*list, **options` in the signature",
               doc: "docs/design.md"
        define "ruby.try", :rewrite, :S,
               found: "`try` with a computed name, a splat, keywords, or a block beside the name",
               write: "`case name when :first then x.first ... end`; `x&.each { ... }` where only nil is meant",
               doc: "docs/guide/migrating-from-rails.md"
        define "ruby.zoned_time", :rewrite, :M,
               found: "the hour, the date or the text of `Time.zone.now`, and arithmetic on `in_time_zone`",
               write: "`Time.zone.now` is a UTC Time: read its parts through `in_time_zone` " \
                      "(`Time.current.in_time_zone.hour`, `Date.current`), or write it with `l` or `to_fs`; add to " \
                      "the Time before `in_time_zone`, and go on from a boundary with `zone:` " \
                      "(`advance(days: -1, zone: name)`); the zone's name is `Time.zone.zone_name`",
               doc: "docs/guide/models.md"
        define "ruby.use_zone", :rewrite, :M,
               found: "`Time.use_zone`, `Time.zone =`",
               write: "pass the zone where it is used: `now.beginning_of_day(zone: user.time_zone)`, " \
                      "`l(time, zone: user.time_zone)`, `time.in_time_zone(user.time_zone)`; `Time.zone` is one zone " \
                      "for every thread, set by `c.time_zone`",
               doc: "docs/guide/models.md"
        define "ruby.delegate", :rewrite, :S,
               found: "`delegate_missing_to`, or a `delegate` outside app/ or with names or a target that are computed",
               write: "write the methods: `def name = user.name`; `cybertrain gen` writes out a `delegate` under app/ " \
                      "whose names are in the line",
               doc: "docs/guide/migrating-from-rails.md"
        define "ruby.class_macro", :rewrite, :S,
               found: "`thread_mattr_accessor`, or a `class_attribute` or `mattr_accessor` outside app/ or with computed " \
                      "names",
               write: "a constant, or `def self.x` that a subclass overrides; `cybertrain gen` writes out the ones under " \
                      "app/ whose names are in the line",
               doc: "docs/guide/migrating-from-rails.md"
        define "ruby.active_support", :rewrite, :M,
               found: "a class of Active Support",
               write: "plain Ruby (`JSON`), or the framework's own: `Cybertrain::Cache`, `Cybertrain::Token`, " \
                      "`Cybertrain::Crypto`, `Cybertrain::TimeZone`; only `ActiveSupport::Concern` exists",
               doc: "docs/design.md"
        define "ruby.rails_patch", :unsupported, :M,
               found: "a change to a class of Rails (`ActiveSupport.on_load`, `prepend`)",
               write: "drop it: none of Rails' classes is there, and what the change was for is the framework's " \
                      "own setting, or code of the application",
               doc: "docs/guide/migrating-from-rails.md"
        define "ruby.rails_name", :check, :S,
               found: "a class of Rails that no other rule names",
               write: "it does not exist here. `Rails.env`, `Rails.logger` and `ActionController::Base` do, and " \
                      "`Cybertrain.config` answers the most common other; look the rest up in the guides",
               doc: "docs/guide/migrating-from-rails.md"
        define "ruby.computed_send", :rewrite, :S,
               found: "`send` with a computed name",
               write: "`case name when :first then x.first ... end`",
               doc: "docs/design.md"
        define "ruby.metaprogramming", :rewrite, :M,
               found: "`constantize`, `const_get`, `method_missing`, `instance_eval`, `define_method` in a method",
               write: "a `case` on the name, and methods written out",
               doc: "docs/design.md"
        define "ruby.eval", :unsupported, :M,
               found: "`eval` of a string",
               write: "methods written out: a compiled program has no `eval`",
               doc: "docs/guide/migrating-from-rails.md"
        define "ruby.refinement", :check, :M,
               found: "refinements (`refine`, `using`)",
               write: "methods in a module, called by name",
               doc: "docs/guide/testing.md"
        define "ruby.frozen_literal", :rewrite, :S,
               found: "a String literal changed in place (`s = \"\"; s << x`)",
               write: "`s = +\"\"`",
               silent: "it passes `cybertrain test`, which runs CRuby; the compiled program raises: its String " \
                       "literals are frozen",
               doc: "docs/guide/testing.md"

        # Ruby whose compilation is not shown by any file of this repository.
        {
          "ruby.block_it" => "the block parameter `it` or `_1`",
          "ruby.match_globals" => "`$1`, `$~` and other match globals",
          "ruby.lookbehind" => "a lookbehind in a Regexp",
          "ruby.core_subclass" => "a subclass of `Array`, `Hash`, `String` or `Struct.new`",
          "ruby.data_define" => "`Data.define`",
          "ruby.class_self" => "`class << self`",
          "ruby.defined_variable" => "`defined?(@x)`",
          "ruby.method_object" => "`method(:x)` passed as a value",
          "ruby.unicode_normalize" => "`unicode_normalize`"
        }.each do |id, found|
          define id, :check, :S, found: found, write: compiled, doc: "docs/guide/testing.md"
        end

        library = "a library Spinel ships (`cybertrain test --compiled` shows whether this use compiles)"
        define "ruby.uri", :check, :S,
               found: "`URI`",
               write: "#{library}; `Cybertrain::HttpClient` takes the URL as a String",
               doc: "docs/guide/external-services.md"
        define "ruby.tempfile", :check, :M,
               found: "`Tempfile`, `Dir.mktmpdir`",
               write: "#{library}; or keep the bytes in a String, as `attach(io: bytes)` takes them",
               doc: "docs/guide/attachments.md"
        define "ruby.process", :check, :M,
               found: "`Process.spawn`, `IO.popen`, `Open3`, backticks",
               write: "#{library}; run it from a job, not from a request",
               doc: "docs/guide/background-and-operations.md"
        define "ruby.timeout", :check, :M,
               found: "`Timeout.timeout`",
               write: "around a request to another server, `Cybertrain::HttpClient` with `deadline:`; elsewhere " \
                      "#{library}",
               doc: "docs/guide/external-services.md"
        define "ruby.ipaddr", :check, :S,
               found: "`IPAddr`",
               write: "`Cybertrain::Net::Address.blocked_reason(ip)` to refuse private addresses; elsewhere " \
                      "#{library}",
               doc: "cybertrain/net/address.rb"
        define "ruby.csv", :check, :S,
               found: "`CSV`, `to_csv`",
               write: "`Cybertrain::Csv.generate { |out| out << row }` for an export: it separates with commas, and " \
                      "puts a `'` before text a spreadsheet would run as a formula. It does not read CSV: for that, " \
                      "#{library}",
               doc: "docs/guide/requests.md"
        define "ruby.yaml", :check, :S,
               found: "`YAML` read by the running application",
               write: "settings in config/app.rb; for other data, #{library}",
               doc: "docs/guide/configuration.md"
      end
    end
  end
end
