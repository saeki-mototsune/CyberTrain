require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/template"

# The statements a template takes (docs/guide/template-language.md): what
# stands behind one, several in a tag, assignments, loops, `next` and `break`,
# and blocks over several tags. What statements_render is expected to answer
# is what Rails 8.1 renders.
class StatementHelpers < Cybertrain::Template::HelperBase
  def helper_call(name, args, kwargs, block, interp, env)
    case name
    when "content_tag"
      element = interp.to_s_value(args[0])
      Cybertrain::SafeString.of("<#{element}>#{interp.capture(block, env)}</#{element}>")
    when "capture" then Cybertrain::SafeString.of(interp.capture(block, env))
    else super(name, args, kwargs, block, interp, env)
    end
  end
end

def statements_env
  env = {}
  env["items"] = ["a", "b"]
  env["n"] = [3, 1, 2]
  env["x"] = 5
  env["z"] = nil
  env["h"] = { "a" => 1, "b" => 2 }
  env["p"] = [[1, 2], [3, 4]]
  env["frozen"] = [1].freeze
  env["@i"] = 7
  env
end

def statements_render(src)
  template = Cybertrain::Template::Template.parse(src, "t")
  Cybertrain::Template::Interpreter.new(StatementHelpers.new).render(template, statements_env)
end

def statements_syntax_error(src)
  assert_raises("Cybertrain::Template::SyntaxError") { statements_render(src) }
end

def statements_runtime_error(src)
  assert_raises("Cybertrain::Template::RuntimeError") { statements_render(src) }
end

def statements_unknown_call(src)
  assert_raises("Cybertrain::Template::UnknownCall") { statements_render(src) }
end

def statements_sexp(src)
  tokens = Cybertrain::Template::Lexer.tokenize(src, "t")
  Cybertrain::Template.sexp_list(Cybertrain::Template::Parser.parse(tokens, "t"))
end

test "a statement takes if, unless, while, until and rescue behind it" do
  assert_equal "1", statements_render('<% a = 1 if x %><%= a %>')
  assert_equal "|", statements_render('<% a = 1 if z %><%= a %>|')
  assert_equal "9", statements_render('<% a = 9 unless z %><%= a %>')
  assert_equal "5", statements_render('<%= x if x %><%= x unless x %>')
  assert_equal "|", statements_render('<%= x if x if z %>|')
  assert_equal "4", statements_render('<% a = b = 2 if x == 5 and z.nil? %><%= a + b %>')
  assert_equal "10", statements_render('<% i = 0; i += 1 while i < 10 %><%= i %>')
  assert_equal "2", statements_render('<% i = 9; i -= 1 until i < 3 %><%= i %>')
  assert_equal "1", statements_render('<% i = 0; begin; i += 1; end while i < 0 %><%= i %>')
  assert_equal "4", statements_render('<% i = 0; begin; i += 1; break if i > 3; end while true %><%= i %>')
  assert_equal "bbb|", statements_render('<% i = 0 %><% begin %>b<% i += 1 %><% end while i < 3 %>|')
  assert_equal "312", statements_render('<% n.each do |y| %><%= y %><% end if x %>')
  assert_equal "|", statements_render('<% n.each do |y| %><%= y %><% end if z %>|')
end

test "x rescue y" do
  assert_equal "bad&lt;", statements_render('<%= z.foo rescue "bad<" %>')
  assert_equal "r", statements_render('<% a = (z.foo rescue "r") %><%= a %>')
  assert_equal "r", statements_render('<% a = z.foo rescue "r" %><%= a %>')
  assert_equal "2", statements_render('<% a, b = z.foo rescue [1, 2] %><%= b %>')
  assert_equal "8", statements_render('<% a = 1; a += z.foo rescue 7 %><%= a %>')
  assert_equal "6", statements_render('<%= (x rescue 1) + 1 %>')
  assert_equal "53", statements_render('<% [1].each { |x| [2].each { |n| z.foo } } rescue 0 %><%= x %><%= n.size %>')
  assert_equal "35", statements_render('<% (n.each do |x| %><%= x %><% z.foo; end) rescue 0 %><%= x %>')
  assert_equal "<p>ab</p>", statements_render('<%= content_tag :p do %>a<% z.foo rescue 0 %>b<% end %>')
  assert_equal "ab", statements_render('a<% content_tag(:p) { z.foo } rescue 0 %>b')
  assert_equal "5", statements_render('<% n.each { |y| z.foo rescue next; x = 9 } %><%= x %>')
end

test "several statements in a tag" do
  assert_equal "1", statements_render('<% a = 1; if x %><%= a %><% end %>')
  assert_equal "A|", statements_render('<% items.each do |y| %><% if y == "a" %>A<% end; end %>|')
  assert_equal "2", statements_render('<% if x; a = 2 end %><%= a %>')
  assert_equal "less", statements_render("<% a = 1\nb = 2\n\nif a < b %>less<% end %>")
  assert_equal "6", statements_render('<%= a = 2; a * 3 %>')
  assert_equal "32", statements_render('<% n.each do |y| next if y == 1 %><%= y %><% end %>')
  assert_equal "", statements_render('<% ;; %><% # a comment %>')
  assert_equal "2", statements_render('<% if x then a = 1 else a = 2 end; a += 1 %><%= a %>')
  assert_equal "e", statements_render('<% unless x; else %>e<% end %>')
  assert_equal "big", statements_render("<% case\n   when x > 3 %>big<% else %>small<% end %>")
  assert_equal "five", statements_render('<% case x when 4 %>four<% when 5, 6 then %>five<% end %>')
