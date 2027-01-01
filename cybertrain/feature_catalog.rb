# Cybertrain::FeatureCatalog -- what each optional subsystem's require line
# brings, as data (docs/design.md D85): its view helpers, its roles and commands, and what the
# line loads besides. One table for the two places that tell an
# application which line it is missing: `spin run gen`, which refuses a
# view calling a helper of a subsystem bin/NAME.rb does not require
# (Gen::ViewRequires), and the binary, whose `worker`, `jobs` and `feeds`
# say which line they need (Main.missing_subsystem).
#
# A leaf: no require, nothing but Strings and Arrays of them, so it loads
# under CRuby (the generators) and compiles under Spinel (the core and
# gen), and names no subsystem class (script/check-core-closure).
module Cybertrain
  module FeatureCatalog
    # One row per subsystem line: name, require line, view helpers, roles,
    # commands, other subsystems the line loads (lists space-separated), and
    # the package that holds it (PACKAGES), "" for the framework's own.
    # turbo_frame_tag and dom_id are the core's, not streams'.
    ROWS = [
      ["jobs", "cybertrain/jobs", "", "worker", "jobs", "", ""],
      ["streams", "cybertrain/streams", "turbo_stream_from turbo_stream signed_stream_name stream_source_path " \
       "turbo_stream_action_tag turbo_stream_refresh_tag turbo_refreshes_with turbo_refresh_method_tag " \
       "turbo_refresh_scroll_tag turbo_exempts_page_from_cache turbo_exempts_page_from_cache_tag " \
       "turbo_exempts_page_from_preview turbo_exempts_page_from_preview_tag turbo_page_requires_reload " \
       "turbo_page_requires_reload_tag", "", "", "",
       "cybertrain-hotwire"],
      ["feeds", "cybertrain/feeds", "", "feeds", "", "", ""],
      ["mailer", "cybertrain/mailer", "", "", "", "", ""],
      ["mailer/later", "cybertrain/mailer/later", "", "", "", "mailer jobs", ""],
      ["cache", "cybertrain/cache", "", "", "", "", ""],
      ["rate_limit", "cybertrain/rate_limit", "", "", "", "cache", ""],
      # gen/app.rb requires it for an application with `agent:` routes.
      ["agent", "cybertrain/agent", "", "", "", "rate_limit cache", "cybertrain-agent"],
      # Receiving mail. gen/app.rb requires it for an application with
      # app/mailboxes.
      ["mailbox", "cybertrain/mailbox", "", "", "", "jobs mailer mailer/later", "cybertrain-mailbox"],
      # The error reporter's telemetry sender (loads spinel-telemetry,
      # HttpClient and TLS).
      ["telemetry", "cybertrain/telemetry", "", "", "", "", ""]
    ].freeze

    # The spin packages that hold a subsystem or a generator: [package name,
    # git URL, ref].
    PACKAGES = [
      ["cybertrain-hotwire", "https://github.com/saeki-mototsune/cybertrain-hotwire", "v0.2.0"],
      ["cybertrain-agent", "https://github.com/saeki-mototsune/cybertrain-agent", "v0.1.5"],
      ["cybertrain-mailbox", "https://github.com/saeki-mototsune/cybertrain-mailbox", "v0.1.0"],
      # Its generator alone: no program and no gen needs it.
      ["cybertrain-authentication", "https://github.com/saeki-mototsune/cybertrain-authentication", "v0.1.4"]
    ].freeze

    # The line in bin/gen.rb of a package's subsystem that adds to what
    # `spin run gen` writes (Gen::Extension): [subsystem, require line].
    GEN_LINES = [
      ["agent", "cybertrain/generator/agent"],
      ["mailbox", "cybertrain/generator/mailbox"]
    ].freeze

    # The generators `cybertrain generate NAME` runs from a package of
    # PACKAGES: [NAME, package].
    GENERATORS = [
      ["action_mailbox", "cybertrain-mailbox"],
      ["agent_tokens", "cybertrain-agent"],
      ["authentication", "cybertrain-authentication"],
      ["hotwire", "cybertrain-hotwire"],
      ["mailbox", "cybertrain-mailbox"]
    ].freeze

    # Other framework files whose require loads a subsystem: [require
    # line, subsystem].
    ALSO_LOADED_BY = [
      ["cybertrain/websocket", "feeds"],
      # gen/app.rb's, for an application with mailer classes.
      ["cybertrain/mailer/base", "mailer"]
    ].freeze

    # The line that loads every subsystem of the framework (a package's needs
    # its own line beside it).
    EVERYTHING = "cybertrain"
    # The same with the MySQL adapter (docs/design.md D96).
    EVERYTHING_MYSQL = "cybertrain/mysql"

    # Every subsystem's name, in the table's order.
    # @return [Array<String>]
    def self.subsystem_names
      out = Array.new(0) { "" }
      ROWS.each { |row| out << row[0] }
      out
    end

    # The require line of the subsystem `name` ("cybertrain/jobs"); "" for
    # an unknown name.
    # @param name [String]
    # @return [String]
    def self.require_line(name)
      i = 0
      while i < ROWS.size
        return ROWS[i][1] if ROWS[i][0] == name

        i += 1
      end
      ""
    end

    # The subsystem whose require line is `line`; "" for another line.
    # @param line [String]
    # @return [String]
    def self.subsystem_of(line)
      i = 0
      while i < ROWS.size
        return ROWS[i][0] if ROWS[i][1] == line

        i += 1
      end
      ""
    end

    # The package that holds the subsystem `name`; "" for the framework's
    # own and for an unknown name.
    # @param name [String]
    # @return [String]
    def self.package_of(name)
      i = 0
      while i < ROWS.size
        return ROWS[i][6] if ROWS[i][0] == name

        i += 1
      end
      ""
    end

    # The command that adds `package` to an application; "" for one that is
    # not in PACKAGES.
    # @param package [String]
    # @return [String]
    def self.add_command(package)
      i = 0
      while i < PACKAGES.size
        row = PACKAGES[i]
        return "cybertrain spin add #{row[0]} --git #{row[1]} --ref #{row[2]}" if row[0] == package

        i += 1
      end
      ""
    end

    # What bin/gen.rb requires for the subsystem `subsystem`
    # ("cybertrain/generator/agent"); "" for one gen needs no line for.
    # @param subsystem [String]
    # @return [String]
    def self.gen_line(subsystem)
      i = 0
      while i < GEN_LINES.size
        return GEN_LINES[i][1] if GEN_LINES[i][0] == subsystem

        i += 1
      end
      ""
    end

    # The package that holds the generator `name`; "" for another generator.
    # @param name [String]
    # @return [String]
    def self.generator_package(name)
      i = 0
      while i < GENERATORS.size
        return GENERATORS[i][1] if GENERATORS[i][0] == name

        i += 1
      end
      ""
    end

    # What `cybertrain generate NAME` says when NAME is a generator of a
    # package the application does not have: `generate agent_tokens needs
    # the package cybertrain-agent (cybertrain spin add ...)`; "" for a NAME
    # that is in no package of PACKAGES.
    # @param name [String]
    # @return [String]
    def self.missing_generator_message(name)
      package = generator_package(name)
      return "" if package.empty?

      "generate #{name} needs the package #{package} (#{add_command(package)})"
    end

    # The subsystem whose view helper `helper` is; "" for a core helper or
    # an application's.
    # @param helper [String]
    # @return [String]
    def self.helper_subsystem(helper)
      i = 0
      while i < ROWS.size
        return ROWS[i][0] if ROWS[i][2].split(" ").include?(helper)

        i += 1
      end
      ""
    end

    # Every subsystem's view helpers.
    # @return [Array<String>]
    def self.view_helpers
      out = Array.new(0) { "" }
      ROWS.each { |row| row[2].split(" ").each { |h| out << h } }
      out
    end

    # The subsystems `require "LINE"` loads: all of the framework's own for
    # "cybertrain" and "cybertrain/mysql", the line's own and those it loads
    # besides, none for another line.
    # @param line [String] the require's argument
    # @return [Array<String>]
    def self.loaded_by(line)
      out = Array.new(0) { "" }
      if line == EVERYTHING || line == EVERYTHING_MYSQL
        ROWS.each { |row| out << row[0] if row[6].empty? }
        return out
      end
      ROWS.each do |row|
        next unless row[1] == line

        out << row[0]
        row[5].split(" ").each { |also| out << also }
      end
      ALSO_LOADED_BY.each { |pair| out << pair[1] if pair[0] == line }
      out
    end

    # What `./NAME WORD` prints when WORD is a role or command of a
    # subsystem this binary did not load: `the worker role needs require
    # "cybertrain/jobs" in bin/NAME.rb`. "" when WORD is no subsystem's.
    # @param word [String]
    # @param name [String] the binary's name
    # @return [String]
    def self.missing_command_message(word, name)
      i = 0
      while i < ROWS.size
        row = ROWS[i]
        kind = ""
        kind = "role" if row[3].split(" ").include?(word)
        kind = "command" if row[4].split(" ").include?(word)
        return "the #{word} #{kind} needs require \"#{row[1]}\" in bin/#{name}.rb" unless kind.empty?

        i += 1
      end
      ""
    end

    # What gen prints for a view calling a helper of a subsystem bin/NAME.rb
    # does not require.
    # @param path [String] the view, relative to the application
    # @param line [Integer]
    # @param helper [String]
    # @param name [String] the binary's name
    # @return [String]
    def self.missing_helper_message(path, line, helper, name)
      "#{path}:#{line}: #{helper} needs #{requirement(helper_subsystem(helper), name)}"
    end

    # The line the subsystem `subsystem` needs in bin/NAME.rb and, for a
    # package's, the command that adds the package.
    # @param subsystem [String]
    # @param name [String] the binary's name
    # @return [String]
    def self.requirement(subsystem, name)
      from_package("require \"#{require_line(subsystem)}\" in bin/#{name}.rb", subsystem)
    end

    # The line the subsystem `subsystem` needs in bin/gen.rb, with the
    # command that adds its package; "" for one gen needs no line for.
    # @param subsystem [String]
    # @return [String]
    def self.gen_requirement(subsystem)
      line = gen_line(subsystem)
      return "" if line.empty?

      from_package("require \"#{line}\" in bin/gen.rb", subsystem)
    end

    # What bin/gen.rb says of the line it has and whose package is not
    # there: `require "..." needs the package cybertrain-agent (cybertrain
    # spin add ...)`; "" for a subsystem gen needs no line for.
    # @param subsystem [String]
    # @return [String]
    def self.gen_line_requirement(subsystem)
      line = gen_line(subsystem)
      return "" if line.empty?

      package = package_of(subsystem)
      "require \"#{line}\" needs the package #{package} (#{add_command(package)})"
    end

    # `need` and, for a package's subsystem, the package and the command
    # that adds it.
    # @param need [String]
    # @param subsystem [String]
    # @return [String]
    def self.from_package(need, subsystem)
      package = package_of(subsystem)
      return need if package.empty?

      "#{need}, from the package #{package} (#{add_command(package)})"
    end
  end
end
