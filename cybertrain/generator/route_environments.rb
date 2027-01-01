require "cybertrain/environment"
require "cybertrain/generator/route_spec"

module Cybertrain
  module Gen
    # Rails.env while config/routes.rb is drawn (D272). gen runs once for
    # every environment the server may start in, so it has none of its own:
    # when the routes ask for it, gen draws them once for each environment
    # it knows and once for any other, and a route not drawn in all of them
    # asks the server's environment (Routes.draw).
    module DrawnEnv
      # The name of an environment that has none of the names known.
      OTHER = "any-other"

      @current = Cybertrain::Environment.new("")
      @asked = false

      # What Rails.env answers: the environment drawn for, and outside of
      # the routes the program's own, where it has one.
      # @return [Cybertrain::Environment]
      def self.drawn_env
        if @current.empty?
          return Cybertrain.env if Cybertrain.respond_to?(:env)

          raise ArgumentError, "Rails.env: gen has an environment only inside the routes' draw block"
        end
        @asked = true
        @current
      end

      def self.asked? = @asked

      # Draws for the environment `name` from here on, "" for none.
      def self.start(name)
        @current = Cybertrain::Environment.new(name)
        @asked = false
        nil
      end

      # Whether Rails.env is this one: a program that loads the server's
      # after gen's (cybertrain/rails_names) has the server's, whose answer
      # would be that of one environment for all.
      def self.in_charge?
        start("a-probe")
        mine = ::Rails.env == "a-probe"
        start("")
        mine
      end

      # The environments to draw for: Rails' three, those with a file in
      # config/environments, and any other.
      def self.names
        out = ["development", "test", "production"]
        Dir.glob("config/environments/*.rb").sort.each do |file|
          name = File.basename(file, ".rb")
          out << name unless out.include?(name)
        end
        out << OTHER
        out
      end

      # The condition over the server's environment for a route drawn in
      # `drawn` of `names`: the names, or when it is drawn in any other
      # too, those it is not drawn in.
      def self.condition(drawn, names)
        return names_condition(drawn, "==", " || ") unless drawn.include?(OTHER)

        names_condition(names - drawn, "!=", " && ")
      end

      def self.names_condition(list, sign, between)
        parts = list.map { |name| "Cybertrain.env #{sign} #{name.inspect}" }
        parts.size > 1 && between == " || " ? "(#{parts.join(between)})" : parts.join(between)
      end

      # One table of the tables drawn for each of names, in an order that
      # keeps each table's own: a route of several is one where it can be.
      def self.merge(tables, names)
        keys = tables.map { |table| table.map { |spec| signature(spec) } }
        out = Array.new(0) { RouteSpec.new("", "", "", "", "") }
        at = tables.map { 0 }
        k = next_table(keys, at)
        while k >= 0
          spec = tables[k][at[k]]
          key = keys[k][at[k]]
          drawn = Array.new(0) { "" }
          keys.each_with_index do |list, i|
            next if at[i] >= list.size || list[at[i]] != key

            drawn << names[i]
            at[i] += 1
          end
          if drawn.size < names.size
            check = condition(drawn, names)
            kept = spec.request_check_source
            spec.request_check_source = kept.empty? ? check : "#{check} && #{kept}"
          end
          out << spec
          k = next_table(keys, at)
        end
        out
      end

      # The table whose next route comes next: one whose route no other
      # table still has further on, so that a route of all waits for those
      # drawn before it in some.
      def self.next_table(keys, at)
        first = -1
        keys.each_with_index do |list, k|
          next if at[k] >= list.size

          first = k if first < 0
          return k unless later?(keys, at, k)
        end
        first
      end

      def self.later?(keys, at, k)
        key = keys[k][at[k]]
        keys.each_with_index do |other, i|
          next if i == k || at[i] >= other.size || other[at[i]] == key

          j = at[i] + 1
          while j < other.size
            return true if other[j] == key

            j += 1
          end
        end
        false
      end

      # Two routes of one name are never drawn in one environment, but in one
      # table they would be one helper: that is refused, unless the helper is
      # the same.
      def self.check_names(specs)
        held = { "" => RouteSpec.new("", "", "", "", "") }
        held.delete("")
        specs.each do |spec|
          spec.helper_names.each do |name|
            other = held[name]
            if other.nil?
              held[name] = spec
            elsif other.pattern == spec.pattern
              spec.name == name ? spec.rename("") : spec.drop_second_name
            else
              raise ArgumentError, "route name '#{name}' is #{other.pattern} in one environment and #{spec.pattern} " \
                                   "in another; the generated #{name}_path can be one of them (pass as:)"
            end
          end
        end
        nil
      end

      # What makes two routes the same one.
      def self.signature(spec)
        [spec.verb, spec.pattern, spec.controller, spec.method_name, spec.name, spec.second_name,
         spec.takes_format.to_s,
         spec.redirect_location, spec.redirect_code.to_s, spec.own_handler, spec.constraint_source,
         spec.request_check_source,
         spec.format_source, spec.defaults_source, spec.agent_tool].join("\t")
      end
    end
  end

  # What `Rails.application.routes` answers in config/routes.rb.
  # @api private
  class DrawnApplication
    def routes = DrawnRouteSet.new
  end

  # Its one method, {Routes.draw}.
  # @api private
  class DrawnRouteSet
    def draw(&block)
      Cybertrain::Routes.draw(&block)
    end
  end
end

# The names of Rails a config/routes.rb written for it starts with. The
# server's are in cybertrain/rails_names, which gen does not load.
module Rails
  def self.env = Cybertrain::Gen::DrawnEnv.drawn_env

  def self.application = Cybertrain::DrawnApplication.new
end
