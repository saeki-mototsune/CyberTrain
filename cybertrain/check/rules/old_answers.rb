module Cybertrain
  module Check
    module Rules
      # What a line of before D266 may still take `request.format` and a
      # session value for: a Symbol, and text. The format is an object now,
      # which no Symbol on the left equals, and `session[:admin] = true` reads
      # back as true, not "true"; such a comparison is false without a word.
      # gen refuses the lines that surely mean the old answer
      # (Gen::AnswerScan). These may be right, or are out of its sight (a
      # local variable, a constant of another file), so they are warnings.
      module OldAnswers
        FORMAT = "request-format-symbol"
        SESSION = "session-value-text"
        RULES = [
          Rule.new(FORMAT, "warning", "`request.format` in a local variable or a String, used as the Symbol it was"),
          Rule.new(SESSION, "warning", "a session value compared with text, when what was stored may be no String")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end
      end
    end
  end
end
