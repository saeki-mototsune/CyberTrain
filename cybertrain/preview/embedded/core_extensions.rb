require "date"
require "set"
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
        # The classes and modules a file may reopen. One of Ruby's own that is
        # not here is refused when the file is compiled (Source::Rewriter).
        NAMES = %i[Object Kernel Comparable Enumerable Numeric Integer Float Rational Complex BigDecimal String Symbol
                   Array Hash Set Range Struct NilClass TrueClass FalseClass Time Date DateTime Proc Exception]
                .select { |name| Object.const_defined?(name) }.freeze

        # Why another one of Ruby's own is refused, after its name.
        REFUSED = "is a class or module of Ruby's own, which Rails' code uses too; reopened here it would change for " \
                  "both. If it is meant as the application's own class, rename it beside Rails (rename:)".freeze

        @refinements = {}
        loader = self
        refinements = @refinements
        NAMES.each do |name|
          klass = Object.const_get(name)
          [klass, klass.singleton_class].each do |target|
            loader.send(:refine, target) { refinements[target] = self }
          end
        end

        # Runs the block, a `class NAME ... end` (or `module`), and undoes what
        # it did to the methods and class methods the class itself has: a new
        # one is removed, one that was replaced, removed or given another
        # visibility is back, and the refinement has the block's. (It cannot
        # hide a method: one the body removes is still there for CyberTrain's
        # files.) New constants stay on the class.
        # @param name [Symbol] one of {NAMES}
        # @param at [Thread::Backtrace::Location] where the block is written
        # @return [Object] the block's value
        # @raise [Error] when the body replaces a constant by another value,
        #   which is put back, or includes a module, which Ruby cannot undo
        def self.capture(name, at = caller_locations(1, 1)[0])
          klass = Object.const_get(name)
          targets = [klass, klass.singleton_class]
          methods = targets.map { |target| own_methods(target) }
          modules = targets.map(&:ancestors)
          constants = constants_of(klass)
          replaced = []
          begin
            value = yield
          ensure
            targets.zip(methods) { |target, before| move(target, before) }
            replaced = restore_constants(klass, constants)
          end
          added = targets.zip(modules).flat_map { |target, before| target.ancestors - before }
          return value if replaced.empty? && added.empty?

          what = replaced.map { |constant| "replaces #{name}::#{constant}" }
          what += added.map { |mod| "adds #{mod} to #{name}" }
          raise Error, "#{at.path}:#{at.lineno}: #{what.join(", ")}, which Rails' code would see too"
        end

        # {capture} for a `class << NAME ... end` or a `def NAME.x`.
        # @param klass [Object] what NAME is where the block is written; one
        #   of the application's own (`Report::Time`) is left alone
        # @param name [String] the full name, of a constant of Ruby's
        # @return [Object] the block's value
        # @raise [Error] as {capture}; also for a class or module that is not
        #   one of {NAMES}, before the block runs
        def self.capture_singleton(klass, name, &block)
          return yield unless klass.equal?(Object.const_get(name))

          at = caller_locations(1, 1)[0]
          raise Error, "#{at.path}:#{at.lineno}: #{name} #{REFUSED}" unless NAMES.include?(name.to_sym)

          capture(name.to_sym, at, &block)
        end

        # The methods `target` itself defines, by name: not those of a module
        # prepended to it (ActiveSupport prepends one to BigDecimal), which
        # come first in a lookup. The method is nil where the class only has
        # another visibility for an inherited one.
        def self.own_methods(target)
          names = target.instance_methods(false) + target.private_instance_methods(false)
          names.to_h do |name|
            method = target.instance_method(name)
            method = method.super_method until method.nil? || method.owner.equal?(target)
            [name, [method, visibility(target, name)]]
          end
        end
        private_class_method :own_methods

        def self.visibility(target, name)
          return :private if target.private_method_defined?(name)

          target.protected_method_defined?(name) ? :protected : :public
        end
        private_class_method :visibility

        def self.move(target, before)
          after = own_methods(target)
          before.each do |name, (original, visibility)|
            next if after[name] == [original, visibility]

            if original
              target.send(:define_method, name, original)
            elsif after.key?(name)
              target.send(:remove_method, name)
            end
            target.send(visibility, name)
          end
          after.each do |name, (method, visibility)|
            target.send(:remove_method, name) unless before.key?(name)
            next if method.nil? || before[name] == [method, visibility]

            refine_method(@refinements.fetch(target), name, method, visibility)
          end
        end
        private_class_method :move

        # An autoload is left out: looking at it would load it.
        def self.constants_of(klass)
          names = klass.constants(false).reject { |name| klass.autoload?(name, false) }
          names.to_h { |name| [name, klass.const_get(name, false)] }
        end
        private_class_method :constants_of

        # Puts every constant of `before` back.
        # @return [Array<Symbol>] those that had another value, or none; an
        #   equal one (`WORDS = %w[a b]` on both sides) is not among them
        def self.restore_constants(klass, before)
          before.filter_map do |name, value|
            defined = klass.const_defined?(name, false)
            now = defined ? klass.const_get(name, false) : nil
            next if defined && now.equal?(value)

            klass.send(:remove_const, name) if defined
            klass.const_set(name, value)
            name unless defined && now.instance_of?(value.class) && now == value
          end
        end
        private_class_method :restore_constants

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
