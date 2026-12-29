require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"

# What `render json:` writes (docs/design.md D271), against what Rails 8.1
# writes for the same value. The models are hand-written in the shape the
# generator emits.
#
# cybertrain/controller links SQLite through FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).

class JsonAuthor < Cybertrain::Model
  def initialize(id, name)
    super()
    set_id(id)
    mark_persisted!
    @name = name
  end

  def model_name = "JsonAuthor"
  def self.column_names = ["id", "name", "password_digest"]

  def read_attribute(name)
    case name
    when :id then @id
    when :name then @name
    when :password_digest then "digest-secret"
    end
  end

  def attribute_or_method?(name) = [:id, :name, :password_digest, :called, :latest].include?(name)

  def call_view_method(name)
    case name
    when :called then "Ms #{@name}"
    end
  end

  def read_association(name)
    case name
    when :latest then JsonArticle.new(4, "Four")
    end
  end

  # An application that keeps the digest out of its answers.
  def as_json(only: [], except: [], methods: [], include: [])
    super(only: only, except: Cybertrain::Model.json_names(except) + ["password_digest"], methods: methods,
          include: include)
  end
end

class JsonArticle < Cybertrain::Model
  def initialize(id, title)
    super()
    set_id(id)
    mark_persisted! if id > 0
    @title = title
  end

  def model_name = "JsonArticle"
  def self.column_names = ["id", "title", "rating", "created_at"]

  def read_attribute(name)
    case name
    when :id then @id
    when :title then @title
    when :rating then 1.5
    when :created_at then Time.at(0).utc
    end
  end

  def attribute_or_method?(name) = [:id, :title, :rating, :created_at, :shout, :author, :editor].include?(name)

  def call_view_method(name)
    case name
    when :shout then "#{@title}!"
    end
  end

  def read_association(name)
    case name
    when :author then JsonAuthor.new(3, "Ann")
    when :editor then [JsonAuthor.new(5, "Eve")]
    end
  end
end

class JsonArticleRelation < Cybertrain::Relation
  def to_a = [JsonArticle.new(1, "One"), JsonArticle.new(2, "Two")]
end

# Four ways to leave a column out by to_json: in the class, in a superclass
# (an ApplicationRecord), in a concern, and by the framework's own.
class JsonSecret < Cybertrain::Model
  def initialize(id)
    super()
    set_id(id)
    mark_persisted!
  end

  def self.column_names = ["id", "name", "password_digest"]

  def read_attribute(name)
    case name
    when :id then @id
    when :name then "Ann"
    when :password_digest then "digest-secret"
    end
  end

  def attribute_or_method?(name) = [:id, :name, :password_digest, :shout, :friend, :friends].include?(name)
  def call_view_method(_name) = "ANN"

  def read_association(name)
    case name
    when :friend then JsonSecretUser.new(2)
    when :friends then [JsonSecretUser.new(2), JsonSecretInModule.new(3)]
    end
  end
end

class JsonSecretUser < JsonSecret
  def model_name = "JsonSecretUser"
  def to_json(*_options) = JSON.generate({ "id" => id, "name" => read_attribute(:name) })
end

class JsonSecretAdmin < JsonSecretUser
  def model_name = "JsonSecretAdmin"
end

module JsonHidden
  def to_json(*_options) = "{\"id\":#{id},\"hidden\":true}"
end

class JsonSecretInModule < JsonSecret
  include JsonHidden

  def model_name = "JsonSecretInModule"
end

class JsonSecretSuper < JsonSecret
  def model_name = "JsonSecretSuper"
  def to_json(*_options) = super(except: [:password_digest], include: :friend)
end

class JsonSecretEndless < JsonSecret
  def model_name = "JsonSecretEndless"
  def to_json(*_options) = super(only: :id, include: :friend)
  def read_association(_name) = JsonSecretEndless.new(id + 1)
end

class JsonSecretList < JsonSecret
  def model_name = "JsonSecretList"
  def to_json(*_options) = "[1,2]"
end

# An own as_json beside a to_json that only calls super, as one of an
# ApplicationRecord may.
class JsonSecretRecord < JsonSecret
  def to_json(*options) = super(*options)
end

class JsonSecretBeside < JsonSecretRecord
  def model_name = "JsonSecretBeside"
  def as_json(options = {}) = super(options.merge(except: [:password_digest])).merge("at" => Time.at(0).utc)
end

