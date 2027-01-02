require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/template"

# The Ruby that a tag takes, by its value (docs/guide/template-language.md):
# what test/template_parser.rb has the trees of. The expected values of
# grammar_value are what Ruby makes of the same text.
class GrammarHelpers < Cybertrain::Template::HelperBase
  def helper_call(name, args, kwargs, block, interp, env)
    case name
    when "show" then "#{args.map { |arg| interp.to_s_value(arg) }.join("|")};#{grammar_keywords(kwargs, interp)}"
    when "shout" then interp.to_s_value(args[0]).upcase
    when "wrap"
      return "[none]" if block.nil?

      Cybertrain::SafeString.of("[#{interp.capture(block, env, args.empty? ? nil : args[0])}]")
    when "url_for" then "url"
    else super(name, args, kwargs, block, interp, env)
    end
  end

  def helper_defined?(name, interp, env)
    name == "shout"
  end

  def grammar_keywords(kwargs, interp)
    out = Array.new(0) { "" }
    kwargs.each { |key, value| out << "#{key}=#{interp.to_s_value(value)}" }
    out.join("|")
  end
end

def grammar_env
  env = {}
  env["n"] = [3, 1, 2]
  env["s"] = "hello world"
  env["h"] = { "a" => 1, "b" => 2 }
  env["x"] = 5
  env["y"] = 2
  env["f"] = 2.5
  env["z"] = nil
  env["p"] = [[1, 2], [3, 4]]
  env["deep"] = [[1, [2, 3]], [4, [5, 6]]]
  env["r"] = (1..5)
  env["@i"] = 7
  env
end

def grammar_render(src)
  template = Cybertrain::Template::Template.parse(src, "t")
  Cybertrain::Template::Interpreter.new(GrammarHelpers.new).render(template, grammar_env)
end

# An Array's text holds the `inspect` of what is in it.
def grammar_value(src)
  out = grammar_render("<%== [(#{src}\n)] %>")
  out[1, out.length - 2]
end

# The same where the template says which locals it takes.
GRAMMAR_LOCALS = "<%# locals: (n:, s:, h:, x:, f:, z:, p:, deep:, r:, y:) -%>".freeze

# src's value, which must be the same whether the parser knows the locals or
# not.
def grammar_either(src)
  value = grammar_value(src)
  out = grammar_render("#{GRAMMAR_LOCALS}<%== [(#{src}\n)] %>").delete_prefix("\n")
  assert_equal value, out[1, out.length - 2]
  value
end

def grammar_syntax_error(src)
  assert_raises("Cybertrain::Template::SyntaxError") { grammar_render(src) }
end

def grammar_runtime_error(src)
  assert_raises("Cybertrain::Template::RuntimeError") { grammar_render(src) }
end

def grammar_unknown_call(src)
  assert_raises("Cybertrain::Template::UnknownCall") { grammar_render(src) }
end

test "symbols, words and percent literals" do
  assert_equal ':"a-b"', grammar_value(':"a-b"')
  assert_equal ":+", grammar_value(":+")
  assert_equal ":a5", grammar_value(':"a#{x}"')
  assert_equal '["a", "b#c", "d e"]', grammar_value("%w[a b#c d\\ e]")
  assert_equal '["a", "b5", "c"]', grammar_value('%W[a b#{x} c]')
  assert_equal "[:a, :b]", grammar_value("%i[a b]")
  assert_equal "\"it's (x)\"", grammar_value("%q(it's (x))")
  assert_equal '"a5b"', grammar_value('%Q{a#{x}b}')
  assert_equal "\"a \\\"q\\\" 5\"", grammar_value('%(a "q" #{x})')
end

test "string escapes, adjacent strings and numbers" do
  assert_equal "8", grammar_value("\"\\u{41 42}\\u0043\\x41\\e\\0\\101\\s\".size")
  assert_equal '"ABCA"', grammar_value("\"\\u{41 42}\\u0043\\x41\"")
  assert_equal '"あ"', grammar_value("\"\\xe3\\x81\\x82\"")
  assert_equal "\"a\\nb\"", grammar_value("\"a\nb\"")
  assert_equal '"ab5"', grammar_value("\"a\" 'b' \"\#{x}\"")
  assert_equal "\"a\\\\nb'c\\\\\"", grammar_value("'a\\nb\\'c\\\\'")
  assert_equal "1255", grammar_value("1_000 + 0xff")
  assert_equal "1000.0", grammar_value("1e3")
  assert_equal '"}5"', grammar_value('"#{"}"}#{"#{x}"}"')
end

test "what an interpolation may hold" do
  assert_equal '"hellxo"', grammar_value("\"\#{\"hell'o\".sub(/'/, \"x\")}\"")
  assert_equal '"hell} world!"', grammar_value('"#{s.sub(/o/, "}")}!"')
  assert_equal '"nil|3"', grammar_value('"#{(s =~ /}/).nil? ? "nil" : 1}|#{%w[a } b].size}"')
  assert_equal '"[1, 0, 1]"', grammar_either('"#{n.map { |v| v /2 }}"')
  assert_equal '"5}"', grammar_value("\"\#{x # a } in a note\n}}\"")
  assert_equal '"[3, 1, 2]3"', grammar_value('"#{n.map { |v| { "a" => v }["a"] }}#{"#{n.size}"}"')
  assert_equal "t:1: unexpected character '$'", grammar_syntax_error('<%= "#{$1}" %>')
