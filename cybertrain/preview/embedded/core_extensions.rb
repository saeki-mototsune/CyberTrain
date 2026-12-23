require "date"
require "time"
begin
  require "bigdecimal"
rescue LoadError
  # A bundled gem since Ruby 3.4: an application whose bundle has none has no
  # exact_decimal column either, the one thing here that reopens BigDecimal.
end

module Cybertrain
  module Preview
    module Embedded
      # The methods CyberTrain adds to Ruby's core classes (`Integer#days`,
      # `Time.current`, ...), as a refinement: every file the embedded loader
      # compiles starts with `using CoreExtensions`, so CyberTrain's code sees
      # them and Rails' code keeps ActiveSupport's.
      #
      # The refinements are empty at first and exist from the start, because
      # `using` activates only the ones there are when it runs. A file that
      # reopens a core class is compiled with the class body inside {capture},
      # which moves what the body defined into the refinement.
      module CoreExtensions
        NAMES = %i[Integer Float String Symbol Array Hash NilClass Time Date BigDecimal]
                .select { |name| Object.const_defined?(name) }.freeze

        @refinements = {}
        loader = self
        refinements = @refinements
        NAMES.each do |name|
          klass = Object.const_get(name)
          [klass, klass.singleton_class].each do |target|
            loader.send(:refine, target) { refinements[target] = self }
          end
        end

        # Runs the block, a `class NAME ... end`, and undoes what it did to
        # the class's own methods and class methods: a new one is removed, a
        # replaced one is back, and the refinement has the block's. Constants
        # the body sets stay.
        # @param name [Symbol] one of {NAMES}
        def self.capture(name)
          klass = Object.const_get(name)
          targets = [klass, klass.singleton_class]
          before = targets.map { |target| own_methods(target) }
          begin
            yield
          ensure
            targets.zip(before) { |target, methods| move(target, methods) }
          end
        end

        # The methods `target` itself defines, by name: not those of a module
        # prepended to it (ActiveSupport prepends one to BigDecimal), which
        # come first in a lookup.
        def self.own_methods(target)
          names = target.instance_methods(false) + target.private_instance_methods(false)
          names.each_with_object({}) do |name, own|
            method = target.instance_method(name)
            method = method.super_method until method.nil? || method.owner.equal?(target)
            own[name] = [method, visibility(target, name)] unless method.nil?
          end
        end
        private_class_method :own_methods

        def self.visibility(target, name)
          return :private if target.private_method_defined?(name)

          target.protected_method_defined?(name) ? :protected : :public
        end
        private_class_method :visibility

        def self.move(target, before)
          own_methods(target).each do |name, (method, visibility)|
            original, original_visibility = before[name]
            next if original == method

            if original.nil?
              target.send(:remove_method, name)
            else
              target.send(:define_method, name, original)
              target.send(original_visibility, name)
            end
            refine_method(@refinements.fetch(target), name, method, visibility)
          end
        end
        private_class_method :move

        # An UnboundMethod of a class cannot be defined on its refinement, so
        # the refined method calls it.
        def self.refine_method(refinement, name, method, visibility)
          refinement.send(:define_method, name) do |*args, **options, &block|
            method.bind_call(self, *args, **options, &block)
          end
          refinement.send(visibility, name)
        end
        private_class_method :refine_method
      end
    end
  end
end