class JsonSecretInOne < JsonSecret
  def model_name = "JsonSecretInOne"
  def to_json(**options) = super(**options)
  def as_json(**_options) = { "id" => id, "on" => Date.new(2026, 1, 2), "friend" => JsonSecretUser.new(2) }
end

# The two disagree.
class JsonSecretTwo < JsonSecret
  def model_name = "JsonSecretTwo"
  def to_json(*_options) = "{\"to\":#{id}}"
  def as_json(*_options) = { "as" => id }
end

# Rails' own spellings: the options as a Hash.
class JsonSecretHash < JsonSecret
  def model_name = "JsonSecretHash"
  def to_json(options = {}) = super(options.merge(except: [:password_digest]))
end

class JsonSecretWants < JsonSecret
  def model_name = "JsonSecretWants"
  def to_json(options) = super(options.merge(only: [:id]))
end

# A column named like a method that every object has.
class JsonSecretPayment < JsonSecret
  def self.column_names = ["id", "method", "password_digest"]
  def model_name = "JsonSecretPayment"
  def method = "card"
  def read_attribute(name) = name == :method ? "card" : super
  def read_association(_name) = JsonSecretPaid.new(9)
end

class JsonSecretPaid < JsonSecretPayment
  def model_name = "JsonSecretPaid"
  def to_json(*_options) = "{\"paid\":\"#{method}\"}"
end

JsonShadow = Struct.new(:method, :class, :hash)
JsonShadowOwn = Struct.new(:method, :class) do
  def to_json(*_options) = "{\"own\":\"#{method}\"}"
end

class JsonWants
  def to_json(options) = "{\"wants\":#{options.size}}"
end

class JsonBoth
  def to_json(*_options) = "{\"to\":1}"
  def as_json(*_options) = { "as" => 1 }
end

JsonOwnPoint = Struct.new(:x) do
  def to_json(*_options) = "{\"own\":#{x}}"
end