end

test "an instance variable in a string without braces" do
  assert_equal '["7", "a7 b", "77"]', grammar_value('["#@i", "a#@i b", "#@i#@i"]')
  assert_equal '["a7", "b"]', grammar_value('%W[a#@i b]')
  assert_equal "true", grammar_value('/a#@i/.match?("a7")')
  assert_equal "4", grammar_value("'\#@i'.size + \"\\\#@\".size - 1")
  assert_equal "t:1: '\#$x' in a string is a global variable, which templates do not support",
               grammar_syntax_error('<%= "#$x" %>')
  assert_equal "t:1: '\#@@' in a string is a class variable, which templates do not support",
               grammar_syntax_error('<%= "#@@x" %>')
end

test "a line end of a string is a newline, whatever the file has" do
  assert_equal '["a\\nb", "a\\nb", "ab", ["a", "b"]]',
               grammar_value("[\"a\r\nb\", 'a\r\nb', \"a\\\r\nb\", %w[a\r\nb]]")
end

test "a Range of text includes what it goes over" do
  assert_equal "[false, true, true, true, false]",
               grammar_value('[("a".."z").include?("bb"), ("a".."z").member?("b"), ("a".."z").cover?("bb"), ' \
                             '("a".."z") === "bb", ("a".."z").include?(5)]')
  assert_equal "true", grammar_value('("1".."10").include?("5")')
  assert_equal "t:1: cannot determine inclusion in beginless/endless ranges",
               grammar_runtime_error('<%= ("a"..).include?("b") %>')
end

test "ranges" do
  assert_equal "[1, 2, 3]", grammar_value("(1..3).to_a")
  assert_equal "[2, 4]", grammar_value("(1...3).map { |i| i * 2 }")
  assert_equal '["a", "b", "c", "d", "e"]', grammar_value('("a".."e").to_a')
  assert_equal "[1, 2, 3]", grammar_value("(1..3.5).to_a")
  assert_equal "[1, 2, 3]", grammar_value("(1..).first(3)")
  assert_equal "[1, 4, 7, 10]", grammar_value("(1..10).step(3).to_a")
  assert_equal "[1.0, 1.5, 2.0]", grammar_value("(1.0..2.0).step(0.5).to_a")
  assert_equal "11", grammar_value("(0.0..1.0).step(0.1).to_a.size")
  assert_equal "[true, false, true, true]",
               grammar_value('[(1..3).include?(2), (1...3).cover?(3), (1..3) === 2.5, ("a".."d").cover?("bb")]')
  assert_equal "[15, 1, 5, 5, 1, [4, 5]]", grammar_value("[r.sum, r.min, r.max, r.size, r.first, r.last(2)]")
  assert_equal '"1..5 1...2"', grammar_value('"#{r} #{1...2}"')
  assert_equal "[1..2, 3..]", grammar_value("[1..2, 3..]")
end

test "slices" do
  assert_equal '["hel", "ello world", "hel", "hello worl", "rld", "hel", "h"]',
               grammar_value("[s[0..2], s[1..], s[..2], s[0...-1], s[-3..], s[0, 3], s[0]]")
  assert_equal "[[1, 2], [3, 1], [3, 1], nil]", grammar_value("[n[1..], n[0, 2], n[..1], n[5..]]")
  assert_equal '["ell", nil, "world", "or"]', grammar_value("[s[\"ell\"], s[\"zzz\"], s[/w\\w+/], s[/(w)(or)/, 2]]")
end

test "operators" do
  assert_equal "[1, 1, nil, -1]", grammar_value('[x <=> 3, s <=> "a", x <=> "a", [1, 2] <=> [1, 3]]')
  assert_equal "[25, -25, -4, 512, 0.5]", grammar_value("[x ** 2, -x ** 2, -2 ** 2, 2 ** 3 ** 2, 2.0 ** -1]")
  assert_equal "[4, 7, 4, -6, 2, 20, 5, -5, -5, -2.5]",
               grammar_value("[x & 4, x | 2, x ^ 1, ~x, x >> 1, x << 2, +x, -x, -x.abs, -f]")
  assert_equal '[[1], [3, 1, 2, 9], [3, 1, 2, 1], [3, 2], "ababab"]',
               grammar_value('[n & [1, 9], n | [1, 9], n + [1], n - [1], "ab" * 3]')
  assert_equal "[false, true, false]", grammar_value("[true & z, false | x, true ^ true]")
  assert_equal "[-2, -4, 2, -4]", grammar_value("[1 + 2 * 3 % 4 - 5, -7 / 2, -7 % 3, -7 >> 1]")
  assert_equal "[4, 4, 4, 10, 2, 1]", grammar_value("[x-1, x -1, x - 1, x *2, x /2, x %2]")
  assert_equal "[true, true]", grammar_value("[x > 3 && !z || false, !x == false]")
  assert_equal "nil", grammar_value("(x and z)")
  assert_equal "5", grammar_value("(z or x)")
  assert_equal "false", grammar_value("(not x)")
  assert_equal "true", grammar_value("not x == 4")
  assert_equal "[1, 2, 3]", grammar_value("(b = [1]; b << 2 << 3; b)")
  assert_equal '"abc"', grammar_value('(b = "a"; b << "b" << "c"; b)')
end