end

test "assignments" do
  assert_equal "|1", statements_render('<% a, b = b, 1 %><%= a %>|<%= b %>')
  assert_equal "123", statements_render('<% (a, b), c = [1, 2], 3 %><%= a %><%= b %><%= c %>')
  assert_equal "[1, 2, [3, 4], 5]", statements_render('<% a, (b, *c), d = 1, [2, 3, 4], 5 %><%= [a, b, c, d] %>')
  assert_equal "[3, 1]|2", statements_render('<% *a, b = n %><%= a %>|<%= b %>')
  assert_equal "3", statements_render('<% a, * = n %><%= a %>')
  assert_equal "3", statements_render('<% a, = n %><%= a %>')
  assert_equal "1", statements_render('<% (a, b) = n %><%= b %>')
  assert_equal "[8, nil]", statements_render('<% a, b = 8 %><%= [a, b] %>')
  assert_equal "12", statements_render('<% @a, h["k"] = 1, 2 %><%= @a %><%= h["k"] %>')
  assert_equal "[1, 2]", statements_render('<% a = 1, 2 %><%= a %>')
  assert_equal "[1, 2, 3]", statements_render('<% a = *1..3 %><%= a %>')
  assert_equal "[3, 1, 2, 4]", statements_render('<% a = *n, 4 %><%= a %>')
  assert_equal "2",
               statements_render('<% a = nil; a ||= 5; a &&= a + 1; a += 1; a -= 2; a *= 3; a /= 2; a %= 5 %><%= a %>')
  assert_equal "1", statements_render('<% a = 2; a **= 3; a <<= 1; a |= 1; a ^= 2; a &= 7; a >>= 1 %><%= a %>')
  assert_equal "true", statements_render('<% a = false; a ||= nil; a &&= 1 %><%= a.nil? %>')
  assert_equal "1", statements_render('<% @n ||= 0; @n += 1 %><%= @n %>')
  assert_equal "5", statements_render('<% x ||= 1 %><%= x %>')
  assert_equal "6", statements_render('<% h["a"] += 5 %><%= h["a"] %>')
  assert_equal "[1, 7, 6]",
               statements_render('<% h["a"] ||= 5; h["c"] ||= 6; h["b"] &&= 7 %><%= [h["a"], h["b"], h["c"]] %>')
  assert_equal "[2, [3], 4, 3]",
               statements_render('<% a = {}; a[1] = 2; a["x"] ||= []; a["x"] << 3; a[nil] = 4 %><%= [a[1], a["x"], a[nil], a.size] %>')
  assert_equal "[2, nil, nil, 9]", statements_render('<% a = [1]; a[3] = 2; a[0] += 1; a[-1] = 9 %><%= a %>')
  assert_equal "[1, 2]", statements_render('<% (a ||= []) << 1 << 2 %><%= a %>')
  assert_equal "34", statements_render('<%= h["a"] = 3 %><%= (a = 2) + a %>')
  assert_equal "[5, 7]1", statements_render('<% i = 0; b = [5, 6]; b[i += 1] += 1 %><%= b %><%= i %>')
  assert_equal "312", statements_render('<% n.each do |y| %><% w ||= y %><%= w %><% end %>')
  assert_equal "333", statements_render('<% w = nil %><% n.each do |y| %><% w ||= y %><%= w %><% end %>')
  assert_equal "2", statements_render('<% n.each { |y| a, @b = y, y } %><%= @b %>')
end

test "while, until, for and loop" do
  assert_equal "012", statements_render('<% i = 0; while i < 3 %><%= i %><% i += 1; end %>')
  assert_equal "1,23,", statements_render('<% i = 0 %><% until i == 3 do %><%= i += 1 %><% next if i == 2 %>,<% end %>')
  assert_equal "7", statements_render('<% a = while true do break 7 end %><%= a %>')
  assert_equal "1-2,3-4,3", statements_render('<% for a, b in p %><%= a %>-<%= b %>,<% end %><%= a %>')
  assert_equal "aa", statements_render('<% for k in items do %><%= k %><% break if k == "a" %><% end %><%= k %>')
  assert_equal "120;341;",
               statements_render('<% for (a, b), i in p.each_with_index %><%= a %><%= b %><%= i %>;<% end %>')
  assert_equal "1233", statements_render('<% for @q in 1..3 %><%= @q %><% end %><%= @q %>')
  assert_equal "a1b2", statements_render('<% for k, v in h %><%= k %><%= v %><% end %>')
  assert_equal "012", statements_render('<% i = 0; loop do %><%= i %><% i += 1; break if i > 2; end %>')
  assert_equal "10", statements_render('<% r = loop do; i = 5; break i * 2; end %><%= r %>')
  assert_equal "v", statements_render('<%= loop { break "v" } %>')
end

