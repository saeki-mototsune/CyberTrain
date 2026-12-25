require "cybertrain/check/pending_migrations"

module Cybertrain
  module Check
    module Rules
      # A key given to `new`, `create`, `build`, `update` or
      # `assign_attributes` that the model has no attribute for. The record
      # drops it without a word (Model#write_attribute), so the value is lost
      # rather than the line refused.
      module Assignments
        RULES = [
          Rule.new("model-unassignable-key", "error", "a key given to a record that it has no attribute for")
        ].freeze
        RULE = "model-unassignable-key"

        # The methods whose first argument holds attributes, by what they are
        # called on.
        TAKING = {
          class: %w[new create create!], relation: %w[build create create!], record: %w[update assign_attributes]
        }.freeze

        def self.run(app, findings)
          models = app.types.models
          app.types.uses.each do |use|
            atom = use.model
            next if atom.nil? || !taking?(use, atom) || models.unread

            given = use.node.arguments&.arguments.to_a.first
            keys = keys(use, given)
            # Attributes that are not written there: `update(post_params)`.
            next if keys.nil?

            known = models.own?(atom.of, use.name) || models.opened?(atom) ? nil : models.assignable(atom.of)
            next findings.leave_unjudged if known.nil?

            keys.each { |key| judge(app, findings, use, atom.of, key, known) }
          end
        end

        def self.taking?(use, atom)
          TAKING[atom.kind].include?(use.name) || (atom.kind == :record && use.name == "update_attribute")
        end

        # The nodes of the keys that stand in the source; nil when there are
        # none to read.
        def self.keys(use, given)
          return [given] if use.name == "update_attribute"
          return nil unless given.is_a?(Prism::KeywordHashNode) || given.is_a?(Prism::HashNode)

          given.elements.grep(Prism::AssocNode).map(&:key)
        end

        def self.judge(app, findings, use, model, node, known)
          name = Classes.literal(node)
          return findings.leave_unjudged if name.nil?
          return if known.include?(name)

          near = Check.similar(name, known.to_a)
          place = node.is_a?(Prism::SymbolNode) ? node.value_loc : node.content_loc
          span = use.source.span(place && place.slice == name ? place : node)
          close = Check.nearest(name, near)
          fixes = PendingMigrations.fixes(app, name)
          fixes << Fix.replace("use #{close}", span, close) if close && place&.slice == name
          fixes << Fix.hint(remedy(app, model, name))
          findings.add(RULE, span, "#{model} has no attribute \"#{name}\": #{use.name} drops it",
                       severity: use.severity,
                                                                                                 did_you_mean: near,
                                                                                                 fixes: fixes)
        end

        def self.remedy(app, model, name)
          writer = Types::Atom.new(:record, model)
          return "assign it by itself: record.#{name} = value" if app.types.models.answers?(writer, "#{name}=") == true

          "add the column with a migration, or declare it: attribute :#{name}, :string"
        end
        private_class_method :taking?, :keys, :judge, :remedy
      end
    end
  end
end
