require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/model"

# What a model's own as_json or to_json hides never goes out, however that
# method is written and wherever the record stands (docs/design.md D270):
# every spelling of the options, with and without super, at the top of
# `render json:` (Cybertrain::RenderJson), in a Hash, a list and an include:,
# by to_json and by JSON.generate, with each of render's options. What cannot
# be written raises; the table printed at the end says which.
#
# cybertrain/model links SQLite through FFI, so the snapshot comes from the
# compiled binary (spikes/NOTES.md rule 23).

class HushBase < Cybertrain::Model
  def initialize(id)
    super()
    set_id(id)
    mark_persisted!
  end

  def model_name = "Hush"
  def self.column_names = ["id", "name", "secret"]

  def read_attribute(name)
    case name
    when :id then @id
    when :name then "Ann"
    when :secret then "hushed"
    end
  end

  def attribute_or_method?(name) = [:id, :name, :secret].include?(name)
end

# No method of its own: everything goes out.
class HushNone < HushBase
end

# An object with as_json, held by some of the answers below.
HushToken = Struct.new(:name, :secret) do
  def as_json(*) = { "name" => name }
end

class HushAsKeywordsSuper < HushBase
  def as_json(only: [], except: [], methods: [], include: [])
    super(only: only, except: Cybertrain::Model.json_names(except) + ["secret"], methods: methods, include: include)
  end
end

class HushAsKeywords < HushBase
  def as_json(only: [], except: [], methods: [], include: []) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushAsSplatSuper < HushBase
  def as_json(**options) = super(**options, except: [:secret])
end

class HushAsSplat < HushBase
  def as_json(**_options) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushAsHashSuper < HushBase
  def as_json(options = {}) = super(options.merge(except: [:secret]))
end

class HushAsHash < HushBase
  def as_json(_options = {}) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushAsNilSuper < HushBase
  def as_json(options = nil) = super((options || {}).merge(except: [:secret]))
end

class HushAsNil < HushBase
  def as_json(_options = nil) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushAsArgsSuper < HushBase
  def as_json(*args) = super((args.first || {}).merge(except: [:secret]))
end

class HushAsArgs < HushBase
  def as_json(*_args) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushAsWantedSuper < HushBase
  def as_json(options) = super(options.merge(except: [:secret]))
end

class HushAsWanted < HushBase
  def as_json(_options) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushAsBesideSuper < HushBase
  def as_json(options = nil) = super(options, except: [:secret])
end

class HushAsNothingSuper < HushBase
  def as_json = super(except: [:secret])
end

class HushAsNothing < HushBase
  def as_json = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushAsAllow < HushBase
  def as_json(options = nil) = super({ only: [:id] }.merge(options || {}))
end

class HushAsAllowSplat < HushBase
  def as_json(**options) = super(**{ only: [:id] }.merge(options))
end

class HushToKeywordsSuper < HushBase
  def to_json(only: [], except: [], methods: [], include: [])
    super(only: only, except: Cybertrain::Model.json_names(except) + ["secret"], methods: methods, include: include)
  end
end

class HushToKeywords < HushBase
  def to_json(only: [], except: [], methods: [], include: []) = "{\"id\":#{id}}"
end

class HushToSplatSuper < HushBase
  def to_json(**options) = super(**options, except: [:secret])
end

class HushToSplat < HushBase
  def to_json(**_options) = "{\"id\":#{id}}"
end

class HushToHashSuper < HushBase
  def to_json(options = {}) = super(options.merge(except: [:secret]))
end

class HushToHash < HushBase
  def to_json(_options = {}) = "{\"id\":#{id}}"
end

class HushToNilSuper < HushBase
  def to_json(options = nil) = super((options || {}).merge(except: [:secret]))
end

class HushToNil < HushBase
  def to_json(_options = nil) = "{\"id\":#{id}}"
end

class HushToArgsSuper < HushBase
  def to_json(*args) = super((args.first || {}).merge(except: [:secret]))
end

class HushToArgs < HushBase
  def to_json(*_args) = "{\"id\":#{id}}"
end

class HushToWantedSuper < HushBase
  def to_json(options) = super(options.merge(except: [:secret]))
end

class HushToWanted < HushBase
  def to_json(_options) = "{\"id\":#{id}}"
end

class HushToBesideSuper < HushBase
  def to_json(options = nil) = super(options, except: [:secret])
end

class HushToNothingSuper < HushBase
  def to_json = super(except: [:secret])
end

class HushToNothing < HushBase
  def to_json = "{\"id\":#{id}}"
end

class HushToAllow < HushBase
  def to_json(options = nil) = super({ only: [:id] }.merge(options || {}))
end

class HushToAllowSplat < HushBase
  def to_json(**options) = super(**{ only: [:id] }.merge(options))
end

# What is asked for and allowed: nothing, where the hidden column is asked for.
class HushAsBoth < HushBase
  def as_json(only: [:id, :name], **options) = super(only: Array(only) & [:id, :name], **options)
end

