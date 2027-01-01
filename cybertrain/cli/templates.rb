# Cybertrain::CLI::Templates -- the file contents `cybertrain new` and
# `cybertrain generate scaffold` write, embedded in the binary, plus the one
# helper that puts them on disk.
#
# The scaffold templates take a Cybertrain::CLI::Resource (cli/scaffold.rb).
# Generated views stay inside the template language (docs/design.md D9,
# docs/guide/template-language.md): literals, @ivars, locals, helper calls, `if` and `each do`.
require "cybertrain/ident"
require "cybertrain/shell"
require "cybertrain/version"
require "cybertrain/cli/build"
require "cybertrain/feature_catalog"
require "cybertrain/generator/dialect"

module Cybertrain
  module CLI
    module Templates
      # Writes root/path unless it already exists, creating directories on
      # the way. Returns "create", "identical" (same content already there)
      # or "exist" (different content: left alone, never overwritten), and
      # prints that status with the path.
      def self.write(root, path, content)
        full = File.join(root, path)
        status = "create"
        if File.exist?(full)
          status = File.read(full) == content ? "identical" : "exist"
        else
          mkdir_p(File.dirname(full))
          File.write(full, content)
        end
        puts "#{status} #{path}"
        status
      end

      def self.mkdir_p(dir)
        return if dir == "" || File.directory?(dir)

        path = dir.start_with?("/") ? +"/" : +""
        dir.split("/").each do |part|
          next if part == ""

          path << part
          begin
            Dir.mkdir(path) unless File.directory?(path)
          rescue Errno::EEXIST
            # Another process made it between the check and the mkdir.
            raise unless File.directory?(path)
          end
          path << "/"
        end
        nil
      end

      # ---- the subsystem lines of bin/<app>.rb ----------------------------
      #
      # `cybertrain new` writes `require "cybertrain/core"`: the framework
      # without its optional subsystems (docs/design.md D85), and below it
      # a commented line for each of them (subsystem_lines). A generator
      # whose files need one uncomments its line, or adds it when the file
      # has none: `generate job` cybertrain/jobs,
      # `generate authentication` cybertrain/jobs, cybertrain/mailer,
      # cybertrain/mailer/later and cybertrain/rate_limit.

      # The line that loads every subsystem of the framework.
      EVERYTHING_REQUIRE = "require \"cybertrain\""

      # The lines that load every one of them: SQLite's, and MySQL's entry
      # (what `new --database=mysql` writes).
      EVERYTHING_REQUIRES = [EVERYTHING_REQUIRE, "require \"cybertrain/mysql\""].freeze

      # Adds `require "FEATURE"` to bin/<app>.rb and to bin/db.rb (which
      # loads config/app.rb, so it requires the same subsystems: a
      # Scheduler.cron there would not compile in a core-only db binary):
      # uncomments the file's `# require "FEATURE"` line, or without one
      # writes the line after the last `require "cybertrain..."`, unless the
      # file has that line already, or has `require "cybertrain"` and that
      # loads it (FeatureCatalog.loaded_by: not a package's). Prints each
      # file's status as the other edits do. A tree with no spin.toml name,
      # or without the file, is left alone.
      # @return [nil]
      def self.add_require(root, feature)
        add_requires(root, [feature])
      end

      # add_require for several features at once, in their order, with one
      # status line per file: `insert` naming the lines added, or
      # `identical` when the file has them all (or `require "cybertrain"`).
      # @return [nil]
      def self.add_requires(root, features)
        app = Build.app_name(root)
        return nil if app.empty?

        ["bin/#{app}.rb", "bin/db.rb"].each do |rel|
          path = File.join(root, rel)
          next unless File.exist?(path)

          lines = File.read(path).split("\n", -1)
          # What each line requires, read as Gen::Dialect reads the entry
          # (either quote, with or without parentheses), so a line gen takes
          # for the entry is taken for it here too.
          specs = Array.new(0) { "" }
          lines.each { |line| specs << Gen::Dialect.required_spec(line.strip) }
          everything = ""
          EVERYTHING_REQUIRES.each do |line|
            everything = line if everything.empty? && specs.include?(Gen::Dialect.required_spec(line))
          end
          needed = features
          needed = beside_everything(features, Gen::Dialect.required_spec(everything)) unless everything.empty?
          if needed.empty?
            puts "identical #{rel} (#{everything} loads #{features.join(", ")})"
            next
          end

          added = Array.new(0) { "" }
          wanted = Array.new(0) { "" }
          i = 0
          while i < needed.size
            line = "require \"#{needed[i]}\""
            wanted << line
            unless specs.include?(needed[i])
              at = commented_require(lines, needed[i])
              if at < 0
                lines = insert_require(lines, line).split("\n", -1)
              else
                lines[at] = lines[at][2, lines[at].size - 2].to_s
              end
              specs << needed[i]
              added << line
            end
            i += 1
          end
          if added.empty?
            puts "identical #{rel} (#{wanted.join(", ")})"
          else
            File.write(path, lines.join("\n"))
            puts "insert #{rel} (#{added.join(", ")})"
          end
        end
        nil
      end

      # The lines of `features` that the entry `everything` ("cybertrain" or
      # "cybertrain/mysql") does not load: those of a package's subsystems.
      # @return [Array<String>]
      def self.beside_everything(features, everything)
        loaded = FeatureCatalog.loaded_by(everything)
        out = Array.new(0) { "" }
        features.each do |feature|
          subsystem = FeatureCatalog.subsystem_of(feature)
          out << feature unless subsystem.empty? || loaded.include?(subsystem)
        end
        out
      end

      # The index of the line of `lines` that is `# require "FEATURE"` and
      # nothing else but a comment after it (`cybertrain new` writes them),
      # so that a sentence starting with those words is not made code; -1
      # for none.
      # @return [Integer]
      def self.commented_require(lines, feature)
        wanted = "# require \"#{feature}\""
        i = 0
        while i < lines.size
          line = lines[i]
          if line.start_with?(wanted)
            rest = line[wanted.size, line.size - wanted.size].to_s.strip
            return i if rest.empty? || rest.start_with?("#")
          end
          i += 1
        end
        -1
      end

      # The file's `lines` (split on newlines) with `line` after the last
      # one that requires a "cybertrain..." file (in either quote:
      # Gen::Dialect.required_spec), or first when none does.
      # @return [String]
      def self.insert_require(lines, line)
        last = -1
        i = 0
        while i < lines.size
          last = i if Gen::Dialect.required_spec(lines[i]).start_with?("cybertrain")
          i += 1
        end
        out = Array.new(0) { "" }
        out << line if last < 0
        i = 0
        while i < lines.size
          out << lines[i]
          out << line if i == last
          i += 1
        end
        out.join("\n")
      end

      # Adds `require "SPEC"`, the line of a package's extension of gen
      # (Gen::Extension), to bin/gen.rb unless it is there, and prints the
      # file's status as the other edits do; without the file, the line to add.
      # @return [nil]
      def self.add_gen_extension(root, spec)
        rel = "bin/gen.rb"
        path = File.join(root, rel)
        line = "require \"#{spec}\""
        unless File.exist?(path)
          puts missing_gen_program(spec)
          return nil
        end

        text = File.read(path)
        changed = with_gen_extension(text, spec)
        if changed == text
          puts "identical #{rel} (#{line})"
        else
          File.write(path, changed)
          puts "insert #{rel} (#{line})"
        end
        nil
      end

      # What to say of an application without bin/gen.rb, whose own program for
      # gen needs `require "SPEC"`.
      # @return [String]
      def self.missing_gen_program(spec)
        "bin/gen.rb not found: add require \"#{spec}\" after require \"cybertrain/generator\""
      end

      # `text` (bin/gen.rb) with `require "SPEC"` after `require
      # "cybertrain/generator"` and the unindented requires that follow it
      # (blank lines and comments between them aside), never inside a `begin
      # ... rescue LoadError` further down; without the generator's line,
      # first but for a shebang and the magic comments, which count only at
      # the top; `text` itself when a line requires SPEC already. Lines are
      # read as Gen::Dialect reads them: either quote, with or without
      # parentheses, not in a comment nor in a heredoc.
      # @return [String]
      def self.with_gen_extension(text, spec)
        return text if Gen::Dialect.framework_requires(text).include?(spec)

        lines = text.split("\n", -1)
        generator = generator_line(text, lines)
        last = generator == 0 ? magic_lines(text) : requires_end(lines, generator)
        line = "require \"#{spec}\""
        out = Array.new(0) { "" }
        out << line if last == 0
        lines.each_with_index do |raw, i|
          out << raw
          out << line if i + 1 == last
        end
        out.join("\n")
      end

      # The number of the line of `text` that requires the generator; 0 for none.
      # @return [Integer]
      def self.generator_line(text, lines)
        Gen::Dialect.framework_lines(text).each do |number|
          return number if Gen::Dialect.required_spec(lines[number - 1].strip) == "cybertrain/generator"
        end
        0
      end

      # The number of the last of the unindented requires that follow line
      # `number`, or `number` itself.
      # @return [Integer]
      def self.requires_end(lines, number)
        last = number
        i = number
        while i < lines.size
          raw = lines[i]
          i += 1
          next if raw.strip.empty? || raw.strip.start_with?("#")
          return last if Gen::Dialect.required_spec(raw) == ""

          last = i
        end
        last
      end

      # How many lines at the top of `text` have to stay there: up to the last
      # magic comment above the first line of code, the shebang included.
      # @return [Integer]
      def self.magic_lines(text)
        kept = 0
        text.split("\n", -1).each_with_index do |raw, i|
          line = raw.strip
          kept = 1 if i == 0 && line.start_with?("#!")
          return kept unless line.empty? || line.start_with?("#")

          kept = i + 1 if magic_comment?(line)
        end
        kept
      end

      # Whether `line`, a comment, is one Ruby reads: `# frozen_string_literal:
      # true`, `# encoding: utf-8`, `# -*- coding: utf-8 -*-`.
      # @return [Boolean]
      def self.magic_comment?(line)
        name = line.delete_prefix("#").strip.delete_prefix("-*-").strip.downcase.tr("-", "_")
        ["frozen_string_literal:", "encoding:", "coding:", "warn_indent:",
         "shareable_constant_value:"].each { |known| return true if name.start_with?(known) }
        false
      end

      # A lowercase Ruby-ish name: "post", "blog_post", "released_on". The
      # snake_case subset of Ident.column? (what the generator accepts),
      # letter-first since it names packages, binaries and files too; one
      # definition of the characters, so the two cannot drift apart.
      def self.identifier?(word)
        Ident.snake_case?(word, false)
      end

      # "blog_posts" -> "Blog posts"
      def self.humanize(word)
        word.tr("_", " ").capitalize
      end

      # ---- cybertrain new ----------------------------------------------

      # framework_dep is the TOML value: `{ git = "...", ref = "..." }`,
      # `{ path = "..." }` or an index version, `"0.4.1"`.
      def self.spin_toml(package, framework_dep)
        <<~TOML
          [package]
          name = "#{package}"
          version = "0.1.0"
          # jemalloc is another malloc for a server: between no gain and 1.4 times
          # the requests per second on examples/blog, depending on the run
          # (docs/benchmark.md). Building then needs its development package
          # (libjemalloc-dev on Debian/Ubuntu, `brew install jemalloc` on macOS).
          # allocator = "jemalloc"

          [dependencies]
          cybertrain = #{framework_dep}
        TOML
      end

      def self.gitignore
        <<~TEXT
          /build/
          /dist/
          /storage/*.sqlite3*
          /storage/uploads/
          /tmp/*
          !/tmp/.keep
          /log/
          /public/assets/
        TEXT
      end

      # The secrets the application reads from its environment, commented:
      # a template to copy from, committed, so it never holds a value.
      # database "mysql" adds DATABASE_URL after SQLite's lines, commented
      # like them: the development database (NAME_development on a local
      # server, without TLS, which a stock local MySQL presents with a
      # self-signed certificate) and the one `cybertrain test` empties
      # (its name must end in _test).
      def self.env_example(package = "", database = "sqlite")
        return sqlite_env_example unless database == "mysql"

        sqlite_env_example + <<~TEXT

          # The MySQL database (config/app.rb): mysql://USER:PASSWORD@HOST:3306/NAME.
          # The connection uses TLS and checks the server's certificate;
          # ?ssl_mode=disabled turns TLS off, for a server on localhost or a
          # private address only (a local MySQL's certificate is self-signed).
          # Production's holds a password: set it in the environment or your
          # deploy's secrets, never here. `cybertrain db create` creates NAME.
          # DATABASE_URL=mysql://root@127.0.0.1:3306/#{package}_development?ssl_mode=disabled
          # `cybertrain test` empties and migrates the database DATABASE_URL
          # names, and refuses one whose name does not end in _test:
          # DATABASE_URL=mysql://root@127.0.0.1:3306/#{package}_test?ssl_mode=disabled
        TEXT
      end

      def self.sqlite_env_example
        <<~TEXT
          # The secrets this application reads from its environment. This file
          # is committed: copy a line into the environment (or your deploy's
          # secrets) with a value, never write the value here.

          # Encrypts the session cookie; changing it signs everyone out. Required
          # in production; development and test keep one in tmp/secret_key.
          # Make one with `cybertrain secret`.
          # CYBERTRAIN_SECRET_KEY_BASE=

          # Encrypts the columns a model declares with `encrypts`; boot fails
          # without it once one does. Keep it safe: encrypted data cannot be
          # read without it. To rotate, move the old key to
          # CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS (comma-separated) and re-save.
          # CYBERTRAIN_ENCRYPTION_KEY=  # cybertrain secret --hex

          # Settings, not secrets. /up answers 503 "feed stale" once a
          # WebSocket feed has stopped reporting; 0 turns that check off.
          # CYBERTRAIN_HEALTH_FEEDS=0
          # Seconds of silence after which a feed counts as stale (180).
          # CYBERTRAIN_HEALTH_FEED_STALE=180

          # The application's time zone (an IANA name; UTC when unset): the
          # boundaries of today and this week, Date.current, l and time_tag.
          # CYBERTRAIN_TIME_ZONE=Asia/Tokyo
          # The IANA zone cron expressions are read in; the time zone above
          # when unset.
          # CYBERTRAIN_SCHEDULER_TZ=Asia/Tokyo

          # Redirect http to https and mark cookies Secure (production behind
          # a TLS-terminating proxy).
          # CYBERTRAIN_FORCE_SSL=1
          # The host names the application answers to, comma-separated.
          # CYBERTRAIN_HOSTS=app.example.com

          # Logs and error reports: settings, except the DSN, which holds a
          # key and is kept out of the repository like a secret.
          # The least important log line written: debug, info, warn, error,
          # fatal or none (info; none also turns the request log off).
          # CYBERTRAIN_LOG_LEVEL=info
          # How each line is written: text (the default) or json, one JSON
          # object per line, for a log collector.
          # CYBERTRAIN_LOG_FORMAT=json
          # Where error reports are sent, a collector's DSN; empty sends
          # nothing. It holds a key: set it in the environment (or your
          # deploy's secrets), never in a file you commit. It needs
          # require "cybertrain/telemetry" in bin/<app>.rb.
          # CYBERTRAIN_TELEMETRY_DSN=https://<public key>@<host>/<project id>
          # The share of error reports sent, 0.0 to 1.0 (1.0, all of them).
          # CYBERTRAIN_ERROR_SAMPLE_RATE=1.0
          # The release sent with each error report: a version or a commit.
          # CYBERTRAIN_RELEASE=
          # With the DSN: also send every log line, each request's summary and
          # each SQL statement as log records (off), a share of the requests as
          # transactions with their SQL (0.0) and a share of those with a profile.
          # CYBERTRAIN_TELEMETRY_LOGS=1
          # CYBERTRAIN_TRACES_SAMPLE_RATE=0.0
          # CYBERTRAIN_PROFILES_SAMPLE_RATE=0.0
        TEXT
      end

      # database "mysql": the first steps export DATABASE_URL and create the
      # database, and the paragraphs on the require lines, deploying and
      # the tests say what a cybertrain/mysql application needs.
      def self.readme(title, package, database = "sqlite")
        text = sqlite_readme(title, package)
        return text unless database == "mysql"

        swapped(text, "README.md", [
                  ["cybertrain db migrate  # gen, apply db/migrate, gen again\n",
                   "export DATABASE_URL='mysql://root@127.0.0.1:3306/#{package}_development?ssl_mode=disabled'  # .env.example\n" \
                   "cybertrain db create   # the database DATABASE_URL names\n" \
                   "cybertrain db migrate  # gen, apply db/migrate, gen again\n"],
                  ["`bin/#{package}.rb` and `bin/db.rb` require `cybertrain/core`, the\n" \
                   "framework without its optional subsystems, and hold a commented\n" \
                   "line for each of those: uncomment the ones the application uses, in\n" \
                   "both files. What is not required is not compiled, so the build is\n" \
                   "shorter. `cybertrain generate job` uncomments\n" \
                   "`require \"cybertrain/jobs\"`, `generate authentication`, of the package\n" \
                   "`cybertrain-authentication`, the jobs, mailer, `mailer/later` and\n" \
                   "`rate_limit` lines; `spin run gen` names the line a view's helper needs.\n",
                   "`bin/#{package}.rb` and `bin/db.rb` require `cybertrain/mysql`: the\n" \
                   "whole framework with the MySQL adapter and every subsystem (jobs,\n" \
                   "feeds, mailer, cache, rate_limit), so the generators add no\n" \
                   "require line but that of a package's subsystem (Turbo Streams:\n" \
                   "cybertrain-hotwire; the agent access: cybertrain-agent). Keep it the first\n" \
                   "line of both files: it is how the application is built for MySQL. The\n" \
                   "database is the one DATABASE_URL names (`config/app.rb`, `.env.example`).\n"],
                  ["(production by default;\n" \
                   "set CYBERTRAIN_SECRET_KEY_BASE).\n",
                   "(production by default;\n" \
                   "set CYBERTRAIN_SECRET_KEY_BASE and DATABASE_URL, the production database's).\n"],
                  ["KAMAL_REGISTRY_PASSWORD and CYBERTRAIN_SECRET_KEY_BASE (read by\n" \
                   "`.kamal/secrets`)",
                   "KAMAL_REGISTRY_PASSWORD, CYBERTRAIN_SECRET_KEY_BASE and DATABASE_URL\n" \
                   "(read by `.kamal/secrets`)"],
                  ["`cybertrain test -n /title/` the tests whose names match.\n",
                   "`cybertrain test -n /title/` the tests whose names match. It runs\n" \
                   "against the database DATABASE_URL names, which it empties and\n" \
                   "migrates first, so it refuses one whose name does not end in `_test`\n" \
                   "(`.env.example` has the line).\n"]
                ])
      end

      def self.sqlite_readme(title, package)
        <<~MARKDOWN
          # #{title}

          A cybertrain application, compiled to one binary by Spinel.

          ```sh
          cybertrain generate scaffold post title:string body:text
          cybertrain db migrate  # gen, apply db/migrate, gen again
          cybertrain server      # http://127.0.0.1:3000 (`cybertrain server 4000` for another port)
          cybertrain build       # dist/: the binary (app/views and public/ embedded)
          ```

          `spin run gen` (which `db` and `build` run for you; `server` runs
          `bin/gen.rb` under CRuby instead) regenerates `gen/` from
          db/schema.rb, config/routes.rb and app/; commit `gen/`. `cybertrain server`
          answers a Ruby edit at once from a CRuby preview and hands the port
          to the compiled binary when its background build finishes (`--spinel`
          serves only the compiled binary). In development views under
          `app/views/` are read at run time: edit them without rebuilding.
          `cybertrain db status` and `cybertrain db rollback 1` reach the
          other database commands. `cybertrain db migrate` runs migrations
          through `bin/db.rb`; a deployed `dist/#{package}` runs them with
          `./#{package} migrate`.

          `bin/#{package}.rb` and `bin/db.rb` require `cybertrain/core`, the
          framework without its optional subsystems, and hold a commented
          line for each of those: uncomment the ones the application uses, in
          both files. What is not required is not compiled, so the build is
          shorter. `cybertrain generate job` uncomments
          `require "cybertrain/jobs"`, `generate authentication`, of the package
          `cybertrain-authentication`, the jobs, mailer, `mailer/later` and
          `rate_limit` lines; `spin run gen` names the line a view's helper needs.

          To deploy, copy `dist/` to a machine with the same OS and CPU, then
          `cd dist && ./#{package} migrate && ./#{package}` (production by default;
          set CYBERTRAIN_SECRET_KEY_BASE).

          Or deploy with [Kamal](https://kamal-deploy.org): fill in the values
          marked CHANGE ME in `config/deploy.yml`, export
          KAMAL_REGISTRY_PASSWORD and CYBERTRAIN_SECRET_KEY_BASE (read by
          `.kamal/secrets`), commit, then `kamal setup` once and `kamal deploy`
          after that. The `Dockerfile` builds the binary inside the image.

          `cybertrain test` runs the tests under `test/` (models, controllers,
          integration, with the rows of `test/fixtures/*.yml`) as one program;
          `cybertrain test test/models/post_test.rb` runs one file and
          `cybertrain test -n /title/` the tests whose names match.

          That is under CRuby: seconds, nothing compiled, no Spinel needed.
          `cybertrain test --compiled` runs the same tests as Spinel compiles
          them, the code `cybertrain build` ships. Spinel refuses some Ruby that
          CRuby runs, so work with the first and call a change done after the
          second.

          On GitHub, `.github/workflows/ci.yml` checks on every pull request
          that `spin.lock` and `gen/` are committed and current and runs the
          tests under CRuby (job `test`, the one to require of a pull request).
          On a push to `main`, and on a pull request with the label
          `ci:compiled`, job `compiled` also installs the Spinel the framework
          commit in `spin.lock` pins and runs the compiled tests.

          `AGENTS.md` tells AI coding agents how this application differs
          from Rails and how to check their work; `CLAUDE.md` imports it for
          Claude Code.
        MARKDOWN
      end

      # AGENTS.md: what an AI coding agent needs to know before it edits
      # the application, above all where cybertrain is not Rails. Read by
      # Codex, Cursor, Copilot and the other tools that follow the
      # AGENTS.md convention; CLAUDE.md imports it for Claude Code.
      # database "mysql": the Models bullet and the Subsystems section say
      # what a cybertrain/mysql application is (docs/design.md D96).
      def self.agents_md(title, package, database = "sqlite")
        text = sqlite_agents_md(title, package)
        return text unless database == "mysql"

        subsystems_from = "`bin/#{package}.rb` and `bin/db.rb` require `cybertrain/core`. A\n"
        subsystems_to = "The generators uncomment the lines their code needs.\n"
        from = text.index(subsystems_from)
        to = from.nil? ? nil : text.index(subsystems_to, from)
        raise ArgumentError, "AGENTS.md: the MySQL edit finds no Subsystems section" if from.nil? || to.nil?

        subsystems = text[from, to + subsystems_to.size - from]
        swapped(text, "AGENTS.md", [
                  ["- SQLite only. A column named like a framework method or a Ruby\n",
                   "- MySQL 8.0: the database DATABASE_URL names (config/app.rb). LIKE\n" \
                   "  is case-sensitive, a migration that fails half way is not rolled\n" \
                   "  back, and there are no partial indexes (the models guide, \"MySQL\").\n" \
                   "  A column named like a framework method or a Ruby\n"],
                  [subsystems,
                   "`bin/#{package}.rb` and `bin/db.rb` require `cybertrain/mysql`: the\n" \
                   "whole framework with the MySQL adapter, every subsystem (jobs,\n" \
                   "feeds, mailer, cache, rate_limit) and the telemetry sender, so no\n" \
                   "feature of the framework needs a line of its own. Keep that line\n" \
                   "first in both files: it is how the application is built for MySQL.\n" \
                   "Turbo Stream broadcasts and `turbo_stream_from` are not in it: add\n" \
                   "`require \"cybertrain/streams\"` below it, from the package\n" \
                   "`cybertrain-hotwire`\n" \
                   "(`#{FeatureCatalog.add_command("cybertrain-hotwire")}`).\n" \
                   "Nor are the tokens with which programs act for users: `cybertrain\n" \
                   "generate agent_tokens` adds `require \"cybertrain/agent\"`, from the\n" \
                   "package `cybertrain-agent`\n" \
                   "(`#{FeatureCatalog.add_command("cybertrain-agent")}`).\n"],
                  ["  # gen/ is current and every view helper has its require line\n",
                   "  # gen/ is current\n"],
                  ["- `bin/#{package}.rb`: the program. Subsystem `require` lines,\n" \
                   "  job handlers. `bin/db.rb` must require the same subsystems.\n",
                   "- `bin/#{package}.rb`: the program. Its first line, `require\n" \
                   "  \"cybertrain/mysql\"`, job handlers. `bin/db.rb` starts\n" \
                   "  with the same line.\n"]
                ])
      end

      def self.sqlite_agents_md(title, package)
        <<~MARKDOWN
          # AGENTS.md

          Instructions for AI coding agents working on #{title}. People start
          with README.md; this file is the part an agent gets wrong without it.

          ## What this application is

          A [cybertrain](https://github.com/saeki-mototsune/CyberTrain)
          application: Rails-shaped, compiled ahead of time by
          [Spinel](https://github.com/matz/spinel) into one native binary.
          It is **not Rails and not CRuby**:

          - The Ruby is a statically typed subset: no metaprogramming, one
            type per variable and per method return, no gems.
          - Views (`app/views/**/*.erb`) look like ERB but are a small
            template language of their own, not Ruby.
          - `gen/` is Ruby generated from the application by `spin run gen`.

          Rails knowledge is the right starting point and the most common
          source of mistakes. Where this file, the guides or the framework
          source disagree with what Rails would do, they win: look it up
          instead of guessing.

          ## Commands

          ```sh
          cybertrain generate scaffold post title:string body:text  # also: attachment, job, component, helper
          cybertrain db migrate                       # regenerate gen/, apply db/migrate, regenerate (rewrites db/schema.rb)
          cybertrain test                             # every test under CRuby: seconds, nothing compiled
          cybertrain test test/models/post_test.rb    # one file; -n /text/ for the tests whose name contains text
          cybertrain test --compiled                  # the same tests compiled by Spinel, as a release is (slow)
          cybertrain check                            # spin.lock, gen/ and the rules, seconds (--format=json for a program)
          cybertrain gen                              # write gen/ again, without Spinel
          SPIN_DEBUG=1 cybertrain spin run gen        # regenerate gen/ after editing routes, models, controllers or locales
          SPIN_DEBUG=1 cybertrain spin run gen -- --check  # gen/ is current and every view helper has its require line
          cybertrain build                            # the release binary in dist/ (slow: a minute or more)
          cybertrain server                           # development server on http://127.0.0.1:3000
          cybertrain help                             # every command and option
          ```

          Sign-in, with its pages and tests, is `cybertrain generate
          authentication`, from the package `cybertrain-authentication`
          (`#{FeatureCatalog.add_command("cybertrain-authentication")}`).

          Compiling is slow (tens of seconds to minutes). While you work, run
          `cybertrain test`, which compiles nothing; run the compiled tests
          once, before you finish.

          ## Before you call a change done

          1. `cybertrain test --compiled` passes. Add or update tests under
             `test/` for the behaviour you changed. `cybertrain test` alone is
             not enough: it runs under CRuby, which accepts types, methods and
             syntax that Spinel rejects, and its last line says so.
          2. `SPIN_DEBUG=1 cybertrain spin run gen -- --check` passes, and `gen/` is
             committed along with the change that produced it.
          3. `cybertrain build` succeeds when the change touches
             `bin/#{package}.rb`: the test program requires the subsystems that file
             requires, so a missing `require` line fails a test that reaches
             the subsystem, but the rest of the file (job handlers) is
             compiled only here.

          A page that works in `cybertrain server` is not proof: right after
          an edit it is served by a CRuby preview, which accepts Ruby that
          Spinel rejects. The corner of each page says `Spinel` once the
          compiled binary serves it; its background build logs to
          `tmp/rebuild.log`.

          In a pull request, CI runs the tests under CRuby only. Add the label
          `ci:compiled` to one that changes structure (new classes or concerns,
          metaprogramming-like code, `bin/`, the framework's version), so that
          the compiled tests run before the merge and not after it on `main`.

          ## Layout

          - `app/controllers`, `app/models`, `app/views`, `app/helpers`,
            `app/components`, `app/jobs`, `app/mailers`; concerns in
            `app/controllers/concerns` and `app/models/concerns`.
          - `config/routes.rb`, `config/app.rb` (settings),
            `config/environments/*.rb` (one environment's settings, over
            config/app.rb's), `config/locales/*.yml`, `config/importmap.rb`.
          - `db/migrate/` (migrations you write) and `db/schema.rb` (written
            by `cybertrain db migrate`; do not edit it by hand).
          - `bin/#{package}.rb`: the program. Subsystem `require` lines,
            job handlers. `bin/db.rb` must require the same subsystems.
          - `lib/tasks/*.rake`: tasks in Rake's DSL (`namespace`, `desc`,
            `task`; `cybertrain generate task NAME ACTION`), run as
            `./#{package} NAME ARGS...`; `./#{package} -T` lists them. gen
            rewrites them into `gen/tasks/`.
          - `gen/`: **generated, never edit by hand.** Change the source and
            run `SPIN_DEBUG=1 cybertrain spin run gen`. It is committed because
            `spin build` compiles what is checked in.
          - `test/`: Rails-shaped tests and `test/fixtures/*.yml`.
          - `spin.toml`, `spin.lock`: the framework dependency; change it
            with `cybertrain spin lock`, never by editing the lock.

          ## Ruby that Spinel compiles

          - No `eval`, and no `define_method` called from an instance method
            (one in a class body compiles).
          - Dispatch on a name with `case name when "a" then ... end`. A `send`
            or `public_send` with a computed name compiles into a call to every
            method the name could mean.
          - A callback's block without a parameter (`before_save { normalize }`,
            `before_action { head :ok }`) becomes a method of the model or the
            controller, so it cannot read a local around it. With a parameter
            (`before_save { |record| record.normalize }`), a bare name in it is
            the class's.
          - Values from parsed JSON or a raw SQL row are untyped: read them
            through `Cybertrain::Cast` (`int`, `str`, `time_or_nil`,
            `date_or_nil`, ...).
          - String literals are frozen: build text in `+""` or `String.new`.
          - In a built binary an error's backtrace holds only the line that
            raised, and a builtin's own error (`nil.foo`) has none, so raise
            with messages that say what and where.
          - Gems cannot be used. Use the framework (`Cybertrain::HttpClient`,
            `Cybertrain::Mailer`, `Cybertrain::Cache`, ...) and the standard
            library Spinel supports.

          ## Where Rails habits break

          Controllers and routes

          - `config/routes.rb` is as in Rails, but runs when the application is
            built: `config/app.rb` requires a constraint's class too. There is
            no `mount`.
          - Session values keep their JSON type; store a record's id, not the record.
          - JSON is `render json:` with Hashes and Arrays (no jbuilder).
          - An API that authenticates its callers itself skips CSRF with
            `skip_forgery_protection` in its controller, or a base class of
            `ActionController::API` (or by path, with
            `c.csrf_exempt_prefixes = ["/api/"]` in `config/app.rb`).
          - An action opened with `agent:` needs its `permit` written out in
            literal names, in the action or a method it calls. Authorization
            belongs in a `before_action`.
          - `GET /up` is built in; do not route it.

          Models

          - Relation methods answer a new relation and leave the receiver as it
            was, as in Rails: `posts = posts.where(...)`. `cybertrain check` names
            a call whose answer nothing uses.
          - `Model.transaction { |conn| ... }` returns the block's value;
            `raise Cybertrain::DB::Rollback` rolls back quietly; nested calls
            join the outer one unless `requires_new: true` (a savepoint).
          - `pluck`, `sum`, `maximum` and `group(:status).count` are Rails'.
            `group` is read with a calculation, not for rows. Where the compiler
            needs one type: `pluck_int`, `pluck_str`, `maximum_int`, ...
          - `where`, `order`, `merge`, the finders and the batches are
            written as in Rails. A Date on a datetime column is midnight in
            UTC. `includes` never joins: `eager_load` does.
          - `order` takes columns and functions of one argument; other SQL
            is `order(Arel.sql("..."))`. Never pass request parameters to it
            without an allowlist.
          - `decimal` columns are Floats: keep money in an integer column of
            minor units.
          - STI is a class whose superclass is a model, and a `type` column.
          - Associations are Rails', with scopes, through and
            `has_and_belongs_to_many`; `save` writes a new parent and its new
            children together. `<<` answers the relation also when the record
            is invalid: ask `persisted?`. `includes` nests
            (`includes(comments: :author)`), one query per level.
          - SQLite only. A column named like a framework method or a Ruby
            keyword is generated as `<name>_column`.

          Jobs, cache, time

          - `perform` takes records, JSON values, Symbols, times and keywords
            (`ReportJob.perform_later(account, format: :pdf)`). Jobs run at
            least once, so make them idempotent.
          - `Cybertrain::Cache` stores Strings; `fetch_int`, `fetch_hash` and
            `fetch_array` for the rest.
          - A `Time` is a UTC instant; the application's zone is
            `c.time_zone` in `config/app.rb`.

          ## Templates

          Only what the template language reference lists works; anything
          else is an error naming the template and line.

          - Allowed: literals, `@ivars`, locals, helper calls, the methods
            the per-type table lists, `if`/`unless`/`elsif`, `case`/`when`
            (compared with `==`), `each`/`each_with_index`/`each_slice` with
            declared block parameters, a fixed set of Array and Hash block
            methods (`map`, `select`, `sum`, `group_by`, ...), and
            `form_with ... do |f|`.
          - Not available: `and`/`or`/`not`, ranges, regular expressions,
            constants, `begin`/`rescue`, `def`, multiple assignment,
            `inject`, `each_with_object`, and a space before a call's `(`.
          - Compute in the controller, the model or an application helper
            (`app/helpers`: no `*rest` or `**opts`, at most three optional
            parameters, no `_path` / `_url` ending, not named like a
            framework helper; narrow arguments with `Cybertrain::Cast`),
            then render simple values.
          - `link_to ... method: :delete` does not exist: use `button_to`.
          - Strict locals are `<%# locals: (post:) %>` on line 1, with no
            defaults.
          - Components are rendered by name:
            `<%= render component: "card", title: "x" %>`.
          - A misspelled `@ivar` renders empty without an error; check the
            name against the controller.

          ## Subsystems

          `bin/#{package}.rb` and `bin/db.rb` require `cybertrain/core`. A
          feature outside the core needs its line in **both** files, where it
          stands commented: uncomment it (gen reads the lines as text, so keep
          them there):

          - `require "cybertrain/jobs"`: job classes, `Scheduler`, the worker
          - `require "cybertrain/streams"`: Turbo Stream broadcasts and `turbo_stream_from`, from
            the package `cybertrain-hotwire`
            (`#{FeatureCatalog.add_command("cybertrain-hotwire")}`)
          - `require "cybertrain/feeds"`: WebSocket feeds (`Cybertrain::WebSocket.subscribe`)
          - `require "cybertrain/mailer"` / `"cybertrain/mailer/later"`: mail, `deliver_later`
          - `require "cybertrain/cache"`: `Cybertrain::Cache`
          - `require "cybertrain/rate_limit"`: `rate_limit` in controllers
          - `require "cybertrain/agent"`: tokens with which programs act for users
            (`cybertrain generate agent_tokens`), from
            the package `cybertrain-agent`
            (`#{FeatureCatalog.add_command("cybertrain-agent")}`)
          - `require "cybertrain/telemetry"`: error reports to a collector (in `bin/#{package}.rb` only)

          The generators uncomment the lines their code needs.

          ## Secrets

          Never commit a secret. `.env.example` lists the variables the
          application reads (`CYBERTRAIN_SECRET_KEY_BASE`,
          `CYBERTRAIN_ENCRYPTION_KEY`, ...); `cybertrain secret` makes one.

          ## Looking things up

          - Guides: https://www.cybertrain.dev/guide/
            (models, requests, testing, the template language, background
            work, realtime, external services, configuration).
          - Differences from Rails:
            https://www.cybertrain.dev/guide/how-it-works.html#differences-from-rails
          - API reference: https://www.cybertrain.dev/api/
          - The framework source this application builds against is the
            commit `spin.lock` pins, fetched under `~/.cache/spin/packages/`.
            Its public API is marked `@api public`; read it, and `gen/`, to
            see what a call really does.
        MARKDOWN
      end

      # CLAUDE.md: Claude Code reads CLAUDE.md, not AGENTS.md; the import
      # keeps one set of instructions.
      def self.claude_md
        <<~MARKDOWN
          @AGENTS.md
        MARKDOWN
      end

      # config/locales/en.yml: Rails' stock comment block adapted, then one key.
      def self.locales_en_yml
        <<~YAML
          # Files in the config/locales directory are read by `spin run gen` and
          # compiled into the program; the app has no YAML at run time. Every
          # *.yml under config/locales (subdirectories too) is read, and a key
          # here overrides the framework's own dictionary of the same name.
          #
          # The first key of a file is the locale: en, ja, pt-BR. To add a language,
          # add a file (config/locales/ja.yml) and list it in config/app.rb:
          #   c.i18n_available_locales = [:en, :ja]
          #
          # To look a key up, write it out in full in code, I18n.t("hello"), or
          # in a template, <%= t("hello") %>. A key starting with "." in a
          # template is relative to the template: in app/views/posts/index.html.erb,
          # <%= t(".title") %> reads posts.index.title:
          #
          #   en:
          #     posts:
          #       index:
          #         title: "Posts"
          #
          # Values may hold %{name} placeholders, filled from the call:
          # t("greeting", name: "Ada"). A key with `one` and `other` entries
          # is chosen by count: t("posts", count: 2).
          #
          # I18n.locale is the language of the current request (it starts as the
          # default locale on each request); I18n.locale = :ja switches it.
          #
          # To learn more, see docs/guide/i18n.md.
          en:
            hello: "Hello world"
        YAML
      end

      # database "mysql" explains DATABASE_URL under the first line.
      def self.config_app(package = "", database = "sqlite")
        return sqlite_config_app unless database == "mysql"

        first = "# Application settings; see Cybertrain::Config for every option.\n"
        # CYBERTRAIN_DATABASE names the SQLite file: this application reads
        # DATABASE_URL instead.
        text = swapped(sqlite_config_app, "config/app.rb", [
                         ["# Environment variables (PORT, CYBERTRAIN_ENV, CYBERTRAIN_DATABASE,\n",
                          "# Environment variables (PORT, CYBERTRAIN_ENV, DATABASE_URL,\n"]
                       ])
        first + <<~RUBY + text[first.size, text.size - first.size]
          #
          # The database is MySQL (bin/#{package}.rb requires cybertrain/mysql): the one
          # DATABASE_URL names, read from the environment before this block runs,
          #   mysql://USER:PASSWORD@HOST:3306/NAME
          # (.env.example has development's). The connection uses TLS and checks
          # the server's certificate (the CA from SSL_CERT_FILE or SSL_CERT_DIR);
          # ?ssl_mode=disabled turns TLS off, for a server on localhost or a
          # private address only. `cybertrain db create` creates NAME, `db drop`
          # drops it. Keep the password in the environment (or your deploy's
          # secrets), never in this file or the repository.
        RUBY
      end

      def self.sqlite_config_app
        <<~RUBY
          # Application settings; see Cybertrain::Config for every option.
          # Environment variables (PORT, CYBERTRAIN_ENV, CYBERTRAIN_DATABASE,
          # CYBERTRAIN_SECRET_KEY_BASE, CYBERTRAIN_HOST, CYBERTRAIN_SESSION_SAME_SITE,
          # CYBERTRAIN_SESSION_PARTITIONED, CYBERTRAIN_ALLOWED_HOSTS) are read before this block runs.
          Cybertrain.configure do |c|
            # c.port = 3000
            # c.workers = 1

            # Development accepts localhost, 127.0.0.1 and [::1]. Add an exact
            # forwarding hostname here or via CYBERTRAIN_ALLOWED_HOSTS (comma-separated).
            # c.allowed_hosts << "my-preview.example.com"

            # Sent with every response; "" turns the header off.
            # c.permissions_policy = "camera=(), microphone=(), geolocation=()"

            # Content Security Policy, off until you set it. Start in report-only
            # mode, watch the browser console, then turn it on. The nonce lets
            # the tags csp_meta_tag, javascript_importmap_tags and
            # stylesheet_link_tag(nonce: true) through without "unsafe-inline".
            # When you list style-src, add nonce: true to the layout's
            # stylesheet_link_tag too, or the browser blocks the stylesheet.
            # c.content_security_policy do |p|
            #   p.default_src :self
            #   p.script_src :self, "https://cdn.jsdelivr.net"
            #   p.style_src :self
            # end
            # c.content_security_policy_nonce_directives = %w[script-src style-src]
            # c.content_security_policy_report_only = true

            # Translations (config/locales/*.yml). The default locale starts each
            # request; list more locales to accept them in I18n.locale= (and
            # pass I18n.available_locales to request.preferred_locale). A
            # missing key shows a marker, or raises
            # with i18n_raise_on_missing. To pick the locale per request, see
            # docs/guide/i18n.md (a set_locale before_action in
            # ApplicationController using request.preferred_locale).
            # c.i18n_default_locale = :en
            # c.i18n_available_locales = [:en, :ja]
            # c.i18n_raise_on_missing = true

            # The request's tags on every log line it causes: :request_id (the
            # default) and :remote_ip (personal data, so off by default).
            # c.log_tags = [:request_id]
          end

          # Then config/environments/<CYBERTRAIN_ENV>.rb, whose settings win over
          # the ones above. For an environment of your own, add its file:
          # config/environments/staging.rb makes CYBERTRAIN_ENV=staging run with
          # production's defaults and answers Cybertrain.env.staging?.
          require_relative "../gen/environments"

          # Error reports go to a collector's DSN (CYBERTRAIN_TELEMETRY_DSN,
          # with require "cybertrain/telemetry" in bin/<app>.rb) and to
          # the subscribers added here. A subscriber is a class you write: a
          # subclass of Cybertrain::ErrorSubscriber that defines report(event),
          # which receives each Cybertrain::ErrorEvent on the reporter's own
          # thread. bin/<app>.rb loads this file before app/, so define the
          # class in this file, above the line that subscribes it (or in a
          # file this one requires): a class under app/ is not loaded yet here.
          # Cybertrain.error.subscribe(AuditSubscriber.new)

          # A scheduled task: a cron expression (read in c.scheduler_tz, which
          # follows c.time_zone, UTC by default, unless set), a unique name and
          # a block. One process at a time leads the schedule; the web and
          # worker roles both run it. Finished jobs stay in cybertrain_jobs
          # until something deletes them: this one deletes the done ones a week
          # old (failed ones are kept for the jobs command). It needs
          # require "cybertrain/jobs" in bin/<app>.rb and bin/db.rb
          # (`cybertrain generate job` adds it).
          # Cybertrain::Scheduler.cron("0 4 * * *", "prune done jobs") do
          #   Cybertrain::Job.prune_done(Time.now.to_i - 7 * 86_400)
          # end
        RUBY
      end

      # config/environments/development.rb, test.rb and production.rb, read
      # after config/app.rb (gen/environments.rb).
      def self.environment_development
        <<~RUBY
          # Settings of development (CYBERTRAIN_ENV unset, or "development"), read
          # after config/app.rb.
          Cybertrain.configure do |c|
            # Fragment caching is off here, so that an edited template shows at once.
            # c.perform_caching = true
          end
        RUBY
      end

      def self.environment_test
        <<~RUBY
          # Settings of the tests (`cybertrain test` sets CYBERTRAIN_ENV=test), read
          # after config/app.rb.
          Cybertrain.configure do |c|
            # Raise on a translation missing from config/locales.
            # c.i18n_raise_on_missing = true
          end
        RUBY
      end

      def self.environment_production
        <<~RUBY
          # Settings of production (what a `cybertrain build` binary runs as unless
          # CYBERTRAIN_ENV says otherwise), read after config/app.rb.
          Cybertrain.configure do |c|
            # The session cookie is Secure (HTTPS only). Turn it off only if
            # production is really served over plain http://.
            # c.session_secure = false

            # Log lines as JSON objects (one per line), for a log collector.
            # CYBERTRAIN_LOG_FORMAT sets the format too, but an assignment here
            # wins over the variable.
            # c.log_format = :json
          end
        RUBY
      end

      # The jobs page line is a comment: a new application has no
      # require_admin. `cybertrain generate authentication`, of the package
      # cybertrain-authentication, provides one (the Authentication concern's)
      # and draws the page behind it, as
      #   jobs_page "/admin/jobs", before_action: :require_admin, skip_before_action: :require_authentication
      # so that require_admin alone answers a visitor (404).
      def self.routes
        "Rails.application.routes.draw do\n  # jobs_page \"/admin/jobs\", before_action: :require_admin\nend\n"
      end

      def self.schema
        "Cybertrain::Schema.define(version: \"0\") do |s|\nend\n"
      end

      def self.application_controller
        <<~RUBY
          class ApplicationController < Cybertrain::Controller
          end
        RUBY
      end

      def self.layout(title)
        <<~ERB
          <!DOCTYPE html>
          <html>
            <head>
              <title>#{title}</title>
              <meta name="viewport" content="width=device-width,initial-scale=1">
              <%= csrf_meta_tags %>
              <%= csp_meta_tag %>
              <%= stylesheet_link_tag "application" %>
              <%= javascript_importmap_tags %>
            </head>
            <body>
              <main>
                <% if flash[:notice] %>
                  <p class="notice"><%= flash[:notice] %></p>
                <% end %>
                <% if flash[:alert] %>
                  <p class="alert"><%= flash[:alert] %></p>
                <% end %>
                <%= yield %>
              </main>
            </body>
          </html>
        ERB
      end

      def self.error_page(status, message)
        <<~HTML
          <!DOCTYPE html>
          <html>
            <head>
              <title>#{message} (#{status})</title>
              <meta name="viewport" content="width=device-width,initial-scale=1">
              <style>
            body { font-family: system-ui, sans-serif; line-height: 1.5; margin: 0; color: #222; }
            main { max-width: 48rem; margin: 0 auto; padding: 1rem; }
          </style>
            </head>
            <body>
              <main>
                <h1>#{message}</h1>
                <p>#{status == "404" ? "The page you were looking for doesn't exist." : "Something went wrong on our side."}</p>
              </main>
            </body>
          </html>
        HTML
      end

      def self.style_css
        <<~CSS
          body { font-family: system-ui, sans-serif; line-height: 1.5; margin: 0; color: #222; }
          main { max-width: 48rem; margin: 0 auto; padding: 1rem; }
          a { color: #0b5cad; }
          table { border-collapse: collapse; width: 100%; }
          th, td { text-align: left; padding: 0.25rem 0.5rem; border-bottom: 1px solid #ddd; }
          .notice { color: #166534; background: #dcfce7; padding: 0.5rem; }
          .alert { color: #991b1b; background: #fee2e2; padding: 0.5rem; }
          .field { margin-bottom: 0.75rem; }
          .field label { display: block; font-weight: 600; }
          .field input[type=text], .field input[type=number], .field textarea { width: 100%; padding: 0.25rem; }
          .field_with_errors input, .field_with_errors textarea { border: 1px solid #b91c1c; }
          #error_explanation { color: #991b1b; border: 1px solid #fca5a5; padding: 0.5rem 1rem; margin-bottom: 1rem; }
          form.button_to { display: inline; }
        CSS
      end

      # app/javascript/application.js: the import map's entry point.
      def self.application_js
        <<~JS
          // Entry point for the import map (config/importmap.rb).
          // import "@hotwired/turbo"
        JS
      end

      # config/importmap.rb: the pins gen reads into the import map.
      def self.importmap
        <<~RUBY
          # Pins for the import map: a logical name from app/javascript or
          # vendor/javascript, or a URL.
          pin "application"
          # Add an npm package with `cybertrain importmap pin NAME`, or
          # `cybertrain importmap pin NAME --download` to keep it in
          # vendor/javascript, for example @hotwired/turbo.
          # pin_all_from "app/javascript/controllers", under: "controllers"
        RUBY
      end

      # The comment and the require line bin/<app>.rb starts with: the core
      # alone on SQLite; on MySQL cybertrain/mysql, the MySQL adapter and
      # every subsystem of the framework (not a package's).
      def self.bin_app_head(database)
        if database == "mysql"
          return <<~RUBY
            # The whole framework with the MySQL adapter: the database is the one
            # DATABASE_URL names (config/app.rb). cybertrain/mysql loads every
            # subsystem (jobs, feeds, mailer, cache, rate_limit) and the
            # telemetry sender (error reports to a collector, once
            # CYBERTRAIN_TELEMETRY_DSN is set), so `generate job` and `generate
            # authentication` add no line here. Turbo Streams and the agent access
            # have their own: require "cybertrain/streams", from the package
            # cybertrain-hotwire, and require "cybertrain/agent", from cybertrain-agent.
            require "cybertrain/mysql"
          RUBY
        end

        <<~RUBY
          # The framework without its optional subsystems. Uncomment the ones the
          # application uses, here and in bin/db.rb: what is not required is not
          # compiled, so the build is shorter. `generate job`, `generate mailer`
          # and `generate authentication` uncomment theirs; `spin run gen` names
          # the line a view's helper needs. `require "cybertrain"` in place of
          # the core's line loads all of them but cybertrain/streams and
          # cybertrain/agent, which are in packages: cybertrain-hotwire and
          # cybertrain-agent.
          require "cybertrain/core"
        RUBY
      end

      # The commented line of each optional subsystem, under the core's in
      # bin/<app>.rb and bin/db.rb (SQLite; cybertrain/mysql loads the
      # framework's own).
      # Cybertrain::FeatureCatalog has the same lines: test/cli_new.rb
      # compares them.
      def self.subsystem_lines
        <<~RUBY
          # require "cybertrain/jobs"          # job classes, Scheduler, the worker role
          # require "cybertrain/streams"       # Turbo Stream broadcasts, turbo_stream_from (cybertrain-hotwire)
          # require "cybertrain/feeds"         # WebSocket feeds
          # require "cybertrain/mailer"        # sending mail
          # require "cybertrain/mailer/later"  # deliver_later (loads the mailer and jobs)
          # require "cybertrain/cache"         # Cybertrain::Cache
          # require "cybertrain/rate_limit"    # rate_limit in controllers (loads the cache)
          # require "cybertrain/agent"         # tokens with which programs act for users (cybertrain-agent)
        RUBY
      end

      # bin/<app>.rb's alone: the server sends the reports, bin/db.rb does not.
      def self.telemetry_line
        <<~RUBY
          # require "cybertrain/telemetry"     # error reports to a collector (this file only)
        RUBY
      end

      def self.bin_app(package, database = "sqlite")
        sqlite_bin_app(package, database)
      end

      def self.sqlite_bin_app(package, database)
        head = bin_app_head(database)
        head += subsystem_lines + telemetry_line unless database == "mysql"
        head + <<~RUBY
          require_relative "../gen/views"      # embedded build: sets CYBERTRAIN_ENV=production by default
          require_relative "../config/app"     # so it comes before the config
          require_relative "../gen/app"
          require_relative "../gen/migrations"

          # Tasks: lib/tasks/*.rake (Rake's namespace, desc and task; `cybertrain
          # generate task NAME ACTION` writes one), which gen/app.rb loads, run as
          # `./#{package} NAME ARGS...` with Cybertrain::DB connected (pool of 1);
          # `./#{package} -T` lists them.

          exit(Cybertrain::Main.run("#{package}", ARGV,
                                    router: Gen::Routes.build(Cybertrain::Router.new),
                                    url_resolver: Gen::Routes.url_resolver,
                                    views: Gen::Views::SOURCES))
        RUBY
      end

      def self.bin_gen
        <<~RUBY
          require "cybertrain/generator"
          #{Gen::RouteFiles::REQUIRE_LINE}
          require_relative "../config/routes"
          require_relative "../db/schema"

          exit(Cybertrain::Gen::Runner.run(".", ARGV))
        RUBY
      end

      # Development only, so migrations run before gen/models exist; production uses `./NAME migrate`.
      def self.bin_db(database = "sqlite")
        head = if database == "mysql"
                 <<~RUBY
                   # The same entry as bin/<app>.rb: the MySQL adapter and every subsystem
                   # of the framework.
                   require "cybertrain/mysql"
                 RUBY
               else
                 <<~RUBY
                   # The same subsystem lines as bin/<app>.rb: config/app.rb may name
                   # them (a Scheduler.cron task needs cybertrain/jobs).
                   require "cybertrain/core"
                 RUBY
               end
        head += subsystem_lines unless database == "mysql"
        head + <<~RUBY
          require_relative "../config/app"
          require_relative "../gen/migrations"

          exit(Cybertrain::DB::CLI.run(ARGV))
        RUBY
      end

      # ---- Kamal (docs/deploy.md, "Kamal でデプロイする") ------------------
      #
      # The image compiles the app inside the build stage, so the binary
      # links the same libc and SQLite as the runtime stage: both stages are
      # the same Ubuntu release (its apt Ruby is 3.2, what the CLI needs).
      # The gem is pinned to this CLI's version, the release `new` writes into
      # spin.toml, so the generator that runs in the image matches the
      # framework spin.lock fixes.

      # database "mysql": the run example passes DATABASE_URL, and storage/
      # holds the uploads only (the database is the MySQL server's); the
      # runtime stage installs the CA store TLS to MySQL verifies against,
      # and not SQLite's library.
      def self.dockerfile(package, database = "sqlite")
        text = sqlite_dockerfile(package)
        return text unless database == "mysql"

        swapped(text, "Dockerfile", [
                  ["-e CYBERTRAIN_SECRET_KEY_BASE=$(openssl rand -hex 32) \\\n",
                   "-e CYBERTRAIN_SECRET_KEY_BASE=$(openssl rand -hex 32) \\\n" \
                   "#     -e DATABASE_URL='mysql://USER:PASSWORD@HOST:3306/#{package}_production' \\\n"],
                  ["# storage/ holds the SQLite database (storage/production.sqlite3); mount\n" \
                   "# a volume there so it outlives the container.\n",
                   "# The database is the MySQL server DATABASE_URL names; storage/ holds the\n" \
                   "# uploaded files (storage/uploads/): mount a volume there so they outlive\n" \
                   "# the container.\n"],
                  ["# install from asking for a region.\n" \
                   "RUN apt-get update -qq && \\\n" \
                   "    DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \\\n" \
                   "      libsqlite3-0 zlib1g libjemalloc2 libssl3t64 tzdata && \\\n",
                   "# install from asking for a region. ca-certificates: the connection to\n" \
                   "# MySQL checks the server's certificate against this store by default\n" \
                   "# (DATABASE_URL without ?ssl_mode=disabled); a server whose certificate a\n" \
                   "# private CA signed needs that CA's file, named by SSL_CERT_FILE. No\n" \
                   "# SQLite library: a cybertrain/mysql binary does not link it.\n" \
                   "RUN apt-get update -qq && \\\n" \
                   "    DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \\\n" \
                   "      ca-certificates zlib1g libjemalloc2 libssl3t64 tzdata && \\\n"]
                ])
      end

      # `text` (the SQLite form of `file`) with each [from, to] of `pairs`
      # replaced once; raises when a `from` is not there, so that a change
      # to the SQLite template that a MySQL edit no longer finds fails
      # test/cli_new_mysql.rb rather than writing the SQLite text.
      def self.swapped(text, file, pairs)
        out = text
        pairs.each do |pair|
          at = out.index(pair[0])
          raise ArgumentError, "#{file}: the MySQL edit finds no #{pair[0].inspect}" if at.nil?

          # Sliced rather than sub: the replacement holds backslashes.
          out = out[0, at] + pair[1] + out[at + pair[0].size, out.size - at - pair[0].size]
        end
        out
      end

      def self.sqlite_dockerfile(package)
        <<~DOCKERFILE
          # syntax=docker/dockerfile:1
          # The production image `kamal deploy` builds and runs (config/deploy.yml).
          # To try it by hand:
          #   docker build -t #{package} .
          #   docker run --rm -p 127.0.0.1:3000:3000 -e CYBERTRAIN_SECRET_KEY_BASE=$(openssl rand -hex 32) \\
          #     -v #{package}_storage:/app/storage #{package}
          # then open http://localhost:3000 (the session cookie is Secure in
          # production; Chrome and Firefox accept it from localhost over http).
          #
          # The framework is fetched by spin from what spin.toml names (a git tag
          # by default); an app created with --path needs a git or version
          # dependency before it can be built here.

          ARG UBUNTU_VERSION=24.04

          # ---- build: Spinel, then `cybertrain build` -> /src/dist ----------------
          FROM docker.io/library/ubuntu:$UBUNTU_VERSION AS build

          # ruby-dev and the prism gem: Spinel's build runs a Ruby generator that
          # requires prism, which 24.04's Ruby 3.2 does not bundle.
          RUN apt-get update -qq && \\
              apt-get install --no-install-recommends -y build-essential git curl ca-certificates \\
                ruby ruby-dev libsqlite3-dev zlib1g-dev libjemalloc-dev libssl-dev && \\
              rm -rf /var/lib/apt/lists/* && \\
              gem install --no-document prism -v 1.9.0

          # The cybertrain command, then the Spinel release it pins: a few minutes,
          # cached as a layer until the version changes.
          RUN gem install cybertrain -v #{Cybertrain::VERSION} --no-document && cybertrain setup

          WORKDIR /src
          COPY . .
          RUN cybertrain build

          # ---- runtime: dist/ (the binary) and the libraries it links -----------
          FROM docker.io/library/ubuntu:$UBUNTU_VERSION

          # tzdata: Cybertrain::TimeZone reads a configured time zone
          # (c.time_zone, CYBERTRAIN_TIME_ZONE) from /usr/share/zoneinfo, and
          # boot stops on a zone it cannot find. DEBIAN_FRONTEND keeps its
          # install from asking for a region.
          RUN apt-get update -qq && \\
              DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \\
                libsqlite3-0 zlib1g libjemalloc2 libssl3t64 tzdata && \\
              rm -rf /var/lib/apt/lists/*

          RUN useradd --system --create-home --shell /bin/bash app

          WORKDIR /app
          COPY --from=build --chown=app:app /src/dist/ /app/

          # storage/ holds the SQLite database (storage/production.sqlite3); mount
          # a volume there so it outlives the container.
          USER app
          # SPINEL_GC_FULL_INTERVAL=8: a full collection every eighth one. Left to
          # adapt, Spinel's cadence falls to nearly every collection full under a
          # server's request garbage; fixed at 8 it serves about 16% more requests
          # a second on one CPU at the same memory (cybertrain's
          # docs/spinel-feedback.md, item 5).
          ENV CYBERTRAIN_ENV=production \\
              CYBERTRAIN_HOST=0.0.0.0 \\
              PORT=3000 \\
              SPINEL_GC_FULL_INTERVAL=8
          EXPOSE 3000

          # Apply pending migrations, then serve. exec hands SIGTERM to the server,
          # which finishes the requests in flight before it exits.
          CMD ["sh", "-c", "./#{package} migrate && exec ./#{package}"]
        DOCKERFILE
      end

      def self.dockerignore
        <<~TEXT
          # What the image build does not need (see Dockerfile).
          /.git/
          /.kamal/
          /build/
          /dist/
          /log/
          /storage/*
          !/storage/.keep
          /tmp/*
          !/tmp/.keep
        TEXT
      end

      # config/deploy.yml's worker role, commented (not `active`: what
      # `cybertrain new` writes, the role needs cybertrain/jobs, which a new
      # application does not require, and without it `./NAME worker` exits 1
      # and the container restarts forever) or `active` (what
      # enable_worker_role writes once a generator adds cybertrain/jobs).
      # Indented as a role under `servers:`.
      # @return [String]
      def self.worker_role(package, active)
        lines = [
          "# Jobs and scheduled tasks without HTTP. Several workers (and the",
          "# web role) may share the database: one at a time leads the",
          "# scheduled tasks, and the jobs of one that dies are picked up by",
          "# the others."
        ]
        unless active
          lines << "# It needs require \"cybertrain/jobs\" in bin/#{package}.rb and bin/db.rb;"
          lines << "# `cybertrain generate job` and `generate authentication` add that"
          lines << "# line and uncomment this role."
        end
        role = [
          "worker:",
          "  hosts:",
          "    - 192.168.0.1",
          "  cmd: ./#{package} worker",
          "  # The process exits non-zero when it cannot boot: the container",
          "  # runtime must start it again.",
          "  options:",
          "    restart: unless-stopped"
        ]
        role.each { |line| lines << (active ? line : "# #{line}") }
        out = +""
        lines.each { |line| out << "  " << line << "\n" }
        out
      end

      # Uncomments config/deploy.yml's worker role, as `cybertrain new` wrote
      # it commented (worker_role), once: a generator whose code needs the
      # job threads calls it with its add_require of cybertrain/jobs. A file
      # without the commented role (an older application, one edited by
      # hand, no deploy.yml) is left alone with a note.
      # @return [nil]
      def self.enable_worker_role(root)
        app = Build.app_name(root)
        return nil if app.empty?

        rel = "config/deploy.yml"
        path = File.join(root, rel)
        return nil unless File.exist?(path)

        source = File.read(path)
        commented = worker_role(app, false)
        active = worker_role(app, true)
        # A MySQL application made before step 2 of the roadmap (D174)
        # has the role commented with a note saying to keep it so.
        legacy = legacy_mysql_worker_role(app)
        if source.include?(commented)
          File.write(path, source.sub(commented, active))
          puts "insert #{rel} (the worker role, uncommented)"
        elsif source.include?(legacy)
          File.write(path, source.sub(legacy, active))
          puts "insert #{rel} (the worker role, uncommented)"
        elsif source.include?(active)
          puts "identical #{rel} (the worker role)"
        else
          puts "skip #{rel} (no commented worker role to uncomment; the web role runs jobs unless CYBERTRAIN_WORKER is 0)"
        end
        nil
      end

      # Whether bin/`app`.rb builds the application at `root` for MySQL
      # (Gen::Dialect.in_source, as gen reads it); false without the file.
      def self.mysql_app?(root, app)
        bin = File.join(root, "bin/#{app}.rb")
        return false unless File.file?(bin)

        Gen::Dialect.in_source(File.read(bin)) == Gen::Dialect::MYSQL
      end

      # config/deploy.yml's worker role as `new --database=mysql` wrote it
      # before step 2 of the MySQL roadmap (D174): commented, with a note to
      # keep it so. enable_worker_role uncomments it as it does the current
      # one.
      def self.legacy_mysql_worker_role(package)
        text = worker_role(package, false)
        at = text.index("  # worker:")
        # Loud, as swapped is: from 0 the SQLite comment block would stay.
        raise ArgumentError, "config/deploy.yml: the MySQL edit finds no \"  # worker:\"" if at.nil?

        lines = [
          "# Jobs and scheduled tasks without HTTP, in a process of their own.",
          "# On MySQL keep it commented for now: jobs, streams and leases in",
          "# several processes sharing the database are not guaranteed until",
          "# step 2 of the MySQL roadmap (the configuration guide, \"MySQL\");",
          "# the web role runs the jobs."
        ]
        out = +""
        lines.each { |line| out << "  " << line << "\n" }
        out << text[at, text.size - at]
        out
      end

      # database "mysql": DATABASE_URL is a secret, and the comments say
      # where the database is and what several servers need (docs/design.md
      # D96, D174).
      def self.deploy_yml(package, database = "sqlite")
        text = sqlite_deploy_yml(package)
        return text unless database == "mysql"

        swapped(text, "config/deploy.yml", [
                  ["# CHANGE ME: the server's address. One server: the database is a\n" \
                   "# SQLite file on that server's volume, which every role shares.\n",
                   "# CHANGE ME: the servers' addresses. The database is the MySQL server\n" \
                   "# DATABASE_URL names (a secret, below), which every role shares: list\n" \
                   "# more hosts under a role to run it on several servers (keep their\n" \
                   "# clocks synchronised, and keep uploads in S3 rather than storage/;\n" \
                   "# the configuration guide, \"MySQL\").\n"],
                  ["  secret:\n    - CYBERTRAIN_SECRET_KEY_BASE\n",
                   "  secret:\n    # mysql://USER:PASSWORD@HOST:3306/#{package}_production (config/app.rb);\n" \
                   "    # also listed in .kamal/secrets.\n    - DATABASE_URL\n    - CYBERTRAIN_SECRET_KEY_BASE\n"],
                  ["# The SQLite database lives in storage/: keep it on the server across\n" \
                   "# deploys. Back it up from there (docs/deploy.md).\n",
                   "# Uploaded files live in storage/uploads/: keep them on the server across\n" \
                   "# deploys. The database is MySQL's: back it up there.\n"]
                ])
      end

      def self.sqlite_deploy_yml(package)
        <<~YAML
          # Kamal 2 (https://kamal-deploy.org): `kamal setup` the first time,
          # `kamal deploy` after that. Replace every value marked CHANGE ME.

          # Name of the application; names its containers.
          service: #{package}

          # The image to build and push. CHANGE ME: your registry user.
          image: your-user/#{package}

          # The servers to deploy to, by role; every role runs this one image.
          # CHANGE ME: the server's address. One server: the database is a
          # SQLite file on that server's volume, which every role shares.
          servers:
            # The app (`./#{package}`): HTTP, and also jobs, scheduled tasks and
            # WebSocket feeds unless CYBERTRAIN_WORKER is 0.
            web:
              hosts:
                - 192.168.0.1
          #{worker_role(package, false).chomp}
            # One container per WebSocket feed (Cybertrain::WebSocket.subscribe
            # names). If you use it, give web `env: clear: CYBERTRAIN_WORKER: 0`
            # so that the web role does not open the same feeds too.
            # feeds:
            #   hosts:
            #     - 192.168.0.1
            #   cmd: ./#{package} feeds trades
            #   # The process exits with status 1 when a feed keeps failing
            #   # past its restart limit: the container runtime must start it
            #   # again.
            #   options:
            #     restart: unless-stopped

          # kamal-proxy terminates TLS (a Let's Encrypt certificate for host)
          # and forwards to the app on port 3000. Keep ssl on: in production the
          # session cookie is Secure, so forms only work over HTTPS. CHANGE ME:
          # host, with a DNS record pointing at the server.
          proxy:
            ssl: true
            host: #{package}.example.com
            app_port: 3000
            healthcheck:
              # public/up.html, served by the app itself.
              path: /up.html

          # How long kamal-proxy polls /up.html on a new container before giving
          # up (Kamal's default, written out). If the new container does not
          # answer 200 in time, the deploy fails and traffic stays on the old one.
          deploy_timeout: 30

          # Credentials for the registry the image is pushed to. CHANGE ME:
          # the user; the password comes from .kamal/secrets.
          registry:
            # server: ghcr.io
            username: your-user
            password:
              - KAMAL_REGISTRY_PASSWORD

          # The app's settings (cybertrain/config.rb). Secrets come from
          # .kamal/secrets.
          env:
            clear:
              # kamal-proxy runs in its own container and connects from its address
              # on the Docker network (Docker hands those out of 172.16.0.0/12 by
              # default): trust the X-Forwarded-For it sets, so that
              # request.client_ip, what rate_limit counts, is each visitor rather
              # than the proxy. Change it if your Docker networks use another range.
              CYBERTRAIN_TRUSTED_PROXIES: 172.16.0.0/12
              # SPINEL_WORKERS: 2
              # One JSON object per log line, for a log collector.
              # CYBERTRAIN_LOG_FORMAT: json
            secret:
              - CYBERTRAIN_SECRET_KEY_BASE
              # Encrypts the columns a model declares with `encrypts`; boot
              # fails without it once one does. Also list it in .kamal/secrets.
              # - CYBERTRAIN_ENCRYPTION_KEY
              # Where error reports are sent (a collector's DSN); also list
              # it in .kamal/secrets.
              # - CYBERTRAIN_TELEMETRY_DSN

          # The SQLite database lives in storage/: keep it on the server across
          # deploys. Back it up from there (docs/deploy.md).
          volumes:
            - "#{package}_storage:/app/storage"

          # Digested files under public/assets/ (cybertrain gen keeps the current
          # digest and the two before it). Every image carries only its own, so
          # this bridges the previous release's files into the new container
          # for the switch-over: a page loaded before the deploy still finds
          # the CSS and JavaScript its HTML names.
          asset_path: /app/public/assets

          # `kamal db_status` (pending migrations) and `kamal shell`.
          aliases:
            db_status: app exec --reuse "./#{package} db status"
            shell: app exec --interactive --reuse "bash"

          # The image compiles the app (and Spinel, once) inside Docker. Build for
          # the server's CPU; building another architecture under emulation is
          # slow, so on an arm64 Mac either build on the server
          # (remote: ssh://root@192.168.0.1) or set arch to arm64 for an arm64
          # server.
          builder:
            arch: amd64
            # remote: ssh://root@192.168.0.1
        YAML
      end

      # database "mysql" adds DATABASE_URL, which holds the password.
      def self.kamal_secrets(database = "sqlite")
        return sqlite_kamal_secrets unless database == "mysql"

        sqlite_kamal_secrets + <<~TEXT

          # The MySQL database, mysql://USER:PASSWORD@HOST:3306/NAME (config/app.rb).
          DATABASE_URL=$DATABASE_URL
        TEXT
      end

      def self.sqlite_kamal_secrets
        <<~TEXT
          # Secrets for config/deploy.yml, read from the environment of the
          # machine running kamal (or a password manager:
          # https://kamal-deploy.org/docs/commands/secrets/). Never write the
          # values themselves here: this file is committed.

          # A token that can push to the registry (Docker Hub access token, or a
          # GitHub token with write:packages for ghcr.io).
          KAMAL_REGISTRY_PASSWORD=$KAMAL_REGISTRY_PASSWORD

          # Encrypts the session cookie; changing it signs everyone out. Generate it
          # once with `openssl rand -hex 32` and keep it somewhere safe.
          CYBERTRAIN_SECRET_KEY_BASE=$CYBERTRAIN_SECRET_KEY_BASE

          # Encrypts the columns a model declares with `encrypts`; boot fails
          # without it once one does. Make it once with `cybertrain secret --hex`
          # and keep it safe: encrypted data cannot be read without it. Add it
          # to env: secret: in config/deploy.yml too.
          # CYBERTRAIN_ENCRYPTION_KEY=$CYBERTRAIN_ENCRYPTION_KEY

          # Where error reports are sent (a collector's DSN, which holds a
          # key). Add it to env: secret: in config/deploy.yml too.
          # CYBERTRAIN_TELEMETRY_DSN=$CYBERTRAIN_TELEMETRY_DSN
        TEXT
      end

      # "saeki-mototsune/cybertrain/.github/actions/setup-cybertrain@vX.Y.Z":
      # the composite action in this repository, at this CLI's release tag.
      # `uses:` takes no expressions, so the pin is static; the action itself
      # reads the framework commit out of spin.lock and installs the
      # toolchain that commit pins (docs/design.md D32).
      def self.setup_action_ref
        slug = Cybertrain::REPOSITORY.sub("https://github.com/", "")
        "#{slug}/.github/actions/setup-cybertrain@v#{Cybertrain::VERSION}"
      end

      # The label that runs the compiled stage on a pull request.
      CI_COMPILED_LABEL = "ci:compiled"

      # .github/workflows/ci.yml, in two stages (docs/design.md D228): on
      # every pull request `test`, which checks that spin.lock and gen/ are
      # committed and current and runs the tests under CRuby, without
      # Spinel; on a push to main, and on a pull request with
      # CI_COMPILED_LABEL, also `compiled`, the same with the toolchain
      # from the setup-cybertrain action and the compiled tests.
      # database "mysql": in both, a MySQL 8.0 service container, NAME_test,
      # and DATABASE_URL on the tests (docs/design.md D96). The password is
      # this throwaway server's, not a secret.
      def self.ci_workflow(package = "", database = "sqlite")
        ci_head + ci_job(ci_cruby_job, package, database) + "\n" + ci_job(ci_compiled_job, package, database)
      end

      # A job as `database` needs it.
      def self.ci_job(text, package, database)
        return text unless database == "mysql"

        url = "mysql://root:cybertrain@127.0.0.1:3306/#{package}_test?ssl_mode=disabled"
        # The tests are the job's last step, which alone needs the server.
        at = text.rindex("        env:\n").to_i
        head = text[0, at].to_s
        swapped(head, ".github/workflows/ci.yml", [
                  ["    runs-on: ubuntu-latest\n", "    runs-on: ubuntu-latest\n" + ci_mysql_service(package)],
                  ["      - uses: actions/checkout@v4\n", "      - uses: actions/checkout@v4\n" + ci_mysql_user_step]
                ]) + text[at, text.size - at].to_s.sub("        env:\n", "        env:\n          DATABASE_URL: \"#{url}\"\n")
      end

      # `text` with `pad` before each line that is not empty.
      def self.indented(text, pad)
        out = +""
        text.split("\n").each { |line| out << (line.empty? ? "\n" : "#{pad}#{line}\n") }
        out
      end

      # The `services:` block of a MySQL application's CI.
      def self.ci_mysql_service(package)
        indented(<<~YAML, "    ")
          # The MySQL server the tests run against (DATABASE_URL, below). The
          # test bundle empties #{package}_test and migrates it again for each
          # run: its name must end in _test.
          services:
            mysql:
              image: mysql:8.0
              env:
                MYSQL_ROOT_PASSWORD: cybertrain
                MYSQL_DATABASE: #{package}_test
              ports:
                - 3306:3306
              options: >-
                --health-cmd "mysqladmin ping -h 127.0.0.1 -uroot -pcybertrain --silent"
                --health-interval 5s
                --health-timeout 5s
                --health-retries 40
        YAML
      end

      # The step of a MySQL application's CI before the toolchain's.
      def self.ci_mysql_user_step
        indented(<<~YAML, "      ")

        # The URL is ssl_mode=disabled (the server is on this runner), and
        # without TLS MySQL 8.0's caching_sha2_password cannot check a
        # password it has not cached: root takes mysql_native_password.
        - name: MySQL accepts root without TLS
          env:
            MYSQL_CONTAINER: ${{ job.services.mysql.id }}
          run: >-
            docker exec "$MYSQL_CONTAINER" mysql -h 127.0.0.1 -uroot -pcybertrain -e
            "ALTER USER 'root'@'%' IDENTIFIED WITH mysql_native_password BY 'cybertrain';"
        YAML
      end

      def self.ci_head
        <<~YAML
          name: CI

          # Two stages. `test` runs under CRuby on every pull request: no Spinel is
          # installed and nothing is compiled; make it the check a pull request
          # must pass. `compiled` runs the same tests as Spinel compiles them, the
          # code a release runs: on every push to main, and on a pull request with
          # the label #{CI_COMPILED_LABEL}. Spinel refuses code that CRuby runs, so a change
          # is done once the compiled tests pass, here or with
          # `cybertrain test --compiled`.
          on:
            push:
              branches: [main]
            pull_request:
              # labeled: adding the label starts a run that has the second stage.
              types: [opened, synchronize, reopened, labeled]

          jobs:
        YAML
      end

      # The command line that runs the CLI of the framework the action
      # fetched, which puts spin on PATH but not cybertrain.
      CI_CLI = "ruby -I \"$CYBERTRAIN_PATH\" \"$CYBERTRAIN_PATH/exe/cybertrain\""

      def self.ci_cruby_job
        indented(<<~YAML, "  ")
          test:
            runs-on: ubuntu-latest
            steps:
              - uses: actions/checkout@v4

              # SQLite, zlib and OpenSSL headers, Ruby, and the framework commit in
              # spin.lock, whose cybertrain CLI the steps below run.
              - uses: #{setup_action_ref}
                id: cybertrain
                with:
                  spinel: false

              # spin.lock and gen/ are committed, spin.lock matches spin.toml, gen/
              # is fresh (nothing is written), no view calls a helper whose
              # require line bin/<app>.rb lacks, and the partials, helpers, routes,
              # actions and translations the code names exist.
              - name: The rules pass, and spin.lock and gen/ are current
                env:
                  CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}
                run: #{CI_CLI} check

              # Every test under test/, in one program, under CRuby.
              - name: Tests
                env:
                  CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}
                run: #{CI_CLI} test
        YAML
      end

      def self.ci_compiled_job
        indented(<<~YAML, "  ")
          compiled:
            if: github.event_name == 'push' || contains(github.event.pull_request.labels.*.name, '#{CI_COMPILED_LABEL}')
            runs-on: ubuntu-latest
            steps:
              - uses: actions/checkout@v4

              # SQLite, zlib and OpenSSL headers, Ruby, and Spinel (cached),
              # installed by the cybertrain CLI of the framework commit in
              # spin.lock: that commit is read from spin.lock, which has one
              # for a git dependency (the default) and for an index version.
              # With a path dependency, check the framework out yourself and
              # pass `with: { framework-path: ... }`, in both jobs.
              - uses: #{setup_action_ref}
                id: cybertrain

              # The two checks of `test`, as spin and the compiled gen make them.
              - name: spin.lock is current
                run: spin lock && git diff --exit-code spin.lock

              # SPIN_DEBUG=1: the mode the cybertrain CLI builds gen in.
              - name: gen/ is current
                run: #{Shell::TOOL_SPIN} run gen -- --check

              # Every test under test/, compiled into one program and run.
              - name: Tests (compiled)
                env:
                  CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}
                run: #{CI_CLI} test --compiled
        YAML
      end

      # test/test_helper.rb: what every test file's `require
      # "test_helper"` loads. `cybertrain test` requires it before the test
      # files; the generators that add helpers (authentication) insert them
      # after TEST_HELPER_MARKER.
      TEST_HELPER_MARKER = "  # Helper methods used by all tests go here."

      def self.test_helper
        <<~RUBY
          ENV["CYBERTRAIN_ENV"] ||= "test"
          require_relative "../config/app"
          require "cybertrain/test_help"

          class ActiveSupport::TestCase
            fixtures :all
            self.use_transactional_tests = true

          #{TEST_HELPER_MARKER}
          end
        RUBY
      end

      # test/integration/health_test.rb: a new application's one test, a
      # request to the health check.
      def self.health_test
        <<~RUBY
          require "test_helper"

          class HealthTest < ActionDispatch::IntegrationTest
            test "the health check answers" do
              get "/up"
              assert_response :success
            end
          end
        RUBY
      end

      # What kamal-proxy polls before it sends traffic to a new container.
      def self.up_html
        "<!DOCTYPE html>\n<html><body>OK</body></html>\n"
      end

      # ---- cybertrain generate attachment / scaffold FIELD:attachment ----

      # The accept= attribute of the file input: the four raster types
      # Cybertrain::UploadedFile serves inline (the generator's default).
      ATTACHMENT_ACCEPT = "image/png,image/jpeg,image/gif,image/webp"

      # The columns an attachment field adds to its table, as [suffix, type,
      # SQL default]: `cover` -> cover_key, cover_filename, cover_content_type,
      # cover_byte_size, cover_checksum. NOT NULL with "" / 0 as the "nothing
      # attached" value, because nullable columns cost Spinel its type
      # inference (NOTES rules 7/11).
      ATTACHMENT_COLUMNS = [
        ["key", "string", "''"],
        ["filename", "string", "''"],
        ["content_type", "string", "''"],
        ["byte_size", "integer", "0"],
        ["checksum", "string", "''"]
      ]

      # Names an attachment field may not have: the generator adds `def
      # <field>` to the owner controller as the download action, so the field
      # must not redefine anything that controller already answers to. A
      # field named `params` would make every action (the download's own
      # `params[:id]` included) recurse; `head` would turn the download's
      # `head 404` into a call to itself. Three groups:
      # - the scaffold's actions;
      # - every instance method and reader of Cybertrain::Controller,
      #   public or private (cybertrain/controller.rb);
      # - the methods the generators write into ApplicationController
      #   (Templates.application_controller and the Authentication concern).
      # Names ending in ? or ! are left out: a field name cannot have them.
      # script/check-reserved-names fails when Controller or those templates
      # gain a method this list lacks. The per-model helpers (set_<model>,
      # <model>_params) are checked by attachment_action_clash?.
      ATTACHMENT_RESERVED_ACTIONS = %w[
        index show new new_action edit create update destroy
        ctx request response params action_name rescued_exception session flash
        initialize process run_callback call_helper_method default_render view_assigns view_env
        controller_path controller_layout render_template render redirect_to head send_blob redirect_to_blob send_data fresh_when expires_in stream
        send_file expires_now no_store must_understand http_cache_forever etag_text__cache validate__cache
        file_type__file file_disposition__file
        run_action run_around run_one run_chain__callbacks write_as_text__callbacks run_before__callbacks run_around__callbacks
        run_body__callbacks record_outcome__callbacks check_browser verify_authenticity_token verify_token__callbacks
        null_session__forgery rescue_with_handler run_rescue__callbacks answer_error__callbacks log_replaced__callbacks replace_answer__callbacks
        render_to_string answer__render deny__render helper_render__render html_in_layout__render layout_for__render
        location_text__render once_only__render! partial_answer__render partial_format__render type_empty__render
        headers status content_type media_type location response_body
        json_body logger
        safe_redirect_path apply_validators validator_key validator_time strip_weak
        respond_to head_not_acceptable format_template_path apply_vary_accept
        authenticate_with_http_token authenticate_or_request_with_http_token request_http_token_authentication
        authenticate_with_http_basic authenticate_or_request_with_http_basic request_http_basic_authentication
        http_basic_authenticate_or_request_with redirect_back redirect_back_or_to
        url_for url_from polymorphic_path polymorphic_url url_base__routes recall__routes lasting_urls__routes flash_type__redirect?
        edit_polymorphic_path edit_polymorphic_url new_polymorphic_path new_polymorphic_url
        address_path__redirect action_path__redirect redirect_text__redirect
        reset_session notice alert flash_text__flash

        apply_rate_limit rate_limit_key
        record_not_found resume_session resume_agent require_authentication require_admin
        start_new_session_for session_limit terminate_session after_authentication_url mail_link_base
        send_confirmation_mail
        cookies
        turbo_stream partial_body agent_user_id
        t translate
      ]

      # Whether `field` as the name of the download action `def <field>` on
      # the controller of `singular` would redefine one of its methods: the
      # list above, or the scaffold's private set_<model> / <model>_params.
      def self.attachment_action_clash?(field, singular)
        ATTACHMENT_RESERVED_ACTIONS.include?(field) || field == "set_#{singular}" || field == "#{singular}_params"
      end

      # ["cover_key", "cover_filename", ...] for the attachment field `field`.
      def self.attachment_column_names(field)
        names = Array.new(0) { "" }
        ATTACHMENT_COLUMNS.each { |col| names << "#{field}_#{col[0]}" }
        names
      end

      # The schema DSL lines of those columns, as a create_table block writes
      # them: `t.string "cover_key", null: false, default: "''"`.
      def self.attachment_table_lines(field)
        lines = Array.new(0) { "" }
        ATTACHMENT_COLUMNS.each do |col|
          lines << "t.#{col[1]} \"#{field}_#{col[0]}\", null: false, default: \"#{col[2]}\""
        end
        lines
      end

      # ---- cybertrain generate scaffold --------------------------------

      def self.migration(res)
        buf = +""
        buf << "class Create#{res.plural_class} < Cybertrain::Migration::Base\n"
        buf << "  def change\n"
        buf << "    create_table \"#{res.plural}\" do |t|\n"
        res.fields.each { |f| f.migration_lines.each { |line| buf << "      #{line}\n" } }
        buf << "      t.timestamps\n"
        buf << "    end\n"
        buf << "  end\n"
        buf << "end\n"
        buf
      end

      # In every application from 0.7 on. One without the file has the class
      # all the same (gen writes it), so the generators do not add it.
      def self.application_record
        <<~RUBY
          # The class every model inherits from: a method, a scope or a callback
          # written here is in all of them.
          class ApplicationRecord < ActiveRecord::Base
            primary_abstract_class
          end
        RUBY
      end

      def self.model(res)
        buf = +""
        buf << "# Columns, and associations from foreign keys, come from gen/models/#{res.singular}.rb,\n"
        buf << "# generated from db/schema.rb by `spin run gen`.\n"
        buf << "class #{res.class_name} < ApplicationRecord\n"
        res.fields.each { |f| buf << "  belongs_to :#{f.field_name}\n" if f.reference? }
        first = res.first_string_field
        buf << "  validates :#{first}, presence: true\n" unless first == ""
        buf << "end\n"
        buf
      end

      # A fixture value of a field's type, as Rails' scaffold writes it
      # (MyString, MyText, ...), the same in both rows. A references field
      # names the parent's row `one`.
      def self.fixture_value(f)
        case f.field_type
        when "string" then "MyString"
        when "text" then "MyText"
        when "integer" then "1"
        when "float" then "1.5"
        when "boolean" then "false"
        when "date" then "2026-11-11"
        when "datetime" then "2026-11-11 12:00:00"
        when "references" then "one"
        else ""
        end
      end

      # test/fixtures/<plural>.yml: the rows `one` and `two`, a sample value
      # per field. An attachment field has none: its columns default to
      # nothing attached.
      def self.fixture_file(res)
        buf = +""
        buf << "# The rows every test starts with: `cybertrain test` loads every file of\n"
        buf << "# test/fixtures/ before each test, and #{res.plural}(:one) answers the first.\n"
        ["one", "two"].each do |label|
          buf << "\n#{label}:\n"
          res.fields.each do |f|
            buf << "  #{f.field_name}: #{fixture_value(f)}\n" unless f.attachment?
          end
        end
        buf
      end

      # test/models/<singular>_test.rb: the fixture is a valid record.
      def self.model_test(res)
        <<~RUBY
          require "test_helper"

          class #{res.class_name}Test < ActiveSupport::TestCase
            test "the fixture is valid" do
              assert #{res.plural}(:one).valid?
            end
          end
        RUBY
      end

      # The params of the create and update tests: the fixture's values,
      # keys sorted as Rails' scaffold sorts them. A file is never a param.
      def self.controller_test_params(res)
        s = res.singular
        keys = Array.new(0) { "" }
        res.fields.each { |f| keys << f.column_name unless f.attachment? }
        pairs = keys.sort.map { |k| "#{k}: @#{s}.#{k}" }
        pairs.empty? ? "{ #{s}: {} }" : "{ #{s}: { #{pairs.join(", ")} } }"
      end

      # What `generate authentication` writes (and nothing else does): the
      # sign_in_as helper that a generated test's `sign_in_as users(:one)`
      # needs. Its presence is how the scaffold and the attachment
      # generators tell an application with authentication (a scaffold of
      # its own `user` model writes app/models/user.rb too).
      SESSION_TEST_HELPER = "test/support/session_test_helper.rb"

      # Whether the application at root has `generate authentication`'s
      # test helper (SESSION_TEST_HELPER).
      def self.signs_in_tests?(root)
        File.exist?(File.join(root, SESSION_TEST_HELPER))
      end

      # Whether line is the scaffold controller test's setup line
      # (`    @article = articles(:one)`), which `generate authentication`
      # signs in before.
      def self.scaffold_setup_line?(line)
        return false unless line.start_with?("    @") && line.end_with?("(:one)")

        eq = line.index(" = ")
        !eq.nil? && line.index(" ", 5) == eq
      end

      # test/controllers/<plural>_controller_test.rb: Rails' scaffold test,
      # one request per action, on the fixture row `one`. In an application
      # with authentication (`signed_in`) every test signs the fixture user
      # `one` in first (SessionTestHelper#sign_in_as).
      def self.controller_test(res, signed_in = false)
        s = res.singular
        words = s.tr("_", " ")
        index = res.index_helper
        params = controller_test_params(res)
        sign_in = signed_in ? "    sign_in_as users(:one)\n" : ""
        <<~RUBY
          require "test_helper"

          class #{res.plural_class}ControllerTest < ActionDispatch::IntegrationTest
            setup do
          #{sign_in}    @#{s} = #{res.plural}(:one)
            end

            test "should get index" do
              get #{index}_url
              assert_response :success
            end

            test "should get new" do
              get new_#{s}_url
              assert_response :success
            end

            test "should create #{words}" do
              assert_difference(-> { #{res.class_name}.count }, 1) do
                post #{index}_url, params: #{params}
              end

              assert_redirected_to #{s}_url(#{res.class_name}.last)
            end

            test "should show #{words}" do
              get #{s}_url(@#{s})
              assert_response :success
            end

            test "should get edit" do
              get edit_#{s}_url(@#{s})
              assert_response :success
            end

            test "should update #{words}" do
              patch #{s}_url(@#{s}), params: #{params}
              assert_redirected_to #{s}_url(@#{s})
            end

            test "should destroy #{words}" do
              assert_difference(-> { #{res.class_name}.count }, -1) do
                delete #{s}_url(@#{s})
              end

              assert_redirected_to #{index}_url
            end
          end
        RUBY
      end

      def self.controller(res)
        s = res.singular
        p = res.plural
        human = humanize(s)
        # An attachment is not a column and never goes through permit: the
        # create and update actions hand it to `<field>_file=` as an
        # UploadedFile (cli/attachment.rb), so a file can never be mass-assigned.
        permit_list = Array.new(0) { "" }
        res.fields.each { |f| permit_list << ":#{f.column_name}" unless f.attachment? }
        permitted = permit_list.join(", ")
        # A form whose only fields are files sends no `#{s}[...]` key at all
        # when no file is chosen (the parser drops an empty file input), so
        # `expect` would make such an edit a 400: `nested` reads the absent
        # key as empty, and the update keeps the stored file. A scaffold with
        # no fields at all is the same case (Rails writes
        # `params.fetch(:widget, {})` there): nothing to require.
        # `expect` answers 400 to a `#{s}=text` a client writes by hand, where
        # `params.require(:#{s}).permit` raises for the String (500, as in
        # Rails).
        attrs = permit_list.empty? ? "nested(:#{s}).permit()" : "expect(#{s}: [#{permitted}])"
        <<~RUBY
          class #{res.plural_class}Controller < ApplicationController
            before_action :set_#{s}, only: [:show, :edit, :update, :destroy]

            # GET /#{p}
            def index
              @#{p} = #{res.class_name}.all.to_a
            end

            # GET /#{p}/1
            def show
            end

            # GET /#{p}/new
            def new
              @#{s} = #{res.class_name}.new
            end

            # GET /#{p}/1/edit
            def edit
            end

            # POST /#{p}
            def create
              @#{s} = #{res.class_name}.new(#{s}_params)
              if @#{s}.save
                redirect_to @#{s}, notice: "#{human} was successfully created."
              else
                render :new, status: :unprocessable_content
              end
            end

            # PATCH/PUT /#{p}/1
            def update
              if @#{s}.update(#{s}_params)
                redirect_to @#{s}, notice: "#{human} was successfully updated.", status: :see_other
              else
                render :edit, status: :unprocessable_content
              end
            end

            # DELETE /#{p}/1
            def destroy
              @#{s}.destroy
              redirect_to #{res.index_helper}_path, notice: "#{human} was successfully destroyed.", status: :see_other
            end

            private

            def set_#{s}
              @#{s} = #{res.class_name}.find(params.expect(:id))
            end

            def #{s}_params
              params.#{attrs}
            end
          end
        RUBY
      end

      def self.index_view(res)
        s = res.singular
        words = s.tr("_", " ")
        buf = +""
        buf << "<h1>#{humanize(res.plural)}</h1>\n\n"
        buf << "<table>\n  <thead>\n    <tr>\n"
        res.fields.each { |f| buf << "      <th>#{f.label}</th>\n" }
        buf << "      <th></th>\n    </tr>\n  </thead>\n  <tbody>\n"
        buf << "    <% @#{res.plural}.each do |#{s}| %>\n"
        buf << "      <tr>\n"
        res.fields.each do |f|
          if f.attachment?
            # A link to the file, not an <img>: a list of full-size images is heavy.
            buf << "        <td><% if #{s}.#{f.field_name}_attached? %><a href=\"<%= #{s}.#{f.field_name}_url %>\"><%= #{s}.#{f.field_name}_filename %></a><% end %></td>\n"
          else
            buf << "        <td><%= #{s}.#{f.column_name} %></td>\n"
          end
        end
        buf << "        <td><%= link_to \"Show\", #{s}_path(#{s}) %></td>\n"
        buf << "      </tr>\n"
        buf << "    <% end %>\n"
        buf << "  </tbody>\n</table>\n\n"
        buf << "<p><%= link_to \"New #{words}\", new_#{s}_path %></p>\n"
        buf
      end

      def self.show_view(res)
        s = res.singular
        words = s.tr("_", " ")
        buf = +""
        buf << "<h1>#{humanize(s)}</h1>\n\n"
        res.fields.each do |f|
          if f.attachment?
            buf << attachment_show_paragraph(s, f, res.any)
          else
            buf << "<p>\n  <strong>#{f.label}:</strong>\n  <%= @#{s}.#{f.column_name} %>\n</p>\n\n"
          end
        end
        buf << "<p>\n"
        buf << "  <%= link_to \"Edit this #{words}\", edit_#{s}_path(@#{s}) %> |\n"
        buf << "  <%= link_to \"Back to #{res.plural.tr("_", " ")}\", #{res.index_helper}_path %>\n"
        buf << "</p>\n\n"
        buf << "<%= button_to \"Destroy this #{words}\", #{s}_path(@#{s}), method: :delete %>\n"
        buf
      end

      # The show page's paragraph for an attachment field: the image itself
      # for the raster-image default, a download link with --any.
      def self.attachment_show_paragraph(s, f, any)
        name = f.field_name
        buf = +""
        buf << "<p>\n  <strong>#{f.label}:</strong>\n"
        buf << "  <% if @#{s}.#{name}_attached? %>\n"
        if any
          buf << "    <a href=\"<%= @#{s}.#{name}_url %>\"><%= @#{s}.#{name}_filename %></a>\n"
        else
          buf << "    <img src=\"<%= @#{s}.#{name}_url %>\" alt=\"<%= @#{s}.#{name}_filename %>\">\n"
        end
        buf << "  <% end %>\n</p>\n\n"
        buf
      end

      def self.new_view(res)
        s = res.singular
        buf = +""
        buf << "<h1>New #{s.tr("_", " ")}</h1>\n\n"
        buf << "<%= render \"form\", #{s}: @#{s} %>\n\n"
        buf << "<p><%= link_to \"Back to #{res.plural.tr("_", " ")}\", #{res.index_helper}_path %></p>\n"
        buf
      end

      def self.edit_view(res)
        s = res.singular
        buf = +""
        buf << "<h1>Editing #{s.tr("_", " ")}</h1>\n\n"
        buf << "<%= render \"form\", #{s}: @#{s} %>\n\n"
        buf << "<p>\n"
        buf << "  <%= link_to \"Show this #{s.tr("_", " ")}\", #{s}_path(@#{s}) %> |\n"
        buf << "  <%= link_to \"Back to #{res.plural.tr("_", " ")}\", #{res.index_helper}_path %>\n"
        buf << "</p>\n"
        buf
      end

      def self.form_partial(res)
        s = res.singular
        buf = +""
        buf << "<%# locals: (#{s}:) %>\n"
        multipart = res.attachments?
        buf << (multipart ? "<%= form_with(model: #{s}, multipart: true) do |f| %>\n" : "<%= form_with(model: #{s}) do |f| %>\n")
        buf << "  <% if #{s}.errors.any? %>\n"
        buf << "    <div id=\"error_explanation\">\n"
        buf << "      <h2><%= pluralize(#{s}.errors.count, \"error\") %> prohibited this #{s.tr("_", " ")} from being saved:</h2>\n"
        buf << "      <ul>\n"
        buf << "        <% #{s}.errors.full_messages.each do |message| %>\n"
        buf << "          <li><%= message %></li>\n"
        buf << "        <% end %>\n"
        buf << "      </ul>\n"
        buf << "    </div>\n"
        buf << "  <% end %>\n\n"
        res.fields.each do |f|
          buf << "  <div class=\"field\">\n"
          buf << "    <%= f.label :#{f.column_name} %>\n"
          if f.attachment?
            accept = res.any ? "" : ", accept: \"#{ATTACHMENT_ACCEPT}\""
            buf << "    <%= f.file_field :#{f.field_name}#{accept} %>\n"
          else
            buf << "    <%= f.#{f.form_input} :#{f.column_name} %>\n"
          end
          buf << "  </div>\n\n"
        end
        buf << "  <div class=\"actions\">\n"
        buf << "    <%= f.submit %>\n"
        buf << "  </div>\n"
        buf << "<% end %>\n"
        buf
      end
    end
  end
end
