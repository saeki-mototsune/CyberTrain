require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"

# has_secure_token (docs/design.md D124) on a model in the shape
# gen/models writes, with the regenerate_token line the emitter adds for
# `has_secure_token :token` (test/gen_models.rb checks that line). SQLite
# is FFI, so the snapshot comes from the compiled binary (spikes/NOTES.md
# rule 23).

class ApiKeyRelation < Cybertrain::Relation
  def where(h) = (add_where(h); self)

  def first
    r = first_row
    return nil if r.nil?

    ApiKey.from_row(r)
  end

  def find_by(h) = where(h).first
end

class ApiKey < Cybertrain::Model
  def self.table_name = "api_keys"
  def self.column_names = ["id", "name", "token", "long_token"]
  def model_name = "ApiKey"

  attr_accessor :name, :token, :long_token

  def initialize(attrs = {})
    super()
    @name = ""
    @token = nil
    @long_token = nil
    assign_attributes(attrs)
  end

  def self.from_row(row)
    rec = ApiKey.new(Cybertrain::Model::NO_ATTRIBUTES)
    rec.load_row(row)
    rec
  end

  def load_row(row)
    set_id(Cybertrain::Cast.int(row["id"]))
    @name = Cybertrain::Cast.str(row["name"])
    @token = Cybertrain::Cast.str_or_nil(row["token"])
    @long_token = Cybertrain::Cast.str_or_nil(row["long_token"])
    mark_persisted!
    nil
  end

  def read_attribute(name)
    case name
    when :id then @id
    when :name then @name
    when :token then @token
    when :long_token then @long_token
    else nil
    end
  end

  def write_attribute(name, value)
    case name
    when :name then @name = Cybertrain::Cast.str(value)
    when :token then @token = Cybertrain::Cast.str_or_nil(value)
    when :long_token then @long_token = Cybertrain::Cast.str_or_nil(value)
    end
    nil
  end

  def assign_attributes(attrs)
    attrs.each { |k, v| write_attribute(k.to_s.to_sym, v) }
    self
  end

  def to_row
    {
      "name" => Cybertrain::Cast.to_sql(@name),
      "token" => Cybertrain::Cast.to_sql(@token),
      "long_token" => Cybertrain::Cast.to_sql(@long_token)
    }
  end

  def self.all = ApiKeyRelation.new("api_keys")
  def self.find_by(h) = all.find_by(h)

  def self.create(attrs = {})
    rec = ApiKey.new(attrs)
    rec.save
    rec
  end

  def read_association(name) = nil
  def call_view_method(name) = nil

  # What gen writes for the two has_secure_token lines below.
  def regenerate_token = regenerate_secure_token(:token)
  def regenerate_long_token = regenerate_secure_token(:long_token)
end

class ApiKey
  has_secure_token
  has_secure_token :long_token, length: 36
end

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with do |c|
  c.exec_script("CREATE TABLE api_keys (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, " \
                "token TEXT UNIQUE, long_token TEXT UNIQUE);")
end

def base58?(text)
  text.each_char.all? { |ch| Cybertrain::Crypto::BASE58_ALPHABET.include?(ch) }
end

test "a new record gets a Base58 token of the declared length before it is created" do
  key = ApiKey.create(name: "ci")
  assert_equal 24, key.token.to_s.size
  assert_equal 36, key.long_token.to_s.size
  assert base58?(key.token.to_s)
  assert base58?(key.long_token.to_s)
  assert_equal key.id, ApiKey.find_by(token: key.token).id
  refute key.token == ApiKey.create(name: "other").token
end

test "a token given before create is kept; regenerate_<attribute> saves a new one" do
  key = ApiKey.create(name: "given", token: "abcdefghijklmnopqrstuvwx")
  assert_equal "abcdefghijklmnopqrstuvwx", key.token
  old_long = key.long_token.to_s
  key.regenerate_long_token
  refute old_long == key.long_token.to_s
  assert_equal 36, key.long_token.to_s.size
  assert_equal key.long_token, ApiKey.find_by(name: "given").long_token
  key.regenerate_token
  assert_equal 24, key.token.to_s.size
  assert_equal key.token, ApiKey.find_by(name: "given").token
end

test "has_secure_token refuses a short length and another on:" do
  message = assert_raises(ArgumentError) { ApiKey.has_secure_token(:name, length: 10) }
  assert_equal "has_secure_token: length 10 is under 24", message
  message = assert_raises(ArgumentError) { ApiKey.has_secure_token(:name, on: :initialize) }
  assert_equal "has_secure_token: on: :initialize is not supported (only :create)", message
  assert_equal 24, Cybertrain::Model.generate_unique_secure_token.size
  assert_equal 30, Cybertrain::Crypto.base58(30).size
end

Cybertrain::Test.run!