class HushAsBothHash < HushBase
  def as_json(options = {}) = super(options.merge(only: Array(options[:only] || [:id, :name]) & [:id, :name]))
end

class HushToBoth < HushBase
  def to_json(only: [:id, :name], **options) = super(only: Array(only) & [:id, :name], **options)
end

# A to_json that only hands on, as one of an ApplicationRecord may, beside an
# as_json that hides.
class HushOnArgs < HushBase
  def to_json(*args) = super(*args)
end

class HushOnArgsSplat < HushOnArgs
  def as_json(**options) = super(**options, except: [:secret])
end

class HushOnArgsHash < HushOnArgs
  def as_json(options = {}) = super(options.merge(except: [:secret]))
end

class HushOnArgsOwn < HushOnArgs
  def as_json(*) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushOnSplat < HushBase
  def to_json(**options) = super(**options)
end

class HushOnSplatSplat < HushOnSplat
  def as_json(**options) = super(**options, except: [:secret])
end

class HushOnSplatHash < HushOnSplat
  def as_json(options = {}) = super(options.merge(except: [:secret]))
end

class HushOnSplatOwn < HushOnSplat
  def as_json(*) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushOnHash < HushBase
  def to_json(options = {}) = super(options)
end

class HushOnHashSplat < HushOnHash
  def as_json(**options) = super(**options, except: [:secret])
end

class HushOnHashHash < HushOnHash
  def as_json(options = {}) = super(options.merge(except: [:secret]))
end

class HushOnHashOwn < HushOnHash
  def as_json(*) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushOnNil < HushBase
  def to_json(options = nil) = super(options)
end

class HushOnNilSplat < HushOnNil
  def as_json(**options) = super(**options, except: [:secret])
end

class HushOnNilHash < HushOnNil
  def as_json(options = {}) = super(options.merge(except: [:secret]))
end

class HushOnNilOwn < HushOnNil
  def as_json(*) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushOnBare < HushBase
  def to_json(*) = super()
end

class HushOnBareSplat < HushOnBare
  def as_json(**options) = super(**options, except: [:secret])
end

class HushOnBareHash < HushOnBare
  def as_json(options = {}) = super(options.merge(except: [:secret]))
end

class HushOnBareOwn < HushOnBare
  def as_json(*) = { "id" => id, "token" => HushToken.new("t", "hushed") }
end

class HushOwner < HushBase
  def initialize(user)
    super(9)
    @user = user
  end

  def self.column_names = ["id"]
  def attribute_or_method?(name) = [:id, :user].include?(name)
  def read_association(_name) = @user
end

HUSHED = [
  HushAsBoth.new(1), HushAsBothHash.new(1), HushToBoth.new(1),
  HushAsKeywordsSuper.new(1), HushAsKeywords.new(1), HushAsSplatSuper.new(1), HushAsSplat.new(1),
  HushAsHashSuper.new(1), HushAsHash.new(1), HushAsNilSuper.new(1), HushAsNil.new(1), HushAsArgsSuper.new(1),
  HushAsArgs.new(1), HushAsWantedSuper.new(1), HushAsWanted.new(1), HushAsBesideSuper.new(1),
  HushAsNothingSuper.new(1), HushAsNothing.new(1), HushAsAllow.new(1), HushAsAllowSplat.new(1),
  HushToKeywordsSuper.new(1), HushToKeywords.new(1), HushToSplatSuper.new(1), HushToSplat.new(1),
  HushToHashSuper.new(1), HushToHash.new(1), HushToNilSuper.new(1), HushToNil.new(1), HushToArgsSuper.new(1),
  HushToArgs.new(1), HushToWantedSuper.new(1), HushToWanted.new(1), HushToBesideSuper.new(1),
  HushToNothingSuper.new(1), HushToNothing.new(1), HushToAllow.new(1), HushToAllowSplat.new(1),
  HushOnArgsSplat.new(1), HushOnArgsHash.new(1), HushOnArgsOwn.new(1), HushOnSplatSplat.new(1),
  HushOnSplatHash.new(1), HushOnSplatOwn.new(1), HushOnHashSplat.new(1), HushOnHashHash.new(1), HushOnHashOwn.new(1),
  HushOnNilSplat.new(1), HushOnNilHash.new(1), HushOnNilOwn.new(1), HushOnBareSplat.new(1), HushOnBareHash.new(1),
  HushOnBareOwn.new(1)
]

WAYS = ["top", "Hash", "list", "include", "to_json", "JSON.generate", "Array#to_json"]
OPTIONS = ["none", "only", "only the hidden", "except", "root"]

def render_options(name)
  case name
  when "only" then Cybertrain::JsonOptions.new([:id, :name], nil, nil, nil, nil)
  when "only the hidden" then Cybertrain::JsonOptions.new([:secret], nil, nil, nil, nil)
  when "except" then Cybertrain::JsonOptions.new(nil, :name, nil, nil, nil)
  when "root" then Cybertrain::JsonOptions.new(nil, nil, nil, nil, true)
  end
end