test "next and break" do
  assert_equal "32", statements_render('<% n.each do |y| %><% next if y == 1 %><%= y %><% end %>')
  assert_equal "3",
               statements_render('<% n.each do |y| %><% case y when 1 then next when 2 then break end %><%= y %><% end %>')
  assert_equal "t3;1;",
               statements_render('<% n.each do |y| %><% if y > 1 %><% unless y == 3 %><% next %><% end %>t<% end %><%= y %>;<% end %>')
  assert_equal "3b..2b.",
               statements_render('<% n.each do |y| %><% items.each do |w| %><% next if w == "a" %><% break if y == 1 %><%= y %><%= w %><% end %>.<% end %>')
  assert_equal "|", statements_render('<% n.each do |y| %><% y > 1 or next %><% y < 3 || break %><%= y %><% end %>|')
  assert_equal "12", statements_render('<% n.each_with_index do |y, i| %><% next if i.zero? %><%= i %><% end %>')
  assert_equal "b", statements_render('<% r = items.each { |y| break y if y == "b" } %><%= r %>')
  assert_equal "[&quot;a&quot;, &quot;b&quot;]", statements_render('<% r = items.each { |y| next } %><%= r %>')
  assert_equal "[6, 0, 4]", statements_render('<% r = n.map { |y| next 0 if y == 1; y * 2 } %><%= r %>')
  assert_equal "none", statements_render('<% y = [1, 2, 3].find { |a| break "none" if a > 1 } %><%= y %>')
  assert_equal "2", statements_render('<%= n.min_by { |y| next 9 if y == 1; y } %>')
  assert_equal "[1]", statements_render('<%= n.select { |y| next true, 1 if y == 1 } %>')
  assert_equal "a1", statements_render('<% r = h.each do |k, v| %><%= k %><% break v %><% end %><%= r %>')
  assert_equal "52", statements_render('<% f = ->(y) { next 5 if y == 1; y } %><%= f.call(1) %><%= f.call(2) %>')
  assert_equal "4", statements_render('<% f = ->(y) { n.each { |w| break if w == 1 }; y } %><%= f.call(4) %>')
  assert_equal "6", statements_render('<% f = ->(y) { break 6 } %><%= f.call(4) %>')
end

test "next and break in the block of a helper" do
  assert_equal "<p>q&lt;</p>", statements_render('<%= content_tag :p do %><% next "q<" if x %>html<% end %>')
  assert_equal "<p>x</p>", statements_render('<%= content_tag :p do %>x<% next "q" if x %>html<% end %>')
  assert_equal "<p></p>|", statements_render('<%= content_tag :p do %><% next %>a<% end %>|')
  assert_equal "<p>q</p>", statements_render('<%= content_tag(:p) { next "q" } %>')
  assert_equal "|", statements_render('<%= content_tag :p do %><% break %>html<% end %>|')
  assert_equal "b&lt;|", statements_render('<%= content_tag :p do %><% break "b<" %>html<% end %>|')
  assert_equal "b|", statements_render('<%= content_tag(:p) { break "b" } %>|')
  assert_equal "<p>b</p>",
               statements_render('<%= content_tag :p do %><% items.each do |y| %><% next if y == "a" %><%= y %><% end %><% end %>')
end

test "what a helper's block answers counts when it prints nothing" do
  assert_equal "<p>a&lt;</p>", statements_render('<%= content_tag(:p) { "a<" } %>')
  assert_equal "<p>v&lt;</p>", statements_render('<%= content_tag :p do %> <% "v<" %><% end %>')
  assert_equal "<p>t</p>", statements_render('<%= content_tag :p do %>t<% "v<" %><% end %>')
  assert_equal "<p>abc</p>", statements_render('<%= content_tag :p do %><% @q = "abc" %><% end %>')
  assert_equal "<p>s</p>", statements_render('<%= content_tag :p do %><% if x %><% "s" %><% end %><% end %>')
  assert_equal "<p>s</p>", statements_render('<%= content_tag :p do %><% case x when 5 %><% "s" %><% end %><% end %>')
  assert_equal "<p><b>i</b></p>",
               statements_render('<%= content_tag :p do %><% content_tag :b do %>i<% end %><% end %>')
  assert_equal "<p></p>", statements_render('<%= content_tag :p do %><% 5 %><% end %>')
end

test "nothing is left of a helper's block that prints blanks only, but a text at its end" do
  assert_equal "<p></p>", statements_render('<%= content_tag :p do %> <% y = 1 %><% end %>')
  assert_equal "<p></p>", statements_render("<%= content_tag :p do %>\n  <% if z %>\n q\n  <% end %>\n<% end %>")
  assert_equal "<p></p>", statements_render("<%= content_tag :p do %>\u3000 <% n.each do |y| %> <% end %><% end %>")
  assert_equal "<p> </p>", statements_render('<%= content_tag :p do %> <% "v" %> <% end %>')
  assert_equal "<p></p>", statements_render('<%= content_tag :p do %> <%= z %><% end %>')
  assert_equal "<p> a </p>", statements_render('<%= content_tag :p do %> a <% end %>')
  assert_equal "<p>v&lt;</p>", statements_render('<%= content_tag :p do %> <% if x %> <% "v<" %><% end %><% end %>')
