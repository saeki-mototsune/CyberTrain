require "stringio"
require "cybertrain/test"
require "cybertrain/job"

# Cybertrain::Job::Arguments (docs/design.md D290): a job's arguments as the
# row's JSON and back, without a model (test/gen_jobs_compiles.rb has the
# records and the generated half).
Arguments = Cybertrain::Job::Arguments

def round(value)
  Arguments.load_payload(Arguments.payload("SomeJob", [value]), true)[0]
end

test "values come back as they were, with their type" do
  [nil, true, false, 3, 1.5, "text", :owner, [1, [:a, nil]], Date.new(2027, 1, 2), 1..3, 1...3].each do |value|
    back = round(value)
    assert_equal value.inspect, back.inspect
    assert_equal value.class.name, back.class.name
  end
  time = Time.at(1_798_761_600, 123_456)
  assert_equal [time.to_i, 123_456], [round(time).to_i, round(time).usec]
end

test "a Hash keeps which keys were Symbols, also inside another" do
  assert_equal({ a: 1, "b" => { c: [:d] } }.inspect, round({ a: 1, "b" => { c: [:d] } }).inspect)
  assert_equal "{}", round({}).inspect
end

test "the payload is Active Job's JSON" do
  assert_equal "{\"job_class\":\"SomeJob\",\"arguments\":[1,{\"at\":{\"_aj_serialized\":\"ActiveJob::Serializers::DateSerializer\"," \
               "\"value\":\"2027-01-02\"},\"_aj_symbol_keys\":[\"at\"]}]}",
               Arguments.payload("SomeJob", [1, { at: Date.new(2027, 1, 2) }])
end

test "a value no row can hold is refused by its type" do
  msg = assert_raises("SerializationError") { Arguments.dump(StringIO.new) }
  assert_equal "Unsupported argument type: StringIO", msg
  msg = assert_raises("SerializationError") { Arguments.dump([{ 1 => 2 }]) }
  assert_equal "Only string and symbol hash keys may be serialized as job arguments, but 1 is a Integer", msg
  msg = assert_raises("SerializationError") { Arguments.dump({ _aj_serialized: 1 }) }
  assert_equal "Can't serialize a Hash with reserved key \"_aj_serialized\"", msg
end

test "what cannot be made again is a DeserializationError that names the cause" do
  {
    "{\"_aj_globalid\":\"gid://cybertrain/Room/3\"}" => "Room is not a model of this application",
    "{\"_aj_globalid\":\"gid://other/Room/3\"}" => "\"gid://other/Room/3\" is not a record of this application",
    "{\"_aj_serialized\":\"MoneySerializer\",\"value\":1}" => "Serializer name MoneySerializer is not known"
  }.each do |json, why|
    msg = assert_raises("DeserializationError") do
      Arguments.load_payload("{\"job_class\":\"SomeJob\",\"arguments\":[#{json}]}", true)
    end
    assert_equal "Error while trying to deserialize arguments: #{why}", msg
  end
end

test "a JSON object of the application's own: one argument, the keywords, or none" do
  assert_equal "[{\"id\" => 3}]", Arguments.load_payload("{\"id\":3}", true).inspect.gsub("\"=>", "\" => ")
  assert_equal [3], Arguments.load_payload("{\"id\":3}", false)[0].values
  assert_equal [:id], Arguments.load_payload("{\"id\":3}", false)[0].keys
  assert_equal 0, Arguments.load_payload("{}", false).size
end

test "the fields a concurrency key reads, and what the jobs page shows" do
  own = Arguments.payload("SomeJob", ["x", { user_id: 7, role: :owner }])
  assert_equal ["user_id", "role"], Arguments.fields(own).keys
  assert_equal 7, Arguments.fields("{\"user_id\":7}")["user_id"]
  assert Arguments.fields(Arguments.payload("SomeJob", [1])).empty?
  assert_equal "\"x\", {\"user_id\":7,\"role\":\"owner\"}", Arguments.shown(own)
  assert_equal "{\"user_id\":7}", Arguments.shown("{\"user_id\":7}")
  assert_equal "\"gid://cybertrain/Room/3\"",
               Arguments.shown("{\"job_class\":\"SomeJob\",\"arguments\":[{\"_aj_globalid\":\"gid://cybertrain/Room/3\"}]}")
end

Cybertrain::Test.run!
