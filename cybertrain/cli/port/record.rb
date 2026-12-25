require "fileutils"
require "cybertrain/cli/port"

module Cybertrain
  module CLI
    module Port
      # `cybertrain port --record RAILS_APP`: puts recorder.rb into the Rails
      # application as an initializer, and says how to record with it.
      module Record
        INITIALIZER = "config/initializers/cybertrain_recorder.rb".freeze
        SOURCE = File.expand_path("recorder.rb", __dir__)

        def self.run(path)
          Port.check(path)
          write_recorder(File.join(path, INITIALIZER), File.binread(SOURCE))
          print next_steps(path)
          0
        rescue SystemCallError => e
          raise InvalidArgument, "the recorder could not be written: #{Port.plain(e.message)}"
        end

        # A file of the same name that is the application's own stays.
        def self.write_recorder(target, recorder)
          if File.symlink?(target) || (File.exist?(target) && !ours?(target, recorder))
            raise InvalidArgument, "#{Port.plain(target)} is not the recorder: move it away first"
          end

          FileUtils.mkdir_p(File.dirname(target))
          File.binwrite(target, recorder)
        end

        # The recorder of another version has the same first line.
        def self.ours?(target, recorder)
          File.file?(target) && File.open(target, "rb", &:gets) == recorder.lines.first
        end

        def self.next_steps(path)
          <<~TEXT
            Wrote #{Port.plain(File.join(path, INITIALIZER))}

            Next, in the Rails application:

              1. Start it with a name for the recording, new each time (letters, digits, - and _):

                   CYBERTRAIN_RECORD=first bin/rails server

                 Every request is recorded, and the answers are stored as they are, with whatever
                 personal data they show: use development data. It does not run in production.
                 Keep port 3000: links that *_url writes are compared with their host.
                 Only one server process records: with several, set WEB_CONCURRENCY=0.
              2. Open the application in a private browser window, so that no earlier cookie is sent,
                 and sign in there: the sign-in has to be part of the recording.
                 Then use every page and form that the port has to keep.
              3. Stop the server. The recording is in tmp/cybertrain_record/first/

            Values that filter_parameters hides (passwords, tokens) are recorded as [FILTERED]. To replay
            them, start the server with CYBERTRAIN_RECORD_SECRETS=1 as well, which writes them to
            secrets.json beside the recording, or write that file by hand: {"user[password]": "..."}

            At the end, remove #{INITIALIZER}
          TEXT
        end
      end
    end
  end
end