end

test "a block that spans tags is a value" do
  assert_equal "xxx3", statements_render('<%= n.map do |y| %>x<% end.size %>')
  assert_equal "[3][1][2](])(])(])",
               statements_render('<% n.map do |y| %>[<%= y %>]<% end.each do |w| %>(<%= w %>)<% end %>')
  assert_equal "[3][1][2]3-1-2", statements_render('<%= (n.map do |y| %>[<%= y %>]<% y end).join("-") %>')
  assert_equal "<b>3</b><b>1</b><b>2</b>[&quot;&lt;/b&gt;&quot;, &quot;&lt;/b&gt;&quot;, &quot;&lt;/b&gt;&quot;]",
               statements_render('<%= n.map do |y| %><b><%= y %></b><% end %>')
  assert_equal "<b>3</b><b>1</b><b>2</b>|[&quot;&lt;/b&gt;&quot;, &quot;&lt;/b&gt;&quot;, &quot;&lt;/b&gt;&quot;]",
               statements_render('<% a = n.map do |y| %><b><%= y %></b><% end %>|<%= a %>')
  assert_equal "[4, 2, 3]", statements_render('<% a = n.map do |y| %><% y + 1 %><% end %><%= a %>')
  assert_equal "312[3, 1, 2]", statements_render('<%= n.each do |y| %><%= y %><% end %>')
  assert_equal "..2", statements_render('<%= 2.times do %>.<% end %>')
  assert_equal "bbb[6, 2, 4]", statements_render('<%= n.map { |y| %>b<% y * 2 } %>')
  assert_equal "<i>a</i><i>b</i>", statements_render('<% items.each { |y| %><i><%= y %></i><% } %>')
  assert_equal "t3", statements_render('<% a = if x %>t<% 3 %><% else %>u<% end %><%= a %>')
  assert_equal "1", statements_render('<% a = if x then 1 else 2 end %><%= a %>')
  assert_equal "five", statements_render('<% a = case x when 5 then "five" end %><%= a %>')
  assert_equal "<b>1</b><b>2</b>",
               statements_render('<% f = lambda do |y| %><b><%= y %></b><% end %><% f.call(1) %><% f.(2) %>')
end

test "every iterator prints its block" do
  assert_equal "03,11,22,", statements_render('<% n.each_with_index do |y, i| %><%= i %><%= y %>,<% end %>')
  assert_equal "13,21,32,", statements_render('<% n.each.with_index(1) do |y, i| %><%= i %><%= y %>,<% end %>')
  assert_equal "03,11,22,", statements_render('<% n.each_with_index.map do |y, i| %><%= i %><%= y %>,<% end %>')
  assert_equal "13,21,32,", statements_render('<% n.map.with_index(1) do |y, i| %><%= i %><%= y %>,<% end %>')
  assert_equal "3,1,2,", statements_render('<% n.map do |y| %><%= y %>,<% end %>')
  assert_equal "3,1,2,", statements_render('<% n.select do |y| %><%= y %>,<% end %>')
  assert_equal "31,12,23,",
               statements_render('<% n.each_with_object([]) do |y, memo| %><%= y %><% memo << y %><%= memo.size %>,<% end %>')
  assert_equal "3-1;2-;", statements_render('<% n.each_slice(2) do |a, b| %><%= a %>-<%= b %>;<% end %>')
  assert_equal "[3, 1]0;[2]1;",
               statements_render('<% n.each_slice(2).with_index do |a, i| %><%= a %><%= i %>;<% end %>')
  assert_equal "31;12;", statements_render('<% n.each_cons(2) do |a, b| %><%= a %><%= b %>;<% end %>')
  assert_equal "a1b2", statements_render('<% h.each_pair do |k, v| %><%= k %><%= v %><% end %>')
  assert_equal "ab12",
               statements_render('<% h.each_key do |k| %><%= k %><% end %><% h.each_value do |k| %><%= k %><% end %>')
  assert_equal "a1b2", statements_render('<% h.map do |k, v| %><%= k %><%= v %><% end %>')
  assert_equal "a10b21", statements_render('<% h.each_with_index do |(k, v), i| %><%= k %><%= v %><%= i %><% end %>')
  assert_equal "a11b22", statements_render('<% h.each.with_index(1) do |(k, v), i| %><%= k %><%= v %><%= i %><% end %>')
  assert_equal "a1b2",
               statements_render('<% h.each_with_object([]) do |(k, v), m| %><%= k %><%= v %><% m << k %><% end %>')
  assert_equal "213", statements_render('<% n.reverse_each do |y| %><%= y %><% end %>')
  assert_equal "012", statements_render('<% 3.times do |y| %><%= y %><% end %>')
  assert_equal "123321",
               statements_render('<% 1.upto(3) do |y| %><%= y %><% end %><% 3.downto(1) do |y| %><%= y %><% end %>')
  assert_equal "1,4,7,135",
               statements_render('<% 1.step(9, 3) do |y| %><%= y %>,<% end %><% 1.step(by: 2, to: 5) do |y| %><%= y %><% end %>')
  assert_equal "9,5,1,1.0,1.5,2.0,",
               statements_render('<% 9.step(1, -4) do |y| %><%= y %>,<% end %><% 1.step(2, 0.5) do |y| %><%= y %>,<% end %>')
  assert_equal "159321",
               statements_render('<% (1..9).step(4) do |y| %><%= y %><% end %><% (1..3).reverse_each do |y| %><%= y %><% end %>')
  assert_equal "true[3, 2];false[1];",
               statements_render('<% n.group_by { |y| y > 1 }.each do |k, v| %><%= k %><%= v %>;<% end %>')
