require "ripper"

module Cybertrain
  module Gen
    # What a closure of config/routes.rb has from the lines around it and the
    # server would not: `@x`, `@@x` and `$x`, a method or a constant that the
    # file defines, and a local variable in a heredoc, which LiftTokens does not see. Copied
    # as it is, `!@locked` would be true in the server, and the route open.
    # Only a CRuby gen loads this file (RouteClosures.refuse_outer).
    module RouteOuter
      # Ruby's own globals, which are the same in the server.
      GLOBALS = /\A\$(?:\W|\d+|_|-\w|std(?:in|out|err)|DEBUG|VERBOSE|FILENAME|LOAD_PATH|LOADED_FEATURES|PROGRAM_NAME)\z/
      # What calls a method by the Symbol it is given.
      BY_NAME = %w[method send __send__ public_send].freeze
      # What looks at the object or the lines around by other means.
      LOOKING = %w[binding eval instance_eval instance_variable_defined? instance_variable_get instance_variables
                   local_variables].freeze

      # The first such name in a closure, as the words of a refusal; "" for none.
      # @param text [RouteClosures::Text]
      # @param callable [Proc]
      # @return [String]
      def self.said(text, callable)
        tree = Ripper.sexp("->(#{text.closure_params}) do\n#{text.closure_body}\nend\n")
        return "the block cannot be read by itself" if tree.nil?
        if text.closure_params.empty? && !unnamed(tree[1][0][-1]).empty?
          return "the block reads #{unnamed(tree[1][0][-1])}, and as a method of the server it has to name its " \
                 "parameters: ->(request) { ... }"
        end

        locals = callable.binding.local_variables.map(&:to_s)
        source = File.read(callable.source_location[0])
        defined = methods_of(source)
        constants = constants_of(source)
        names_in(tree) do |kind, name|
          if kind == :variable
            return variable(name) unless name.match?(GLOBALS)
          elsif kind == :constant
            next unless RouteClosures.of_routes?(name) || (constants.include?(name) && !Object.const_defined?(name))

            return "the block reads #{name}, a constant of config/routes.rb, which the server does not have; write its " \
                   "value in the block, or define it in a file that config/app.rb requires too"
          elsif kind == :bare && locals.include?(name)
            return variable(name)
          elsif LOOKING.include?(name)
            return "the block calls #{name}, which finds other things in the server; write the value in the block"
          elsif defined.include?(name) || of_routes?(callable.binding.receiver, name)
            return "the block calls #{name}, a method of config/routes.rb, which the server does not have; write what it " \
                   "does in the block, or call a method of a module that config/app.rb requires too"
          end
        end
        ""
      end

      def self.variable(name)
        "the block reads #{name}, a variable of the lines around it, which the server does not have; write its value " \
          "in the block"
      end

      # `it` or `_1` when the block takes its argument by that word, "" when
      # not. A block inside it has its own.
      def self.unnamed(node)
        return "" if !node.is_a?(Array) || %i[brace_block do_block lambda].include?(node[0])
        return node[1] if node[0] == :@ident && node[1].match?(/\A(?:it|_[1-9])\z/)

        # A name of its own: `it = 1`; `request.it`, `it(1)`.
        return unnamed(node[2]) if node[0] == :assign
        return unnamed(node[1]) if node[0] == :call
        return unnamed(node[2]) if %i[command fcall].include?(node[0])

        node.each do |child|
          found = unnamed(child)
          return found unless found.empty?
        end
        ""
      end

      # Yields :variable for `@x`, `@@x` and `$x`, :constant for a constant
      # (`A` and `A::B` for `A::B`), :bare for a word that is no
      # local variable and has no arguments, and :call for another call
      # without a receiver or on self.
      def self.names_in(node, &found)
        return nil unless node.is_a?(Array)

        case node[0]
        when :@ivar, :@cvar, :@gvar then found.call(:variable, node[1])
        when :var_ref, :top_const_ref, :const_path_ref
          name = constant_name(node)
          found.call(:constant, name) unless name.empty?
        when :vcall then found.call(:bare, node[1][1])
        when :fcall, :command then found.call(:call, node[1][1])
        when :call, :command_call
          of_self = node[1].is_a?(Array) && node[1][0] == :var_ref && node[1][1][1] == "self"
          found.call(:call, node[3][1]) if of_self && node[3].is_a?(Array)
        end
        symbols_of(node) { |name| found.call(:call, name) }
        node.each { |child| names_in(child, &found) }
        nil
      end

      # "A::B" of a reference to a constant, "" of anything else.
      def self.constant_name(node)
        case node[0]
        when :var_ref, :top_const_ref then node[1][0] == :@const ? node[1][1] : ""
        when :const_path_ref
          owner = constant_name(node[1])
          owner.empty? ? "" : "#{owner}::#{node[2][1]}"
        else ""
        end
      end

      # The names of `method(:locked?)` and `send(:locked?, request)`.
      def self.symbols_of(node)
        call, given = node[0] == :command ? [node[1], node[2]] : [node[1].is_a?(Array) ? node[1][1] : nil, node[2]]
        return nil unless %i[command method_add_arg].include?(node[0]) && call.is_a?(Array) && BY_NAME.include?(call[1])
        return nil if node[0] == :method_add_arg && node[1][0] != :fcall

        given.flatten.each_cons(3) { |mark, word, name| yield name if mark == :symbol && word.to_s.start_with?("@") }
        nil
      end

      # The methods a file defines outside its classes and modules.
      def self.methods_of(source)
        out = []
        pending = [Ripper.sexp(source)]
        until pending.empty?
          node = pending.pop
          next if !node.is_a?(Array) || %i[class module sclass].include?(node[0])

          out << node[1][1].to_s if node[0] == :def
          out << node[3][1].to_s if node[0] == :defs
          pending.concat(node)
        end
        out
      end

      # The constants, classes and modules a file defines outside its classes
      # and modules, those below its block of routes too.
      def self.constants_of(source)
        out = []
        pending = [Ripper.sexp(source)]
        until pending.empty?
          node = pending.pop
          next unless node.is_a?(Array)

          out << node[1][1] if node[0] == :var_field && node[1].is_a?(Array) && node[1][0] == :@const
          if %i[class module sclass].include?(node[0])
            out << node[1][1][1] if node[1][0] == :const_ref
          else
            pending.concat(node)
          end
        end
        out
      end

      # Whether a method the block can call is of config/routes.rb or a file
      # it draws, however it was defined there.
      def self.of_routes?(receiver, name)
        receiver.method(name).source_location.to_a.first.to_s.match?(RouteClosures::ROUTES_FILE)
      rescue NameError
        false
      end
    end
  end
end
