require "cybertrain/generator/inflector"

module Cybertrain
  module CLI
    module Port
      # The application's files grouped by the resource they belong to, in the
      # order to port them: a model, its controller, views, helper and tests
      # move together (docs/guide/migrating-from-rails.md). A file whose name
      # leads to no resource goes by its kind (REST), or is shared.
      class Resources
        SHARED = "shared"
        # Kinds of files without a resource that are a step of their own when
        # there are enough of them, in the order to port them.
        REST = { "database" => %r{\Adb/}, "jobs" => %r{\Aapp/jobs/},
                 "mail" => %r{\Aapp/(mailers|mailboxes)/|\Aapp/views/([^/]+_mailer|mailers)/},
                 "other tests" => %r{\A(test|spec)/} }.freeze
        ENOUGH = 5
        GLOBS = %w[app/models/**/*.rb app/controllers/**/*.rb app/views/**/* app/helpers/**/*.rb
                   app/components/**/* app/jobs/**/*.rb app/mailers/**/*.rb app/channels/**/*.rb
                   app/mailboxes/**/*.rb test/**/*.rb test/**/*.yml spec/**/*.rb spec/**/*.yml].freeze
        # Directories that name no resource, and what a file's name carries
        # after its resource.
        PASSED = %w[app models controllers views helpers components jobs mailers channels mailboxes concerns test spec
                    unit functional requests fixtures factories features integration system admin api layouts shared
                    application support].freeze
        SUFFIX = /(_controller|_helper|_job|_mailer|_channel|_mailbox|_component|_serializer)?(_test|_spec)?\z/
        VERSION = /\Av\d+\z/
        # Signing in moves when the whole application does: until then Rails
        # signs users in and passes them along.
        SIGN_IN = %w[sessions passwords registrations confirmations unlocks logins signups].freeze
        # A rule whose change ends the sharing of the tables with Rails.
        ENDS_SHARING = %w[models.sti].freeze

        Resource = Struct.new(:name, :files, :findings, :routes, :at_switch, keyword_init: true)

        # +files+: the paths to group; +models+ and +routes+ are the facts of
        # the scans.
        def initialize(files, findings, models, routes)
          @files = files
          @findings = findings.group_by(&:path)
          @routes = routes
          @names = names(files, models)
        end

        # shared and the database first, then the resources without an unsupported line, small
        # ones first, then the rest of the kinds, then what moves at the switch.
        def list
          groups = @files.group_by { |path| name_of(path) }
          REST.each_key do |name|
            next if groups.fetch(name, []).size >= ENOUGH

            (groups[SHARED] ||= []).concat(groups.delete(name) || [])
          end
          groups.reject { |_, files| files.empty? }.map { |name, files| resource(name, files) }.sort_by do |entry|
            [stage(entry), unsupported(entry).positive? ? 1 : 0, entry.files.size, entry.name]
          end
        end

        private

        def stage(entry)
          return 9 if entry.at_switch

          [SHARED, "database", nil, "jobs", "mail", "other tests"].index(entry.name) || 2
        end

        def unsupported(entry) = entry.findings.count { |finding| finding.rule.kind == :unsupported }

        # A resource is a table with a model, or a controller that is not the
        # base class of the others: the plural that files are matched by =>
        # the name shown, which for a controller alone is its own (`my`).
        def names(files, models)
          tables = models.map { |model| model[:table].to_s }
          roots = models.map { |model| Inflector.pluralize(segments(model[:path]).first.to_s) }
          controllers = files.grep(%r{\Aapp/controllers/(?!concerns/)}).filter_map { |path| segments(path).first }
          controllers.to_h { |name| [Inflector.pluralize(name), name] }
                     .merge((tables + roots).to_h { |name| [name, name] }).reject { |name, _| name.empty? }
        end

        def name_of(path)
          words = segments(path).map { |segment| Inflector.pluralize(segment) }
          exact = words.find { |word| @names.key?(word) }
          exact || longest_prefix(segments(path).first.to_s) || kind_of(path) || SHARED
        end

        def kind_of(path) = REST.each_key.find { |name| path.match?(REST[name]) }

        # `message_pagination` belongs to messages.
        def longest_prefix(segment)
          names = @names.keys.select { |name| segment.start_with?("#{Inflector.singularize(name)}_", "#{name}_") }
          names.max_by(&:size)
        end

        # The parts of the path that can name a resource, outermost first.
        def segments(path)
          parts = path.split("/")
          parts[-1] = parts.last.sub(/\..*\z/, "").sub(SUFFIX, "").delete_prefix("_")
          parts = parts[0..-2] if parts.include?("views") && parts.size > 3
          parts.reject { |part| PASSED.include?(part) || part.match?(VERSION) || part.empty? }
        end

        def resource(name, files)
          findings = files.flat_map { |path| @findings.fetch(path, []) }
          Resource.new(name: @names.fetch(name, name), files: files, findings: findings, routes: routes(files),
                       at_switch: @names.key?(name) && at_switch?(name, findings))
        end

        def at_switch?(name, findings)
          SIGN_IN.include?(name) || findings.any? { |finding| ENDS_SHARING.include?(finding.rule.id) }
        end

        # The drawn and defined routes that this resource's controllers answer.
        def routes(files)
          controllers = files.grep(%r{\Aapp/controllers/}).map do |path|
            path.delete_prefix("app/controllers/").delete_suffix("_controller.rb")
          end
          @routes.count { |route| route[:defined] && controllers.include?(route[:controller]) }
        end
      end
    end
  end
end