end

test "iterators for their value" do
  assert_equal "[6, 3, 8]", statements_render('<%= n.map.with_index(2) { |y, i| y * i } %>')
  assert_equal "[0, 1, 4]", statements_render('<%= n.each_with_index.map { |y, i| y * i } %>')
  assert_equal "[1, 2]", statements_render('<%= n.select.with_index { |y, i| i > 0 } %>')
  assert_equal "[6, 2, 4]", statements_render('<%= n.each_with_object([]) { |y, memo| memo << y * 2 } %>')
  assert_equal "b", statements_render('<%= h.each_with_object({}) { |(k, v), memo| memo[v] = k }[2] %>')
  assert_equal "[2, 1][[3, 1], [1, 2]]",
               statements_render('<%= n.each_slice(2).map { |a| a.size } %><%= n.each_cons(2).to_a %>')
  assert_equal "[0, 2, 4][3, 4]",
               statements_render('<%= 3.times.map { |i| i * 2 } %><%= 1.upto(4).select { |i| i > 2 } %>')
  assert_equal "[[3, 0], [1, 1], [2, 2]][[1, 0], [2, 1]]",
               statements_render('<%= n.each_with_index.to_a %><%= h.each_with_index.map { |(k, v), i| [v, i] } %>')
  assert_equal "[&quot;b&quot;]", statements_render('<%= h.select.with_index { |(k, v), i| i > 0 }.keys %>')
end

test "a block may end in a later tag wherever Ruby takes one" do
  assert_equal "a<b>", statements_render("<% x = capture do %>a<b><% end %><%= x %>")
  assert_equal "[1]a", statements_render("<% x = [capture do %>a<% end, 1] %>[<%= x[1] %>]<%= x[0] %>")
end

test "the variables of a block are gone after it, however it ends" do
  assert_equal "5|x", statements_render("<% n.each do |x| %><% w = x; break %><% end %><%= x %>|<%= defined?(w) ? 1 : \"x\" %>")
  assert_equal "5", statements_render("<% (n.each { |x| items.each { |h| z.foo } }) rescue 0 %><%= x %>")
  assert_equal "5 1", statements_render("<% f = ->(x) { z.foo }; f.call(1) rescue 0 %><%= x %> <%= h[\"a\"] %>")
end

test "a variable first assigned around a block is that one in the block, assigned yet or not" do
  hot = '<% n.each do |v| %><% cls = "hot" if v > 2 %><% end %><%= cls %>'
  assert_equal "hot", statements_render("<% cls = 'new' if z %>#{hot}")
  assert_equal "hot", statements_render("<% if z %><% cls = 'new' %><% end %>#{hot}")
  assert_equal "hot", statements_render("<% unless x %><% cls = 'new' %><% end %>#{hot}")
  assert_equal "hot", statements_render("<% case x when 1 then cls = 'new' end %>#{hot}")
  assert_equal "hot", statements_render("<% while z do cls = 'new' end %>#{hot}")
  assert_equal "hot", statements_render("<% for i in [] %><% cls = 'new' %><% end %>#{hot}")
  assert_equal "hot", statements_render("<% (cls = z.foo) rescue 3 %>#{hot}")
  assert_equal "3", statements_render('<% w = 1 if z; f = -> { w = 3 }; f.call %><%= w %>')
  assert_equal "3", statements_render('<% w = 1 if z; content_tag(:p) { w = 3 } %><%= w %>')
  assert_equal "4|4|4|", statements_render('<% n.each do |v| %><% w = 1 if z %><% [4].each { |k| w = k } %><%= w %>|<% end %>')
end

test "a variable of a block is another than one assigned around it further down" do
  assert_equal "12T12T12T",
               statements_render('<% n.each do |a| %><% [1, 2].each do |c| %><% t ||= 0 %><% t += c %><%= t %><% end %><% t = "T" %><%= t %><% end %>')
  assert_equal "truefalse",
               statements_render('<% items.each do |a| %><% [1].each do |c| %><% w = a %><% end %><% w = "n" if a == "b" %><%= w.nil? %><% end %>')
  assert_equal "39349", statements_render('<% f = ->(a) { w ||= a; w } %><%= f.call(3) %><% w = 9 %><%= w %><%= f.call(3) %><%= f.call(4) %><%= w %>')
  assert_equal "true", statements_render('<% f = -> { [1].each { |c| w = c }; w = 2 if z; w } %><%= f.call.nil? %>')
  assert_equal "3a|3b|T", statements_render('<% fs = []; items.each do |a| %><% [3].each do |c| %><% t ||= c; fs << -> { "#{t}#{a}|" } %><% end %><% t = "T" %><% @t = t %><% end %><% fs.each { |f| %><%= f.call %><% } %><%= @t %>')