class JsonAnswersController < Cybertrain::Controller
  def controller_path = "json"

  def answer(form)
    one = JsonArticle.new(1, "One")
    all = JsonArticleRelation.new("json_articles")
    case form
    when "record" then render json: one
    when "relation" then render json: all
    when "list" then render json: [one]
    when "empty list" then render json: []
    when "nil" then render json: nil
    when "true" then render json: true
    when "number" then render json: 5
    when "text" then render json: "{\"sent\":\"as it is\"}"
    when "hash" then render json: { title: "x", "n" => 1, state: :open, none: nil, list: [1, "a", nil] }
    when "nested" then render json: { article: one, all: all, page: { rows: [one] } }, only: [:article, :id, :page]
    when "nested whole" then render json: { ok: true, article: one, authors: [JsonAuthor.new(3, "Ann")] }
    when "times" then render json: { at: Time.at(0).utc, on: Date.new(2026, 1, 2), bad: 0.0 / 0.0, float: 1.0 }
    when "safe" then render json: { html: Cybertrain::SafeString.new("<b>") }
    when "digest" then render json: JsonAuthor.new(3, "Ann")
    when "digest only" then render json: JsonAuthor.new(3, "Ann"), only: [:id, :name]
    when "digest list" then render json: [JsonAuthor.new(3, "Ann")]
    else options(form, one, all)
    end
  end

  def options(form, one, all)
    case form
    when "only" then render json: one, only: [:id, :title]
    when "only one" then render json: one, only: :title
    when "only none" then render json: one, only: []
    when "except" then render json: all, except: [:rating, :created_at]
    when "methods" then render json: one, only: :id, methods: [:shout]
    when "include" then render json: one, only: :id, include: :author
    when "include options" then render json: one, only: :id, include: { author: { only: [:name] } }
    when "include list" then render json: one, only: :id, include: [{ author: { only: [:name] } }]
    when "include none" then render json: one, only: :id, include: { author: { only: [] } }
    when "include none methods" then render json: one, only: [], include: { author: { only: [], methods: [:called] } }
    when "include none in list" then render json: [one], only: [], include: [{ editor: { only: [], methods: :called } }]
    when "include none deep"
      deep = { latest: { only: [], methods: [:shout], include: { author: { only: [] } } } }
      render json: one, only: [], methods: [:shout], include: { author: { only: [], include: deep } }
    when "root" then render json: one, only: :id, root: true
    when "root name" then render json: one, only: :id, root: "post"
    when "errors" then render json: wrong.errors, status: :unprocessable_entity
    when "errors in hash" then render json: { errors: wrong.errors }, status: :unprocessable_entity
    when "messages" then render json: { errors: wrong.errors.full_messages }, status: :unprocessable_entity
    when "own" then render json: { "a" => JsonPrice.new(5) }
    when "object" then render json: { "a" => DoubleJson.new }
    when "exception" then render_error
    when "ranges" then render json: { "a" => (1..3), "b" => (1...3), "c" => ("a".."c") }
    when "range" then render json: (1..3)
    when "enumerable" then render json: { "a" => JsonBag.new([1, "b", :c]), "r" => JsonBag.new([one]) }, only: [:a, :r, :id]
    when "struct" then render json: [JsonPoint.new(1, Time.at(0).utc), JsonPoint.new(one, 2..3)], only: [:x, :at, :id]
    when "struct only" then render json: JsonPoint.new(1, 2), only: [:x]
    when "to_json" then render json: { "a" => JsonOwn.new, "b" => [JsonOwn.new] }
    when "to_json alone" then render json: JsonOwn.new
    end
  end

  def secrets(form)
    user = JsonSecretUser.new(1)
    case form
    when "top" then render json: user
    when "in a Hash" then render json: { user: user, deep: { user: user } }
    when "in a list" then render json: [user, JsonSecretAdmin.new(4), JsonSecretInModule.new(3)]
    when "superclass" then render json: JsonSecretAdmin.new(4)
    when "concern" then render json: JsonSecretInModule.new(3)
    when "super" then render json: JsonSecretSuper.new(5)
    when "include" then render json: JsonSecret.new(6), except: :password_digest, include: [:friend, :friends]
    when "include options"
      render json: JsonSecret.new(6), only: :id, include: { friend: { except: :id, methods: :shout }, friends: { only: [] } }
    when "only" then render json: user, only: [:name, :password_digest]
    when "options" then render json: [user], except: :name, methods: :shout, include: :friend, root: true
    when "list" then render json: { "a" => JsonSecretList.new(7) }
    when "back" then render json: JsonSecretEndless.new(8)
    when "beside" then render json: JsonSecretBeside.new(1)
    when "beside, options" then render json: JsonSecretBeside.new(1), only: [:id, :at]
    when "beside in" then render json: { u: JsonSecretBeside.new(1), l: [JsonSecretInOne.new(2)] }
    when "in one" then render json: JsonSecretInOne.new(2)
    when "two" then render json: JsonSecretTwo.new(3)
    when "two in" then render json: [JsonSecretTwo.new(3), { "a" => JsonSecretTwo.new(4) }, JsonBoth.new]
    when "Hash options" then render json: JsonSecretHash.new(1)
    when "Hash options in" then render json: [JsonSecretHash.new(1), JsonSecretWants.new(2), JsonWants.new]
    when "wants" then render json: JsonSecretWants.new(2)
    when "payment" then render json: JsonSecretPayment.new(1), except: :password_digest
    when "payment in"
      render json: { "a" => [JsonSecretPayment.new(1), JsonSecretPaid.new(2)] }, except: :password_digest, include: :friend
    when "paid" then render json: JsonSecretPaid.new(2)
    when "shadow" then render json: [JsonShadow.new("card", "btn", 3), JsonShadowOwn.new("cash", "x")]
    when "shadow top" then render json: JsonShadowOwn.new("cash", "x")
    when "both" then render json: JsonBoth.new
    when "own point" then render json: [JsonOwnPoint.new(1)]
    end
  end

  def render_error
    raise ArgumentError, "bad \"x\""
  rescue ArgumentError => e
    render json: { error: e, all: [e] }, status: :bad_request
  end

  def wrong
    article = JsonArticle.new(0, "")
    article.errors.add(:title, "can't be blank")
    article.errors.add(:base, "Nothing works")
    article
  end
end

class DoubleJson
end

class JsonBag
  include Enumerable

  def initialize(items) = (@items = items)

  def each
    @items.each { |item| yield item }
  end
end

class JsonOwn
  def to_json(*_options) = "{\"own\":[1,null]}"
end

JsonPoint = Struct.new(:x, :at)

class JsonPrice
  def initialize(cents) = (@cents = cents)
  def as_json(_options = nil) = { "cents" => @cents }
end

def json_answer(form)
  headers = { "host" => "example.test" }
  c = JsonAnswersController.new(Cybertrain::Context.new(Cybertrain::Request.new("GET", "/json", headers, "")))
  c.process(:index) { |x| x.answer(form) }
  assert_equal "application/json; charset=utf-8", c.response.content_type
  c.response.body
