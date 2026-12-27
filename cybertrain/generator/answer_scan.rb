require "cybertrain/generator/expect_scan"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # The lines written for what `request.format` answered before D266, a
    # Symbol: it is an object now, equal to a Symbol on its right and to
    # none on its left, so `case request.format when :json` goes to its else
    # without a word. gen refuses the three shapes that do. (Rails' answers
    # alike.)
    module AnswerScan
      FORMAT = "request.format"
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
        return nil unless source.include?(FORMAT)

        SourceView.of(file, source).codes.each_with_index do |code, n|
          says = refusal(code.strip)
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
    end
  end
end