end

test "a local the template was given is the one its blocks assign" do
  template = Cybertrain::Template::Template.parse(
    '<% [1, 2].each do |a| %><% [1, 2].each do |c| %><% t ||= 0 %><% t += c %><%= t %> <% end %><% t = 50 %><% end %>', "t"
  )
  given = statements_env
  given["t"] = 5
  rendered = [statements_env, given, statements_env].map { |env| Cybertrain::Template::Interpreter.new(StatementHelpers.new).render(template, env) }
  assert_equal ["1 2 1 2 ", "6 8 51 53 ", "1 2 1 2 "], rendered
end

test "an item numbered by each_with_index is a lone parameter's, where Ruby gives it alone" do
  assert_equal "312[3, 1, 2]3", statements_render('<% n.each_with_index.each do |a| %><%= a %><% end %><%= n.each_with_index.map { |a| a } %><%= n.each_with_index.count { |a| a > 0 } %>')
  assert_equal "truefalsetrue", statements_render('<%= n.each_with_index.any? { |a| a == 2 } %><%= n.each.with_index(1).all? { |a| a == 2 } %><%= n.each_with_index.none? { |a| a == 9 } %>')
  assert_equal "[3, 1, 2][[0], [1], [2]]", statements_render('<%= n.each_with_index.map { it } %><%= n.each_with_index.map { |a, *b| b } %>')
  assert_equal "2[[3, 0]]", statements_render('<%= h.each_with_index.map { |a| a }[0].size %><%= n.each_with_index.select { |a| a == [3, 0] } %>')
  assert_equal "3:0|1:1|2:2|", statements_render('<% f = ->(a, i) { "#{a}:#{i}|" } %><%= n.each_with_index.map(&f).join %>')
end

test "select and reject give a lone parameter the key" do
  assert_equal '["a"]["b"]', statements_render('<%== h.select { |k| k == "a" }.keys %><%== h.reject { |k| k == "a" }.keys %>')
  assert_equal '["b"]true', statements_render('<%== h.select { |k, v| v == 2 }.keys %><%= h.any? { |k| k.size == 2 } %>')
end

test "rescue takes errors, not what the template language lacks" do
  assert_equal "t:1: Array#first takes no block", statements_syntax_error("<%= n.first { 1 } rescue 2 %>")
  assert_equal "t:1: undefined method 'titleize' for String", statements_unknown_call("<%= 'a title'.titleize rescue '-' %>")
  assert_equal "t:1: undefined method 'inject' for Array", statements_unknown_call("<% a = n.inject { |a, b| a } rescue 0 %>")
  assert_equal "t:1: undefined method 'foo' for Integer", statements_unknown_call("<%= x.foo rescue 0 %>")
  assert_equal "t:1: undefined method 'foo' for Hash", statements_unknown_call("<% n.each { |y| h.foo rescue next } %>")
  assert_equal "t:1: undefined method 'foo' for Symbol", statements_unknown_call("<%= content_tag(:p) { :a.foo } rescue 0 %>")
  assert_equal "t:1: undefined method 'foo' for Proc", statements_unknown_call("<% f = -> { 1 } %><%= f.foo rescue 0 %>")
  assert_equal "t:1: wrong number of arguments for 'upcase'", statements_unknown_call("<%= 'a'.upcase(:ascii) rescue 0 %>")
  assert_equal "t:1: undefined helper 'chart_of'", statements_unknown_call("<%= chart_of(n) rescue 0 %>")
  assert_equal "-0--", statements_render("<%= title rescue '-' %><%= 1 / 0 rescue 0 %><%= z.foo rescue '-' %><%= true.foo rescue '-' %>")
end

test "an error names the line it stands on" do
  assert_equal "t:5: undefined method 'foo' for nil", statements_runtime_error("a\n<%\n  a = 1\n\n  b = z.foo(a)\n  c = 2 %>")
  assert_equal "t:3: undefined method 'foo' for nil", statements_runtime_error("<%=\n  [x,\n   z.foo,\n   2] %>")
  assert_equal "t:3: undefined method 'foo' for nil", statements_runtime_error("<%= 'a\nb' \\\n  \"\#{z.foo}\" %>")
  assert_equal "t:4: undefined method 'foo' for nil", statements_runtime_error("<% a = \"x\ny\n\n\#{z.foo}\" %>")
  assert_equal "t:2: undefined operation nil + Integer", statements_runtime_error("<% a = 1\n  b = z +\n    1 %>")
  assert_equal "t:3: 'return' is not supported in templates", statements_syntax_error("<%\n  a = 1\n  return %>")
end

test "what a hash, a label and a local take" do
  assert_equal "c!12", statements_render('<%= h.fetch("c") { |k| "#{k}!" } %><%= h.fetch("a") { 9 } %><%= h.fetch("b", 3) %>')
  assert_equal "1|2|3", statements_render('<% a = { k: if x then 1 else 2 end, l: unless x then 1 else 2 end, m: case x when 5 then 3 end } %><%= a[:k] %>|<%= a[:l] %>|<%= a[:m] %>')
end

