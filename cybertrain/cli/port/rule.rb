module Cybertrain
  module CLI
    module Port
      # One thing a Rails application can hold that CyberTrain writes another
      # way, has no counterpart for, or that a reader has to decide.
      #
      #   id           "controllers.bare_only"; the part before the dot is its area
      #   kind         :rewrite, :unsupported or :check
      #   size         :S one line, :M a local rewrite, :L a decision or new code
      #   found        what the report calls it, in Markdown
      #   write        what to write instead, in Markdown
      #   silent       what happens without the change when no error says so
      #   decide       the options, when a person has to choose before the port
      #   doc          the file of this repository that says so (a guide, or a source)
      #   marks        false for a finding that is reported without putting its
      #                file in a class (a hint about the application as a whole)
      Rule = Struct.new(:id, :kind, :size, :found, :write, :silent, :decide, :doc, :marks, keyword_init: true) do
        def area = id[0, id.index(".")]
        def silent? = !silent.nil?
        def marks? = marks != false
      end

      # One place a rule applies to: a path relative to the application and a
      # line, with the source text or the name found there.
      Finding = Struct.new(:rule, :path, :line, :text, keyword_init: true)

      # The rules, one file per area in cybertrain/cli/port/rules/.
      module Rules
        ALL = {}
        KINDS = %i[rewrite unsupported check].freeze
        SIZES = %i[S M L].freeze

        def self.define(id, kind, size, found:, doc:, write:, silent: nil, decide: nil, marks: true)
          raise ArgumentError, "rule #{id} is defined twice" if ALL.key?(id)
          raise ArgumentError, "rule #{id}: #{kind}" unless KINDS.include?(kind)
          raise ArgumentError, "rule #{id}: #{size}" unless SIZES.include?(size)

          ALL[id] = Rule.new(id: id, kind: kind, size: size, found: found, write: write,
                             silent: silent, decide: decide, doc: doc, marks: marks).freeze
        end

        def self.[](id) = ALL.fetch(id)
      end
    end
  end
end
