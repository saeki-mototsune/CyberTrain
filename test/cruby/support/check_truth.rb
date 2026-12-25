require "json"
require "set"

# Runs in an application under the preview (test/cruby/check_types.rb) and
# says what is so there, for the test to compare what `cybertrain check`
# takes to be so: which methods the models have, what the methods of
# lib/truths.rb give, and which names a template may call on a value.
# Reads {"models": [...], "names": {kind: [...]}} from its input.

$LOAD_PATH.unshift(Dir.pwd)
require "cybertrain"
require "./gen/views"
require "./config/app"
require "./gen/app"
require "./lib/truths"
Cybertrain::DB.connect(Cybertrain::DB::Adapter.connect_target(Cybertrain.config), size: 1)

module Truth
  T = Cybertrain::Template

  # A value as the check writes its Type: [kind, a model or the items].
  def self.kinds(value)
    case value
    when nil then [["nil"]]
    when true, false then [["bool"]]
    when Integer then [["integer"]]
    when Float then [["float"]]
    when BigDecimal then [["decimal"]]
    when Cybertrain::SafeString then [["safe"]]
    when String then [["string"]]
    when Symbol then [["symbol"]]
    when Time then [["time"]]
    when Date then [["date"]]
    when Hash then [["hash"]]
    when Array then [["array", value.flat_map { |item| kinds(item) }.uniq]]
    when Cybertrain::Errors then [["errors"]]
    when Cybertrain::KeysetPage then [["keyset_page"]]
    when Cybertrain::Page then [["page"]]
    when Cybertrain::Model then [["record", value.class.name]]
    when Cybertrain::Relation then [["relation", value.class.name.delete_suffix("Relation")]]
    else [[value.is_a?(Class) ? "class" : "other", value.to_s]]
    end
  end

  # What a method of Truths gives, and nothing it does is kept.
  def self.given(name)
    found = nil
    Cybertrain::Model.transaction do
      found = kinds(Truths.public_send(name))
      raise Cybertrain::DB::Rollback
    end
    found
  rescue StandardError => e
    [["raised", "#{e.class}: #{e.message.lines.first.strip}"]]
  end

  # The names of the kind's list a template calls in vain, with a block and
  # without.
  def self.undefined(value, names)
    names.reject do |name|
      called = "#{value == :turbo_stream ? "turbo_stream" : "x"}.#{name}"
      ["<%= #{called} %>", "<%= #{called} { |one| one } %>"].any? { |text| answers?(value, name, text) }
    end
  end

  # Whether a tag of its own loops over the value.
  def self.loops?(value) = answers?(value, "each", "<% x.each do |one| %><% end %>")

  def self.answers?(value, name, text)
    T::Interpreter.new(Cybertrain::Views.detached_helpers).render(T::Template.parse(text, "truth"), { "x" => value })
    true
  rescue StandardError => e
    !e.message.match?(/undefined method '#{Regexp.escape(name)}'|(?:takes no|without a) block/)
  end

  def self.methods_of(name)
    model = Object.const_get(name)
    relation = Object.const_get("#{name}Relation")
    { "class" => model.methods, "record" => model.instance_methods, "relation" => relation.instance_methods,
      "private" => model.private_instance_methods + relation.private_instance_methods + model.private_methods }
  end
end

input = JSON.parse($stdin.read)
Truths.seed
values = Truths.values
given = Truths.singleton_methods(false).grep(/\d/).to_h { |name| [name, Truth.given(name)] }
puts JSON.generate(
  "methods" => input["models"].to_h { |name| [name, Truth.methods_of(name)] }, "given" => given,
  "loops" => values.to_h { |kind, value| [kind, Truth.loops?(value)] },
  "undefined" => input["names"].to_h { |kind, names| [kind, Truth.undefined(values.fetch(kind), names)] }
)