test "the trees of statements" do
  assert_equal "(stmt (?: b (= a 1) nil))", statements_sexp("<% a = 1 if b %>")
  assert_equal "(= @a 1)", statements_sexp("<% @a = 1 %>")
  assert_equal "(= a (+ a 1))", statements_sexp("<% a += 1 %>")
  assert_equal "(stmt (|| a (= a 1)))", statements_sexp("<% a ||= 1 %>")
  assert_equal "(stmt (= ([] h :k) 1)) (stmt (+= ([] h :k) 1))", statements_sexp("<% h[:k] = 1; h[:k] += 1 %>")
  assert_equal "(stmt (= (a, (b, *c), @d, ([] h 1)) x))", statements_sexp("<% a, (b, *c), @d, h[1] = x %>")
  assert_equal "(stmt (rescue (. a) 1))".sub("(. a)", "a"), statements_sexp("<% a rescue 1 %>")
  assert_equal "(stmt (while a ((text \"b\"))))", statements_sexp("<% while a %>b<% end %>")
  assert_equal "(stmt (do_until a ((stmt (.b _ 1)))))", statements_sexp("<% begin; b(1); end until a %>")
  assert_equal "(stmt (for (a, b) c ((out a))))", statements_sexp("<% for a, b in c %><%= a %><% end %>")
  assert_equal "(each a |b| ((stmt (?: b (next nil) nil)) (stmt (break 1))))", statements_sexp("<% a.each do |b| %><% next if b; break 1 %><% end %>")
  assert_equal "(default a 1) (default b a) (out b)", statements_sexp("<%# locals: (a: 1, b: a, c:) %><%= b %>")
end

test "a statement says where it is written" do
  src = "<p>\n<% a = 1\n  h[:k] = 2; next_one if a %>"
  tokens = Cybertrain::Template::Lexer.tokenize(src, "t")
  nodes = Cybertrain::Template::Parser.parse(tokens, "t")
  assign = nodes[1]
  case assign
  when Cybertrain::Template::AssignNode then assert_equal "a = 1", src[assign.src_at, 5]
  else flunk "no assignment"
  end
end

test "what statements stay syntax errors, by name and line" do
  outside = "write 'next if x', 'x or next'"
  assert_equal "t:2: 'next' outside a block or a loop", statements_syntax_error("a\n<% next if x %>")
  assert_equal "t:1: 'next' in a <%= %> tag is not supported in templates: write '<% next if x %>' before it",
               statements_syntax_error("<% n.each do |y| %><%= next if y == 1 %><% end %>")
  assert_equal "t:1: 'break' outside a block or a loop", statements_syntax_error("<%= break %>")
  assert_equal "t:1: 'render partial:' takes no block: write 'render layout: \"name\" do' or 'render \"name\" do'",
               statements_syntax_error("<%= render partial: 'card' do %>a<% end %>")
  assert_equal "t:1: 'break' outside a block or a loop", statements_syntax_error("<% x == 5 or break %>")
  assert_equal "t:1: 'next' is supported only as a statement in templates, not within another expression: #{outside}",
               statements_syntax_error("<% n.each do |y| %><% a = y || next %><% end %>")
  assert_equal "t:1: 'break' from a proc is not supported in templates", statements_syntax_error("<% proc { break } %>")
  assert_equal "t:1: assigning to an attribute ('.title =') is not supported in templates", statements_syntax_error("<% @a.title = 1 %>")
  assert_equal "t:1: assigning to an attribute ('.title =') is not supported in templates", statements_syntax_error("<% a, @a.title = 1, 2 %>")
  assert_equal "t:1: flash is read only in templates", statements_syntax_error("<% flash[:notice] = 1 %>")
  assert_equal "t:1: 'rescue' is not supported in templates", statements_syntax_error("<% begin %>a<% rescue %>b<% end %>")
  assert_equal "t:1: 'return' is not supported in templates", statements_syntax_error("<% return if x %>")
  assert_equal "t:1: 'redo' is not supported in templates", statements_syntax_error("<% n.each { redo } %>")
  assert_equal "t:1: 'if x' must end within its <%= %> tag", statements_syntax_error("<%= if x %>a<% end %>")
end

test "what does not close, and what closes nothing" do
  assert_equal "t:2: 'each' without 'end'", statements_syntax_error("a\n<% n.each do |y| %>\nb")
  assert_equal "t:1: 'each' without '}'", statements_syntax_error("<% n.each { |y| %>b")
  assert_equal "t:1: 'while' without 'end'", statements_syntax_error("<% while x %>b")
  assert_equal "t:1: 'begin' without 'end'", statements_syntax_error("<% begin %>b")
  assert_equal "t:1: 'while' without a condition", statements_syntax_error("<% while %>b<% end %>")
  assert_equal "t:2: 'end' without an opening block", statements_syntax_error("<% if x %>\n<% end; end %>")
  assert_equal "t:1: 'end' without an opening block", statements_syntax_error("<% n.each { |y| %>b<% end %>")
  assert_equal "t:1: unexpected '}' in '}'", statements_syntax_error("<% n.each do |y| %>b<% } %>")
  assert_equal "t:1: 'else' without 'if'", statements_syntax_error("<% n.each do |y| %>a<% else %>b<% end %>")
  assert_equal "t:1: 'elsif' without 'if'", statements_syntax_error("<% unless x %>a<% elsif z %>b<% end %>")
  assert_equal "t:1: unexpected end of expression in 'a, b'", statements_syntax_error("<% a, b %>")
  assert_equal "t:1: unexpected '5' in 'a, 5 = n'", statements_syntax_error("<% a, 5 = n %>")
