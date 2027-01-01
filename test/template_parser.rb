require "cybertrain/test"
require "cybertrain/template/lexer"
require "cybertrain/template/parser"

Parser = Cybertrain::Template::Parser

def parse(src)
  nodes = Parser.parse(Cybertrain::Template::Lexer.tokenize(src, "t"), "t")
  Cybertrain::Template.sexp_list(nodes)
end

# The expression inside one <%= %> tag, as an s-expression.
def expr(src)
  parse("<%= #{src} %>").delete_prefix("(out ").delete_suffix(")")
end

test "text and output" do
  assert_equal "(text \"a\") (out x) (text \"b\") (raw y)", parse("a<%= x %>b<%== y %>")
end

test "comments produce no nodes" do
  assert_equal "(text \"a\")", parse("<%# note %>a")
  assert_equal "(text \"a\")", parse("<% # a Ruby comment %>a")
end

test "literals" do
  assert_equal "1", expr("1")
  assert_equal "1000", expr("1_000")
  assert_equal "2.5", expr("2.5")
  assert_equal "\"hi\"", expr("\"hi\"")
  assert_equal "\"it's\"", expr("'it\\'s'")
  assert_equal ":title", expr(":title")
  assert_equal "nil", expr("nil")
  assert_equal "true", expr("true")
  assert_equal "false", expr("false")
  assert_equal "[1 \"a\" :b]", expr("[1, \"a\", :b]")
  assert_equal "[]", expr("[]")
  assert_equal "{a: 1, b: \"x\"}", expr("{ a: 1, b: \"x\" }")
  assert_equal "(-@ x)", expr("-x")
  assert_equal "-3", expr("-3")
end

test "string escapes and interpolation" do
  assert_equal "\"a\\nb\\\"c\"", expr("\"a\\nb\\\"c\"")
  assert_equal "(str \"Hello, \" (.name @user) \"!\")", expr("\"Hello, \#{@user.name}!\"")
  refute expr("'no \#{x}'").start_with?("(str")
  assert_equal "(str (+ a 1))", expr("\"\#{a + 1}\"")
end

test "variables" do
  assert_equal "@post", expr("@post")
  assert_equal "post", expr("post")
end

test "precedence: a + b * c" do
  assert_equal "(+ a (* b c))", expr("a + b * c")
  assert_equal "(* (+ a b) c)", expr("(a + b) * c")
  assert_equal "(- (- a b) c)", expr("a - b - c")
  assert_equal "(+ (% a b) (/ c d))", expr("a % b + c / d")
end

test "precedence: !x && y" do
  assert_equal "(&& (! x) y)", expr("!x && y")
  assert_equal "(|| a (&& b c))", expr("a || b && c")
  assert_equal "(! (.empty? x))", expr("!x.empty?")
end

test "precedence: a == b ? x : y" do
  assert_equal "(?: (== a b) \"x\" \"y\")", expr("a == b ? \"x\" : \"y\"")
  assert_equal "(&& (== a 1) (< b 2))", expr("a == 1 && b < 2")
  assert_equal "(!= (<= a b) (>= c d))", expr("a <= b != c >= d")
  assert_equal "(?: a b (?: c d e))", expr("a ? b : c ? d : e")
end

test "method calls with args, kwargs and safe navigation" do
  assert_equal "(.title @post)", expr("@post.title")
  assert_equal "(.strftime (.created_at @post) \"%Y\")", expr("@post.created_at.strftime(\"%Y\")")
  assert_equal "(&.name (.author post))", expr("post.author&.name")
  assert_equal "(.empty? (.errors @post))", expr("@post.errors.empty?")
  assert_equal "(.link_to _ \"Show\" (.post_path _ post) class: \"btn\")", expr("link_to(\"Show\", post_path(post), class: \"btn\")")
  assert_equal "(.form_with _ model: @post url: \"/posts\")", expr("form_with(model: @post, url: \"/posts\")")
  assert_equal "(.csrf_meta_tags _)", expr("csrf_meta_tags()")
end

test "calls without parentheses" do
  assert_equal "(.link_to _ \"Show\" post)", expr("link_to \"Show\", post")
  assert_equal "(.text_field f :title class: \"wide\")", expr("f.text_field :title, class: \"wide\"")
  assert_equal "(.render _ \"form\" post: @post)", expr("render \"form\", post: @post")
  assert_equal "(.yield _ :title)", expr("yield :title")
  assert_equal "(.yield _)", expr("yield")
  assert_equal "(.pluralize _ (.size (.comments @post)) \"comment\")", expr("pluralize @post.comments.size, \"comment\"")
