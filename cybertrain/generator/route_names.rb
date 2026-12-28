require "cybertrain/generator/route_scope"
require "cybertrain/generator/route_spec"

module Cybertrain
  module Gen
    # The names of the routes: Rails' name_for_action, and beside it the
    # names CyberTrain derives where Rails leaves a route unnamed or, before
    # D271, derived another.
    class Mapper
      # A route name must work as the prefix of `def <name>_path`.
      NAME_PATTERN = /\A[a-z_][a-zA-Z0-9_]*\z/

      # Once all routes are drawn: the names Rails gives them besides, where
      # no route has them.
      def settle_names
        @specs.each do |spec|
          wished = spec.wished_name
          next if wished.empty? || !wished.match?(NAME_PATTERN) || !@names[wished].nil?
          # A `direct` of that name is the application's own word for it.
          next if Cybertrain::Routes.direct_names.include?(wished)

          spec.take_wished_name
          @names[wished] = spec
        end
        @cursor.asked_places.uniq.each do |place|
          next if @cursor.met_places.include?(place)

          Cybertrain::Routes.record_notice("#{place} is a segment of no route drawn with it, so it constrains none")
        end
        nil
      end

      # Whether a line was drawn that made other helpers up to CyberTrain 0.6.
      # @api private
      def differs_from_before? = @cursor.differs_from_before

      # From here on, draws such lines as they were then.
      # @api private
      def draw_as_before
        @cursor.drawn_as_before = true
        nil
      end

      # A line for every helper of `former` that gives another path among the
      # routes `drawn`, or none; those of `direct` are neither's.
      # @api private
      def self.helper_changes(former, drawn, directs)
        out = Array.new(0) { "" }
        seen = Array.new(0) { "" }
        former.each do |spec|
          name = spec.name
          next if name.empty? || seen.include?(name) || directs.include?(name)

          seen << name
          now = drawn.find { |other| other.helper_names.include?(name) }
          next if !now.nil? && now.pattern == spec.pattern

          same = drawn.select { |other| other.pattern == spec.pattern }
          helpers = Array.new(0) { "" }
          same.each { |other| other.helper_names.each { |given| helpers << "#{given}_path" } }
          rest = if same.empty? then "no route is there now"
                 elsif helpers.empty? then "that path has no helper now; give its route an as:"
                 else "that path has #{helpers.uniq.join(" and ")} now"
                 end
          out << "#{name}_path #{now.nil? ? "is gone" : "is #{now.pattern}"} (it was #{spec.pattern} up to " \
                 "CyberTrain 0.6; #{rest}); #{name}_url likewise"
        end
        out
      end

      private

      # The name word makes in scope, "" for no word: Rails' order of the
      # word, the scope's prefix and the resource's.
      def composed_name(scope, word)
        resource = scope.scope_resource
        parts = case scope.scope_level
                when "collection" then [word, scope.scope_name, resource.collection_word]
                when "new" then [word, "new", scope.scope_name, resource.member_word]
                when "member" then [word, scope.scope_name, resource.member_word]
                else [scope.scope_name, word]
                end
        parts.reject { |part| part.empty? }.join("_")
      end

      # A standard route's name, unless another route has it: then none, as
      # in Rails (the same resource drawn twice).
      def name_standard(spec, name)
        check_name_form(spec, name)
        holder = @names[name]
        if holder.nil?
          own_name(spec, name)
        elsif holder.yields_name?(name)
          holder.give_up_name(name)
          own_name(spec, name)
        end
        nil
      end

      # A single route's name. With `as:` it is Rails', and a second route of
      # the name an error; `as: nil` leaves the route unnamed. Without, it is
      # the one the path implies, if no other route has it.
      def name_single(spec, scope, straight, options, segment, word)
        if options.key?(:as) && !(@cursor.drawn_as_before && "#{options[:as]}".empty?)
          given = options[:as]
          return nil if given.nil?

          name_as_given(spec, scope, straight, name_word("#{given}"))
          return nil
        end
        # A redirect had no name before D271, and takes none from a route.
        unless spec.redirect_location.empty?
          spec.wish_name(rails_name(scope, word))
          return nil
        end

        # A path of more than text and whole segments has Rails' name alone.
        if word.include?("(") || !RoutePattern.new("/#{segment}").by_parts?
          spec.wish_name(rails_name(scope, word))
          return nil
        end

        derived = derive_name(segment)
        name = derived.empty? ? wordless_name(scope, straight) : former_name(scope, straight, derived)
        rails = rails_name(scope, word)
        spec.wish_name(rails) unless rails == name
        return nil if name.empty? || !name.match?(NAME_PATTERN) || !@names[name].nil?

        spec.yield_name if rails.empty? || rails != name
        own_name(spec, name)
        nil
      end

      def name_as_given(spec, scope, straight, word)
        rails = composed_name(scope, word)
        name = former_name(scope, straight, word)
        spec.wish_name(rails) unless rails == name
        return nil if name.empty?

        check_name_form(spec, name)
        holder = @names[name]
        unless holder.nil?
          unless holder.yields_name?(name)
            # `as: ""` asked for no name before D271: it takes none then.
            return nil if word.empty? || @cursor.drawn_as_before

            raise ArgumentError, "route name '#{name}' is already in use (#{spec.verb} #{spec.pattern})"
          end

          holder.give_up_name(name)
        end
        own_name(spec, name)
        nil
      end

      # The name a word makes in CyberTrain: Rails', but for a route straight
      # inside `resource :profile`, which was profile_card before D271 and
      # keeps that name beside Rails' card_profile.
      def former_name(scope, straight, word)
        return composed_name(scope, word) unless straight

        prefix = RouteScope.joined(scope.scope_name, scope.scope_resource.member_word, "_")
        "#{prefix}_#{word}"
      end

      # The name of a route whose path has no word (`get "/"`), as before
      # D271: the prefix and its "_"; Rails' own is wished for beside it.
      def wordless_name(scope, straight)
        return former_name(scope, true, "") if straight

        name = composed_name(scope, "")
        return name if name.empty?

        scope.in_method_scope? ? "_#{name}" : "#{name}_"
      end

      def own_name(spec, name)
        return nil if name.empty?

        spec.rename(name)
        @names[name] = spec
        nil
      end

      def check_name_form(spec, name)
        return nil if name.empty? || name.match?(NAME_PATTERN)

        raise ArgumentError, "route name '#{name}' is not a valid method name prefix (#{spec.verb} #{spec.pattern}); " \
                             "pass as: with lowercase letters, digits and _"
      end

      # What Rails derives for a route without `as:`: the path's words when
      # it has no segment, else the scope's prefix alone, and none inside a
      # resource; "" for no name.
      def rails_name(scope, path)
        plain = path.match?(/\A[A-Za-z0-9_\-\/]+\z/)
        return "" if !plain && !scope.scope_resource.resource_word.empty?

        action = plain ? path : ""
        action = "" if scope.in_method_scope? && CANONICAL_ACTIONS.include?(action)
        name = composed_name(scope, name_word(action))
        name.match?(/\A[A-Za-z_]/) ? name : ""
      end

      # "foo-bar/baz" -> "foo_bar_baz", as Rails writes a word of a name.
      def name_word(text)
        trim_slashes(text).tr("-", "_").split("/").reject { |part| part.empty? }.join("_")
      end

      # The route name a path implies in CyberTrain: ":" dropped, lowercased,
      # and "/", "-" (as in Rails) and every other character outside
      # [a-z0-9_] turned into "_" ("about-us" -> "about_us",
      # "users/:id/avatar" -> "users_id_avatar", "robots.txt" ->
      # "robots_txt"; Rails would leave the last two unnamed).
      def derive_name(segment)
        out = +""
        segment.downcase.each_char do |ch|
          next if ch == ":" || ch == "*"

          if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "_"
            out << ch
          else
            out << "_"
          end
        end
        out
      end

      # The names of the routes drawn so far.
      def names_of(specs)
        names = { "" => RouteSpec.new("", "", "", "", "") }
        names.delete("")
        specs.each { |spec| spec.helper_names.each { |name| names[name] = spec } }
        names
      end
    end
  end
end
