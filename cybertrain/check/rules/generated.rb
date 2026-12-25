module Cybertrain
  module Check
    module Rules
      # What gen says of the application: the declarations it refuses, and,
      # for `cybertrain check`, whether spin.lock and gen/ are what the tools
      # would write.
      module Generated
        RULES = [
          Rule.new("gen-refused", "error", "a declaration gen does not accept", disableable: false),
          Rule.new("stale-lock", "error", "spin.lock is not what `cybertrain spin lock` writes", disableable: false),
          Rule.new("stale-gen", "error", "a file of gen/ is not what gen writes", disableable: false)
        ].freeze

        def self.run(app, findings)
          app.read_declarations
          refusals = app.refusals
          if app.freshness?
            # gen stops at its first one, which App has found too, except
            # where only the whole run says no.
            known = refusals.map(&:message)
            refusals += app.gen_check.result.refusals.reject { |refusal| known.include?(refusal.message) }
          end
          # One mistake, one finding: ruby-syntax has a file's own.
          broken = app.broken_ruby.map(&:file)
          refusals = refusals.uniq.reject { |refusal| broken.include?(refusal.file) }
          refusals.each { |refusal| findings.add("gen-refused", refusal.span, refusal.message) }
          return unless app.freshness?

          if app.lock == "stale"
            findings.add("stale-lock", Span.line("spin.lock", 1), "not what `cybertrain spin lock` would write",
                         fixes: [Fix.run("write it again and commit it", "cybertrain spin lock")])
          end
          app.gen_check.result.stale.each do |file|
            findings.add("stale-gen", Span.line(file, 1), "not what gen would write",
                         fixes: [Fix.run("write gen/ again and commit it", "cybertrain gen")])
          end
        end
      end
    end
  end
end
