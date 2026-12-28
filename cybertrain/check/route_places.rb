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
          place = [@drawn_file, @drawn_line]
          if @drawn_file.empty?
            frame = caller_locations.find { |at| at.path.start_with?("#{RoutePlaces.root}/") }
            return nil if frame.nil?

            place = [frame.path.delete_prefix("#{RoutePlaces.root}/"), frame.lineno]
          end
          @specs.drop(before).each { |spec| RoutePlaces.places[spec] = place }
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