end

test "indexing" do
  assert_equal "([] params :id)", expr("params[:id]")
  assert_equal "([] (.errors @post) :title)", expr("@post.errors[:title]")
  assert_equal "(.first ([] h \"k\"))", expr("h[\"k\"].first")
end

test "each with one and two vars" do
  src = "<% @posts.each do |post| %><%= post.title %><% end %>"
  assert_equal "(each @posts |post| ((out (.title post))))", parse(src)
  src = "<% @counts.each do |name, n| %><%= name %>=<%= n %><% end %>"
  assert_equal "(each @counts |name, n| ((out name) (text \"=\") (out n)))", parse(src)
  src = "<% items.each_with_index do |item, i| %><%= i %><% end %>"
  assert_equal "(each_with_index items |item, i| ((out i)))", parse(src)
end

test "if / elsif / else" do
  src = "<% if a %>A<% elsif b %>B<% elsif c %>C<% else %>D<% end %>"
  assert_equal "(if a ((text \"A\")) (elsif b ((text \"B\"))) (elsif c ((text \"C\"))) (else (text \"D\")))", parse(src)
  assert_equal "(if (.any? x) ((text \"y\")))", parse("<% if x.any? %>y<% end %>")
end

test "unless / else" do
  assert_equal "(unless a ((text \"x\")) (else (text \"y\")))", parse("<% unless a %>x<% else %>y<% end %>")
end

test "nested blocks" do
  src = "<% if @posts.any? %>\n<% @posts.each do |p| %>\n<% if p.published %>*<% end %>\n<% end %>\n<% end %>\n"
  assert_equal "(if (.any? @posts) ((each @posts |p| ((if (.published p) ((text \"*\"))) (text \"\\n\")))))", parse(src)
end

test "block call" do
  src = "<%= form_with(model: @post) do |f| %><%= f.label :title %><% end %>"
  assert_equal "(block (.form_with _ model: @post) |f| ((out (.label f :title))))", parse(src)
  src = "<% content_for :title do %>Hi<% end %>"
  assert_equal "(block (.content_for _ :title) || ((text \"Hi\")))", parse(src)
end

test "statements and assignment" do
  assert_equal "(stmt (.touch x))", parse("<% x.touch %>")
  assert_equal "(= total 0) (out total)", parse("<% total = 0 %><%= total %>")
end

def syntax_error(src)
  assert_raises("SyntaxError") { Parser.parse(Cybertrain::Template::Lexer.tokenize(src, "posts/show"), "posts/show") }
end

test "syntax error: if without end" do
  assert_equal "posts/show:2: 'if' without 'end'", syntax_error("<p>\n<% if x %>\nyes\n")
  assert_equal "posts/show:1: 'each' without 'end'", syntax_error("<% xs.each do |x| %>")
end

test "syntax error: if without condition" do
  assert_equal "posts/show:3: 'if' without a condition", syntax_error("\n\n<% if %>x<% end %>")
end

test "syntax error: unknown token" do
  assert_equal "posts/show:2: unexpected character '$'", syntax_error("a\n<%= post.title $ 1 %>")
  assert_equal "posts/show:1: unexpected end of expression in 'a +'", syntax_error("<%= a + %>")
  assert_equal "posts/show:1: unexpected ')' in 'foo(1))'", syntax_error("<%= foo(1)) %>")
end

test "syntax error: stray end, else and elsif" do
  assert_equal "posts/show:1: 'end' without an opening block", syntax_error("<% end %>")
  assert_equal "posts/show:1: 'else' without 'if'", syntax_error("<% else %>")
  assert_equal "posts/show:1: 'elsif' without 'if'", syntax_error("<% xs.each do |x| %><% elsif y %><% end %>")
  assert_equal "posts/show:1: 'elsif' after 'else'", syntax_error("<% if a %><% else %><% elsif b %><% end %>")
end

test "syntax error: unsupported constructs" do
  assert_equal "posts/show:1: unterminated string", syntax_error("<%= \"abc %>")
  assert_equal "posts/show:1: constants are not supported: 'Time'", syntax_error("<%= Time.now %>")
  assert_equal "posts/show:1: a do block needs a method call in '1 + 2 do |x|'", syntax_error("<% 1 + 2 do |x| %><% end %>")
  assert_equal "posts/show:1: empty <%= %> tag", syntax_error("<%= %>")