def direct(user, option)
  case option
  when "only" then user.to_json(only: [:id, :name])
  when "only the hidden" then user.to_json(only: :secret)
  when "except" then user.to_json(except: :name)
  else user.to_json
  end
end

def included(option)
  case option
  when "only" then { user: { only: [:id, :name] } }
  when "only the hidden" then { user: { only: [:secret] } }
  when "except" then { user: { except: :name } }
  else :user
  end
end

def written(user, way, option)
  case way
  when "top" then Cybertrain::RenderJson.json_text(user, render_options(option))
  when "Hash" then Cybertrain::RenderJson.json_text({ id: user, name: 1 }, render_options(option))
  when "list" then Cybertrain::RenderJson.json_text([user], render_options(option))
  when "include"
    options = Cybertrain::JsonOptions.new(nil, nil, nil, included(option), nil)
    Cybertrain::RenderJson.json_text(HushOwner.new(user), options)
  when "to_json" then direct(user, option)
  when "JSON.generate" then JSON.generate({ "a" => user })
  else [user].to_json
  end
end

def refused?(user, way, option)
  text = written(user, way, option)
  # An allowlist that the caller's own only: takes the place of, as in Rails;
  # and a to_json called with only: itself, whose `super(only: [])` is taken
  # for a default handed on: every column (rule json-empty-only).
  allow = user.class.name.include?("Allow") || (user.is_a?(HushToBoth) && way == "to_json")
  if text.include?("hushed") && !(allow && option == "only the hidden")
    raise "#{user.class.name} #{way} #{option} sends the hidden column: #{text}"
  end
  raise "#{user.class.name} #{way} #{option}: #{text}" if text.include?("#<")
  if option != "only the hidden" && !text.include?("\"id\":1") && !(way == "Hash" && option == "except")
    raise "#{user.class.name} #{way} #{option} lost the id: #{text}"
  end
  false
rescue ArgumentError
  true
end

test "a column that the model's own method hides is never sent" do
  HUSHED.each do |user|
    WAYS.each do |way|
      refused = OPTIONS.select { |option| refused?(user, way, option) }
      # CRuby hands a to_json without parameters the state, Spinel calls it
      # without; neither sends the column.
      next if refused.empty? || (way.end_with?("generate", "Array#to_json") && user.class.name.include?("ToNothing"))

      puts "#{user.class.name} #{way} raises: #{refused.size == OPTIONS.size ? "always" : refused.join(", ")}"
    end
  end
  assert HUSHED.size > 40
end

test "a model without a method of its own is written whole, everywhere" do
  whole = %({"id":1,"name":"Ann","secret":"hushed"})
  user = HushNone.new(1)
  assert_equal whole, written(user, "top", "none")
  assert_equal whole, written(user, "to_json", "none")
  assert_equal %({"a":#{whole}}), written(user, "JSON.generate", "none")
  assert_equal "[#{whole}]", written(user, "Array#to_json", "none")
  assert_equal %({"secret":"hushed"}), written(user, "to_json", "only the hidden")
end

test "options that were not given leave the model's own allowlist alone" do
  user = HushAsAllow.new(1)
  assert_equal %({"hush":{"id":1}}), written(user, "top", "root")
  assert_equal "{}", user.to_json(except: :id)
  assert_equal %({"id":1}), user.to_json(only: [])
  assert_equal %({"id":1}), HushToAllow.new(1).to_json({ except: [], methods: nil })
end

test "a Hash of options and keywords beside it both count" do
  user = HushNone.new(1)
  assert_equal %({"name":"Ann"}), user.to_json({ except: [:id] }, except: [:secret])
  assert_equal %({"id":1}), user.to_json({ only: [:id, :name] }, only: [:id, :secret])
  assert_equal "{}", user.to_json({ only: [:id] }, only: [:secret])
  assert_equal "{}", user.to_json({ only: [] })
  assert_equal %({"id":1}), user.to_json({ "only" => ["id"] })
  puts assert_raises("ArgumentError") { user.to_json(exclude: :secret) }
  puts assert_raises("ArgumentError") { user.as_json([:id]) }
  puts assert_raises("ArgumentError") { JSON.generate(HushToHashSuper.new(1)) }
end

class HushHolder < HushBase
  def as_json(*)
    { "token" => HushToken.new("t", "hushed"), "at" => DateTime.new(2026, 1, 2, 3, 4, 5), "on" => Date.new(2026, 1, 2),
      "range" => (1..2), "user" => HushAsHashSuper.new(2), "sum" => 0.0 / 0.0 }
  end
end

test "what an own as_json holds is written by to_json as by render json:" do
  text = %({"token":{"name":"t"},"at":"2026-01-02T03:04:05.000+00:00","on":"2026-01-02","range":"1..2",) +
         %("user":{"id":2,"name":"Ann"},"sum":null})
  assert_equal text, HushHolder.new(1).to_json
  assert_equal text, written(HushHolder.new(1), "top", "none")
  assert_equal %({"a":#{text}}), written(HushHolder.new(1), "JSON.generate", "none")
end

Cybertrain::Test.run!
