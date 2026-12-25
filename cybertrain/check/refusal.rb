require "cybertrain/check/finding"

module Cybertrain
  module Check
    # A declaration gen does not accept, as gen words it.
    Refusal = Struct.new(:file, :line, :message) do
      # "app/models/post.rb:3: ...", the form gen's refusals take.
      PLACED = /\A(?:\.\/)?([^\s:]+\.\w+):(\d+): (.+)\z/m

      # "config/environments/local.rb: ..." or "... would never run: ...",
      # for a file as a whole.
      FILE = /\A(?:\.\/)?((?:app|config|db|lib|bin)\/[^\s:]+\.\w+)(?:: | (?=\S))(.+)\z/m

      # @param text [String] the message
      # @param frames [Array<String>] the exception's backtrace, for a
      #   message without a place: the first frame in the application, which
      #   config/routes.rb and db/schema.rb have
      # @param root [String] the application's absolute directory
      # @param fallback [String] the file named when nothing else tells
      def self.read(text, frames, root, fallback)
        text = text.delete_prefix("#{root}/")
        placed = text.match(PLACED)
        return new(placed[1], placed[2].to_i, placed[3].strip) if placed

        whole = text.match(FILE)
        return new(whole[1], 1, whole[2].strip) if whole

        own = place(frames, root)
        return new(own[1], own[2].to_i, text.strip) if own

        new(fallback, 1, text.strip)
      end

      # Whether text says where: in a line of a file, or in a file.
      def self.placed?(text) = text.match?(PLACED) || text.match?(FILE)

      # What stopped gen, in words, for an exception that is none of gen's
      # own refusals: a file it cannot read (a dangling link), or an `exit`
      # in one of the application's.
      def self.text(error, root)
        case error
        when SystemExit
          error.message == "exit" ? "it calls exit, which ends gen" : "it ends gen: #{error.message}"
        when SystemCallError
          path = error.message[/ - (.+)\z/m, 1].to_s.delete_prefix("#{root}/").delete_prefix("./")
          return error.message if path.empty? || place(error.backtrace.to_a, root)

          "#{path}:1: cannot be read: #{error.message[/\A[^@]+/].strip}"
        else error.message
        end
      end

      # The first of the frames that is in the application, but for bin/gen.rb,
      # which every one of gen's own passes through.
      def self.place(frames, root)
        places = frames.filter_map do |frame|
          frame.delete_prefix("#{root}/").match(/\A(?:\.\/)?((?:config|db|lib|bin)\/[^:]+):(\d+)/)
        end
        places.find { |found| found[1] != "bin/gen.rb" }
      end

      def span = Span.line(file, line)
    end
  end
end
