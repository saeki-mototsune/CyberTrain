module Cybertrain
  module Check
    module Rules
      # A Ruby file of the application's, its tests aside, that Ruby does not
      # take: it cannot be compiled, and what it defines and renders is not
      # known to any other rule. An error only where Prism and the Ruby that
      # runs this both say so. No comment switches it off: there is none to
      # read in such a file.
      module RubySyntax
        RULES = [Rule.new("ruby-syntax", "error", "a Ruby file that does not parse", disableable: false)].freeze

        def self.run(app, findings)
          app.broken_ruby.each do |source|
            findings.add("ruby-syntax", source.error_span, source.error_message)
          end
        end
      end
    end
  end
end
