require "cybertrain/generator/expect_scan"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # The lines written for what `request.format` and the session answered
    # before D266. The format was a Symbol: it is an object now, equal to a
    # Symbol on its right and to none on its left, so `case request.format
    # when :json` goes to its else without a word (in Rails too). A session
    # value was a String: the generated concern of 0.6 asks the Session row's
    # id whether it is `empty?`, which would answer every signed-in request
    # with a 500. gen refuses them.
    module AnswerScan
      FORMAT = "request.format"
      SESSION_ID = "session[:session_id]"
      HELD_ID = /\A(\w+)\s*=\s*session\[:session_id\]\z/
      CASED = /\bcase\s+request\.format\s*(?:;|\bwhen\b|\z)/
      TURNED = /:\w+\s*[!=]=\s*request\.format(?:[^\w.&]|\z)/
      LISTED = /\binclude\?\(\s*request\.format\s*\)/
      SAYS = "request.format is an object now, and"

      # Raises ArgumentError ("<file>:<line>: ...") at the first of them.
      # @param app [String] the application's app/ directory
      def self.check_dirs(app)
        ExpectScan::DIRS.each do |dir|
          SourceText.ruby_files("#{app}/#{dir}").each { |path| check_source(path, File.read(path)) }
        end
        nil
      end

      def self.check_source(file, source)
        return nil unless source.include?(FORMAT) || source.include?(SESSION_ID)

        codes = SourceView.of(file, source).codes
        codes.each_with_index do |code, n|
          says = refusal(code.strip)
          says = id_refusal(code.strip, codes[n + 1].to_s) if says == ""
          raise ArgumentError, "#{file}:#{n + 1}: #{says}" unless says == ""
        end
        nil
      end

      def self.refusal(code)
        return "#{SAYS} no `when :json` matches it: write case request.format.to_sym" if code.match?(CASED)
        return "#{SAYS} no Symbol on the left equals it: write request.format == :json" if code.match?(TURNED)
        return "#{SAYS} no list of Symbols includes it: write request.format.to_sym there" if code.match?(LISTED)

        ""
      end

      # The two lines of the concern: the id, and its check.
      def self.id_refusal(code, following)
        m = code.match(HELD_ID)
        return "" if m.nil?

        name = m[1].to_s
        return "" unless " #{following}".include?(" #{name}.empty?")

        "#{SESSION_ID} answers the Integer that was stored now, and an Integer has no empty?: " \
          "write #{name} = #{SESSION_ID}.to_s"
      end
    end
  end
end