test "regular expressions" do
  assert_equal "[6, false, nil, true]", grammar_value("[s =~ /wor/, s !~ /wor/, z =~ /a/, /wor/ === s]")
  assert_equal "[true, true, true]",
               grammar_value("[s.match?(/WOR/i), %r{a/b}.match?(\"a/b\"), /h\#{\"el\"}lo/.match?(s)]")
  assert_equal '["or", "w", nil, "hell"]',
               grammar_value("[s.match(/(w)(or)/)[2], s.match(/(?<a>w)/)[:a], s.match(/zzz/), s.match(/o/).pre_match]")
  assert_equal '["hell0 world", "hell0 w0rld", "heLLo worLd", "he<ll>o wor<l>d"]',
               grammar_value("[s.sub(/o/, \"0\"), s.gsub(/o/, \"0\"), s.gsub(\"l\", \"L\"), s.gsub(/(l+)/, '<\\1>')]")
  assert_equal '["hellO wOrld", "hellx world", "-a-b-c-"]',
               grammar_value('[s.gsub(/o/) { |m| m.upcase }, s.sub("o") { "x" }, "abc".gsub(/x*/) { "-" }]')
  assert_equal '[["o", "o"], [["l", "l"], ["l", "d"]], ["hello", "world"], ["hell", " w", "rld"], ["hell", " world"]]',
               grammar_value('[s.scan(/o/), s.scan(/(l)(.)/), s.split, s.split(/o/), s.split("o", 2)]')
end

test "lists and hashes in calls and literals" do
  assert_equal '[&quot;&lt;&quot;]|, ;', grammar_render('<%= show ["<"], ", " %>')
  assert_equal "[5];", grammar_render("<%= show [x] %>")
  assert_equal "x|Y;", grammar_render('<%= show "x", shout("y") %>')
  assert_equal "x|HELLO WORLD;", grammar_render('<%= show "x", shout(s) %>')
  assert_equal "x|Y;k=5", grammar_render('<%= show "x", shout("y"), k: x %>')
  assert_equal "5;x=5|a=1|b=2|c5=3", grammar_render('<%= show x, x:, **{ a: 1, "b": 2 }, "c#{x}": 3 %>')
  assert_equal "3|1|2|9;", grammar_render("<%= show(*n, 9,) %>")
  assert_equal "1|2|3|4|5;", grammar_render("<%= show(*z, *r) %>")
  assert_equal ";", grammar_render("<%= show(**z) %>")
  assert_equal "[3, 1, 2, 4]", grammar_value("[*n, 4]")
  assert_equal "[0, 3, 1, 2, 1, 2]", grammar_value("[0, *n, *z, *1..2]")
  assert_equal '[["a", 1], ["b", 2], ["c", 3]]', grammar_value('{ **h, "c" => 3 }.to_a')
  assert_equal "[[5, 1], [:a, 2], [:a5, 3]]", grammar_value('{ x => 1, "a": 2, "a#{x}": 3 }.to_a')
  assert_equal '[5, "hello world"]', grammar_value("{ x:, s: }.values")
  assert_equal "[[:if, 1], [:class, 2]]", grammar_value("{ if: 1, class: 2, }.to_a")
  assert_equal "[1, 2]", grammar_value("[1, 2,]")
end

test "blocks and their parameters" do
  assert_equal "[3, 7]", grammar_value("p.map { |a, b| a + b }")
  assert_equal "[3, 7]", grammar_value("p.map { |(a, b)| a + b }")
  assert_equal "[6, 15]", grammar_value("deep.map { |a, (b, c)| a + b + c }")
  assert_equal "[1, 3]", grammar_value("p.map { |a, | a }")
  assert_equal "[[2], [4]]", grammar_value("p.map { |a, *b| b }")
  assert_equal "[[[1, 2]], [[3, 4]]]", grammar_value("p.map { |*a| a }")
  assert_equal "[[1, [2, 3], 4]]", grammar_value("[[1, 2, 3, 4]].map { |a, *b, c| [a, b, c] }")
  assert_equal "[[1, 9, 2], [3, 9, 4]]", grammar_value("p.map { |a, b = 9, c| [a, b, c] }")
  assert_equal "[3, 1, 2]", grammar_value("n.map { |a, b = a| b }")
  assert_equal "[5, [3, 1, 2], 5]", grammar_value("[x, n.map { |a; x| x = a; x }, x]")
  assert_equal "[4, 2, 3]", grammar_value("n.map { _1 + 1 }")
  assert_equal "[3, 7]", grammar_value("p.map { _1 + _2 }")
  assert_equal "[4, 2, 3]", grammar_value("n.map { it + 1 }")
  assert_equal '["3", "1", "2"]', grammar_value("n.map(&:to_s)")
  assert_equal "3", grammar_value("n.select(&:positive?).size")
  assert_equal '["3", "1", "2"]', grammar_value("n.map(&method(:shout))")
  assert_equal "[6, 2, 4]", grammar_value("n.map do |v| v * 2 end")
  assert_equal "[3, 1, 2]", grammar_value("n.each { |v| v }")
  assert_equal "[[1, 2], [3, 4]]", grammar_value("p.each { |a, b| a }")
  assert_equal "5", grammar_value("(t = 0; n.each_with_index { |v, i| t = t + v * i }; t)")
  assert_equal "[3, 2, 1]", grammar_value("n.sort_by { |v| -v }")
  assert_equal "[1, 2]", grammar_value("h.map { |(k, v)| v }")
