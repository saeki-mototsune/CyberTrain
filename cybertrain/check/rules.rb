module Cybertrain
  module Check
    # The registry. A family is a module under Rules (a file in
    # cybertrain/check/rules/, required and listed at the end of this file)
    # with
    #
    #   RULES = [Rule.new("template-syntax", "error", "a template that does not parse")]
    #   def self.run(app, findings) ... end
    #
    # `run` reads the application through App and reports with
    # Findings#add. It is called once, unless none of its rules is on. A fact
    # gen refused to give raises App::Unavailable, which a family leaves
    # alone: its rules are then listed as skipped, as they are, with what it
    # had reported dropped, when it raises anything else.
    module Rules
      # on: whether it runs without --enable. disableable: whether a
      # `cybertrain:disable` comment applies to it.
      Rule = Struct.new(:id, :severity, :summary, :on, :disableable) do
        def initialize(id, severity, summary, on: true, disableable: true)
          super(id, severity, summary, on, disableable)
        end
      end

      # Every family, in the order they run.
      def self.families = @families

      # Every rule, the comments' own included.
      # @return [Array<Rule>]
      def self.all
        families.flat_map { |family| family::RULES } + Disables::RULES
      end

      def self.find(id)
        all.find { |rule| rule.id == id }
      end

      # Runs the block with these families instead (a test's).
      def self.with_families(families)
        saved = @families
        @families = families
        yield
      ensure
        @families = saved
      end
    end
  end
end

require "cybertrain/check/disables"
require "cybertrain/check/rules/generated"
require "cybertrain/check/rules/ruby_syntax"
require "cybertrain/check/rules/template_syntax"
require "cybertrain/check/rules/rendering"
require "cybertrain/check/rules/components"
require "cybertrain/check/rules/helper_calls"
require "cybertrain/check/rules/route_helpers"
require "cybertrain/check/rules/route_constraints"
require "cybertrain/check/rules/actions"
require "cybertrain/check/rules/callback_chain"
require "cybertrain/check/rules/unprotected_sessions"
require "cybertrain/check/rules/old_answers"
require "cybertrain/check/rules/errors_blocks"
require "cybertrain/check/rules/job_lines"
require "cybertrain/check/rules/answers"
require "cybertrain/check/rules/model_calls"
require "cybertrain/check/rules/never_blank"
require "cybertrain/check/rules/queries"
require "cybertrain/check/rules/association_calls"
require "cybertrain/check/rules/unused_relations"
require "cybertrain/check/rules/assignments"
require "cybertrain/check/rules/template_types"
require "cybertrain/check/rules/hash_keys"
require "cybertrain/check/rules/translations"
require "cybertrain/check/rules/submissions"
require "cybertrain/check/rules/unassignable_params"
require "cybertrain/check/rules/expected_values"
require "cybertrain/check/rules/declared_names"
require "cybertrain/check/rules/template_names"
require "cybertrain/check/rules/locale_gaps"
require "cybertrain/check/rules/n_plus_one"
require "cybertrain/check/rules/indexes"

module Cybertrain
  module Check
    module Rules
      @families = [Generated, RubySyntax, TemplateSyntax, Rendering, Components, HelperCalls, RouteHelpers,
                   RouteConstraints, Actions, CallbackChain, UnprotectedSessions, OldAnswers, ErrorsBlocks, JobLines,
                   Answers, ModelCalls, NeverBlank, Queries, AssociationCalls, UnusedRelations, Assignments,
                   TemplateTypes, HashKeys, Translations, Submissions, UnassignableParams, ExpectedValues,
                   DeclaredNames, TemplateNames, LocaleGaps, NPlusOne, Indexes]
    end
  end
end
