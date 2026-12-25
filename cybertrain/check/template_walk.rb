require "set"
require "cybertrain/template/ast"

module Cybertrain
  module Check
    # The nodes of a template's tree, at any depth.
    module TemplateWalk
      T = Cybertrain::Template

      # Yields each node of nodes and of what they hold, a node before its
      # own.
      def self.each(nodes, &block)
        nodes.each do |node|
          if node.is_a?(Array)
            each(node, &block)
          elsif node.is_a?(T::Node)
            yield node
            each(node.instance_variables.map { |name| node.instance_variable_get(name) }, &block)
          end
        end
      end

      # The text of a String or Symbol literal, nil for anything else.
      def self.literal(node)
        case node
        when T::StrLit then node.str_value
        when T::SymLit then node.sym_name
        end
      end

      # The value of a call's keyword (the last, as at run time), nil without
      # it.
      def self.keyword(call, name)
        at = call.kwarg_names.rindex(name)
        at && call.kwarg_values[at]
      end
    end

    # What the templates name, all of them together: every word that could
    # give one of them a local, and the last part of every literal.
    class TemplateNames
      T = Cybertrain::Template

      # @return [Set<String>] assigned names, block parameters, keywords, Hash
      #   keys, literals and strict locals
      attr_reader :names

      def initialize(templates)
        @names = Set.new
        @unread = false
        templates.each do |source|
          next @unread = true unless source.valid?

          @names.merge(source.strict_locals || [])
          TemplateWalk.each(source.nodes) { |node| read(node) }
        end
      end

      # Whether a template may be given locals nobody can name: one does not
      # parse, or passes `locals:` that are no literal Hash.
      def unread? = @unread

      private

      def read(node)
        case node
        when T::AssignNode then @names << node.var_name
        when T::EachNode then @names.merge(node.vars)
        when T::BlockCallNode, T::BlockNode then @names.merge(node.params)
        when T::HashLit then @names.merge(node.key_names)
        when T::StrLit, T::SymLit then @names << TemplateWalk.literal(node)
        when T::Call
          @names.merge(node.kwarg_names)
          locals = TemplateWalk.keyword(node, "locals")
          @unread = true unless locals.nil? || locals.is_a?(T::HashLit)
        end
      end
    end
  end
end
