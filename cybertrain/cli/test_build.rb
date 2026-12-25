# The options of `cybertrain test --compiled` that choose how spinel
# compiles the test program (docs/design.md D83): `-O LEVEL`, `--jobs=N` and
# `--split-parts=N`, by spinel's own names. {TestCommand} takes them out of
# the arguments here, before the program's parser (Test::Args) sees them,
# and refuses a mistake itself: spinel reads a number it does not
# understand as 0 and leaves a level to the C compiler, so a typing mistake
# would compile for minutes and do something else, or fail at the end.
module Cybertrain
  module CLI
    class TestBuild
      LEVEL = "-O".freeze
      JOBS = "--jobs".freeze
      SPLIT_PARTS = "--split-parts".freeze
      # What `-O` may be followed by: the C compilers' levels. A number
      # above 3 means 3 to them, so it is refused as a mistake.
      LEVELS = ["0", "1", "2", "3", "s", "g", "z", "fast"].freeze
      LEVEL_RULE = "the level is 0, 1, 2, 3, s, g, z or fast".freeze
      # The level spinel compiles at when none is given.
      DEFAULT_LEVEL = "2".freeze
      # Spinel's limits: more jobs or parts than this count as this.
      MAX_JOBS = 64
      MAX_PARTS = 256

      # The arguments left for the test program.
      attr_reader :build_argv

      def initialize
        @build_argv = Array.new(0) { "" }
        @level = ""
        @jobs = 0
        @parts = 0
        # The first option given and the first mistake, "" for none.
        @given = ""
        @mistake = ""
      end

      # Reads argv (without --compiled). A word is an option only before
      # `--` and not as -n's value; the last of a repeated one counts.
      # @param argv [Array<String>]
      # @return [Cybertrain::CLI::TestBuild]
      def self.parse(argv)
        build = TestBuild.new
        i = 0
        while i < argv.size
          arg = argv[i]
          following = i + 1 < argv.size ? argv[i + 1] : ""
          if arg == "--"
            build.pass_on(argv[i, argv.size - i])
            return build
          elsif arg == "-n"
            build.pass_on(argv[i, 2])
            i += 2
          elsif arg == LEVEL
            build.take_level(following)
            i += 2
          else
            build.pass_on([arg]) unless build.take_word(arg)
            i += 1
          end
        end
        build
      end

      # Adds words for the test program.
      def pass_on(words)
        words.each { |word| @build_argv << word }
        nil
      end

      # Takes arg when it is one of the options in one word.
      # @return [Boolean]
      def take_word(arg)
        if arg.start_with?(LEVEL)
          take_level(arg[LEVEL.size, arg.size - LEVEL.size].to_s)
        elsif arg == JOBS || arg.start_with?("#{JOBS}=")
          @jobs = take_number(JOBS, arg)
        elsif arg == SPLIT_PARTS || arg.start_with?("#{SPLIT_PARTS}=")
          @parts = take_number(SPLIT_PARTS, arg)
        else
          return false
        end
        true
      end

      def take_level(text)
        note_given(LEVEL)
        @level = text
        return nil if LEVELS.include?(text)

        mistaken(text.empty? ? "#{LEVEL} needs a level: #{LEVEL_RULE}" : "#{LEVEL} #{text}: #{LEVEL_RULE}")
      end

      # The number of `name=N`, 0 for a mistake.
      def take_number(name, arg)
        note_given(name)
        if arg == name
          mistaken("#{name} needs its number in the same word: #{name}=N")
          return 0
        end
        text = arg[name.size + 1, arg.size - name.size - 1].to_s
        return text.to_i if TestBuild.count?(text)

        mistaken("#{arg}: N is a whole number from 1")
        0
      end

      # Whether text is a whole number from 1 that spinel's C int holds.
      def self.count?(text)
        return false if text.empty? || text.size > 9 || text.start_with?("0")

        text.each_char.all? { |ch| ch >= "0" && ch <= "9" }
      end

      # Why the command is refused, "" when it is not. Without --compiled
      # nothing is compiled and the options would silently do nothing.
      # @param compiled [Boolean] whether --compiled was given
      # @return [String]
      def build_problem(compiled)
        return @mistake if compiled || @given.empty?

        "#{@given} is about compiling the tests: add --compiled " \
          "(without it they run under CRuby and nothing is compiled)"
      end

      # The options as spinel takes them, each after a space; "" for none.
      # Every value was checked, so none needs quoting.
      # @return [String]
      def build_words
        out = +""
        out << " #{LEVEL} #{@level}" unless @level.empty?
        out << " #{JOBS}=#{@jobs}" if @jobs > 0
        out << " #{SPLIT_PARTS}=#{@parts}" if @parts > 0
        out
      end

      # The part of the build record that says which binary the options
      # make: a line, or "" when they make the one spinel makes without
      # any. Two runs whose binaries are the same have the same line, so
      # another number of jobs over the same parts compiles nothing.
      # @return [String]
      def record_line
        words = Array.new(0) { "" }
        words << "#{LEVEL} #{@level}" unless @level.empty? || @level == DEFAULT_LEVEL
        words << split_text unless split_text.empty?
        words.empty? ? "" : "options: #{words.join(", ")}\n"
      end

      # How the C is cut, "" when that is left to spinel. The parts are
      # compiled and optimised apart, so their number is in the binary. One
      # job never splits; more cut at least as many parts as there are jobs;
      # and without --jobs spinel cuts only a large program, by the
      # machine's cores and --split-parts.
      def split_text
        return (@parts > 0 ? "#{SPLIT_PARTS}=#{@parts}" : "") if @jobs.zero?
        return "one unit" if @jobs == 1

        "#{[[[@jobs, MAX_JOBS].min, @parts].max, MAX_PARTS].min} units"
      end

      private

      # Keeps the first option given, for {build_problem}.
      def note_given(name)
        @given = name if @given.empty?
        nil
      end

      def mistaken(text)
        @mistake = text if @mistake.empty?
        nil
      end
    end
  end
end