end

test "lambdas" do
  assert_equal "[8, 8, 8, [6, 2, 4]]",
               grammar_value("(f2 = ->(a) { a * 2 }; [f2.call(4), f2.(4), f2[4], n.map(&f2)])")
  assert_equal "[12, 20]", grammar_value("(f2 = lambda { |a, b = 3| a * b }; [f2.call(4), f2.call(4, 5)])")
  assert_equal "[[4, nil], [4, 5], [4, 5]]",
               grammar_value("(f2 = proc { |a, b| [a, b] }; [f2.call(4), f2.call([4, 5]), f2.call(4, 5, 6)])")
  assert_equal "3", grammar_value("(f2 = ->(*a) { a.size }; f2.call(4, 5, 6))")
  assert_equal "[1, 5]", grammar_value("(f2 = -> x { x }; [f2.call(1), x])")
  assert_equal "3", grammar_value("(y = 1; f2 = -> { y = y + 1 }; f2.call; f2.call; y)")
  assert_equal "[[5, 3]]", grammar_value("(f2 = -> { x }; [9].map { |x| x = 3; [f2.call, x] })")
  assert_equal "[3, 1, 2]", grammar_value("(fs = n.map { |v| -> { v } }; fs.map { |g| g.call })")
  assert_equal "[4, 2, 3]",
               grammar_value("(fs = n.map { |v| t = v\n[-> { t = t + 1 }, -> { t }] }\n" \
                             "fs.map { |g, k| g.call; k.call })")
  assert_equal "[4, 6, 5]",
               grammar_value("(mk = ->(a) { ->(c) { a + c } }\ng = mk.call(3)\n[g.call(1), mk.(5).(1), g.call(2)])")
  assert_equal "15", grammar_value("(c = ->(k) { k == 0 ? 0 : k + c.call(k - 1) }; c.call(5))")
  assert_equal "6", grammar_value("(t = 0; g = ->(v) { t = t + v }; n.each(&g); t)")
  assert_equal '"big"', grammar_value('case x when ->(v) { v > 3 } then "big" else "small" end')
end

test "values of if, unless, case, begin and defined?" do
  assert_equal '"a"', grammar_value('if x > 3 then "a" else "b" end')
  assert_equal "[nil, 1]", grammar_value('[if z then "a" end, unless z then 1 else 2 end]')
  assert_equal "2", grammar_value("if z\n1\nelsif x\n2\nelse\n3\nend")
  assert_equal '"mid"', grammar_value('case x when 1..3 then "lo" when 4..6 then "mid" else "hi" end')
  assert_equal '"h"', grammar_value('case s when /^hel/ then "h" else "n" end')
  assert_equal '"big"', grammar_value('case when x > 3 then "big" else "small" end')
  assert_equal "1", grammar_value("case x when *n, 5 then 1 end")
  assert_equal '"five"', grammar_value("case x\nwhen 5, 6\n  \"five\"\nelse\n  \"no\"\nend")
  assert_equal "2", grammar_value("begin; 1; 2; end")
  assert_equal "[3, 3]", grammar_value("(a = b = 3; [a, b])")
  assert_equal '["local-variable", "instance-variable", nil, nil, "method"]',
               grammar_value("[defined?(x), defined?(@i), defined?(@nope), defined?(nope), defined?(shout)]")
end

test "newlines and comments" do
  assert_equal "3", grammar_value("n\n  .map { |v| v }\n  # note\n  .size")
  assert_equal "6", grammar_value("x +\n 1")
  assert_equal "5", grammar_value("x # note")
  assert_equal "1", grammar_value("(x # note\n + 1)")
  assert_equal '"a # b"', grammar_value('"a # b"')
  assert_equal "[1, 2]", grammar_value("[1, # one\n 2]")
end

test "what a name and a space mean" do
  assert_equal "3", grammar_value("n [0]")
  assert_equal "4", grammar_value("n [0] + 1")
  assert_equal "2", grammar_value("p[0] [1]")
  assert_equal "2", grammar_value("p [0].size")
  assert_equal "1", grammar_value("n.include?(3) ? 1 : 2")
  assert_equal '"hello world"', grammar_value("x ? s: z")
  assert_equal "5", grammar_value('s.start_with? "he" and x')
end

test "behind an operator `name [0]` is no more than an item" do
  assert_equal "7", grammar_either("2 * n [0] + 1")
  assert_equal "14", grammar_either("x * n [0] - 1")
  assert_equal "-2", grammar_either("y - n [0] - 1")
  assert_equal "-2", grammar_either("-n [0] + 1")
  assert_equal "2", grammar_either("!n [0].nil? && y")
  assert_equal "2", grammar_either("x == n [0] ? 1 : 2")
  assert_equal "6", grammar_either("x ** n [1] + 1")
  assert_equal "8", grammar_either("x - -n [0]")
  assert_equal "3", grammar_either("-p [0] [1] ** 2 + 7")
  assert_equal "0..2", grammar_either("0..n [0] - 1")
  assert_equal "2", grammar_either('!h ["zz"] ? 2 : 1')
  assert_equal "2", grammar_either("x > 1 && n [0] > 9 || y")
  assert_equal "3", grammar_either("x && (w = n [0, 2].size + 1)")
end

