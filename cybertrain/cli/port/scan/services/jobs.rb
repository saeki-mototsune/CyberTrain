require "cybertrain/cli/port/scan/services/class_bodies"

module Cybertrain
  module CLI
    module Port
      class JobScan < ClassScan
        JOBS = ["app/jobs/**/*.rb", "app/workers/**/*.rb", "app/sidekiq/**/*.rb"].freeze
        BASE = "ActiveJob::Base"
        CALLBACKS = %i[before_enqueue after_enqueue around_enqueue before_perform after_perform around_perform
                       rescue_from after_discard].freeze
        MACROS = {
          queue_as: "jobs.queue", queue_with_priority: "jobs.queue",
          retry_on: :policy_rule, discard_on: :policy_rule, limits_concurrency: :concurrency_rule,
          include: :include_rule, prepend: :include_rule,
          sidekiq_options: "jobs.other_library", sidekiq_retry_in: "jobs.other_library",
          "queue_adapter=": "jobs.setting", "enqueue_after_transaction_commit=": "jobs.setting"
        }.merge(CALLBACKS.to_h { |name| [name, "jobs.callbacks"] }).freeze
        INCLUDES = { "ActiveJob::Continuable" => "jobs.continuation", "Sidekiq::Job" => "jobs.other_library",
                     "Sidekiq::Worker" => "jobs.other_library" }.freeze
        ENQUEUES = { perform_later: :enqueue_rule, perform_now: :enqueue_rule, set: :set_rule,
                     perform_all_later: "jobs.perform_all" }.freeze
        BROAD = %w[StandardError Exception].freeze

        private

        def scan
          @subclasses = 0
          bases = []
          each_class(*JOBS) do |path, body|
            body.superclass == BASE ? bases << [path, body] : @subclasses += 1
            scan_job(path, body)
          end
          bases.each { |path, body| hit(base_rule(body), path, body.node) }
          scan_files(ENQUEUES, "app/**/*.rb", "lib/**/*.rb")
          @source.guard("config/recurring.yml") { scan_recurring }
        end

        def base_rule(body)
          return "jobs.base" unless body.name == "ApplicationJob"

          @subclasses.zero? ? "jobs.base_unused" : "jobs.base"
        end

        def scan_job(path, body)
          hit("jobs.nested_name", path, body.node) if inside_model?(body)
          scan_calls(path, body.macros, MACROS)
          scan_policy_order(path, body.macros)
          scan_perform(path, body)
          lost = Ast.each(body.node).grep(Prism::ConstantPathNode).select { |constant| lost_record?(constant) }
          lost.each { |constant| hit("jobs.deserialization_error", path, constant) }
        end

        def scan_perform(path, body)
          perform = body.methods.find { |method| method.name == :perform } or return
          text = "def perform#{perform.parameters && "(#{perform.parameters.slice.tr("\n", " ").squeeze(" ")})"}"
          hit("jobs.perform", path, perform, text)
        end

        # The rule reads the first line that matches, where Rails reads the last.
        def scan_policy_order(path, macros)
          policies = macros.select { |call| %i[retry_on discard_on].include?(call.name) }
          broad = policies[0...-1].to_a.find { |call| Ast.positional(call).any? { |arg| BROAD.include?(arg.slice) } }
          hit("jobs.policy_order", path, broad) if broad
        end

        def lost_record?(node) = node.slice.end_with?("ActiveJob::DeserializationError")

        def policy_rule(call)
          classes = Ast.positional(call)
          return if classes.size == 1 && lost_record?(classes[0])

          options = Ast.keywords(call)
          plain = classes.size == 1 && call.block.nil? && call.location.start_line == call.location.end_line &&
                  options.all? { |name, value| policy_option?(call.name, name, value) }
          "jobs.retry_options" unless plain
        end

        def policy_option?(macro, name, value)
          return false if macro == :discard_on

          case name
          when "wait" then value.is_a?(Prism::IntegerNode) || Ast.literal(value) == "polynomially_longer"
          when "attempts" then value.is_a?(Prism::IntegerNode)
          end
        end

        def concurrency_rule(call)
          plain = Ast.keywords(call).all? do |name, value|
            (name == "to" && value.is_a?(Prism::IntegerNode)) || (name == "key" && value.is_a?(Prism::StringNode))
          end
          "jobs.concurrency" unless plain
        end

        def include_rule(call)
          Ast.positional(call).filter_map { |arg| INCLUDES[arg.slice.delete_prefix("::")] }.first
        end

        # A Hash of arguments, or none, is what a job takes here.
        def enqueue_rule(call)
          return unless constant?(call.receiver) || set?(call.receiver)

          arguments = Ast.positional(call)
          "jobs.enqueue" unless arguments.empty? || (arguments.size == 1 && arguments[0].is_a?(Prism::HashNode))
        end

        def set_rule(call) = ("jobs.set" if constant?(call.receiver) && call.receiver.slice.end_with?("Job"))

        def set?(node) = node.is_a?(Prism::CallNode) && node.name == :set

        def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        # config/recurring.yml, as text: ERB and any YAML may be in it. The
        # tasks of `production` are read where it names them.
        def scan_recurring
          path = "config/recurring.yml"
          return unless @source.exist?(path)

          lines = @source.text(path).lines.each_with_index.reject { |line, _| line.match?(/\A\s*(#|$)/) }
          start = lines.index { |line, _| line.match?(/\Aproduction:\s*(&\w+\s*)?$/) }
          lines = lines[start + 1..].take_while { |line, _| !line.match?(/\A\w/) } if start
          lines.each do |line, index|
            work = line[/\A\s+(?:class|command):\s*(.+?)\s*$/, 1] or next
            hit(recurring_rule(work), path, index + 1, work.delete_prefix("\"").delete_suffix("\"")[0, 90])
          end
        end

        def recurring_rule(work)
          return "jobs.recurring" unless work.include?("SolidQueue::")

          @subclasses.zero? ? "jobs.cleanup_unused" : "jobs.cleanup"
        end
      end
    end
  end
end
