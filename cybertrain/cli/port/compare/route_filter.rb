module Cybertrain
  module CLI
    module Port
      module Compare
        # Whether the paths that `--only` asks for (`*` for any text) and those
        # a route of Rails answers have one in common: `/orders*` and
        # `(/:locale)/orders/:id(.:format)` do.
        class RouteFilter
          TOKEN = /:\w+|\*\w+|./m
          OPTIONAL = /\(([^()]*)\)/

          def initialize(only)
            @only = only
          end

          def covers?(pattern) = self.class.variants(pattern).any? { |variant| meet?(variant.scan(TOKEN)) }

          # The pattern with and without each of its optional parts.
          def self.variants(pattern)
            part = pattern.match(OPTIONAL)
            return [pattern] unless part

            [part[1], ""].flat_map { |text| variants(part.pre_match + text + part.post_match) }.uniq
          end

          private

          def meet?(route)
            seen = {}
            open = [[0, 0]]
            until open.empty?
              at = open.pop
              next if seen[at]

              seen[at] = true
              return true if at == [@only.size, route.size]

              open.concat(steps(route, *at))
            end
            false
          end

          # What can follow after +i+ characters of --only and +j+ of the route.
          def steps(route, i, j)
            asked = @only[i]
            drawn = route[j]
            return [[i + 1, j], *([[i, j + 1]] if drawn)] if asked == "*"
            return [] if asked.nil? || drawn.nil?
            return asked == drawn ? [[i + 1, j + 1]] : [] if drawn.size == 1
            return [] if asked == "/" && drawn.start_with?(":")

            [[i + 1, j], [i + 1, j + 1]]
          end
        end
      end
    end
  end
end
