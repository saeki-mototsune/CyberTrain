# CRuby only (cybertrain/generator.rb): eval has no place in a compiled gen.
require "cybertrain/generator/route_files"

module Cybertrain
  module Gen
    module RouteFiles
      # Gives gen the files draw draws, as they are now, before bin/gen.rb
      # requires gen/route_files.rb: that require then has nothing to do, so
      # a copy that is missing, old or broken stops nothing. Each runs as
      # config/routes/x.rb, the place an error or `cybertrain check` names.
      # The copies on disk are what gen writes, for a compiled gen.
      # @param root [String]
      # @return [nil]
      def self.load_as_they_are(root)
        return nil unless in_gen? && required?(root)

        outputs(root).each do |path, text|
          place = path == INDEX ? path : path.sub(COPIES, DIR)
          text = text.lines.reject { |line| line.start_with?("require_relative ") }.join if path == INDEX
          TOPLEVEL_BINDING.dup.eval(text, File.expand_path(place, root), 1)
        end
        $LOADED_FEATURES << File.join(File.realpath(root), INDEX)
        nil
      end
    end
  end
end
