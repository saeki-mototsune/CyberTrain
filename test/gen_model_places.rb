require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/generator"

# Which class of app/models reads which table (docs/design.md D276), and what
# gen refuses of it. test/model_places.rb runs the generated models of
# test/fixtures/gen_namespaced_models. Text only: CRuby-portable.
include Cybertrain::Gen

def schema
  Cybertrain::Schema.define do |s|
    s.create_table("accounts") { |t| t.string "name" }
    s.create_table("account_imports") { |t| t.string "label" }
    s.create_table("imports") { |t| t.string "label" }
    s.create_table("feeds_sources") { |t| t.string "label" }
    s.create_table("sources") { |t| t.string "label" }
    s.create_table("rooms") { |t| t.string "type" }
  end
  Cybertrain::Schema.current
end

# The places of each file, given as its name and its source in turn.
def places_of(files)
  places = ModelPlace.none
  files.each do |file, source|
    ModelPlaces.places_in("app/models/#{file}", source).each { |place| places << place }
  end
  ModelPlaces.settle(places)
  places
end

# "accounts=Account" of each table with a class.
def named(files)
  definition = schema
  ModelPlaces.name_tables(definition, places_of(files))
  definition.tables.reject { |table| table.model_class == "" }.map { |table| "#{table.name}=#{table.model_class}" }
end

def refusal(files)
  places = places_of(files)
  ModelPlaces.name_tables(schema, places)
  ModelPlaces.classes_opened(places, Array.new(0) { "" })
  "none"
rescue ArgumentError => e
  e.message
end

ACCOUNT = "class Account < ApplicationRecord\nend\n"

test "a class in a model has the model's name before its table, one in a module has not" do
  assert_equal ["account_imports=Account::Import", "accounts=Account"],
               named({ "account.rb" => ACCOUNT, "account/import.rb" => "class Account::Import < ApplicationRecord\nend\n" })
  assert_equal ["imports=Old::Import"], named({ "old/import.rb" => "module Old\n  class Import < ApplicationRecord\n  end\nend\n" })
end

test "a module's table_name_prefix, in any of its files, and a class's table_name" do
  source = "module Feeds\n  class Source < ApplicationRecord\n  end\nend\n"
  assert_equal ["sources=Feeds::Source"], named({ "feeds/source.rb" => source })
  ["def self.table_name_prefix = \"feeds_\"", "def self.table_name_prefix\n    \"feeds_\"\n  end"].each do |prefix|
    assert_equal ["feeds_sources=Feeds::Source"],
                 named({ "feeds.rb" => "module Feeds\n  #{prefix}\nend\n", "feeds/source.rb" => source })
  end
  ["\"imports\"", "'imports'", ":imports", "\"imports\".freeze"].each do |name|
    assert_equal ["imports=Load"], named({ "load.rb" => "class Load < ApplicationRecord\n  self.table_name = #{name}\nend\n" })
  end
end

test "a class without a superclass is a model outside every module only" do
  assert_equal ["accounts=Account"],
               named({ "account.rb" => "class Account\nend\n", "feeds/source.rb" => "class Feeds::Source\nend\n" })
end

test "a subclass of a model shares its table" do
  files = { "room.rb" => "class Room < ApplicationRecord\nend\n", "rooms/open.rb" => "class Rooms::Open < Room\nend\n" }
  assert_equal ["rooms=Room"], named(files)
  assert_equal [:model, :sti], places_of(files).map { |place| place.place_kind }
end

test "a name that is worked out is refused at its line" do
  assert_equal "app/models/load.rb:2: table_name of Load: gen needs the name to write the model's queries; write it as " \
               "a String: self.table_name = \"...\"",
               refusal({ "load.rb" => "class Load < ApplicationRecord\n  self.table_name = \"\#{PREFIX}loads\"\nend\n" })
  assert_equal "app/models/feeds.rb:2: table_name_prefix of Feeds: gen needs the name to write the model's queries; write " \
               "it as a String: self.table_name_prefix = \"...\"",
               refusal({ "feeds.rb" => "module Feeds\n  def self.table_name_prefix = PREFIX\nend\n" })
  assert_equal "app/models/feeds.rb:2: gen reads no table_name_suffix; write the table in each model it is for: " \
               "self.table_name = \"...\"",
               refusal({ "feeds.rb" => "module Feeds\n  def self.table_name_suffix = \"_x\"\nend\n" })
end

test "two models of one table, and a table whose own class reads another, are refused" do
  two = { "account.rb" => ACCOUNT, "client.rb" => "class Client < ApplicationRecord\n  self.table_name = \"accounts\"\nend\n" }
  assert_equal "app/models/client.rb:1: Client and Account (app/models/account.rb:1) are both models of the table " \
               "accounts; gen writes one model a table, so keep one of them", refusal(two)
  taken = { "account.rb" => "class Account < ApplicationRecord\n  self.table_name = \"rooms\"\nend\n" }
  assert_equal "app/models/account.rb:1: Account reads another table than accounts, and gen writes a model for each table " \
               "of db/schema.rb; give accounts a class with self.table_name = \"accounts\"", refusal(taken)
end

test "a model that Ruby could not load in its place is refused" do
  base = "class Account::Base < ApplicationRecord\n  self.abstract_class = true\nend\n"
  assert_equal "app/models/account/base.rb:1: Account::Base is an abstract class in the model Account, which is loaded " \
               "after it; give it a module of its own", refusal({ "account.rb" => ACCOUNT, "account/base.rb" => base })
  held = { "sync.rb" => "class Sync < Struct.new(:a)\nend\n",
           "sync/import.rb" => "class Sync::Import < ApplicationRecord\nend\n" }
  assert_equal "app/models/sync/import.rb:1: Sync::Import stands in Sync (app/models/sync.rb:1), a class of the application " \
               "with a superclass, which is loaded after the models; move the model out of it", refusal(held)
end

Cybertrain::Test.run!
