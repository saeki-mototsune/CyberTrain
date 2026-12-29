module Cybertrain
  module Check
    module Rules
      # What a controller answers with that raises when the line runs
      # (docs/design.md D271): an option of `render` that is refused, a
      # redirect that leaves the site, and a second answer after the first.
      # An error only where the line surely raises, whatever the request.
      module Answers
        OPTION = "render-refused-option"
        REDIRECT = "redirect-other-host"
        TWICE = "answered-twice"
        COLUMNS = "json-empty-only"
        GUARD = "answer-is-true"
        RULES = [
          Rule.new(OPTION, "error", "an option of Rails' `render` that raises here"),
          Rule.new(REDIRECT, "warning", "a `redirect_to` to another host's address, without allow_other_host: true"),
          Rule.new(TWICE, "error", "a second `render`, `redirect_to` or `head` after the first, without a return"),
          Rule.new(COLUMNS, "warning", "`as_json(only: [])`, which writes every column"),
          Rule.new(GUARD, "warning", "`return unless` a method that answers true once it has rendered or redirected")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end
      end
    end
  end
end
