require "cybertrain/generator/inflector"
require "cybertrain/generator/locale_yaml"
require "cybertrain/generator/recurring_schedule"
require "cybertrain/generator/source_text"

module Cybertrain
  module Gen
    # One task of config/recurring.yml: task_environment "" for one that is
    # not under an environment's key, task_line where its key stands, and its
    # options; task_args is the Ruby of `args:` as a call takes it.
    class RecurringTask
      attr_reader :task_environment, :task_key, :task_line, :task_options
      attr_accessor :task_args

      def initialize(task_environment, task_key, task_line)
        @task_environment = task_environment
        @task_key = task_key
        @task_line = task_line
        @task_options = { "" => "" }
        @task_options.delete("")
        @task_args = ""
      end

      def task_option(name) = @task_options.fetch(name, "")
    end

    # Reads config/recurring.yml, the file of Solid Queue's recurring tasks
    # (docs/design.md D291): tasks under the name of an environment, or for
    # every environment, each a mapping of options. `&name` and `*name` on an
    # environment's line and `<<: *name` under it are followed.
    class RecurringFile
      PATH = "config/recurring.yml"
      OPTIONS = %w[class command args schedule queue priority description].freeze
      KEY = /\A( *)("[^"]+"|'[^']+'|[^\s#"'][^:#]*):(?:\s+(.*))?\z/

      # @return [Array<RecurringTask>] in the file's order
      # @raise [ArgumentError] "config/recurring.yml:<line>: ..."
      def self.tasks_of(text) = RecurringFile.new(text).read_tasks

      def initialize(text)
        @lines = text.dup.force_encoding("UTF-8").split("\n")
        @tasks = RecurringFile.no_tasks
        # The environment each `&name` stands at.
        @anchors = { "" => "" }
      end

      def self.no_tasks
        out = [RecurringTask.new("", "", 0)]
        out.pop
        out
      end

      def refuse(index, why)
        message = "#{PATH}:#{index + 1}: #{why}"
        raise ArgumentError, message
      end

      def read_tasks
        i = 0
        while i < @lines.size
          line = content_of(i)
          if line == "" || line == "---"
            i += 1
            next
          end
          m = key_at(i)
          refuse(i, "expected a task or an environment at the start of the line") if m[1].to_s != ""
          key = LocaleYaml.scalar_text(m[2].to_s, PATH, i + 1)
          value = m[3].to_s.strip
          last = last_of(i, 0)
          if value.start_with?("*")
            copy_section(i, key, value.delete_prefix("*"))
          elsif task?(i, last)
            refuse(i, "expected the options of #{key} on the lines under it") if value != ""
            read_task(i, last, "", key)
          else
            @anchors[value.delete_prefix("&")] = key if value.start_with?("&")
            refuse(i, "expected tasks under #{key}") unless value == "" || value.start_with?("&")
            read_section(i, last, key)
          end
          i = last + 1
        end
        @tasks
      end

      # The line without its comment; "" for a blank one.
      def content_of(index)
        line = @lines[index].to_s.delete_suffix("\r")
        refuse(index, "a tab cannot indent YAML") if line.match?(/\A *\t/)
        return "" if line.strip.start_with?("#")

        erb = line.include?("<%")
        refuse(index, "gen reads this file as it stands, so nothing runs its <% %>; write what it answers") if erb

        LocaleYaml.strip_comment(line).rstrip
      end

      def key_at(index)
        m = content_of(index).match(KEY)
        refuse(index, "expected \"name: value\"") if m.nil?
        m
      end

      def indent_at(index) = SourceText.indent_of(content_of(index))

      # The last line that is indented more than `indent` after line `index`.
      def last_of(index, indent)
        last = index
        k = index + 1
        while k < @lines.size
          if content_of(k) != ""
            break if indent_at(k) <= indent && !content_of(k).strip.start_with?("- ")

            last = k
          end
          k += 1
        end
        last
      end

      # Whether the mapping under line `index` is a task's options.
      def task?(index, last)
        (index + 1..last).each do |k|
          next if content_of(k) == ""

          m = content_of(k).match(KEY)
          return !m.nil? && m[3].to_s.strip != "" && OPTIONS.include?(m[2].to_s)
        end
        false
      end

      def read_section(index, last, environment)
        i = index + 1
        indent = -1
        while i <= last
          if content_of(i) == ""
            i += 1
            next
          end
          m = key_at(i)
          indent = m[1].to_s.size if indent < 0
          refuse(i, "this line is not indented as the tasks above it are") if m[1].to_s.size != indent
          key = LocaleYaml.scalar_text(m[2].to_s, PATH, i + 1)
          value = m[3].to_s.strip
          stop = last_of(i, indent)
          if key == "<<"
            copy_section(i, environment, value.delete_prefix("*"))
          else
            refuse(i, "expected the options of #{key} on the lines under it") if value != ""
            read_task(i, stop, environment, key)
          end
          i = stop + 1
        end
        nil
      end

      def copy_section(index, environment, name)
        source = @anchors[name].to_s
        refuse(index, "no environment above this line is named &#{name}") if source == ""
        @tasks.select { |task| task.task_environment == source }.each do |task|
          copy = RecurringTask.new(environment, task.task_key, task.task_line)
          task.task_options.each { |option, value| copy.task_options[option] = value }
          copy.task_args = task.task_args
          add_task(copy)
        end
        nil
      end

      # A task written again for an environment takes the place of a copied one.
      def add_task(task)
        @tasks.reject! { |t| t.task_environment == task.task_environment && t.task_key == task.task_key }
        @tasks << task
        nil
      end

      def read_task(index, last, environment, key)
        task = RecurringTask.new(environment, key, index + 1)
        i = index + 1
        while i <= last
          if content_of(i) == ""
            i += 1
            next
          end
          m = key_at(i)
          name = m[2].to_s
          refuse(i, "a task has no option #{name}: (#{OPTIONS.join(", ")})") unless OPTIONS.include?(name)
          value = m[3].to_s.strip
          stop = last_of(i, m[1].to_s.size)
          if name == "args"
            task.task_args = value == "" ? listed(i, stop) : YamlValue.arguments(value, "#{PATH}:#{i + 1}")
          else
            refuse(i, "write #{name}: on one line") if stop > i || value == "" || value.match?(/\A[|>]/)
            task.task_options[name] = LocaleYaml.scalar_text(value, PATH, i + 1)
          end
          i = stop + 1
        end
        add_task(task)
        nil
      end

      # `args:` as lines of "- value".
      def listed(index, last)
        out = Array.new(0) { "" }
        (index + 1..last).each do |k|
          line = content_of(k).strip
          next if line == ""

          known = line.start_with?("- ")
          refuse(k, "write args: as [1, \"two\", { three: 3 }] or as lines of \"- value\"") unless known
          item = line.delete_prefix("- ").strip
          refuse(k, "write args: on one line, as [1, { three: 3 }]") if item.match?(/\A[^"'\[{]*:(?: |\z)/)
          out << item
        end
        YamlValue.arguments("[#{out.join(", ")}]", "#{PATH}:#{index + 1}")
      end
    end

    # A value of YAML's flow style, `[1, { on: true }]`, as Ruby: the keys are
    # Symbols, as Rails' config_for makes them.
    class YamlValue
      # The arguments of a call: the members of a list or the one value. A
      # mapping at the end is keywords.
      def self.arguments(text, place)
        reader = YamlValue.new(text, place)
        out = text.start_with?("[") ? reader.members("]", true) : YamlValue.keywords(reader.ruby_value)
        reader.finish
        out
      end

      # A mapping without its braces.
      def self.keywords(ruby) = ruby.start_with?("{ ") ? ruby[2, ruby.size - 4].to_s.strip : ruby

      def initialize(text, place)
        @text = text
        @place = place
        @at = 0
      end

      def refuse
        message = "#{@place}: gen does not read args: #{@text}"
        raise ArgumentError, message
      end

      def skip_blanks
        @at += 1 while @text[@at] == " "
        nil
      end

      def finish
        skip_blanks
        refuse if @at < @text.size
        nil
      end

      def ruby_value
        skip_blanks
        case @text[@at]
        when "[" then "[#{members("]", false)}]"
        when "{" then "{ #{members("}", false)} }"
        else YamlValue.literal(scalar)
        end
      end

      # What stands between brackets, from the opening one to past the one
      # that closes. With `call`, a mapping at the end loses its braces.
      def members(closing, call)
        out = Array.new(0) { "" }
        @at += 1
        while true
          skip_blanks
          refuse if @at >= @text.size
          break if @text[@at] == closing

          key = closing == "}" ? key_text : ""
          value = ruby_value
          out << "#{key}#{value}"
          skip_blanks
          @at += 1 if @text[@at] == ","
          refuse if @text[@at - 1] != "," && @text[@at] != closing
        end
        @at += 1
        out << YamlValue.keywords(out.pop.to_s) if call
        out.reject(&:empty?).join(", ")
      end

      def key_text
        name = scalar
        skip_blanks
        refuse if @text[@at] != ":"
        @at += 1
        name = YamlValue.unquoted(name)
        name.match?(/\A[a-z_]\w*\z/) ? "#{name}: " : "#{name.inspect}: "
      end

      # A scalar as written, up to what ends it.
      def scalar
        skip_blanks
        first = @at
        quote = @text[@at].to_s
        if quote == "\"" || quote == "'"
          @at += 1
          while @at < @text.size
            doubled = quote == "'" && @text[@at, 2] == "''"
            break if @text[@at] == quote && !doubled

            @at += doubled || (quote == "\"" && @text[@at] == "\\") ? 2 : 1
          end
          refuse if @at >= @text.size
          @at += 1
          return @text[first, @at - first].to_s
        end
        while @at < @text.size && !",[]{}".include?(@text[@at].to_s)
          break if @text[@at] == ":" && (@at + 1 >= @text.size || @text[@at + 1] == " ")

          @at += 1
        end
        found = @text[first, @at - first].to_s.strip
        refuse if found == ""
        found
      end

      def self.unquoted(text)
        return text unless text.start_with?("\"") || text.start_with?("'")

        LocaleYaml.scalar_text(text, RecurringFile::PATH, 0)
      end

      # A scalar as Ruby, of the type YAML gives it.
      def self.literal(text)
        return unquoted(text).inspect if text.start_with?("\"") || text.start_with?("'")
        return "nil" if text == "~" || text.match?(/\A(?:null|Null|NULL)\z/)
        return text.downcase if text.match?(/\A(?:true|True|TRUE|false|False|FALSE)\z/)
        return "true" if text.match?(/\A(?:yes|on)\z/i)
        return "false" if text.match?(/\A(?:no|off)\z/i)
        return text if text.match?(/\A-?(?:0|[1-9]\d*)(?:\.\d+)?\z/) || text.match?(/\A:[a-z_]\w*\z/)

        text.inspect
      end
    end
  end
end
