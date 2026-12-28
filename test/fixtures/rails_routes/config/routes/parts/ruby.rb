# Drawn by test/gen_rails_routes.rb alone: a file is Ruby like any other.
name = "outer"
%w[a b].each_with_index { |name, i| get "#{name}#{i}", to: "x##{name}" }
table = { "c" => [:index], "d" => [:show] }
table.each do |word, actions|
  next if word.empty?

  resources word, only: actions
end
get name, to: "x#y" if table.size > 1