end

def secret_answer(form)
  c = JsonAnswersController.new(Cybertrain::Context.new(Cybertrain::Request.new("GET", "/json", { "host" => "a.test" }, "")))
  c.process(:index) { |x| x.secrets(form) }
  refute c.response.body.include?("digest")
  c.response.body
end

ONE = %({"id":1,"title":"One","rating":1.5,"created_at":"1970-01-01T00:00:00.000Z"})
TWO = %({"id":2,"title":"Two","rating":1.5,"created_at":"1970-01-01T00:00:00.000Z"})

test "a record, a relation and a list of records" do
  assert_equal ONE, json_answer("record")
  assert_equal "[#{ONE},#{TWO}]", json_answer("relation")
  assert_equal "[#{ONE}]", json_answer("list")
  assert_equal "[]", json_answer("empty list")
end

test "plain values; a String is JSON already" do
  assert_equal "null", json_answer("nil")
  assert_equal "true", json_answer("true")
  assert_equal "5", json_answer("number")
  assert_equal %({"sent":"as it is"}), json_answer("text")
  assert_equal %({"title":"x","n":1,"state":"open","none":null,"list":[1,"a",null]}), json_answer("hash")
  assert_equal %({"at":"1970-01-01T00:00:00.000Z","on":"2026-01-02","bad":null,"float":1.0}), json_answer("times")
  assert_equal %({"html":"<b>"}), json_answer("safe")
end