end

test "quoted keys: \"k\": v and \"k\" => v, in Hashes and keyword arguments" do
  assert_equal "{data-id: 1, aria-label: \"x\"}", expr("{ \"data-id\": 1, 'aria-label': \"x\" }")
  assert_equal "{data-id: 1, title: 2}", expr("{ \"data-id\" => 1, :title => 2 }")
  assert_equal expr("class_names(\"a\", b: on)"), expr("class_names(\"a\", \"b\" => on)")
  assert_equal expr("class_names(\"a\", b: on)"), expr("class_names(\"a\", \"b\": on)")
  assert_equal expr("class_names(\"a\", b: on)"), expr("class_names(\"a\", :b => on)")
  assert_equal expr("f(x: 1, y: 2)"), expr("f(\"x\" => 1, y: 2)")
  # a ternary's branches stay strings, spaced or not
  assert_equal "(?: on \"a\" \"b\")", expr("on ? \"a\": \"b\"")
  assert_equal "(?: on \"a\" \"b\")", expr("on ? \"a\" : \"b\"")
  # a computed key goes in as `**{ key => value }`
  assert_equal "(.f _ **{(str \"a\" x) => 1})", expr("f(\"a\#{x}\" => 1)")
  assert_equal "(.f _ **{(sym (str \"a\" x)) => 1})", expr("f(\"a\#{x}\": 1)")
end

# The first node src's tag makes, its expression.
def first_expr(src)
  found = Cybertrain::Template::Node.new
  Parser.parse(Cybertrain::Template::Lexer.tokenize(src, "t"), "t").each do |n|
    case n
    when Cybertrain::Template::OutputNode then found = n.expr
    when Cybertrain::Template::BlockCallNode then found = n.call_expr
    when Cybertrain::Template::IfNode then found = n.cond
    end
  end
  found
end

# The word of src each src_at of its first expression points at: a call's
# name, its keywords, then its arguments' own.
def places(src)
  out = Array.new(0) { "" }
  e = first_expr(src)
  case e
  when Cybertrain::Template::Call
    out << word_at(src, e.src_at)
    e.kwarg_ats.each { |at| out << word_at(src, at) }
    e.args.each { |a| out << word_at(src, literal_at(a)) }
  end
  out
end

def literal_at(node)
  case node
  when Cybertrain::Template::StrLit then return node.src_at
  when Cybertrain::Template::Interp then return node.src_at
  when Cybertrain::Template::SymLit then return node.src_at
  when Cybertrain::Template::IntLit then return node.src_at
  when Cybertrain::Template::FloatLit then return node.src_at
  when Cybertrain::Template::NilLit then return node.src_at
  when Cybertrain::Template::TrueLit then return node.src_at
  when Cybertrain::Template::IVar then return node.src_at
  when Cybertrain::Template::LVar then return node.src_at
  when Cybertrain::Template::ArrayLit then return node.src_at
  when Cybertrain::Template::HashLit then return node.key_ats[0]
  when Cybertrain::Template::Call then return node.src_at
  end
  -1
end

def word_at(src, at)
  return "none" if at < 0

  word = src[at, src.length - at].to_s
  stop = word.index(" ")
  stop.nil? ? word : word[0, stop]
end

test "nodes say where they are written, past the first line of a tag too" do
  assert_equal ["link_to", "class:", "\"data-id\":", "\"Show\"", "post"],
               places("é\n<%=\n  link_to \"Show\" , post , class: 1 , \"data-id\": 2 %>")
  assert_equal ["f", ":a", "-1", "-2.5", "nil", "true", "@post", "[1", "k:", "g", "\"x\#{y}\""],
               places("<%= f :a , -1 , -2.5 , nil , true , @post , [1 ] , { k: 1 } , g ( 1 ) , \"x\#{y}\" %>".sub("g ( 1 )", "g"))
  assert_equal ["titel"], places("<% if  post.titel  %>x<% end %>")
  assert_equal ["form_with", "model:"], places("<%= form_with model: @post  do |f| %><% end %>")
  assert_equal ["content_for"], places("<%= content_for  do %><% end %>")
end

