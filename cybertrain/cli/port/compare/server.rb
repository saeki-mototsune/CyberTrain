require "fileutils"
require "open3"
require "shellwords"
require "socket"
require "tmpdir"
require "uri"
require "cybertrain/cli/build"
require "cybertrain/cli/cruby_test"
require "cybertrain/cli/port"

module Cybertrain
  module CLI
    module Port
      module Compare
        # Runs the application in the current directory for a replay: under
        # CRuby, as `cybertrain test` does, on a copy of the database the
        # recording started from. In the test environment, where a request can
        # say what time it is (Cybertrain::TestClock).
        module Server
          BOOT_TIMEOUT = 60
          STOP_GRACE = 5
          TAIL = 30
          LOG = "tmp/port-compare.log".freeze

          def self.run(recording)
            database = recording.database
            unless database && File.file?(database)
              raise InvalidArgument, "the recording has no copy of the database (#{Port.plain(recording.database_note)}). " \
                                     "Start the application yourself on a copy from before the recording, with " \
                                     "CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1, and pass --url"
            end

            name = Build.app_name(".")
            raise InvalidArgument, "run this in the CyberTrain application: there is no spin.toml here" if name.empty?

            ruby = ruby_command
            Dir.mktmpdir("cybertrain-port") do |dir|
              copy = File.join(dir, "replay.sqlite3")
              FileUtils.cp(database, copy)
              env = environment(copy, dir)
              step({}, "#{ruby} bin/gen.rb", "gen failed")
              app = "#{ruby} -r cybertrain/preview -r cybertrain/cli/port/compare/isolation bin/#{name}.rb"
              step(env, "#{app} migrate", "`migrate` failed on the copy of the recording's database")
              serve(env, "#{app} server", LOG) do |url|
                yield url
              end
            end
          end

          def self.environment(database, directory)
            { "CYBERTRAIN_ENV" => "test", "CYBERTRAIN_TEST_CLOCK" => "1", "CYBERTRAIN_DATABASE" => database,
              "CYBERTRAIN_REPLAY_FILES" => directory,
              "DATABASE_URL" => nil, "CYBERTRAIN_HOSTS" => nil, "CYBERTRAIN_ALLOWED_HOSTS" => nil }
          end

          def self.ruby_command
            problem = CrubyTest.ruby_problem
            packages = Packages.resolve(".", true) if problem.empty?
            problem = packages.problem if packages
            raise InvalidArgument, "the application cannot run here: #{problem}" unless problem.empty?

            CrubyTest.ruby_command(packages.dirs)
          end

          def self.step(env, command, failure)
            output, status = Open3.capture2e(env, *Shellwords.split(command))
            raise InvalidArgument, "#{failure}:\n#{tail(output)}" unless status.success?
          end

          def self.serve(env, command, log)
            port = Addrinfo.tcp("127.0.0.1", 0).bind { |socket| socket.local_address.ip_port }
            FileUtils.mkdir_p(File.dirname(log))
            pid = Process.spawn(env.merge("PORT" => port.to_s), *Shellwords.split(command), port.to_s,
                                in: File::NULL, %i[out err] => [log, "w"], pgroup: true)
            ended = Process.detach(pid)
            wait_for(port, ended, log)
            yield URI("http://127.0.0.1:#{port}")
          ensure
            stop(pid, ended) if pid
          end

          def self.wait_for(port, ended, log)
            deadline = uptime + BOOT_TIMEOUT
            loop do
              raise InvalidArgument, "the application did not start:\n#{tail(File.read(log))}" unless ended.alive?

              begin
                return TCPSocket.new("127.0.0.1", port).close
              rescue SystemCallError
                raise InvalidArgument, "the application did not listen within #{BOOT_TIMEOUT} s" if uptime > deadline

                sleep 0.05
              end
            end
          end

          def self.stop(pid, ended)
            Process.kill("TERM", -pid)
            Process.kill("KILL", -pid) unless ended.join(STOP_GRACE)
            ended.join
          rescue Errno::ESRCH
            nil
          end

          def self.uptime = Process.clock_gettime(Process::CLOCK_MONOTONIC)

          def self.tail(text)
            text.dup.force_encoding(Encoding::UTF_8).scrub.lines.last(TAIL).map { |line| Port.plain(line.chomp) }.join("\n")
          end
          private_class_method :environment, :ruby_command, :step, :serve, :wait_for, :stop, :uptime, :tail
        end
      end
    end
  end
end