test "`name [0]` among others" do
  assert_equal "1", grammar_either('h ["zz"] || h ["a"]')
  assert_equal "nil", grammar_either('h ["zz"] && h ["a"]')
  assert_equal "4", grammar_either("n [0] + n [1] * n [2] - 1 + n [1] - 1")
  assert_equal "5", grammar_either("n [n [1] - 1] + n [1] * 2")
  assert_equal "[3, 1, 3]", grammar_either("[n [0], 1, n [1] + 2]")
  assert_equal "3", grammar_either("x ? n [0] : n [1]")
  assert_equal "[8, 6, 7]", grammar_either("n.map { |v| v + n [0] + y }")
  assert_equal "no", grammar_render('<% if h ["zz"] || h ["zy"] %>yes<% else %>no<% end %>')
  assert_equal "31", grammar_render("<% n [0..1].each do |v| %><%= v %><% end %>")
  assert_equal "6;", grammar_render("<%= show n [0] + n [0] %>")
end

test "`show name [0], 1` shows an item where there is a local of the name" do
  parse = ->(src) { Cybertrain::Template.sexp_list(Cybertrain::Template::Parser.parse(Cybertrain::Template::Lexer.tokenize(src, "t"), "t")) }
  assert_equal "(stmt (local? n (.show _ [0] 1) (.show _ (.n _ [0] 1))))", parse.call("<% show n [0], 1 %>")
  assert_equal parse.call("<% show n [0], 1 %>"), parse.call("<% show(n [0], 1) %>")
  sum = "<% sum = ->(a, b) { a * 10 + b } %>"
  assert_equal "39|39", grammar_render("#{sum}<%= sum.call n [0], 9 %>|<%= sum.call(n [0], 9) %>")
  assert_equal "t:1: undefined helper 'k'", grammar_unknown_call("#{sum}<%= sum.call k [0], 9 %>")
end

test "where Ruby takes no call without parentheses there is none" do
  assert_equal "[5];", grammar_render("<%= show [x] %>")
  assert_equal "false", grammar_render("<%= !show [x] %>")
  assert_equal "t:2: no local 'show': write 'show(...)' to call a helper here",
               grammar_runtime_error("a\n<%= 2 * show [x] %>")
  assert_equal "t:1: no local 'show': write 'show(...)' to call a helper here",
               grammar_runtime_error("<%= !show [x] && x %>")
end

test "a do block across tags belongs to the call before it" do
  assert_equal "|", grammar_render("<% z&.each do |i| %><%= i %><% end %>|")
  assert_equal "312|", grammar_render("<% n&.each do |i| %><%= i %><% end %>|")
  assert_equal "|", grammar_render("<% z && z.each do |i| %><%= i %><% end %>|")
  assert_equal "|", grammar_render("<% x > 9 && n.each do |i| %><%= i %><% end %>|")
  assert_equal "312|", grammar_render("<% x > 1 && n.each do |i| %><%= i %><% end %>|")
  assert_equal "|", grammar_render("<% n || p.each do |i| %><%= i %><% end %>|")
  assert_equal "312|", grammar_render("<% z || n.each do |i| %><%= i %><% end %>|")
  assert_equal "312|", grammar_render("<% not n.each do |i| %><%= i %><% end %>|")
  assert_equal "3123", grammar_render("<% w = n.each do |i| %><%= i %><% end %><%= w.size %>")
  assert_equal "135", grammar_render("<% (1..6).step(2) do |i| %><%= i %><% end %>")
  assert_equal "42", grammar_render("<% (1..6).each_slice(4) do |i| %><%= i.size %><% end %>")
end

test "blocks of each, with any parameters" do
  assert_equal "1-2 3-4 ", grammar_render("<% p.each do |(a, b)| %><%= a %>-<%= b %> <% end %>")
  assert_equal "0:1-2 1:3-4 ",
               grammar_render("<% p.each_with_index do |(a, b), i| %><%= i %>:<%= a %>-<%= b %> <% end %>")
  assert_equal "1/2/3 4/5/6 ", grammar_render("<% deep.each do |a, (b, c)| %><%= a %>/<%= b %>/<%= c %> <% end %>")
  assert_equal "312", grammar_render("<% n.each do %><%= it %><% end %>")
  assert_equal "...", grammar_render("<% n.each do %>.<% end %>")
  assert_equal "a1b2", grammar_render("<% h.each do |pair, *rest| %><%= pair %><%= rest.first %><% end %>")
  assert_equal "0a1 1b2 ", grammar_render("<% h.each_with_index do |(k, v), i| %><%= i %><%= k %><%= v %> <% end %>")
  assert_equal "123", grammar_render("<% (1..3).each do |i| %><%= i %><% end %>")
  assert_equal "14", grammar_render("<% (1..5).step(3).each do |i| %><%= i %><% end %>")
  assert_equal "5", grammar_render("<% n.each do |a; x| %><% x = a %><% end %><%= x %>")
end

test "a helper's { } block prints its value as capture does" do
  assert_equal "[a]", grammar_render("<%= wrap { \"a\" } %>")
  assert_equal "[&lt;5]", grammar_render("<%= wrap(5) { |v| \"<\#{v}\" } %>")
  assert_equal "[]", grammar_render("<%= wrap { 5 } %>")
  assert_equal "[]", grammar_render("<%= wrap { n.each { |v| v } } %>")
  assert_equal "[5]", grammar_render("<%= wrap 5 do |v| v.to_s end %>")
  assert_equal "[6]", grammar_render("<% f2 = ->(v) { (v + 1).to_s } %><%= wrap(5, &f2) %>")
  assert_equal "[none]", grammar_render("<%= wrap(&nil) %>")
  assert_equal "[z]", grammar_render("<% g = -> { \"z\" } %><%= wrap(&g) %>")
