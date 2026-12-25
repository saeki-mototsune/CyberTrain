module Cybertrain
  module Check
    # Where each route was drawn: RouteSpec => [file, line], the file by its
    # path in the application. Filled while config/routes.rb loads.
    module RoutePlaces
      # Mapper#add_spec, noting the line of the application that led to it.
      module Noting
        def add_spec(*)
          before = @specs.size
          super
          frame = caller_locations.find { |place| place.path.start_with?("#{RoutePlaces.root}/") }
          return nil if frame.nil?

          file = frame.path.delete_prefix("#{RoutePlaces.root}/")
          @specs.drop(before).each { |spec| RoutePlaces.places[spec] = [file, frame.lineno] }
          nil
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