test "the expression inside a String's interpolation is placed in the template" do
  src = "<%= t \"a \#{ post.titel } b\" %>"
  e = first_expr(src)
  at = -1
  case e
  when Cybertrain::Template::Call
    s = e.args[0]
    case s
    when Cybertrain::Template::Interp
      s.parts.each do |part|
        case part
        when Cybertrain::Template::Call then at = part.src_at
        end
      end
    end
  end
  assert_equal "titel", word_at(src, at)
end

# Where the SyntaxError of src is, as the rest of the source from there.
def fault(src)
  at = -1
  begin
    Parser.parse(Cybertrain::Template::Lexer.tokenize(src, "t"), "t")
  rescue Cybertrain::Template::SyntaxError => e
    at = e.src_at
  end
  src[at, src.length - at].to_s
end

test "a syntax error says where it is, whatever line its message names" do
  assert_equal "$ 1 %>", fault("a\n<%= foo(1,\n  $ 1 %>")
  assert_equal ") %>", fault("<%= foo(1)) %>")
  assert_equal " %>", fault("<%= a + %>")
  assert_equal "Time.now %>", fault("<%= Time.now %>")
  assert_equal "\"abc %>", fault("<%= \"abc %>")
  assert_equal "while x %>", fault("<% while x %>")
  assert_equal "Foo %>x<% end %>", fault("<% if  Foo %>x<% end %>")
  assert_equal "Foo %><% end %>", fault("<% case a %><% when 1, Foo %><% end %>")
  assert_equal "Foo} \" %>", fault("<%= \"a \#{ Foo} \" %>")
  assert_equal "if x %>\n<% y %>", fault("<p>\n<% if x %>\n<% y %>")
  assert_equal "end %>", fault("a <% end %>")
  assert_equal "case a %><% end %>", fault("<% case a %><% end %>")
end

test "the rest of Ruby's expressions" do
  assert_equal "(.size [\"a\" \"b\"])", expr("%w[a b].size")
  assert_equal "(regex \"a\" x 1)", expr("/a\#{x}/i")
  assert_equal "(=~ x (regex \"a\" 0))", expr("x =~ /a/")
  assert_equal "(.. 1 nil)", expr("1..")
  assert_equal "(... 1 n)", expr("(1...n)")
  assert_equal "(! (&& a b))", expr("not a && b")
  assert_equal "(|| (&& a b) c)", expr("a and b or c")
  assert_equal "(| (<< x 1) (** 2 (** 3 2)))", expr("x << 1 | 2 ** 3 ** 2")
  assert_equal "(-@ (** x 2))", expr("-x ** 2")
  assert_equal "(<=> (~@ x) (! y))", expr("~x <=> !y")
  assert_equal "(?: a 1 (?: b 2 3))", expr("if a then 1 elsif b then 2 else 3 end")
  assert_equal "(?: a nil 1)", expr("unless a then 1 end")
  assert_equal "(case x (when (1 *y) 2) (else 3))", expr("case x when 1, *y then 2 else 3 end")
  assert_equal "(seq 1 2)", expr("begin; 1; 2; end")
  assert_equal "(= x (= y 1))", expr("x = y = 1")
  assert_equal "(seq (= a 1) a)", expr("(a = 1; a)")
  assert_equal "(defined? x)", expr("defined?(x)")
  assert_equal "(.map [1] {|(a, b), c, ;d| a})", expr("[1].map { |(a, b), c; d| a }")
  assert_equal "(.map x {|it| (+ it 1)})", expr("x.map { it + 1 }")
  assert_equal "(.map x {|_1, _2| (+ _1 _2)})", expr("x.map { _1 + _2 }")
  assert_equal "(.map x &:to_s)", expr("x.map(&:to_s)")
  assert_equal "(.map x &f)", expr("x.map(&f)")
  assert_equal "(.each x &:show)", expr("x.each(&method(:show))")
  assert_equal "(.f _ *a **b c: c)", expr("f(*a, **b, c:)")
  assert_equal "{x => 1, a: 2, **b, c: c}", expr("{ x => 1, \"a\": 2, **b, c: }")
  assert_equal "(&.y x)", expr("x&.y")
  assert_equal "(.x _ [0])", expr("x [0]")
  assert_equal "(.call f 1)", expr("f.(1)")
  assert_equal "([] x 1 2)", expr("x[1, 2]")
  assert_equal "(.f _ (.g _ 1 2))", expr("f g 1, 2")
end

Cybertrain::Test.run!
