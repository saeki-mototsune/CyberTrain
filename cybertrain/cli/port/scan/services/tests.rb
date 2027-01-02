require "cybertrain/cli/port/scan/services/class_bodies"

module Cybertrain
  module CLI
    module Port
      # The tests, counted, with what they use that is missing or another
      # shape. A helper that a test calls is read as a file of its own: the
      # tests behind it are not counted as blocked.
      class TestScan < ClassScan
        CABLE = "tests.cable"
        BASES = {
          "ActionView::TestCase" => "tests.base", "ActionController::TestCase" => "tests.base",
          "Rails::Generators::TestCase" => "tests.base",
          "ActionMailbox::TestCase" => "tests.base",
          "ActionCable::Channel::TestCase" => CABLE, "ActionCable::Connection::TestCase" => CABLE,
          "ActionCable::TestCase" => CABLE
        }.freeze
        # Every test of these classes counts as blocked.
        BLOCKED_BASES = ["ActionView::TestCase", "ActionCable::Channel::TestCase", "ActionCable::Connection::TestCase",
                         "ActionCable::TestCase"].freeze
        BLOCKING = ["tests.mocks", "tests.webmock", "tests.browser", CABLE].freeze

        RECEIVERS = { "WebMock" => "tests.webmock", "VCR" => "tests.webmock", "ActionCable" => CABLE,
                      "ActionCable.server" => CABLE }.freeze
        CALLS = {
          stubs: "tests.mocks", expects: "tests.mocks", any_instance: "tests.mocks", mock: :bare_mock_rule,
          stub: "tests.mocks", stub_const: "tests.mocks", stub_any_instance: "tests.mocks",
          stub_request: "tests.webmock", assert_requested: "tests.webmock", assert_not_requested: "tests.webmock",
          using_session: "tests.browser", send_keys: "tests.browser", hover: "tests.browser", drag_to: "tests.browser",
          unselect: "tests.browser",
          host!: "tests.request_state", assigns: "tests.request_state", session: :state_rule, flash: :state_rule,
          assert_select: :select_rule,
          assert_difference: :difference_rule, assert_no_difference: :difference_rule,
          file_fixture: "tests.file_fixture", skip: :skip_rule, fixtures: :fixtures_rule,
          assert_enqueued_with: :job_rule, assert_enqueued_jobs: :job_rule, assert_no_enqueued_jobs: :job_rule,
          perform_enqueued_jobs: :job_rule, assert_performed_jobs: :job_rule, assert_performed_with: :job_rule,
          assert_no_performed_jobs: :job_rule, enqueued_jobs: :queue_rule, performed_jobs: :queue_rule,
          queue_adapter: "tests.job_helpers", "queue_adapter=": "tests.job_helpers",
          assert_turbo_stream_broadcasts: "tests.turbo_broadcasts",
          assert_no_turbo_stream_broadcasts: "tests.turbo_broadcasts",
          capture_turbo_stream_broadcasts: "tests.turbo_broadcasts",
          parallelize: "tests.parallelize", setup: :setup_rule, teardown: :setup_rule
        }.merge(%i[assert_predicate assert_not_predicate assert_same assert_not_same assert_kind_of assert_not_kind_of
                   assert_instance_of assert_operator assert_respond_to assert_no_changes assert_queries_count
                   assert_no_queries assert_queries_match assert_no_queries_match assert_in_epsilon assert_throws
                   refute_nil refute_empty refute_includes refute_equal refute_match refute_predicate refute_same
                   refute_operator refute_respond_to refute_kind_of refute_instance_of refute_in_delta]
                .to_h { |name| [name, "tests.assertion"] }).freeze
        # RSpec's own, ordinary words elsewhere.
        SPEC_CALLS = CALLS.merge(
          %i[receive have_received double instance_double class_double spy].to_h { |name| [name, "tests.mocks"] }
        ).freeze
        EXAMPLES = %i[it specify example scenario].freeze

        def totals
          { count: @count, files: @files, framework: @framework, blocked: @blocked }
        end

        private

        def scan
          @count = @blocked = 0
          specs = @source.files("spec/**/*_spec.rb")
          tests = @source.files("test/**/*_test.rb")
          @files = specs.size + tests.size
          @framework = specs.any? ? "rspec" : "minitest"
          tests.each { |path| @source.guard(path) { scan_tests(path) } }
          specs.each { |path| @source.guard(path) { scan_spec(path) } }
          helpers = (@source.files("test/**/*.rb") - tests).reject { |path| preview?(path) }
          helpers.each { |path| @source.guard(path) { test_calls(path, @source.ruby(path)) } }
          scan_fixtures
        end

        def preview?(path) = path.start_with?("test/mailers/previews/", "test/dummy/")

        def scan_tests(path)
          tree = @source.ruby(path) or return
          test_calls(path, tree)
          ClassBodies.of(tree).each do |body|
            next unless body.node.is_a?(Prism::ClassNode)

            hit(BASES[body.superclass], path, body.node, "#{body.name} < #{body.superclass}") if BASES[body.superclass]
            cases = test_cases(body)
            hit("tests.nested", path, body.node) if cases.any? && body.name != body.node.constant_path.slice
            @blocked += count_cases(cases, CALLS, all: BLOCKED_BASES.include?(body.superclass))
          end
        end

        # The `test "..." do` blocks and `def test_*` methods of a class.
        def test_cases(body)
          blocks = Ast.calls(body.node).select { |call| call.name == :test && call.receiver.nil? && Ast.block?(call) }
          blocks + body.methods.select { |method| method.name.start_with?("test_") }
        end

        # Counts the tests, and answers how many of them are blocked.
        def count_cases(cases, table, all: false)
          @count += cases.size
          cases.count { |node| all || Ast.calls(node).any? { |call| BLOCKING.include?(call_rule(call, table)) } }
        end

        def call_rule(call, table = CALLS)
          rule = RECEIVERS[Ast.receiver(call).to_s.delete_prefix("::")] || table[call.name]
          rule.is_a?(Symbol) ? send(rule, call) : rule
        end

        def test_calls(path, tree)
          Ast.calls(tree).each do |call|
            rule = call_rule(call)
            hit(rule, path, call) if rule
            hit("tests.name", path, call) if computed_name?(call)
          end
          raised_values(tree).each { |node| hit("tests.raises_value", path, node) }
        end

        def computed_name?(call)
          name = Ast.positional(call).first
          call.name == :test && call.receiver.nil? && Ast.block?(call) && name && !name.is_a?(Prism::StringNode)
        end

        # `error = assert_raises(...)`, `assert_raises(...).message`.
        def raised_values(tree)
          Ast.each(tree).select do |node|
            value = case node
                    when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode then node.value
                    when Prism::CallNode then node.receiver
                    end
            value.is_a?(Prism::CallNode) && %i[assert_raises assert_raise].include?(value.name)
          end
        end

        # RSpec's examples are counted; each file is one thing to rewrite.
        def scan_spec(path)
          tree = @source.ruby(path) or return
          cases = Ast.calls(tree).select { |call| EXAMPLES.include?(call.name) && call.receiver.nil? && example?(call) }
          @blocked += count_cases(cases, SPEC_CALLS)
          first = Ast.calls(tree).find { |call| %i[describe context feature].include?(call.name) } || 1
          hit("tests.rspec", path, first, first == 1 ? File.basename(path) : nil)
        end

        def example?(call) = Ast.block?(call) || call.block.is_a?(Prism::BlockArgumentNode)

        def bare_mock_rule(call) = ("tests.mocks" if call.receiver.nil?)

        def state_rule(call) = ("tests.request_state" if call.receiver.nil? && call.arguments.nil?)

        def select_rule(call) = ("tests.select_block" if Ast.block?(call))

        def difference_rule(call)
          first = Ast.positional(call).first || Ast.keywords(call).first
          return "tests.difference_list" if [Array, Prism::ArrayNode, Prism::HashNode].any? { |type| first.is_a?(type) }

          "tests.string_difference" unless first.is_a?(Prism::LambdaNode) || first.is_a?(Prism::CallNode) || first.nil?
        end

        def skip_rule(call) = ("tests.skip" if call.receiver.nil?)

        def fixtures_rule(call)
          "tests.fixtures_named" if call.receiver.nil? && Ast.positional(call).map { |arg| Ast.literal(arg) } != ["all"]
        end

        def job_rule(call)
          "tests.job_helpers" if Ast.keywords(call).any? do |_, value|
            value.is_a?(Prism::LambdaNode) || (value.is_a?(Prism::CallNode) && Ast.block?(value))
          end
        end

        def queue_rule(call) = ("tests.job_helpers" if call.receiver.nil? && call.arguments.nil?)

        def setup_rule(call)
          return if call.receiver

          "tests.setup" if Ast.positional(call).any? || (Ast.block?(call) && call.block.opening == "{")
        end

        def scan_fixtures
          @source.each_file("test/fixtures/**/*.{yml,yaml}") do |path|
            next if path.start_with?("test/fixtures/files/")

            own = path.match?(%r{\Atest/fixtures/(?:active_storage|action_text)/})
            hit("tests.fixture_path", path, 1, path.delete_prefix("test/fixtures/")) if own
            lines = @source.lines_of(path)
            FIXTURE_LINES.each do |rule, pattern|
              index = lines.index { |line| line.match?(pattern) }
              hit(rule, path, index + 1, lines[index].strip[0, 90]) if index
            end
          end
        end

        FIXTURE_LINES = {
          "tests.fixture_erb" => /<%(?!#)/,
          "tests.fixture_anchor" => /\A\s*<<:|:\s+[&*]\w+\s*$/,
          "tests.fixture_polymorphic" => /\A\s+\w+:\s+\S+\s+\([A-Z][\w:]*\)\s*$/
        }.freeze
      end
    end
  end
end
