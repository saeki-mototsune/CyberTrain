module Cybertrain
  module Dev
    # Polls file modification times for a set of Dir.glob patterns: the
    # development server's way of noticing that Ruby sources changed.
    #
    #   watcher = Cybertrain::Dev::Watcher.new(["app/**/*.rb", "config/**/*.rb"])
    #   watcher.changed?                       # => false until something changes
    #   watcher.start { |paths| rebuild(paths) }
    #
    # generated lists path prefixes ("gen/") of files the start block itself
    # rewrites: see #start. ignored lists exact paths the patterns match but
    # that never count as a change (gen/views.rb and gen/public.rb, which
    # `cybertrain build` rewrites and the development binary does not use).
    #
    # A contract beyond this file: the gem's supervisor
    # (cybertrain/cli/dev_server/watch.rb, `Watch < Dev::Watcher`) subclasses
    # it from an application's framework, which may be another release than
    # the gem's. It calls initialize(globs, interval, generated, ignored),
    # start and the class methods scratch_path? and mtime_stamp; it overrides
    # snapshot, changed_paths and the private poll(block) and
    # absorb_generated (calling super in changed_paths and absorb_generated,
    # and relying on #start running poll on its thread); and it reads @globs,
    # @ignored, @interval and @previous. A change to any of these is a change
    # to that contract.
    class Watcher
      def initialize(globs, interval = 0.5, generated = [], ignored = [])
        @globs = globs
        @interval = interval
        @generated = generated
        @ignored = ignored
        @previous = snapshot
        @running = false
        @thread = nil
      end

      # path => mtime in nanoseconds, for every file the patterns match.
      # Nanoseconds rather than whole seconds so that two saves within one
      # second still count as a change.
      def snapshot
        stamps = { "" => 0 }
        stamps.delete("") # a typed empty Hash (spikes/NOTES.md rule 9)
        @globs.each do |pattern|
          Dir.glob(pattern).each do |path|
            next if Watcher.ignored_path?(path, @ignored) || Watcher.scratch_path?(path)

            stamp = Watcher.mtime_stamp(path)
            stamps[path] = stamp if stamp >= 0
          end
        end
        stamps
      end

      # The paths added, modified or removed since the previous check,
      # sorted; the current state becomes the new baseline.
      def changed_paths
        current = snapshot
        before = @previous
        paths = []
        current.each_key do |path|
          paths << path if !before.key?(path) || before[path] != current[path]
        end
        before.each_key do |path|
          paths << path unless current.key?(path)
        end
        @previous = current
        paths.sort
      end

      def changed?
        !changed_paths.empty?
      end

      # Polls every interval seconds on a green thread and calls the block
      # with the changed paths. Files under a generated prefix that change
      # while the block runs (a rebuild rewrites gen/) are absorbed into the
      # baseline afterwards instead of triggering another round; any other
      # change made meanwhile (a developer saving a fix during a slow,
      # failing build) is reported by the next poll.
      def start(&block)
        return nil if @running

        @running = true
        @thread = spawn_poller(block)
        nil
      end

      # Stops polling; returns once the polling thread has finished.
      def stop
        @running = false
        thread = @thread
        thread.join unless thread.nil?
        @thread = nil
        nil
      end

      # Whether path is one of ignored, or under one of its entries that
      # end in "/" (a directory and everything below it).
      def self.ignored_path?(path, ignored)
        ignored.each do |entry|
          return true if entry == path
          return true if entry.end_with?("/") && path.start_with?(entry)
        end
        false
      end

      # An editor's backup or lock file that a `**/*` pattern (the asset
      # roots of Dev::WATCHED) would otherwise match: `foo.css~`, Emacs'
      # `#foo.css#`, and Vim's `4913` write probe. Dotfiles (`.foo.swp`,
      # `.#foo`) never match a glob.
      def self.scratch_path?(path)
        name = File.basename(path)
        name.end_with?("~") || name.start_with?("#") || name == "4913"
      end

      # -1 for anything that is not a regular file (or vanished meanwhile).
      def self.mtime_stamp(path)
        return -1 unless File.file?(path)

        t = File.mtime(path)
        t.to_i * 1_000_000_000 + t.nsec
      rescue StandardError
        -1
      end

      private

      def spawn_poller(block)
        Thread.new { poll(block) }
      end

      def poll(block)
        while @running
          sleep @interval
          break unless @running

          paths = changed_paths
          unless paths.empty?
            block.call(paths)
            absorb_generated
          end
        end
        nil
      end

      # The baseline keeps the stamps taken before the block ran, except for
      # generated paths, which take their current state (added, rewritten
      # or removed alike).
      def absorb_generated
        return nil if @generated.empty?

        current = snapshot
        before = @previous
        stamps = { "" => 0 }
        stamps.delete("") # a typed empty Hash (spikes/NOTES.md rule 9)
        before.each_key do |path|
          stamps[path] = before[path].to_i unless generated_path?(path)
        end
        current.each_key do |path|
          stamps[path] = current[path].to_i if generated_path?(path)
        end
        @previous = stamps
        nil
      end

      def generated_path?(path)
        @generated.each do |prefix|
          return true if path.start_with?(prefix)
        end
        false
      end
    end
  end
end