end

test "a lambda keeps the variables of its turn, and of the template" do
  src = "<% list = [] %><% n.each do |v| %><% w = v * 2 %>" \
        "<% list << ->(a) { [v, w, a, x] } %><% w = w + 1 %><% end %>" \
        "<% [9].each do |x| %><%= list[1].call(0).join(\",\") %> <%= list[2].call(0).join(\",\") %><% end %>"
  assert_equal "1,3,0,5 2,5,0,5", grammar_render(src)
  src = "<% cell = ->(row, key) { row[key] } %><% [h].each do |row| %><% %w[b a].each do |key| %>" \
        "<%= cell.(row, key) %><% end %><% end %>"
  assert_equal "21", grammar_render(src)
  assert_equal "t:1: lambda calls nested too deep (> 24)",
               grammar_runtime_error("<% c = ->(k) { c.call(k) } %><%= c.call(1) %>")
  assert_equal "t:1: wrong number of arguments (given 1, expected 2)",
               grammar_runtime_error("<% c = ->(a, b) { a } %><%= c.call(1) %>")
  assert_equal "t:1: wrong number of arguments (given 0, expected 1+)",
               grammar_runtime_error("<% c = ->(a, *b) { a } %><%= c.call %>")
end

test "a local assigned on a way not taken is nil" do
  assert_equal "|", grammar_render("<% if z %><% late = 1 %><% end %><%= late %>|")
  assert_equal "t:1: undefined helper 'never'", grammar_runtime_error("<%= never %>")
end

test "case in tags, without a subject and with a list, a Range or a pattern" do
  assert_equal "big", grammar_render("<% case %><% when x < 3 %>small<% when x > 3 %>big<% end %>")
  assert_equal "in", grammar_render("<% case x %><% when *n, 5 %>in<% else %>out<% end %>")
  assert_equal "hi", grammar_render("<% case x %><% when 1..4 %>lo<% when 5.. %>hi<% end %>")
  assert_equal "h", grammar_render("<% case s %><% when /^hel/ then %>h<% end %>")
end

test "several lines in one tag" do
  assert_equal "3",
               grammar_render("<%= n.map { |v| # twice\n  w = v * 2\n  w\n}.select { |v| v > 1 }\n  .size # three\n%>")
  assert_equal "two", grammar_render("<%= if z\n  \"one\"\nelse\n  \"two\"\nend %>")
  assert_equal "6", grammar_render("<% total = n\n  .sum %><%= total %>")
end

test "`<<` to a String" do
  assert_equal "ab ab", grammar_render("<% a = \"a\" %><% a << \"b\" %><%= a %> <%= a %>")
  assert_equal "t:1: '<<' adds to a String only in a local or an instance variable: write a + b",
               grammar_runtime_error("<% shout(s) << \"b\" %>")
end

test "text in a Hash does not name the options of an address" do
  assert_equal "url", grammar_render("<%= url_for(**{ \"page\" => 1 }) %>")
  assert_equal "t:1: the option host must not come from text: write 'host: value', with a Symbol",
               grammar_runtime_error("<%= url_for(**{ \"host\" => \"evil.example\" }) %>")
  assert_equal "t:1: the option host must not come from text: write 'host: value', with a Symbol",
               grammar_runtime_error("<%= url_for(\"\#{z}host\" => \"evil.example\") %>")
end

test "the first and the last few" do
  assert_equal "[[3, 1], [1, 2], [3, 1, 2], [], []]",
               grammar_value("[n.first(2), n.last(2), n.last(9), n.last(0), n.first(0)]")
  assert_equal "[[1, 2], [4, 5]]", grammar_value("[r.first(2), r.last(2)]")
  assert_equal "t:1: 'last' expects a non-negative size, got -1", grammar_runtime_error("<%= n.last -1 %>")
  assert_equal "[true, false, true]",
               grammar_value('[s.start_with?("x", "he"), s.start_with?("x", "y"), s.end_with?("x", "ld")]')
end

