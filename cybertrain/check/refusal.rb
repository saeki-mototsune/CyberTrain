require "cybertrain/check/finding"

module Cybertrain
  module Check
    # A declaration gen does not accept, as gen words it.
    Refusal = Struct.new(:file, :line, :message) do
      # "app/models/post.rb:3: ...", the form gen's refusals take.
      PLACED = /\A(?:\.\/)?([^\s:]+\.\w+):(\d+): (.+)\z/m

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

        own = frames.filter_map { |frame| frame.delete_prefix("#{root}/").match(/\A(?:\.\/)?((?:config|db|lib|bin)\/[^:]+):(\d+)/) }.first
        return new(own[1], own[2].to_i, text.strip) if own

        new(fallback, 1, text.strip)
      end

      def span = Span.line(file, line)
    end
  end
end
