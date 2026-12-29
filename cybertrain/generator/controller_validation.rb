require "cybertrain/generator/concern_scan"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/helper_scan"
require "cybertrain/generator/model_scan"

module Cybertrain
  module Gen
    # One controller ControllersEmitter can write without a further check
    # (docs/design.md D218): its scan, a HelperDef per `helper_method` name
    # (the signature of the def a call reaches), and the methods its
    # `rate_limit` lines name with by: and with if: / unless:, those its
    # callbacks do (callback_conditions), the rescue_from handlers that
    # take the exception, and the methods of its `etag` lines, each once, those of the concerns it brings in
    # included.
    class ValidatedController
      attr_reader :controller_info, :helper_method_defs, :rate_limit_key_methods, :rate_limit_condition_methods,
                  :callback_conditions, :exception_handlers, :etag_methods

      def initialize(controller_info, helper_method_defs, rate_limit_key_methods, rate_limit_condition_methods,
                     callback_conditions, exception_handlers, etag_methods)
        @etag_methods = etag_methods
        @callback_conditions = callback_conditions
        @exception_handlers = exception_handlers
        @controller_info = controller_info
        @helper_method_defs = helper_method_defs
        @rate_limit_key_methods = rate_limit_key_methods
        @rate_limit_condition_methods = rate_limit_condition_methods
      end
    end

    # The stage between ControllerScan / ConcernScan / HelperScan, which
    # read one file at a time, and ControllersEmitter, which writes Ruby
    # and refuses nothing (docs/design.md D218): what is known only once
    # the scans are put together. Every refusal is an ArgumentError
    # starting with the file and line of the declaration it refuses.
    module ControllerValidation
      # An empty list of these (a new Array each call): the one place that
      # spells the element type out for the compiler.
      def self.no_validated_controllers
        Array.new(0) do
          ValidatedController.new(ControllerInfo.new("", "", "", Array.new(0) { "" }, Array.new(0) { "" }),
                                  HelperScan.no_helper_defs, Array.new(0) { "" }, Array.new(0) { "" },
                                  Array.new(0) { "" }, Array.new(0) { "" }, Array.new(0) { "" })
        end
      end

      # A ValidatedController per controller, each after its superclass.
      # The first concern cycle or declaration that cannot be generated
      # raises.
      def self.validate_controllers(infos, concerns, helper_modules)
        ConcernValidation.check_cycles(concerns)
        out = no_validated_controllers
        ControllerScan.parents_first(infos).each do |info|
          check_new_action(info, infos, concerns)
          helpers = helper_defs_of(info, infos, concerns, helper_modules)
          keys = Array.new(0) { "" }
          conditions = Array.new(0) { "" }
          read_rate_limits(info, infos, concerns, keys, conditions)
          check_named_methods(info, infos, concerns)
          CallbackScan.check_skips(info, infos, concerns)
          CallbackScan.check_skip_order(info, infos, concerns)
          CallbackScan.check_splices(info, infos, concerns)
          CallbackScan.check_forgery_place(info, infos, concerns)
          out << ValidatedController.new(info, helpers, keys, conditions, callback_conditions(info, infos, concerns),
                                         exception_handlers(info, infos, concerns),
                                         etag_methods(info, infos, concerns))
        end
        out
      end

      # Rails' methods of the forgery check, which an application overrides
      # there, and what to write here.
      FORGERY_METHODS = [
        ["verify_authenticity_token", "use protect_from_forgery, or a before_action of another name"],
        ["handle_unverified_request", "write protect_from_forgery with: :null_session (or :reset_session), or " \
                                      "rescue_from ActionController::InvalidAuthenticityToken"],
        ["protect_against_forgery?", "write skip_forgery_protection if: :name, or protect_from_forgery if: :name"],
        ["verified_request?", "write skip_forgery_protection if: :name, or protect_from_forgery if: :name"]
      ].freeze

      # Raises ArgumentError for a class, or a concern of its, with both
      # spellings of the `new` action, of which one would never run, and for
      # one that defines a method the forgery check would not call.
      def self.check_new_action(info, infos, concerns)
        file = ControllerScan.app_path(info.file)
        check_defs(info.class_name, file, info.defs, info.hidden_defs)
        ConcernScan.own_concerns(info, infos, concerns).each do |c|
          check_defs(c.concern_name, ControllerScan.app_path(c.concern_file), c.concern_defs, c.concern_hidden_defs)
        end
        return nil if !info.hidden_defs.include?("new") || info.method_names.include?("new_action")

        # `new_action` of the parent would call this one.
        CallbackScan.ancestry(info, infos).each do |parent|
          next if parent.class_name == info.class_name
          next if ControllersEmitter.new_action_source(parent, infos, concerns) == ""

          line = 0
          info.defs.each { |d| line = d.line if d.name == "new" }
          msg = "#{file}:#{line}: def new is private here, but #{parent.class_name} has it as an action, which the route " \
                "would still run; give the private method another name"
          raise ArgumentError, msg
        end
        nil
      end

      def self.check_defs(owner, file, defs, hidden)
        old = 0
        rails = 0
        defs.each do |d|
          old = d.line if d.name == "new_action"
          rails = d.line if d.name == "new" && !hidden.include?("new")
          FORGERY_METHODS.each do |pair|
            next unless d.name == pair[0]

            msg = "#{file}:#{d.line}: def #{d.name}: the framework checks the token itself and does not call this method; " \
                  "#{pair[1]}"
            raise ArgumentError, msg
          end
        end
        return nil if old == 0 || rails == 0

        msg = "#{file}:#{rails}: #{owner} has the `new` action twice, def new and def new_action (line #{old}); keep one"
        raise ArgumentError, msg
      end

      # The methods callback_condition? answers for: those the class's
      # declarations and its concerns' name with if: and unless:. Of an
      # ordinary class method's call (`guard if: :admin?`) only the ones
      # that have a def, since its if: may be something else.
      def self.callback_conditions(info, infos, concerns)
        names = Array.new(0) { "" }
        decls = CallbackScan.decls_with_concerns(info, infos, concerns)
        decls.each do |d|
          d.decl_conditions.each do |n|
            next if names.include?(n)

            names << n if d.decl_kind != "call" || !helper_def(info, infos, concerns, n).nil?
          end
        end
        names
      end

      # The rescue_from handlers whose method takes the exception, as Rails
      # passes it: `def gone(error)`, not `def gone`.
      def self.exception_handlers(info, infos, concerns)
        names = Array.new(0) { "" }
        CallbackScan.decls_with_concerns(info, infos, concerns).each do |d|
          next unless d.decl_kind == "rescue"

          d.decl_names.each do |n|
            found = helper_def(info, infos, concerns, n)
            next if found.nil? || names.include?(n)

            names << n if found.required.size + found.optional.size > 0
          end
        end
        names
      end

      # A HelperDef per helper method of the controller and the concerns it
      # brings in, under the declared name, each name checked first.
      def self.helper_defs_of(info, infos, concerns, helper_modules)
        places = Array.new(0) { "" }
        defs = HelperScan.no_helper_defs
        helper_method_names(info, infos, concerns, places).each_with_index do |name, k|
          place = places[k]
          check_helper_name(name, place, helper_modules)
          error = Array.new(0) { "" }
          # The arm checks and calls with the signature of the def this
          # class reaches. A subclass that overrides the method without its
          # own `helper_method` line keeps the declaring class's arm, so
          # the declaring class's signature, not the override's, is the one
          # checked (Ruby would call the override with whatever the template
          # passed): redeclare `helper_method` in the subclass to change it.
          found = helper_def(info, infos, concerns, name, error)
          if found.nil?
            msg = "#{place}: helper_method :#{name} in #{info.class_name}: " \
                  "no def #{name} in the controller, its parents or its concerns"
            raise ArgumentError, msg
          end
          # A def whose parameters a template cannot fill (`*rest`, `...`)
          # is refused, as the same def in app/helpers is.
          unless error.empty? || error[0].empty?
            msg = "#{place}: helper_method :#{name} in #{info.class_name}: #{error[0]}"
            raise ArgumentError, msg
          end
          # A template passes no block to a helper method: the call has none.
          defs << HelperDef.new(name, found.line, found.required, found.optional, found.keywords_required,
                                found.keywords_optional, "")
        end
        defs
      end

      # The names of the class's `helper_method` lines, then those of the
      # `included` blocks of the concerns it brings in (its ancestors' are
      # reached through `super`), each once. places receives, per name, the
      # line that declares it ("app/controllers/x.rb:3").
      def self.helper_method_names(info, infos, concerns, places)
        names = Array.new(0) { "" }
        info.helper_methods.each_with_index do |n, k|
          names << n
          places << "#{ControllerScan.app_path(info.file)}:#{info.helper_method_lines[k]}"
        end
        ConcernScan.own_concerns(info, infos, concerns).each do |c|
          c.included_body.each_with_index do |line, k|
            next if line.strip.start_with?("#")

            ControllerScan.helper_method_names(line).each do |n|
              next if names.include?(n)

              names << n
              places << "#{ControllerScan.app_path(c.concern_file)}:#{c.included_line_numbers[k]}"
            end
          end
        end
        names
      end

      # A helper method may not take a name that a template helper of the
      # framework, a route helper or an application helper answers.
      def self.check_helper_name(name, place, helper_modules)
        if name.end_with?("_path") || name.end_with?("_url")
          msg = "#{place}: helper_method :#{name}: names ending in _path or _url are reserved for route helpers"
          raise ArgumentError, msg
        end
        if HelperScan::RESERVED_HELPER_NAMES.include?(name)
          msg = "#{place}: helper_method :#{name}: #{name} is a framework helper"
          raise ArgumentError, msg
        end
        helper_modules.each do |m|
          m.defs.each do |d|
            next unless d.name == name

            msg = "#{place}: helper_method :#{name}: #{name} is defined in #{m.name}"
            raise ArgumentError, msg
          end
        end
        nil
      end

      # The `def name` a call on the controller reaches, as Ruby looks it
      # up: the class's own, then its concerns' (the last include first),
      # then the same for each scanned parent; nil when none has one.
      # error receives the found def's parse error ("" when it has none).
      def self.helper_def(info, infos, concerns, name, error = Array.new(0) { "" })
        seen = Array.new(0) { "" }
        current = info
        until current.nil? || seen.include?(current.class_name)
          seen << current.class_name
          current.defs.each_with_index do |d, k|
            next unless d.name == name

            error << current.def_errors[k]
            return d
          end
          ConcernScan.expand(current.includes, concerns).reverse.each do |c|
            c.concern_defs.each_with_index do |d, k|
              next unless d.name == name

              error << c.concern_def_errors[k]
              return d
            end
          end
          current = ConcernScan.controller_named(infos, current.superclass_name)
        end
        nil
      end

      # The by: methods into keys and the if: / unless: ones into
      # conditions, from the class's `rate_limit` lines and those of its
      # concerns. A name (with:'s too) with no `def` in the controller, its
      # scanned parents or its concerns is refused with its line.
      def self.read_rate_limits(info, infos, concerns, keys, conditions)
        rate_limit_refs_with_concerns(info, infos, concerns).each do |ref|
          name = ref.rate_limit_method
          if helper_def(info, infos, concerns, name).nil?
            msg = "#{ref.rate_limit_place}: rate_limit #{ref.rate_limit_option}: :#{name} in #{info.class_name}: " \
                  "no def #{name} in the controller, its parents or its concerns"
            raise ArgumentError, msg
          end
          case ref.rate_limit_option
          when "by" then keys << name unless keys.include?(name)
          when "if", "unless" then conditions << name unless conditions.include?(name)
          end
        end
        nil
      end

      # The framework's own methods a layout may be named after.
      LAYOUT_READERS = %w[action_name controller_path].freeze

      # Refuses `layout :name` and `allow_browser block: :name` with no such
      # def, as read_rate_limits does for its own; of several layout lines
      # the last alone runs. Not where the method may come from code gen did
      # not scan (elsewhere?).
      def self.check_named_methods(info, infos, concerns)
        return nil unless CallbackScan::BASES.include?(CallbackScan.ancestry(info, infos)[0].superclass_name)

        layouts = ControllersEmitter.layout_decls(info, infos, concerns)
        method = layouts.empty? ? "" : layouts.last.layout_method
        unless method == "" || LAYOUT_READERS.include?(method)
          check_named_method(method, "#{layouts.last.layout_place}: layout", info, infos, concerns)
        end
        CallbackScan.decls_with_concerns(info, infos, concerns).each do |d|
          next unless d.decl_macro == "allow_browser"

          line = "#{d.decl_place}: allow_browser block:"
          d.decl_names.each { |n| check_named_method(n, line, info, infos, concerns) }
        end
        nil
      end

      def self.check_named_method(name, line, info, infos, concerns)
        return nil if !helper_def(info, infos, concerns, name).nil? || elsewhere?(name, info, infos, concerns)

        msg = "#{line} :#{name} in #{info.class_name}: no def #{name} in the controller, its parents or its concerns"
        raise ArgumentError, msg
      end

      # Whether the controller may have the method without a def gen has
      # read: from a module of lib/ or a gem, an alias or an attr_reader.
      def self.elsewhere?(name, info, infos, concerns)
        CallbackScan.ancestry(info, infos).each do |klass|
          return true unless CallbackScan.unread_modules(klass, concerns).empty?
          return true if made_in?(klass.lift_text, klass.file, name)

          ConcernScan.own_concerns(klass, infos, concerns).each do |c|
            return true if made_in?(c.concern_lift_text, c.concern_file, name)
          end
        end
        false
      end

      # `alias zebra plain`, `alias_method :zebra, :plain`, `attr_reader :zebra`.
      MADE = /\A(?:(?:private|protected|public)[ (]+)?(alias|alias_method|attr|attr_reader|attr_accessor)\b[ (]*(.*)\z/m

      def self.made_in?(source, file, name)
        return false unless source.include?("alias") || source.include?("attr")

        view = SourceView.of(ControllerScan.app_path(file), source)
        view.codes.each_with_index do |code, at|
          next unless code.include?("alias") || code.include?("attr")

          m = view.text_of(at, view.statement_end(at)).strip.match(MADE)
          next if m.nil?

          # An alias's first name is the new one, an attr's are all new.
          names = m[2].to_s.scan(/[A-Za-z_]\w*[?!]?/).map { |found| found.to_s }
          return true if m[1].to_s.start_with?("alias") ? names[0] == name : names.include?(name)
        end
        false
      end

      # The methods of the class's `etag` lines and of its concerns'. A name
      # with no def is refused, as a layout's.
      def self.etag_methods(info, infos, concerns)
        names = Array.new(0) { "" }
        CallbackScan.decls_with_concerns(info, infos, concerns).each do |d|
          next unless d.decl_kind == "etag"

          d.decl_names.each do |n|
            check_named_method(n, "#{d.decl_place}: etag", info, infos, concerns)
            names << n unless names.include?(n)
          end
        end
        names
      end

      # The RateLimitRefs of the class's `rate_limit` lines, then those of
      # the `included` blocks of the concerns it brings in.
      def self.rate_limit_refs_with_concerns(info, infos, concerns)
        refs = ControllerScan.no_rate_limit_refs
        info.rate_limit_refs.each { |r| refs << r }
        ConcernScan.own_concerns(info, infos, concerns).each do |c|
          c.concern_rate_limit_refs.each { |r| refs << r }
        end
        refs
      end
    end

    # The same stage for the concerns (docs/design.md D218), before
    # ConcernsEmitter: ArgumentError, with the file and line.
    module ConcernValidation
      # Refuses concerns that include each other, one no class includes
      # among them (gen/app.rb orders every concern's file).
      def self.check_cycles(concerns)
        names = Array.new(0) { "" }
        concerns.each { |c| names << c.concern_name }
        ConcernScan.expand(names, concerns)
        nil
      end

      # Refuses a cycle, and a model concern's class_methods name that is a
      # scope's or a model class method's (check_model_class_method).
      def self.check_model_concerns(model_infos, concerns)
        check_cycles(concerns)
        model_infos.each do |info|
          ConcernScan.concerns_named(info.concern_names, concerns).each do |c|
            c.class_method_names.each_with_index do |m, k|
              check_model_class_method(info, c, m, c.class_method_line_numbers[k])
            end
          end
        end
        nil
      end

      # A model concern's class_methods name m (written at line) must not
      # be a scope's name (gen/models defines `def self.<scope>` on the
      # model, which the forwarder would redefine) or a class method every
      # model and Relation already has (ModelScan::RESERVED_SCOPE_NAMES:
      # `where`, `all`, ...). Each refusal names both places.
      def self.check_model_class_method(info, concern, m, line)
        place = "#{ControllerScan.app_path(concern.concern_file)}:#{line}: class_methods def #{m}: "
        info.scopes.each do |sc|
          next unless sc.name == m

          msg = "#{place}#{info.class_name}, which includes #{concern.concern_name}, has scope :#{m} " \
                "(#{ControllerScan.app_path(sc.file)}:#{sc.line}), and both would define #{info.class_name}.#{m}; rename one"
          raise ArgumentError, msg
        end
        if ModelScan::RESERVED_SCOPE_NAMES.include?(m)
          msg = "#{place}every model and Relation already has #{m} (Cybertrain::Model, Cybertrain::Relation); " \
                "a forwarder would replace it in #{info.class_name}, so rename it"
          raise ArgumentError, msg
        end
        nil
      end
    end
  end
end
