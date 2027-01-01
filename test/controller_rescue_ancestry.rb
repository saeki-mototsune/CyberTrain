require "stringio"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
# cybertrain-test: standalone -- it expects its own file in a logged line (D143)

# `rescue_from` takes a subclass of its class, as a `rescue` clause does
# (issue #300): the handler of the nearest class in the raised class's
# chain wins, then the order of declaration, and `exact: true` keeps a
# handler to its class itself. The chain is read by name
# (Cybertrain::ExceptionLineage: `superclass` up to the first built-in
# class, a table above it), never with `is_a?` (spikes/NOTES.md rules 47,
# 54, 104), and must be the same compiled as under CRuby: the application's
# classes, the framework's, spinel-http's and Ruby's own are each tried.
# The controller pulls in the SQLite FFI bindings, so the snapshot comes
# from the compiled binary (spikes/NOTES.md rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

module Shop
  class Error < StandardError
  end

  class OutOfStock < Error
  end

  class Backordered < OutOfStock
  end

  # An application's class under one of Ruby's own.
  class BadQuantity < ArgumentError
  end
end

# Raises what `kind` names; every controller below has these actions.
module Raising
  def self.raise_kind(kind)
    case kind
    when :unique then raise Cybertrain::DB::UniqueViolation, "UNIQUE constraint failed: items.slug"
    when :db then raise Cybertrain::DB::Error, "database is locked"
    when :runtime then raise "plain runtime"
    when :standard then raise StandardError, "plain standard"
    when :frozen then raise FrozenError, "can't modify frozen String"
    when :key then raise KeyError, "key not found: :slug"
    when :enoent then File.read("/nonexistent/controller_rescue_ancestry")
    when :backordered then raise Shop::Backordered, "backordered"
    when :quantity then raise Shop::BadQuantity, "quantity -1"
    when :too_deep then raise Cybertrain::QueryTooDeep, "nested too deep"
    else raise ArgumentError, "unknown kind #{kind}"
    end
    nil
  end
end

# Only StandardError, through a `with:` method: the issue's first criterion.
class EnvelopeController < Cybertrain::Controller
  rescue_from StandardError, with: :internal_error

  def internal_error
    e = rescued_exception
    render plain: "internal: #{e.class.name}: #{e.message}", status: 500
  end

  # What gen/controllers.rb emits for this class.
  def run_callback(name)
    case name
    when :internal_error then internal_error
    else super
    end
  end
end

# StandardError declared before Cybertrain::DB::Error: the nearer class
# still wins (the issue's second criterion).
class LayeredController < Cybertrain::Controller
  rescue_from(StandardError) { |c, e| c.render plain: "standard: #{e.class.name}", status: 500 }
  rescue_from(Cybertrain::DB::Error) { |c, e| c.render plain: "database: #{e.class.name}", status: 503 }
  rescue_from(Shop::Error) { |c, e| c.render plain: "shop: #{e.class.name}", status: 409 }
  rescue_from(Shop::OutOfStock) { |c, e| c.render plain: "out of stock: #{e.class.name}", status: 410 }
  rescue_from(ArgumentError) { |c, e| c.render plain: "argument: #{e.class.name}", status: 422 }
  rescue_from(RuntimeError) { |c, e| c.render plain: "runtime: #{e.class.name}", status: 500 }
  rescue_from(IndexError) { |c, e| c.render plain: "index: #{e.class.name}", status: 404 }
  rescue_from(SystemCallError) { |c, e| c.render plain: "system: #{e.class.name}", status: 502 }
  rescue_from(Cybertrain::QueryInvalid) { |c, e| c.render plain: "query: #{e.class.name}", status: 400 }
end

# A subclass whose own handler is for a farther class than its parent's:
# the nearer class wins over the nearer controller.
class ParentController < Cybertrain::Controller
  rescue_from(Cybertrain::DB::Error) { |c, e| c.render plain: "parent database: #{e.class.name}", status: 503 }
end

class ChildController < ParentController
  rescue_from(StandardError) { |c, e| c.render plain: "child standard: #{e.class.name}", status: 500 }
end

# `exact: true` takes its class only.
class ExactController < Cybertrain::Controller
  rescue_from StandardError, exact: true do |c, e|
    c.render plain: "exactly standard: #{e.class.name}", status: 500
  end
  rescue_from(Cybertrain::DB::Error, exact: true) { |c, e| c.render plain: "exactly database", status: 503 }
end

def ctx
  Cybertrain::Context.new(Cybertrain::Request.new("GET", "/", { "host" => "example.test" }, ""))
end

def answer(controller, kind)
  controller.process(:fail) { |x| Raising.raise_kind(kind) }
  "#{controller.response.status} #{controller.response.body}"
end

test "rescue_from StandardError alone takes a DB::Error and its subclass, with rescued_exception" do
  assert_equal "500 internal: Cybertrain::DB::Error: database is locked", answer(EnvelopeController.new(ctx), :db)
  assert_equal "500 internal: Cybertrain::DB::UniqueViolation: UNIQUE constraint failed: items.slug",
               answer(EnvelopeController.new(ctx), :unique)
