# Drawn by test/gen_rails_routes.rb alone: a file is Ruby like any other.
name = "outer"
%w[a b].each_with_index { |name, i| get "#{name}#{i}", to: "x##{name}" }
table = { "c" => [:index], "d" => [:show] }
table.each do |word, actions|
  next if word.empty?

  resources word, only: actions
end
get name, to: "x#y" if table.size > 1

# A method of the file's own, called with and without a block around.
def spelled(word, count = 1)
  "#{word}-" * count + "end"
end
get spelled("e"), to: "x#e"
scope("f") { get spelled("g", 2), to: "x#g" }