test "records inside Hashes and lists, and the options on the way down" do
  assert_equal %({"ok":true,"article":#{ONE},"authors":[{"id":3,"name":"Ann"}]}), json_answer("nested whole")
  # `only:` chooses the Hash's own keys too, as in Rails.
  assert_equal %({"article":{"id":1},"page":{}}), json_answer("nested")
end

test "only:, except:, methods:, include: and root:" do
  assert_equal %({"id":1,"title":"One"}), json_answer("only")
  assert_equal %({"title":"One"}), json_answer("only one")
  assert_equal "{}", json_answer("only none")
  assert_equal %([{"id":1,"title":"One"},{"id":2,"title":"Two"}]), json_answer("except")
  assert_equal %({"id":1,"shout":"One!"}), json_answer("methods")
  assert_equal %({"id":1,"author":{"name":"Ann"}}), json_answer("include options")
  assert_equal %({"id":1,"author":{"name":"Ann"}}), json_answer("include list")
  assert_equal %({"json_article":{"id":1}}), json_answer("root")
  assert_equal %({"post":{"id":1}}), json_answer("root name")
end

test "only: [] is no column, at every depth" do
  assert_equal %({"id":1,"author":{}}), json_answer("include none")
  assert_equal %({"author":{"called":"Ms Ann"}}), json_answer("include none methods")
  assert_equal %([{"editor":[{"called":"Ms Eve"}]}]), json_answer("include none in list")
  assert_equal %({"shout":"One!","author":{"latest":{"shout":"Four!","author":{}}}}), json_answer("include none deep")
end

test "a column that the model's own as_json leaves out stays out" do
  assert_equal %({"id":3,"name":"Ann"}), json_answer("digest")
  assert_equal %({"id":3,"name":"Ann"}), json_answer("digest only")
  assert_equal %([{"id":3,"name":"Ann"}]), json_answer("digest list")
  # In an `include:` too, where Rails reads the columns.
  assert_equal %({"id":1,"author":{"id":3,"name":"Ann"}}), json_answer("include")
end

test "a model's own to_json is what goes out, wherever the record stands" do
  ann = %({"id":1,"name":"Ann"})
  assert_equal ann, secret_answer("top")
  assert_equal %({"user":#{ann},"deep":{"user":#{ann}}}), secret_answer("in a Hash")
  assert_equal %([#{ann},{"id":4,"name":"Ann"},{"id":3,"hidden":true}]), secret_answer("in a list")
  assert_equal %({"id":4,"name":"Ann"}), secret_answer("superclass")
  assert_equal %({"id":3,"hidden":true}), secret_answer("concern")
  assert_equal %({"id":5,"name":"Ann","friend":{"id":2,"name":"Ann"}}), secret_answer("super")
  assert_equal %({"a":[1,2]}), secret_answer("list")
end

test "a model's own to_json in include:, and with render's options" do
  two = %({"id":2,"name":"Ann"})
  assert_equal %({"id":6,"name":"Ann","friend":#{two},"friends":[#{two},{"id":3,"hidden":true}]}), secret_answer("include")
  assert_equal %({"id":6,"friend":{"name":"Ann","shout":"ANN"},"friends":[{},{}]}), secret_answer("include options")
  assert_equal %({"name":"Ann"}), secret_answer("only")
  assert_equal %([{"json_secret_user":{"id":1,"shout":"ANN","friend":#{two}}}]), secret_answer("options")
end

test "an own to_json that includes its own class ends there, as an include: of Rails does" do
  assert_equal %({"id":8,"friend":{"id":9}}), secret_answer("back")
end

test "to_json goes through the model's own as_json" do
  beside = %({"id":1,"name":"Ann","at":"1970-01-01T00:00:00.000Z"})
  in_one = %({"id":2,"on":"2026-01-02","friend":{"id":2,"name":"Ann"}})
  assert_equal beside, secret_answer("beside")
  assert_equal %({"id":1,"at":"1970-01-01T00:00:00.000Z"}), secret_answer("beside, options")
  assert_equal in_one, secret_answer("in one")
  assert_equal %({"u":#{beside},"l":[#{in_one}]}), secret_answer("beside in")
  assert_equal beside, JsonSecretBeside.new(1).to_json
  assert_equal %({"id":3,"name":"Ann"}), JsonAuthor.new(3, "Ann").to_json
  assert_equal %({"name":"Ann"}), JsonAuthor.new(3, "Ann").to_json(only: [:name, :password_digest])
  assert_equal %({"name":"Ann"}), JsonAuthor.new(3, "Ann").to_json({ only: :name })
end

test "of two that disagree, to_json at the top and as_json inside, as in Rails" do
  assert_equal %({"to":3}), secret_answer("two")
  assert_equal %([{"as":3},{"a":{"as":4}},{"as":1}]), secret_answer("two in")
  assert_equal %({"to":1}), secret_answer("both")
  assert_equal %([{"own":1}]), secret_answer("own point")
end

test "def to_json(options = {}) and def to_json(options)" do
  assert_equal %({"id":1,"name":"Ann"}), secret_answer("Hash options")
  assert_equal %({"id":2}), secret_answer("wants")
  assert_equal %([{"id":1,"name":"Ann"},{"id":2},{"wants":0}]), secret_answer("Hash options in")
end

test "a column or a Struct's member named method, class or hash" do
  assert_equal %({"id":1,"method":"card"}), secret_answer("payment")
  assert_equal %({"paid":"card"}), secret_answer("paid")
  paid = %({"paid":"card"})
  assert_equal %({"a":[{"id":1,"method":"card","friend":#{paid}},{"paid":"card","friend":#{paid}}]}),
               secret_answer("payment in")
  assert_equal %([{"method":"card","class":"btn","hash":3},{"own":"cash"}]), secret_answer("shadow")
  assert_equal %({"own":"cash"}), secret_answer("shadow top")
end

test "a record's errors" do
  assert_equal %({"title":["can't be blank"],"base":["Nothing works"]}), json_answer("errors")
  assert_equal %({"errors":{"title":["can't be blank"],"base":["Nothing works"]}}), json_answer("errors in hash")
  assert_equal %({"errors":["Title can't be blank","Nothing works"]}), json_answer("messages")
end

test "an exception, a Range, a Struct and an Enumerable are written as Rails writes them" do
  assert_equal %({"error":"bad \\"x\\"","all":["bad \\"x\\""]}), json_answer("exception")
  assert_equal %({"a":"1..3","b":"1...3","c":"a..c"}), json_answer("ranges")
  assert_equal %("1..3"), json_answer("range")
  assert_equal %({"a":[1,"b","c"],"r":[{"id":1}]}), json_answer("enumerable")
  assert_equal %([{"x":1,"at":"1970-01-01T00:00:00.000Z"},{"x":{"id":1},"at":"2..3"}]), json_answer("struct")
  assert_equal %({"x":1}), json_answer("struct only")
end

test "an object writes its own as_json or to_json, and is refused without either" do
  assert_equal %({"a":{"own":[1,null]},"b":[{"own":[1,null]}]}), json_answer("to_json")
  assert_equal %({"own":[1,null]}), json_answer("to_json alone")
  assert_equal %({"a":{"cents":5}}), json_answer("own")
  puts assert_raises("ArgumentError") { json_answer("object") }
end

Cybertrain::Test.run!