# Ruby reads `n.size -1` as `n.size(-1)`.
test "a surplus argument is an error, not dropped" do
  ["n.size -1", "s.length -1", "n.size *2", 'x.to_s +"a"', "x.abs(1)", "f.floor(1)", "n.reverse(1)", "n.empty?(1)",
   "n.include?(1, 2)", "n.each_with_index(1)", "n.first(1, 2)", "n.each_slice(1, 2)", "h.keys(1)", "h.size(1)",
   "h.key?(1, 2)", "h.fetch(1, 2, 3)", "h.any?(1)", "s.upcase(1)", "s.include?(s, s)", "s.html_safe.size(1)",
   "s.split(s, 1, 2)", "s.match?(s, 1)", "s.scan(s, 1)", "r.begin(1)", "r.to_a(1)", "r.include?(1, 2)", "r.step(1, 2)",
   "/a/.source(1)", '/a/.match?("a", 1)', '/a/.match("a").to_a(1)', "1.upto(2, 3)", "3.times(1)", "1.step(2, 3, 4)",
   "z.nil?(1)", "z.to_s(1)", "true.to_s(1)", ":a.to_s(1)", "z.blank?(1)", "-> { 1 }.lambda?(1)"].each do |src|
    name = src[/.*\.([a-z_]+\??)(?:\(| [-+*])/, 1]
    assert_equal "t:1: wrong number of arguments for '#{name}'", grammar_unknown_call("<%= #{src} %>")
  end
  assert_equal "t:1: undefined method 'nope' for Array", grammar_unknown_call("<%= n.nope(1) %>")
  assert_equal "t:1: 'size' of Array takes no keywords", grammar_runtime_error("<%= n.size(by: 1) %>")
  assert_equal "t:1: undefined method 'size' for nil", grammar_runtime_error("<%= z.size(by: 1) %>")
  assert_equal "[1, 3, 5]", grammar_value("1.step(by: 2, to: 6).to_a")
end

test "errors of values" do
  assert_equal "t:1: bad value for range: Integer..String", grammar_runtime_error("<%= 1..\"a\" %>")
  assert_equal "t:1: cannot convert endless range to an array",
               grammar_runtime_error("<% (1..).map { |i| i } %>")
  assert_equal "t:1: can't iterate from Float", grammar_runtime_error("<% (1.5..2).each do |i| %><% end %>")
  assert_equal "t:1: no implicit conversion of Integer into Hash", grammar_runtime_error("<%= show(**x) %>")
  assert_equal "t:1: wrong argument type Integer (expected Proc)", grammar_runtime_error("<%= n.map(&x) %>")
  assert_equal "t:1: a negative power of an Integer is not supported: 2 ** -1", grammar_unknown_call("<%= 2 ** -1 %>")
  assert_equal "t:2: undefined method '[]' for Integer", grammar_unknown_call("a\n<%= x [0] %>")
  assert_equal "t:2: the option host must not come from text: write 'host: value', with a Symbol",
               grammar_runtime_error("a\n<%= url_for({ \"\#{z}host\": 1 }) %>")
  assert_equal "t:1: undefined operation nil ** Integer", grammar_runtime_error("<%= z ** 2 %>")
  assert_equal "t:1: undefined operation String & Integer", grammar_runtime_error("<%= s & 1 %>")
end

test "errors of a format, of `*` and of to_h" do
  assert_equal "t:1: too few arguments", grammar_runtime_error("<%= \"%s %s\" % [1] %>")
  assert_equal "t:2: invalid value for Integer(): \"a\"", grammar_runtime_error("a\n<%= \"%d\" % \"a\" %>")
  assert_equal "t:1: can't convert nil into Float", grammar_runtime_error("<%= \"%.1f\" % z %>")
  assert_equal "t:1: key<b> not found", grammar_runtime_error("<%= \"%{b}\" % { a: 1 } %>")
  assert_equal "t:1: incomplete format specifier; use %% (double %) instead", grammar_runtime_error("<%= \"5 %\" % 1 %>")
  assert_equal "t:1: the format '%c' is not supported in templates", grammar_unknown_call("<%= \"%c\" % 65 %>")
  assert_equal "t:1: argument must be non-negative", grammar_runtime_error("<%= [1] * -1 %>")
  assert_equal "t:1: undefined operation Array * nil", grammar_runtime_error("<%= [1] * z %>")
  assert_equal "t:1: undefined operation Array % Integer", grammar_runtime_error("<%= [1] % 2 %>")
  assert_equal "t:1: wrong element type Integer at 0 (expected array)", grammar_runtime_error("<%= n.to_h %>")
  assert_equal "t:1: wrong array length at 0 (expected 2, was 3)", grammar_runtime_error("<%= [[1, 2, 3]].to_h %>")
end

test "a character literal, and the ternary of a name that may be a local" do
  assert_equal "\"a\"", grammar_either("?a")
  assert_equal "[\"a\", \"b\", 1]", grammar_either("[?a,?b, x ?1:2]")
  assert_equal "2", grammar_either("z ?1:2")
  assert_equal "\"5a\"", grammar_either("x.to_s + ?a")
end

test "what templates do not take is a SyntaxError" do
  assert_equal "t:1: constants are not supported: 'Foo::Bar'", grammar_syntax_error("<%= Foo::Bar.baz %>")
  assert_equal "t:1: unexpected character '$'", grammar_syntax_error("<%= $1 %>")
  assert_equal "t:1: a heredoc is not supported in templates", grammar_syntax_error("<%= <<~A %>")
  assert_equal "t:1: a block's keyword parameters are not supported in templates",
               grammar_syntax_error("<%= n.map { |a:| a } %>")
  assert_equal "t:1: the escape \\C is not supported in templates", grammar_syntax_error("<%= \"\\C-a\" %>")
end

test "an Array and a Hash in themselves, and what joins lists" do
  assert_equal "[1, [...]]", grammar_render("<% a = [1] %><% a << a %><%= a %>")
  assert_equal "{a: {...}}", grammar_render("<% a = {} %><% a[:a] = a %><%= a %>")
  assert_equal "t:1: recursive array join", grammar_runtime_error("<% a = [1] %><% a << a %><%= a.join %>")
  assert_equal "t:1: tried to flatten recursive array", grammar_runtime_error("<% a = [1] %><% a << a %><%= a.flatten %>")
  assert_equal '"1-2-3--a"', grammar_value('[1, [2, [3, nil]], ["a"]].join("-")')
  assert_equal '"1,2,3"', grammar_value('[[1, 2], [3]] * ","')
end

test "what sort, min and max compare" do
  assert_equal "[[1, 2], [1, 3], [2, 1]]", grammar_value("[[2, 1], [1, 3], [1, 2]].sort")
  assert_equal "[[1, 5], :b, [:a, :b], nil]", grammar_value("[[[2], [1, 5]].min, [:b, :a].max, [:b, :a].sort, [z, z].max]")
  assert_equal '["a", "b", "c"]', grammar_value('["b", "a".html_safe, "c"].sort')
  assert_equal "[true, true, true]", grammar_value('["a".html_safe < "b", "a" < "b".html_safe, :a < :b]')
  assert_equal "[-1, nil, 0]", grammar_value('[[1, 2] <=> [1, 3], 1 <=> "a", z <=> z]')
  assert_equal "t:1: comparison of Array with Array failed", grammar_runtime_error("<%= [1] < [2] %>")
  assert_equal "t:1: comparison of String with Integer failed", grammar_runtime_error("<%= [1, \"a\"].max %>")
  assert_equal '["a", "b"]', grammar_value('("a".html_safe.."b".html_safe).to_a')
  assert_equal "t:2: bad value for range: Array..Array", grammar_runtime_error("a\n<%= [1]..[2] %>")
end

test "the methods of nil, true and false" do
  assert_equal '[[], 0, 0.0, {}, "nil", nil, nil]',
               grammar_value("[z.to_a, z.to_i, z.to_f, z.to_h, z.inspect, z.presence, z.try(:upcase)]")
  assert_equal "[nil, nil]", grammar_value("[z.try(:round, half: 1), z.try { |v| v }]")
  assert_equal '["true", true, "false", nil, nil, "true"]',
               grammar_value("[true.inspect, true.presence, false.inspect, false.presence, true.try(:upcase), true.try(:to_s)]")
  # A method that is missing here only is no reason for the fallback.
  %w[z.to_json z.dup z.is_a?(1) z.rationalize true.then false.as_json].each do |src|
    name = src[/\.(\w+\??)/, 1]
    on = src.start_with?("z") ? "nil" : src[/\A\w+/]
    assert_equal "t:1: undefined method '#{name}' for #{on}", grammar_unknown_call("<%= #{src} rescue 1 %>")
  end
  assert_equal "[1, 1]", grammar_value("[(z.upcase rescue 1), (true.to_i rescue 1)]")
end

test "presence, in? and the methods of safe text and of a Hash" do
  assert_equal '[nil, "a", [1]]', grammar_value('[" ".presence, "a".presence, [1].presence]')
  assert_equal "[true, true, true, true, false]",
               grammar_value('[2.in?(1..3), "a".in?("cat"), :a.in?({ a: 1 }), z.in?([z]), 4.in?(n)]')
  assert_equal "t:1: the argument of in? must respond to include?, got Integer", grammar_runtime_error("<%= 1.in?(5) %>")
  assert_equal "&lt;A&gt;&lt;a&gt;true|<a>", grammar_render('<% a = "<a>".html_safe %><%= a.upcase %><%= a.downcase %><%= a.start_with?("<") %>|<%= a.html_safe %>')
  assert_equal "[{b: 1}, \"{a: nil}\", true, false, true]",
               grammar_value("[{ a: z, b: 1 }.compact, { a: z }.to_s, {}.none?, n.none?, [z, false].none?]")
end

test "a safe format takes nil as no argument, as in Rails" do
  assert_equal "t:1: too few arguments", grammar_runtime_error('<%= "a%sb".html_safe % z %>')
  assert_equal "ab|34|3..4", grammar_render('<%= "a%sb" % z %>|<%= "%s%s".html_safe % (3..4) %>|<%= "%s" % (3..4) %>')
end

# A Range of 10 ** 9 numbers, and a count as long, has no list.
# More of them would have a sum that no Integer of Spinel holds.
test "a Range of Integers and a count answer without a list of the numbers" do
  env = "<% big = 10 ** 9 %>"
  assert_equal "1000000000 1000000000 500000000500000000",
               grammar_render("#{env}<%= (1..big).size %> <%= (0...big).count %> <%= (1..big).sum %>")
  assert_equal "1 1000000000 999999999 true false",
               grammar_render("#{env}<%= (1..big).min %> <%= (1..big).max %> <%= (1...big).max %> <%= (1..big).any? %> <%= (1..big).empty? %>")
  assert_equal "[1, 2] [999999999, 1000000000] true 7",
               grammar_render("#{env}<%= (1..big).first(2) %> <%= (1..big).last(2) %> <%= (1..big).include?(9) %> <%= (1..big).find { |v| v > 6 } %>")
  assert_equal "[0, nil, nil, 0, [], Infinity, 3, 3.5, 6, 21]",
               grammar_value("[(3..1).size, (3..1).min, (3..1).max, (3..1).sum, (3..1).last(2), (1..).size, (1..3.5).size, (1..3.5).max, (1..3.5).sum, (1..6).sum]")
  assert_equal "t:1: cannot get the maximum of endless range", grammar_runtime_error("<%= (1..).max %>")
end

Cybertrain::Test.run!
