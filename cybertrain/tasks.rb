require "cybertrain/cast"

module Cybertrain
  # The application's tasks: lib/tasks/*.rake, written with Rake's DSL
  # (`namespace`, `desc`, `task :name, [:arg] => [:prerequisite] do |t, args|`),
  # run by the application's binary instead of the server:
  #
  #   ./blog prune 7              # task :prune, [:days]
  #   ./blog user:admin a@b.c     # namespace :user { task :admin, [:email] }
  #   ./blog user:admin[a@b.c]    # Rake's spelling of the same
  #   ./blog -T                   # the tasks that have a desc
  #
  # Spinel has no `instance_eval` and a top-level `task` method could clash
  # with a reader of the same name (spikes/NOTES.md rule 34), so the .rake
  # files are not compiled as they are: `spin run gen` (Gen::TaskScan)
  # rewrites each into gen/tasks/<name>.rb, line for line, where every
  # `task` line is a call of {Tasks.define} with the task's full name, its
  # description, its argument names and its prerequisites resolved, and
  # gen/app.rb requires them last (docs/design.md D141).
  module Tasks
    # One task. The accessors have distinctive names, as Main's commands'
    # had (spikes/NOTES.md rules 10/34): Callback#name and #block exist with
    # other types.
    class Task
      attr_reader :task_name, :task_description, :task_arg_names, :task_prerequisites, :task_block

      def initialize(task_name, task_description, task_arg_names, task_prerequisites, task_block)
        @task_name = task_name
        @task_description = task_description
        @task_arg_names = task_arg_names
        @task_prerequisites = task_prerequisites
        @task_block = task_block
      end

      # The task's full name, "user:admin" (Rake::Task#name).
      # @return [String]
      # @api public
      def name
        @task_name
      end

      # Its desc, "" without one (Rake::Task#comment).
      # @return [String]
      # @api public
      def comment
        @task_description
      end
    end

    # A task's arguments (Rake::TaskArguments): the command line's words
    # after the task's name, by the names the task declared, in order.
    class Arguments
      attr_reader :extras

      def initialize(names, values)
        @names = names
        @values = values
        @extras = Array.new(0) { "" }
        i = names.size
        while i < values.size
          @extras << values[i]
          i += 1
        end
      end

      # The value of the argument named key (`args[:email]`), nil when the
      # command line gave none.
      # @param key [Symbol, String]
      # @return [String, nil]
      # @api public
      def [](key)
        i = @names.index(key.to_s)
        return nil if i.nil? || i >= @values.size

        @values[i]
      end

      # `args[key]`, or default when the command line gave none.
      # @param key [Symbol, String]
      # @param default [String]
      # @return [String]
      # @api public
      def fetch(key, default)
        value = self[key]
        value.nil? ? default : value
      end

      # The values given for the declared names, in order.
      # @return [Array<String>]
      # @api public
      def to_a
        @values[0, [@names.size, @values.size].min]
      end
    end

    # The registry: a constant, which Spinel roots for the collector (a
    # class variable it does not: NOTES rule 64). Seeded with the element
    # type and emptied (rule 9).
    TASKS = Array.new(0) { Task.new("", "", Array.new(0) { "" }, Array.new(0) { "" }, nil) }

    # The first command-line words the binary answers itself; a top-level
    # task may not take one (gen refuses it first, with the .rake line).
    # dev-address is `cybertrain server`'s.
    BUILTIN_WORDS = ["server", "worker", "feeds", "migrate", "db", "jobs", "console", "dbconsole", "help",
                     "--help", "-h", "-T", "dev-address"].freeze

    # Registers a task. Called by gen/tasks/*.rb, never written by hand: gen
    # passes the full name ("user:admin"), the desc ("" without one), the
    # argument names and the prerequisites' full names (`:environment`
    # left out: a task always runs with the application loaded and the
    # database connected).
    # @param name [String]
    # @param description [String]
    # @param arg_names [Array<String>]
    # @param prerequisites [Array<String>]
    # @yieldparam task [Task]
    # @yieldparam args [Arguments]
    # @return [nil]
    # @raise [ArgumentError] for a built-in, numeric, empty or taken name
    # @api private
    def self.define(name, description, arg_names, prerequisites, &block)
      problem = name_problem(name)
      raise ArgumentError, "task #{name.inspect}: #{problem}" unless problem.empty?

      TASKS << Task.new(name, description, arg_names, prerequisites, block)
      nil
    end

    # "" when name can be a task's, else why not.
    def self.name_problem(name)
      return "the name is empty" if name.empty?
      return "#{name} is a built-in command" if BUILTIN_WORDS.include?(name)
      return "a number is the server's port argument" if Cast.digits?(name)
      return "already defined" if index_of(name) >= 0

      ""
    end

    # The index of the task named word in TASKS, -1 when none (an Integer
    # rather than a nullable Task: NOTES rules 11/56).
    # @api private
    def self.index_of(word)
      i = 0
      while i < TASKS.size
        return i if TASKS[i].task_name == word
        i += 1
      end
      -1
    end

    # The task a command line's first word names, -1 when none: "user:admin"
    # or Rake's "user:admin[a@b.c]".
    # @api private
    def self.command_index(word)
      index_of(bracket_name(word))
    end

    # "user:admin" for "user:admin[a,b]", the word itself otherwise.
    def self.bracket_name(word)
      open = word.index("[")
      return word if open.nil? || !word.end_with?("]")

      word[0, open].to_s
    end

    # The arguments of a command line: Rake's "name[a,b]" gives a and b, then
    # the words after the first.
    def self.command_args(argv)
      values = Array.new(0) { "" }
      word = argv[0]
      open = word.index("[")
      if !open.nil? && word.end_with?("]")
        inner = word[open + 1, word.size - open - 2].to_s
        inner.split(",", -1).each { |v| values << v.strip } unless inner.empty?
      end
      i = 1
      while i < argv.size
        values << argv[i]
        i += 1
      end
      values
    end

    # Runs the task named name (its prerequisites first, each once, as
    # Rake's invoke does) with values as its arguments, in this process:
    # the database must be connected already. What a test calls; the binary
    # goes through Main.run, which connects it. An exception from a task is
    # printed as `NAME failed: MESSAGE` and answers 1; `exit(n)` answers n
    # and `abort(message)` prints the message and answers 1, without ending
    # the process (the binary then exits with that status).
    # @example a test
    #   assert_equal 0, Cybertrain::Tasks.invoke("user:admin", ["ann@example.com"])
    # @param name [String] the task's full name
    # @param values [Array<String>] its arguments
    # @return [Integer] 0, or 1 when the task (or a prerequisite) raised or
    #   none has the name
    # @api public
    def self.invoke(name, values = Array.new(0) { "" })
      done = Array.new(0) { "" }
      invoke_once(name, values, done)
    end

    # invoke, skipping the tasks in done (and adding each one it runs).
    def self.invoke_once(name, values, done)
      index = index_of(name)
      if index < 0
        puts "Don't know how to build task '#{name}'"
        return 1
      end
      return 0 if done.include?(name)

      done << name
      task = TASKS[index]
      task.task_prerequisites.each do |pre|
        # A prerequisite runs without arguments (Rake passes it the same
        # ones only when the names match; nothing here relies on that).
        status = invoke_once(pre, Array.new(0) { "" }, done)
        return status unless status.zero?
      end
      run_task(task, Arguments.new(task.task_arg_names, values))
    end

    # The begin/rescue sits in this plain method, which calls the stored
    # block rather than yielding (NOTES rules 32/45). `exit(n)` and `abort`
    # raise SystemExit under Spinel as under CRuby: its status is the
    # task's, so the caller's ensure (Main.run_task's disconnect) runs and a
    # test's Tasks.invoke answers it instead of ending the test program.
    def self.run_task(task, args)
      begin
        task.task_block.call(task, args)
        0
      rescue SystemExit => e
        STDOUT.flush
        e.status
      rescue StandardError => e
        puts "#{task.task_name} failed: #{e.message}"
        STDOUT.flush
        1
      end
    end

    # The tasks that have a desc, sorted by name, as `rake -T` lists them:
    # "  ./blog user:admin[email]   make EMAIL an administrator\n" lines.
    # @param name [String] the binary's name
    # @return [String]
    # @api private
    def self.usage_lines(name)
      words = Array.new(0) { "" }
      descriptions = Array.new(0) { "" }
      sorted_indexes.each do |i|
        task = TASKS[i]
        next if task.task_description.empty?

        word = task.task_name
        word = "#{word}[#{task.task_arg_names.join(",")}]" unless task.task_arg_names.empty?
        words << word
        descriptions << task.task_description
      end
      width = 17
      words.each { |w| width = w.size if w.size > width }
      text = +""
      words.each_with_index do |w, k|
        text << "  ./#{name} #{w.ljust(width)} #{descriptions[k]}\n"
      end
      text
    end

    # The indexes of TASKS in name order.
    def self.sorted_indexes
      names = Array.new(0) { "" }
      TASKS.each { |t| names << t.task_name }
      sorted = names.sort
      indexes = Array.new(0) { 0 }
      sorted.each { |n| indexes << index_of(n) }
      indexes
    end
  end
end
