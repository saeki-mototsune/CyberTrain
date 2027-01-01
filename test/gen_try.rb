require "tmpdir"
require "cybertrain/test"
require "cybertrain/core_ext"
require "cybertrain/generator/try_emitter"
require "cybertrain/generator/runner"
require_relative "support/file_tree"
require_relative "fixtures/try_app/gen/try"
require_relative "fixtures/try_app/app/models/reader"

# gen/try.rb (docs/design.md D285): the calls gen reads, the table it writes
# for them and what the table answers, and what it refuses.
TRY_APP = "test/fixtures/try_app"
TMP = Dir.mktmpdir("cybertrain-gen-try")

at_exit { FileTree.remove(TMP) }

def refusals_of(text)
  found = Array.new(0) { Cybertrain::Gen::TryCall.new("", "", 0) }
  refusals = Array.new(0) { "" }
  Cybertrain::Gen::TryEmitter.calls_in(text, "app/a.rb", found, refusals)
  refusals + found.map { |call| "#{call.try_word}(#{call.try_name}/#{call.try_count})" }
end

test "the calls of an application, and the file it has" do
  refusals = Array.new(0) { "" }
  calls = Cybertrain::Gen::TryEmitter.scan(TRY_APP, refusals)
  assert_equal [], refusals
  assert_equal %w[try(+/1) try([]/1) try([]=/2) try(from_a_task/0) try(initials/1) try(join/2) try(moderator?/0)
                  try(name/0) try(name=/1) try(no_class_has_it/0) try!(name/0)],
               calls.map { |call| "#{call.try_word}(#{call.try_name}/#{call.try_count})" }
  assert_equal File.read("#{TRY_APP}/gen/try.rb"), Cybertrain::Gen::TryEmitter.emit(calls)
end

test "the table calls the method, and answers nil where the value has none" do
  reader = Reader.new("Saeki")
  assert_equal "Saeki", ReaderCalls.name_of(reader)
  assert_equal "Sa", ReaderCalls.initials_of(reader)
  assert_equal "a,bc", ReaderCalls.join_of(reader)
  assert_equal "true", ReaderCalls.moderator(reader)
  assert_nil ReaderCalls.nowhere(reader)
  assert_nil ReaderCalls.name_of(3)
  assert_nil ReaderCalls.name_of("text")
  assert_nil ReaderCalls.name_of(nil)
  assert_equal ["Saeki", nil, nil], [reader, 3, nil].map { |value| ReaderCalls.name_of(value) }
  row = { "type" => "refusal" }
  assert_equal "refusal", ReaderCalls.type_of(row)
  ReaderCalls.store(row, "answer")
  assert_equal "answer", row["type"]
  assert_nil ReaderCalls.type_of(nil)
  ReaderCalls.rename(reader, "Mototsune")
  assert_equal "Mototsune", reader.name
  assert_equal 3, ReaderCalls.more(2)
  assert_equal "3!", ReaderCalls.block(3)
end

test "try! raises for a method the value has not, and a computed name needs a call that names it" do
  reader = Reader.new("Saeki")
  assert_equal "Saeki", ReaderCalls.strict(reader)
  assert_nil ReaderCalls.strict(nil)
  assert_raises(NoMethodError) { ReaderCalls.strict(3) }
  assert_equal "Saeki", ReaderCalls.picked(reader, :name)
  message = assert_raises(ArgumentError) { ReaderCalls.picked(reader, :surname) }
  assert message.start_with?("try(:surname): no call in app/, lib/, config/, db/ or test/ has this written out")
  message = assert_raises(ArgumentError) { ReaderCalls.picked(reader, :initials) }
  assert message.start_with?("try(:initials): no call")
end

test "what gen refuses" do
  arguments = "hands on plain arguments only"
  ["x.try(:a, *list)", "x.try(:a, b: 1)", "x.try(:a, **list)", "x.try(:a, &block)", "x.try(:a, 1, \"b\" => 1)"].each do |line|
    found = refusals_of("y = 1\n#{line}\n")
    assert_equal 1, found.size
    assert found[0].to_s.start_with?("app/a.rb:2: try(:a) #{arguments}")
  end
  assert refusals_of("x.try(:each) { |y| y }\n")[0].to_s.start_with?("app/a.rb:1: try(:each) takes no block")
  assert_equal ["app/a.rb:1: write the arguments of `try :a, ...` in parentheses"], refusals_of("x.try :a, 1\n")
end

test "what is no call, and calls among other code" do
  assert_equal [], refusals_of("def try(a)\nretry (1)\n:try\n@try (1)\nx.try(a)\nx.try { 1 }\nx.try(&:a)\nx.entry(:b)\n")
  assert_equal ["try(a/0)", "try(b/1)", "try(c/0)", "try(d/1)"],
               refusals_of("[x.try(:a), {k: x&.try(:b, {c: [1, 2]})}]\nfoo x.try :c if y\nx.try(:d, Foo::Bar)\n")
  assert_equal ["try(a/0)", "try(b/0)"], refusals_of("x.try(:a).try(:b)\n")
end

test "gen writes the file while there is a call, and gen/app.rb loads it first" do
  root = "#{TMP}/app"
  Cybertrain::Gen::SourceText.make_dirs("#{root}/lib")
  File.write("#{root}/lib/a.rb", "def a(x) = x.try(:a)\n")
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  assert File.exist?("#{root}/gen/try.rb")
  assert File.read("#{root}/gen/app.rb").include?("require_relative \"try\"\n")
  File.write("#{root}/lib/a.rb", "def a(x) = x&.a\n")
  assert_equal 1, Cybertrain::Gen::Runner.run(root, ["--check"])
  assert_equal 0, Cybertrain::Gen::Runner.run(root, [])
  refute File.exist?("#{root}/gen/try.rb")
  refute File.read("#{root}/gen/app.rb").include?("require_relative \"try\"\n")
  File.write("#{root}/lib/a.rb", "def a(x) = x.try(:a, *b)\n")
  assert_equal 1, Cybertrain::Gen::Runner.run(root, [])
end

Cybertrain::Test.run!
