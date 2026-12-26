require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/closure_lift"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/model_callback_scan"

module Cybertrain
  module Gen
    # A model concern without `included do` or `class_methods do`, in the
    # form modules had before ActiveSupport::Concern (docs/design.md D266):
    #
    #     module Traced
    #       def self.included(base)
    #         base.extend(ClassMethods)
    #         base.class_eval do
    #           after_save :trace
    #         end
    #       end
    #
    #       module ClassMethods
    #         def traced = where(traced: true)
    #       end
    #     end
    #
    # The class_eval body is read as an `included do` body and the methods of
    # ClassMethods as those of `class_methods do`; the hook then has nothing
    # left to do and goes. A hook that does something else keeps it, and may
    # do neither of the two.
    class ConcernHook
      EXTEND = /\A(\w+)\.(?:extend[\s(]\s*|send[\s(]\s*:extend\s*,\s*)(?:[A-Z]\w*::)*ClassMethods\s*\)?\z/
      EVAL_OPEN = /\A\s*(\w+)\.class_(?:eval|exec)\s+do\s*\z/
      DEF_LINE = /\A(?:def\s+[A-Za-z]\w*\.included|def\s+self\.included)\s*[\s(]\s*([a-z_]\w*)\s*\)?\s*(?:=\s*(.*))?\z/

      # first / last: the hook's lines (1-based), 0 without one that gen
      # takes apart. evals: the line of each `base.class_eval do` in it, with
      # eval_ends the line of its `end`.
      attr_reader :hook_first, :hook_last, :evals, :eval_ends

      # @param file [String] the path refusals name
      # @param view [SourceView] of the concern's file
      def initialize(file, view)
        @file = file
        @view = view
        @hook_first = 0
        @hook_last = 0
        @evals = Array.new(0) { 0 }
        @eval_ends = Array.new(0) { 0 }
        @extends = false
        read_hook
      end

      # Whether the hook gives the class the methods of ClassMethods.
      def extends? = @extends

      # Whether gen takes line (1-based) of the hook apart.
      def takes?(line) = @hook_first > 0 && line >= @hook_first && line <= @hook_last

      private

      def code(line) = @view.codes[line - 1].to_s

      def refuse(line, why)
        raise ArgumentError, "#{@file}:#{line}: #{why}"
      end

      def read_hook
        n = 1
        while n <= @view.codes.size
          m = code(n).strip.match(DEF_LINE)
          break unless m.nil?

          n += 1
        end
        return nil if n > @view.codes.size

        base = m[1].to_s
        body = m[2].to_s
        other = 0
        last = n
        if body != ""
          last = @view.statement_end(n - 1) + 1
          text = @view.code_of(n - 1, last - 1)
          other = n unless statement?(text[text.index("=").to_i + 1, text.size].to_s.strip, base)
        else
          last = end_of(n)
          other = read_body(n + 1, last, base)
        end
        return refuse_lost(n, last, base) if !@extends && @evals.empty?

        if other > 0
          refuse(other, "gen reads the included hook of a model concern that extends ClassMethods or opens the class " \
                        "with class_eval only when it does nothing else; write the hook as included do ... end and " \
                        "class_methods do ... end")
        end
        @hook_first = n
        @hook_last = last
        nil
      end

      # Reads the lines from...to of the hook; answers the first one that is
      # none of the statements gen takes, 0 for none.
      def read_body(from, to, base)
        other = 0
        n = from
        while n < to
          text = code(n).strip
          m = text.match(EVAL_OPEN)
          if m && m[1].to_s == base
            @evals << n
            n = end_of(n)
            @eval_ends << n
          elsif text != "" && text != "super" && text != "super(#{base})" && !statement?(text, base)
            other = n if other.zero?
          end
          n += 1
        end
        other
      end

      # Whether a statement extends base with ClassMethods.
      def statement?(text, base)
        m = text.match(EXTEND)
        return false if m.nil? || m[1].to_s != base

        @extends = true
        true
      end

      # The line of the `end` that closes what line opens.
      def end_of(line)
        indent = SourceText.indent_of(code(line))
        n = line + 1
        while n <= @view.codes.size
          return n if SourceText.indent_of(code(n)) <= indent && SourceText.closing_end?(code(n).strip)

          n += 1
        end
        refuse(line, "gen does not find the end of this, at its indentation")
      end

      # A hook left as it is may not declare for the class, which gen would
      # pass over.
      def refuse_lost(first, last, base)
        n = first
        while n <= last
          code(n).scan(/\b(\w+)\.(\w+)/) do |found|
            next unless found[0].to_s == base

            name = found[1].to_s
            if ModelScan::MACROS.include?(name) || ModelCallbackScan::NAMES.include?(name)
              refuse(n, "gen does not read #{base}.#{name} in a concern's included hook; write #{name} in included " \
                        "do ... end")
            elsif ["class_eval", "class_exec", "instance_eval"].include?(name)
              refuse(n, "gen reads this as `#{base}.class_eval do`, its body on the lines below and `end` on a line of " \
                        "its own; or write included do ... end")
            end
          end
          n += 1
        end
        nil
      end
    end
  end
end
