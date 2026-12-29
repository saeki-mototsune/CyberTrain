module Cybertrain
  module Check
    # Where each route was drawn: RouteSpec => [file, line], the file by its
    # path in the application. Filled while config/routes.rb loads.
    module RoutePlaces
      module Noting
        # Mapper#add_spec, noting the line of the application that led to it.
        def add_spec(*)
          before = @specs.size
          super
          frame = caller_locations.find { |at| at.path.start_with?("#{RoutePlaces.root}/") }
          return nil if frame.nil?

          place = [frame.path.delete_prefix("#{RoutePlaces.root}/"), frame.lineno]
          @specs.drop(before).each { |spec| RoutePlaces.places[spec] = place }
          nil
        end

        # The file itself, as Rails draws it: the copy gen has built in
        # (Gen::RouteFiles) may be of an earlier one.
        def draw_route_file(name)
          path = "#{RoutePlaces.root}/#{Gen::RouteFiles::DIR}/#{name}.rb"
          return false unless File.file?(path)

          instance_eval(File.read(path), path, 1)
          true
        end
      end

      class << self
        attr_reader :places, :root

        # Runs the block, which draws the routes of the application at root.
        # @return [Hash{Gen::RouteSpec => Array(String, Integer)}]
        def note(root)
          @root = root
          @places = {}.compare_by_identity
          Gen::Mapper.prepend(Noting) unless Gen::Mapper.include?(Noting)
          yield
          @places
        end
      end
    end
  end
end
