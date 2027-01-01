require "cybertrain/cli/port/scan/services/class_bodies"
require "cybertrain/generator/recurring_emitter"

module Cybertrain
  module CLI
    module Port
      class JobScan < ClassScan
        JOBS = ["app/jobs/**/*.rb", "app/workers/**/*.rb", "app/sidekiq/**/*.rb"].freeze
        POLICIES = %i[retry_on discard_on rescue_from].freeze
        CALLBACKS = %i[before_enqueue after_enqueue around_enqueue before_perform after_perform around_perform].freeze
        MACROS = {
          limits_concurrency: :concurrency_rule, include: :include_rule, prepend: :include_rule,
          sidekiq_options: "jobs.other_library", sidekiq_retry_in: "jobs.other_library",
          "queue_adapter=": "jobs.setting"
        }.merge(POLICIES.to_h { |name| [name, :policy_rule] }, CALLBACKS.to_h { |name| [name, :callback_rule] }).freeze
        INCLUDES = { "ActiveJob::Continuable" => "jobs.continuation", "Sidekiq::Job" => "jobs.other_library",
                     "Sidekiq::Worker" => "jobs.other_library" }.freeze
        # The options gen reads (Gen::JobDeclarations).
        OPTIONS = { retry_on: %w[wait attempts queue priority jitter report], discard_on: %w[report],
                    rescue_from: %w[with], limits_concurrency: %w[to key group duration on_conflict] }.freeze
        # Gen::JobScan::CORE_ERRORS.
        CORE_ERRORS = %w[Exception NotImplementedError StandardError ArgumentError EncodingError EOFError
                         FloatDomainError FrozenError IndexError IOError KeyError NameError NoMethodError RangeError
                         RegexpError RuntimeError StopIteration ThreadError TypeError ZeroDivisionError].freeze

        private

        def scan
          each_class(*JOBS) { |path, body| scan_job(path, body) }
          @source.guard("config/recurring.yml") { scan_recurring }
        end

        def scan_job(path, body)
          scan_calls(path, body.macros, MACROS)
          body.macros.each { |call| scan_errors(path, call) if POLICIES.include?(call.name) }
          scan_perform(path, body)
        end

        # What gen cannot pass on (Gen::JobParams): an unnamed `*`, a block,
        # `(a, b)`, a required parameter after an optional one.
        def scan_perform(path, body)
          perform = body.methods.find { |method| method.name == :perform } or return
          text = "def perform#{perform.parameters && "(#{perform.parameters.slice.tr("\n", " ").squeeze(" ")})"}"
          hit("jobs.perform", path, perform, text) unless perform.parameters.nil? || passed_on?(perform.parameters)
        end

        def passed_on?(list)
          named = [list.rest, list.keyword_rest].compact.all? { |rest| rest.respond_to?(:name) && rest.name }
          named && list.block.nil? && list.posts.empty? && list.requireds.all?(Prism::RequiredParameterNode)
        end

        # The classes of a policy that no file here defines, unless CyberTrain
        # has them: those of a gem, and of Ruby's own network library.
        def scan_errors(path, call)
          foreign = Ast.positional(call).select { |arg| constant?(arg) && !known_error?(arg.slice.delete_prefix("::")) }
          hit("jobs.error_class", path, call, foreign.map(&:slice).join(", ")) unless foreign.empty?
        end

        def known_error?(name)
          return true if CORE_ERRORS.include?(name) || name.match?(/\A(?:Cybertrain|ActiveJob|ActiveRecord)::/)

          last = name.split("::").last
          @source.files("app/**/*.rb", "lib/**/*.rb").any? do |path|
            @source.text(path).match?(/^\s*(?:class\s+(?:\w+::)*#{last}\b|#{last}\s*=)/)
          end
        end

        def policy_rule(call)
          plain = Ast.positional(call).all? { |arg| constant?(arg) } && options_known?(call)
          "jobs.retry_options" unless plain && Ast.literal(Ast.keywords(call)["wait"]) != "exponentially_longer"
        end

        def concurrency_rule(call) = ("jobs.concurrency" unless options_known?(call))

        def options_known?(call) = (Ast.keywords(call).keys - OPTIONS.fetch(call.name)).empty?

        def callback_rule(call)
          named = Ast.positional(call).all?(Prism::SymbolNode)
          plain = Ast.keywords(call).all? do |name, value|
            %w[if unless].include?(name) && (value.is_a?(Prism::ArrayNode) ? value.elements : [value]).all? do |part|
              part.is_a?(Prism::SymbolNode) || part.is_a?(Prism::LambdaNode)
            end
          end
          "jobs.callbacks" unless named && plain
        end

        def include_rule(call)
          Ast.positional(call).filter_map { |arg| INCLUDES[arg.slice.delete_prefix("::")] }.first
        end

        def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        # What gen refuses in config/recurring.yml, with its reason: each line
        # with ERB, or the first line that it cannot read, or each such task.
        def scan_recurring
          path = Gen::RecurringFile::PATH
          return unless @source.exist?(path)

          text = @source.text(path)
          erb = text.lines.each_with_index.select { |line, _| line.include?("<%") && !line.match?(/\A\s*#/) }
          return erb.each { |line, index| hit("jobs.recurring", path, index + 1, line.strip[0, 90]) } if erb.any?

          refused(path) { Gen::RecurringFile.tasks_of(text) }.to_a.uniq(&:task_line).each do |task|
            refused(path) { Gen::RecurringEmitter.task_source(task, "  ") }
          end
        end

        def refused(path)
          yield
        rescue ArgumentError => e
          line, why = e.message.delete_prefix("#{path}:").split(": ", 2)
          hit("jobs.recurring", path, line.to_i, why.to_s[0, 90])
          nil
        end
      end
    end
  end
end