end

test "what an assignment or an iterator cannot do fails at its line" do
  assert_equal "t:1: undefined method '[]=' for nil", statements_runtime_error("<% z[1] = 2 %>")
  assert_equal "t:1: no implicit conversion of String into Integer", statements_runtime_error("<% n[\"a\"] = 2 %>")
  assert_equal "t:1: undefined operation nil + Integer", statements_runtime_error("<% h[\"c\"] += 1 %>")
  assert_equal "t:1: can't modify frozen Array: [1]", statements_runtime_error("<% frozen[0] = 2 %>")
  assert_equal "t:1: undefined method 'each' for Integer", statements_unknown_call("<% for a in 5 %><% end %>")
  assert_equal "t:1: 'step' needs a limit in templates", statements_unknown_call("<% 1.step { break } %>")
  assert_equal "t:1: each_with_object takes an Array or a Hash in templates, not a String: write map and join",
               statements_unknown_call("<% n.each_with_object(\"\") { |y, memo| memo << \"a\" } %>")
end

test "a loop over Integers makes no list, and a break ends it" do
  assert_equal "123", statements_render("<% (1..).each do |i| %><% break if i > 3 %><%= i %><% end %>")
  big = "<% big = 10 ** 15 %>"
  assert_equal "12|10:1 11:2 |5", statements_render("#{big}<% (1..big).each do |i| %><% break if i > 2 %><%= i %><% end %>|<% (10..big).each.with_index(1) { |i, at| %><% break if at > 2 %><%= i %>:<%= at %> <% } %>|<%= (1..big).each { |i| break i if i == 5 } %>")
  assert_equal "01|89|98|147", statements_render("#{big}<% big.times do |i| %><% break if i > 1 %><%= i %><% end %>|<% 8.upto(big) do |i| %><% break if i > 9 %><%= i %><% end %>|<% 9.downto(-big) do |i| %><% break if i < 8 %><%= i %><% end %>|<% 1.step(big, 3) do |i| %><% break if i > 7 %><%= i %><% end %>")
  assert_equal "12|1,5,|100:0", statements_render("#{big}<% for i in 1..big do %><% break if i > 2 %><%= i %><% end %>|<% (1..big).step(4) do |i| %><% break if i > 5 %><%= i %>,<% end %>|<% (100..big).each_with_index do |i, at| %><%= i %>:<%= at %><% break %><% end %>")
  assert_equal "321|95|3|3", statements_render("<% (1..3).reverse_each do |i| %><%= i %><% end %>|<% 9.step(2, -4) do |i| %><%= i %><% end %>|<%= 3.times { } %>|<% a = 1 %><% (2..3).each { |i| a = i } %><%= a %>")
  assert_equal "", statements_render("<% (3..1).each do |i| %>x<% end %><% 0.times do %>x<% end %><% for i in 3..1 %>x<% end %>")
end

# Ruby reads a name above its first assignment as a call, whichever turn of a
# loop it is.
test "a name above its first assignment is no variable" do
  assert_equal "t:1: undefined helper 'last'", statements_runtime_error("<% n.each do |y| %><%= last %><% last = y %><% end %>")
  assert_equal "[-][-][-]", statements_render("<% n.each do |y| %>[<%= last rescue \"-\" %>]<% last = y %><% end %>")
  assert_equal "--", statements_render("<% i = 0 %><% while i < 2 %><%= last rescue \"-\" %><% last = 1 %><% i += 1 %><% end %>")
  assert_equal "nil,nil,", statements_render("<% items.each do |y| %><%= defined?(last) || \"nil\" %>,<% last = y %><% end %>")
  # A local that the template was given is the one variable.
  assert_equal "5312", statements_render("<%= x %><% n.each do |y| %><% x = y %><%= x %><% end %>")
  assert_equal "53", statements_render("<% items.each do |y| %><%= x %><% x = 3 %><% end %>")
  assert_equal "3a", statements_render("<% items.each do |y| %><%= n [0] %><% n = [y] %><% end %>")
  assert_equal "t:1: undefined helper 'last'", statements_unknown_call("<% n.each do |y| %><%= (last [0]) if y < 3 %><% last = [y] %><% end %>")
end

test "a lambda that comes to the same `&f` with another f" do
  src = "<% apply = ->(f, d) { [1, 2, 3].map(&f).join(\".\") } %>"
  assert_equal "2.4.6.2.3", statements_render("#{src}<%= apply.call(->(a) { a == 1 ? apply.call(->(b) { b * 2 }, 1) : a }, 0) %>")
  assert_equal "1.2.3.2.3", statements_render("#{src}<%= apply.call(->(a) { a == 1 ? apply.call(:to_s, 1) : a }, 0) %>")
end

Cybertrain::Test.run!
