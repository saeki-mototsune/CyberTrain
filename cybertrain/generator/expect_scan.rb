require "cybertrain/generator/expect_argument"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/model_scan"

module Cybertrain
  module Gen
    # The calls written for the `params.expect` CyberTrain had before D266,
    # whose answer to bare names was a Hash: `params.expect(:id)["id"]`. The
    # answer is the value now, and a String asked for "id" answers nil, so a
    # `find_by(pin_digest: ...)` of it would look for IS NULL. Nothing else
    # says so, and gen refuses them, and with them the calls that took the
    # Hash whole (ExpectArgument): `find_by(params.expect(:name))`.
    module ExpectScan
      CALL = "params.expect("
      # Where gen looks: what it reads of app/ anyway.
      DIRS = %w[controllers helpers models components jobs mailers mailboxes].freeze
      # A String or a Symbol between brackets; `[0]` is fine.
      NAME_INDEX = /\A\[\s*(?::\w+|:?"[^"]*"|:?'[^']*')\s*\]/
      BARE = /\A(?::\w+|:?"[^"]*"|:?'[^']*')\z/
      EMPTY_LIST = /\A(?::?\w+|"[^"]*"|'[^']*')(?::|\s*=>)\s*(?:\[\s*\]|%[iIwW]\[\s*\])\z/

      # Raises ArgumentError ("<file>:<line>: ...") at the first of them.
      # @param app [String] the application's app/ directory
      # @param models [Array<String>] its model classes
      def self.check_dirs(app, models)
        takers = ExpectArgument.new(models)
        [app, "#{File.dirname(app)}/lib"].each do |dir|
          SourceText.ruby_files(dir).each { |path| takers.note(path, SourceText.ruby_text(path)) if File.file?(path) }
        end
        DIRS.each do |dir|
          SourceText.ruby_files("#{app}/#{dir}").each { |path| check_source(path, SourceText.ruby_text(path), takers) }
        end
        nil
      end

      # @param takers [ExpectArgument] what the application defines
      def self.check_source(file, source, takers)
        return nil unless source.include?(CALL)

        view = SourceView.of(file, source)
        # The same text twice, character for character.
        code = view.codes.join
        text = view.lines.join
        at = code.index(CALL)
        until at.nil?
          open = at + CALL.size - 1
          close = SourceText.matching_close(code[open, code.size - open].to_s, "(", ")")
          break if close < 0

          after = open + close + 1
          if at == 0 || !(SourceText.word_char?(code[at - 1, 1].to_s) || code[at - 1, 1] == "@")
            rest = text[after, text.size - after].to_s
            index = name_index(rest)
            args = ModelScan.call_parts(text[open, close + 1].to_s, "", code[open, close + 1].to_s)
            says = index == "" || substring?(args, index) ? "" : answer_of(args)
            says = "#{says} now: #{remedy(args, index)}" unless says == ""
            if index == "" && args.any? && args.all? { |arg| arg.match?(BARE) }
              says = takers.refusal(code[0, at].to_s, code[after, code.size - after].to_s, args)
            end
            line = code[0, at].to_s.count("\n") + 1
            raise ArgumentError, "#{file}:#{line}: #{says}" unless says == ""
          end
          at = code.index(CALL, open + 1)
        end
        nil
      end

      # `params.expect(:token)["-"]`: Ruby's substring test, of a value that
      # is a String. Only its own name there is the old spelling.
      def self.substring?(args, index)
        inside = index[1, index.size - 2].to_s.strip
        return false if inside.start_with?(":") || args.size != 1 || !args[0].match?(BARE)

        ExpectArgument.unquoted(inside) != ExpectArgument.unquoted(args[0].to_s)
      end

      def self.name_index(text)
        m = text.match(NAME_INDEX)
        m.nil? ? "" : m[0].to_s
      end

      # What the call answers when that has no names; "" for one level
      # (`user: [:name]`), and for arguments that are not written out.
      def self.answer_of(args)
        first = args.first.to_s
        shown = "expect(#{args.join(", ").gsub(/\s+/, " ")})"
        return "#{shown} answers a list of the values" if args.size > 1 && first.match?(BARE)
        return "#{shown} answers the list" if args.size == 1 && first.match?(EMPTY_LIST)

        args.size == 1 && first.match?(BARE) ? "#{shown} answers the value" : ""
      end

      def self.remedy(args, index)
        return "delete #{index}" if args.size == 1

        "take its values apart (a, b = params.expect(...)) and delete #{index}"
      end
    end
  end
end
