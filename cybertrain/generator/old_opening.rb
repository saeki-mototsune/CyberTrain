require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # The class method that CyberTrain 0.4's authentication generator wrote
    # into ApplicationController:
    #
    #     def self.allow_unauthenticated_access(only: [], except: [])
    #       skip_before_action(:require_authentication, only: only, except: except)
    #     end
    #
    # An empty `only:` of a skip was every action then and is none now, as in
    # Rails, so gen refuses such a default (CallbackScan.refuse_empty_default).
    # This one it can read as it was meant, since it knows who wrote it: the
    # controller is loaded from a copy (gen/lifted) with nil for both
    # defaults, and gen says so. An application of 0.4 then builds before
    # its authentication is upgraded. Only this text, its spacing,
    # parentheses and comments aside.
    module OldOpening
      NAME = "def self.allow_unauthenticated_access"
      HEAD = /\A\s*def\s+self\.allow_unauthenticated_access\s*\(?\s*only:\s*\[\s*\]\s*,\s*except:\s*\[\s*\]\s*\)?\s*\z/
      BODY = /\A\s*skip_before_action(?:\s*\(|\s)\s*:require_authentication\s*,\s*
              only:\s*only\s*,\s*except:\s*except\s*\)?\s*\z/x
      LAST = /\A\s*end\s*\z/
      DEFAULTS = /only:\s*\[\s*\]\s*,\s*except:\s*\[\s*\]/

      # The line (1-based) of the method in the file `path`, 0 without one.
      def self.line_in(path, source)
        return 0 unless source.include?(NAME)

        codes = SourceView.of(path, source).codes
        codes.each_with_index do |code, n|
          return n + 1 if code.match?(HEAD) && codes[n + 1].to_s.match?(BODY) && codes[n + 2].to_s.match?(LAST)
        end
        0
      end

      # The source with nil for the defaults on `line`, every line in place.
      def self.rewritten(source, line)
        out = +""
        source.lines.each_with_index do |text, n|
          out << (n + 1 == line ? text.sub(DEFAULTS, "only: nil, except: nil") : text)
        end
        out
      end

      # A line per controller that has the method.
      def self.warnings(infos)
        out = Array.new(0) { "" }
        infos.each do |info|
          next if info.opening_line == 0

          place = "#{ControllerScan.app_path(info.file)}:#{info.opening_line}"
          out << "warning: #{place}: #{NAME}(only: [], except: []), as CyberTrain 0.4 generated it, " \
                 "opened every action by default, and is still read so: write (only: nil, except: nil), since " \
                 "only: [] on a skip is no action now"
        end
        out
      end
    end
  end
end
