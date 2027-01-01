module Cybertrain
  module Check
    module Rules
      # Lines of a job written for what CyberTrain's jobs were before D291.
      # `perform_in` and `perform_at` are gone. Of two policies that match an
      # error the last declared is used, as Rails does, no longer the first; and
      # `key: "room_id"` is that text, the same for every job, no longer the
      # field of the arguments: both are right in some job, so they are warnings.
      module JobLines
        CALL = "job-old-call"
        HIDDEN = "job-hidden-policy"
        KEY = "job-constant-key"
        RULES = [
          Rule.new(CALL, "error", "`perform_in` or `perform_at`, which a job class no longer has"),
          Rule.new(HIDDEN, "warning", "a retry policy below which `StandardError` is declared, which takes its errors"),
          Rule.new(KEY, "warning", "`limits_concurrency` whose `key:` is the name of an argument, as text")
        ].freeze

        BASES = %w[ActiveJob::Base Cybertrain::Job::Base].freeze
        POLICIES = %i[retry_on discard_on rescue_from].freeze
        BROAD = %w[StandardError Exception].freeze
        LATER = { perform_in: "wait:", perform_at: "wait_until:" }.freeze

        def self.run(app, findings)
          Run.new(app.classes, findings).run
        end

        # One run over an application.
        class Run
          def initialize(classes, findings)
            @classes = classes
            @findings = findings
          end

          def run
            @classes.calls.each { |call| old_call(call) if LATER.key?(call.name) }
            @classes.owners.each_value do |owner|
              next unless job?(owner)

              hidden_policies(owner)
              limits = owner.declarations.select { |declared| declared.name == :limits_concurrency }
              limits.each { |declared| constant_key(owner, declared) }
            end
          end

          private

          # Whether the class inherits from a job's base, through the
          # application's classes.
          def job?(owner)
            seen = []
            until owner.nil? || owner.kind != :class || seen.include?(owner)
              return true if owner.superclass.is_a?(String) && BASES.include?(owner.superclass.delete_prefix("::"))

              seen << owner
              owner = @classes.find(owner.superclass || :unread, owner.nesting)
            end
            false
          end

          def old_call(call)
            to = call.node.receiver
            return unless to.is_a?(Prism::ConstantReadNode) || to.is_a?(Prism::ConstantPathNode)

            owner = @classes.find(to.slice, call.owner&.nesting.to_a)
            return if owner.nil? || !job?(owner) || owner.class_methods.key?(call.name.to_s)

            first, *rest = call.node.arguments&.arguments.to_a.map(&:slice)
            written = "#{to.slice}.set(#{LATER[call.name]} #{first || "..."}).perform_later"
            written += "(#{rest.join(", ")})" unless rest.empty?
            @findings.add(CALL, call.source.span(call.node), "a job class has no #{call.name}",
                          fixes: [Fix.hint("write #{written}")])
          end

          def hidden_policies(owner)
            policies = owner.declarations.select { |declared| POLICIES.include?(declared.name) && !declared.maybe }
            policies.each_with_index do |declared, index|
              own = declared.arguments.map(&:slice)
              next if own.empty? || own.intersect?(BROAD)

              taker = policies[index + 1..].find { |other| other.arguments.map(&:slice).intersect?(BROAD) } or next
              line = taker.source.span(taker.node).from.line
              @findings.add(HIDDEN, declared.source.span(declared.node),
                            "#{taker.name} on line #{line} takes #{own.join(", ")} too: of two policies that match, " \
                            "the last declared is used",
                            fixes: [Fix.hint("declare #{declared.name} #{own.join(", ")} below it")])
            end
          end

          def constant_key(owner, declared)
            pairs = Classes.pairs(declared.node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).first)
            return if pairs == :unread

            key = Classes.literal(pairs["key"]) or return
            return unless key.match?(/(?:\A|_)id\z/) || parameters(owner).include?(key)

            @findings.add(KEY, declared.source.span(pairs["key"]),
                          "key: is the text #{key.inspect} itself, so every #{owner.name} counts towards one limit",
                          fixes: [Fix.hint("give it a lambda that is called with perform's arguments: key: ->(#{key}) " \
                                           "{ #{key} }")])
          end

          def parameters(owner)
            list = owner.methods["perform"]&.node
            list = list.is_a?(Prism::DefNode) ? list.parameters : nil
            return [] if list.nil?

            named = (list.requireds + list.optionals + list.keywords).grep_v(Prism::MultiTargetNode)
            named.map { |each| each.name.to_s }
          end
        end
      end
    end
  end
end
