require "cybertrain/generator/source_text"
require "cybertrain/generator/helper_scan"

module Cybertrain
  module Gen
    # One parameter of a job's `perform`. param_kind: :required, :optional
    # (`b = 1`), :rest (`*ids`), :keyword (`at:`), :keyword_optional
    # (`at: nil`) or :options (`**options`); param_default the default as
    # written, "" without one.
    class JobParam
      attr_reader :param_kind, :param_name, :param_default

      def initialize(param_kind, param_name, param_default)
        @param_kind = param_kind
        @param_name = param_name
        @param_default = param_default
      end
    end

    # The parameters of a `def perform` line (docs/design.md D290), and the
    # Ruby JobsEmitter writes from them: the class methods with the same
    # parameters, the list they make, and the call of `perform` with a list.
    # What gen cannot pass on (an unnamed `*`, a block, `(a, b)`) raises
    # ArgumentError.
    module JobParams
      LEFT_OUT = "Cybertrain::Job::Arguments::LEFT_OUT"
      # No local of these names can be written.
      WORDS = %w[alias and begin break case class def defined? do else elsif end ensure false for if in module next
                 nil not or redo rescue retry return self super then true undef unless until when while yield].freeze
      # The generated methods' own locals.
      OWN = %w[job_list job_keywords].freeze

      def self.none = Array.new(0) { JobParam.new(:required, "", "") }

      # The parameters of the joined `def perform...` line.
      def self.params_in(line)
        rest = line.delete_prefix("def").lstrip.delete_prefix("perform")
        text = if rest.start_with?("(")
                 HelperScan.inside_parens(rest)
               else
                 bare_list(rest)
               end
        list_of(text)
      end

      # The parameters of a list as written.
      def self.list_of(text)
        out = none
        HelperScan.split_params(text).each do |raw|
          part = raw.strip
          out << param_of(part) unless part == ""
        end
        check_order(out)
        out
      end

      # Those of a `key:` lambda, whose `*` and `**` need no name.
      def self.key_params(text)
        parts = HelperScan.split_params(text).map do |raw|
          part = raw.strip
          part = "*job_others" if part == "*"
          part = "**job_options" if part == "**"
          part
        end
        list_of(parts.join(", "))
      end

      # `def perform user, board`, or "" for a `def perform = x` and a
      # `def perform; end`.
      def self.bare_list(rest)
        text = rest.strip
        return "" if text == "" || text.start_with?("=") || text.start_with?(";")

        text.split(";").first.to_s
      end

      def self.param_of(part)
        kind = :required
        name = ""
        default = ""
        if (m = part.match(/\A([a-z_]\w*)\z/))
          name = m[1].to_s
        elsif (m = part.match(/\A([a-z_]\w*)\s*=\s*(.+)\z/m))
          kind = :optional
          name = m[1].to_s
          default = m[2].to_s
        elsif (m = part.match(/\A\*([a-z_]\w*)\z/))
          kind = :rest
          name = m[1].to_s
        elsif (m = part.match(/\A\*\*([a-z_]\w*)\z/))
          kind = :options
          name = m[1].to_s
        elsif (m = part.match(/\A([a-z_]\w*):\s*(.*)\z/m))
          name = m[1].to_s
          default = m[2].to_s
          kind = default == "" ? :keyword : :keyword_optional
        end
        if name == "" || name == "nil"
          message = "perform: gen cannot pass on the parameter `#{part}`; give each one a name, and take no block"
          raise ArgumentError, message
        end
        if WORDS.include?(name) || OWN.include?(name)
          message = "perform: gen cannot pass on a parameter named `#{name}`; give it another name"
          raise ArgumentError, message
        end
        JobParam.new(kind, name, default)
      end

      # Ruby allows a required parameter after `*rest` or `b = 1`; the values
      # would have to be counted from both ends.
      def self.check_order(params)
        loose = false
        params.each do |param|
          loose = true if param.param_kind == :optional || param.param_kind == :rest
          next unless loose && param.param_kind == :required

          message = "perform: the required parameter `#{param.param_name}` comes after an optional one; put it before"
          raise ArgumentError, message
        end
        nil
      end

      def self.of_kind(params, kind) = params.select { |param| param.param_kind == kind }

      def self.keywords?(params)
        params.any? { |p| p.param_kind == :keyword || p.param_kind == :keyword_optional || p.param_kind == :options }
      end

      # Whether `perform` takes a positional argument at all: what a bare
      # JSON payload is given as.
      def self.positional?(params)
        params.any? { |p| p.param_kind == :required || p.param_kind == :optional || p.param_kind == :rest }
      end

      # The parameters of `perform_later` and its like, each default left to
      # `perform`.
      def self.signature(params)
        params.map do |p|
          case p.param_kind
          when :optional then "#{p.param_name} = #{LEFT_OUT}"
          when :rest then "*#{p.param_name}"
          when :keyword then "#{p.param_name}:"
          when :keyword_optional then "#{p.param_name}: #{LEFT_OUT}"
          when :options then "**#{p.param_name}"
          else p.param_name
          end
        end.join(", ")
      end

      # The same as the arguments of a call.
      def self.forward(params)
        params.map do |p|
          case p.param_kind
          when :rest then "*#{p.param_name}"
          when :keyword, :keyword_optional then "#{p.param_name}: #{p.param_name}"
          when :options then "**#{p.param_name}"
          else p.param_name
          end
        end.join(", ")
      end

      # The body of `self.arguments_of`: the values as a list, the keywords
      # as a Hash at its end.
      def self.collect(params)
        out = Array.new(0) { "" }
        out << "job_list = Cybertrain::Job::Arguments.list"
        params.each do |p|
          name = p.param_name
          case p.param_kind
          when :required then out << "job_list << #{name}"
          when :optional then out << "job_list << #{name} unless Cybertrain::Job::Arguments.left_out?(#{name})"
          when :rest then out << "#{name}.each { |value| job_list << value }"
          end
        end
        if keywords?(params)
          out << "job_keywords = Cybertrain::Job::Arguments.keys"
          params.each do |p|
            name = p.param_name
            case p.param_kind
            when :keyword then out << "job_keywords[:#{name}] = #{name}"
            when :keyword_optional
              out << "job_keywords[:#{name}] = #{name} unless Cybertrain::Job::Arguments.left_out?(#{name})"
            when :options then out << "#{name}.each { |key, value| job_keywords[key] = value }"
            end
          end
          out << "job_list << job_keywords unless job_keywords.empty?"
        end
        out << "job_list"
        out
      end

      # The body of `perform_list(job_list)`: `perform` with the values of the
      # list, a default evaluated where the list has none; or the same for
      # another method `called`.
      def self.spread(params, called)
        required = of_kind(params, :required).size
        optional = of_kind(params, :optional).size
        most = of_kind(params, :rest).empty? ? required + optional : -1
        named = params.select { |p| p.param_kind == :keyword || p.param_kind == :keyword_optional }
        names = named.map { |p| p.param_name.inspect }
        out = Array.new(0) { "" }
        if keywords?(params)
          known = names.empty? ? "Array.new(0) { \"\" }" : "[#{names.join(", ")}]"
          open = !of_kind(params, :options).empty?
          out << "job_list = job_list.dup"
          out << "job_keywords = Cybertrain::Job::Arguments.take_keywords(job_list, #{required}, #{known}, #{open})"
        end
        out << "Cybertrain::Job::Arguments.check_count(job_list.size, #{required}, #{most})"
        at = 0
        params.each do |p|
          name = p.param_name
          case p.param_kind
          when :required then out << "#{name} = job_list[#{at}]"
          when :optional then out << "#{name} = job_list.size > #{at} ? job_list[#{at}] : (#{p.param_default})"
          when :rest then out << "#{name} = job_list.drop(#{at})"
          when :keyword then out << "#{name} = Cybertrain::Job::Arguments.keyword(job_keywords, :#{name})"
          when :keyword_optional
            out << "#{name} = job_keywords.key?(:#{name}) ? job_keywords[:#{name}] : (#{p.param_default})"
          when :options
            out << if names.empty?
                     "#{name} = job_keywords"
                   else
                     "#{name} = job_keywords.reject { |key, _| [#{names.join(", ")}].include?(key.to_s) }"
                   end
          end
          at += 1 if p.param_kind == :required || p.param_kind == :optional
        end
        args = forward(params)
        out << (args == "" ? called : "#{called}(#{args})")
        out
      end
    end
  end
end