end

test "rescue_from StandardError alone takes Ruby's, spinel-http's and the application's classes" do
  assert_equal "500 internal: RuntimeError: plain runtime", answer(EnvelopeController.new(ctx), :runtime)
  assert_equal "500 internal: FrozenError: can't modify frozen String", answer(EnvelopeController.new(ctx), :frozen)
  assert_equal "500 internal: KeyError: key not found: :slug", answer(EnvelopeController.new(ctx), :key)
  assert_includes answer(EnvelopeController.new(ctx), :enoent), "500 internal: Errno::ENOENT: "
  assert_equal "500 internal: Shop::Backordered: backordered", answer(EnvelopeController.new(ctx), :backordered)
  assert_equal "500 internal: Shop::BadQuantity: quantity -1", answer(EnvelopeController.new(ctx), :quantity)
  assert_equal "500 internal: SpinelHttp::QueryTooDeep: nested too deep",
               answer(EnvelopeController.new(ctx), :too_deep)
end

test "the handler of the nearest class wins over one declared before it" do
  assert_equal "503 database: Cybertrain::DB::Error", answer(LayeredController.new(ctx), :db)
  assert_equal "503 database: Cybertrain::DB::UniqueViolation", answer(LayeredController.new(ctx), :unique)
  assert_equal "410 out of stock: Shop::Backordered", answer(LayeredController.new(ctx), :backordered)
  assert_equal "422 argument: Shop::BadQuantity", answer(LayeredController.new(ctx), :quantity)
  assert_equal "500 runtime: FrozenError", answer(LayeredController.new(ctx), :frozen)
  assert_equal "404 index: KeyError", answer(LayeredController.new(ctx), :key)
  assert_equal "502 system: Errno::ENOENT", answer(LayeredController.new(ctx), :enoent)
  assert_equal "400 query: SpinelHttp::QueryTooDeep", answer(LayeredController.new(ctx), :too_deep)
  assert_equal "500 standard: StandardError", answer(LayeredController.new(ctx), :standard)
end

test "a parent's handler of a nearer class wins over the subclass's farther one" do
  assert_equal "503 parent database: Cybertrain::DB::UniqueViolation", answer(ChildController.new(ctx), :unique)
  assert_equal "500 child standard: RuntimeError", answer(ChildController.new(ctx), :runtime)
end

test "exact: true takes its class and lets a subclass through" do
  assert_equal "500 exactly standard: StandardError", answer(ExactController.new(ctx), :standard)
  assert_equal "503 exactly database", answer(ExactController.new(ctx), :db)
  msg = assert_raises("Cybertrain::DB::UniqueViolation") { answer(ExactController.new(ctx), :unique) }
  assert_equal "UNIQUE constraint failed: items.slug", msg
  msg = assert_raises("RuntimeError") { answer(ExactController.new(ctx), :runtime) }
  assert_equal "plain runtime", msg
end

class RenderedController < Cybertrain::Controller
  def controller_path = "rendered"
  rescue_from StandardError, with: :oops
  rescue_from Shop::Backordered, with: :again

  def run_callback(name)
    case name
    when :oops then render(plain: "sorry", status: 500)
    when :again then raise(rescued_exception)
    else super
    end
  end

  def half(kind)
    render plain: "half"
    Raising.raise_kind(kind)
  end
end

test "the exception whose handler raises another is in the log" do
  sink = StringIO.new
  saved = Cybertrain.logger
  Cybertrain.logger = Cybertrain::Logger.new(sink)
  assert_raises("Cybertrain::DoubleRenderError") do
    RenderedController.new(ctx).process(:half) { |x| x.half(:runtime) }
  end
  assert_includes sink.string, "ERROR RuntimeError: plain runtime (its rescue_from handler raised "
  assert_includes sink.string, "DoubleRenderError, raised at "
  assert_includes sink.string, "controller_rescue_ancestry.rb:"
  # One that raises the same again has not hidden it.
  sink = StringIO.new
  Cybertrain.logger = Cybertrain::Logger.new(sink)
  assert_raises("Shop::Backordered") { RenderedController.new(ctx).process(:half) { |x| x.half(:backordered) } }
  assert_equal "", sink.string
  Cybertrain.logger = saved
end

test "ExceptionLineage names a class's chain up to Exception" do
  assert_equal "Cybertrain::DB::UniqueViolation < Cybertrain::DB::KeyViolation < Cybertrain::DB::Error < Cybertrain::RecordError < " \
               "StandardError < Exception",
               Cybertrain::ExceptionLineage.chain_names(Cybertrain::DB::UniqueViolation).join(" < ")
  assert_equal "Shop::BadQuantity < ArgumentError < StandardError < Exception",
               Cybertrain::ExceptionLineage.chain_names(Shop::BadQuantity).join(" < ")
  assert_equal "Errno::ENOENT < SystemCallError < StandardError < Exception",
               Cybertrain::ExceptionLineage.chain_names(Errno::ENOENT).join(" < ")
end

Cybertrain::Test.run!
