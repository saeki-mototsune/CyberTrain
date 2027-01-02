require "cybertrain/test"
require "cybertrain/template/lexer"

Lexer = Cybertrain::Template::Lexer

def kinds(tokens)
  tokens.map { |t| t.kind.to_s }.join(" ")
end

def texts(tokens)
  tokens.map { |t| t.text }
end

test "plain text is one text token" do
  tokens = Lexer.tokenize("hello\nworld\n", "t")
  assert_equal "text", kinds(tokens)
  assert_equal "hello\nworld\n", tokens[0].text
  assert_equal 1, tokens[0].line
end

test "empty source has no tokens" do
  assert_equal 0, Lexer.tokenize("", "t").size
end

test "all tag kinds" do
  tokens = Lexer.tokenize("a<%= x %>b<%== y %>c<% z %>d<%# note %>e", "t")
  assert_equal "text output text output_raw text code text comment text", kinds(tokens)
  assert_equal ["a", "x", "b", "y", "c", "z", "d", "note", "e"], texts(tokens)
end

test "tag code is stripped" do
  tokens = Lexer.tokenize("<%=   post.title   %>", "t")
  assert_equal "post.title", tokens[0].text
end

test "line numbers count newlines before each token" do
  tokens = Lexer.tokenize("one\n<%= a %>\ntwo\nthree <%= b %>\n\n<%= c\n  %>x<%= d %>", "t")
  lines = tokens.map { |t| "#{t.kind}:#{t.line}" }.join(" ")
  assert_equal "text:1 output:2 text:2 output:4 text:4 output:6 text:7 output:7", lines
end

test "a code tag alone on its line swallows its indentation and newline" do
  src = "<ul>\n  <% if x %>\n  <li>a</li>\n  <% end %>\n</ul>\n"
  tokens = Lexer.tokenize(src, "t")
  assert_equal "text code text code text", kinds(tokens)
  assert_equal ["<ul>\n", "if x", "  <li>a</li>\n", "end", "</ul>\n"], texts(tokens)
end

test "a comment tag alone on its line is trimmed like a code tag" do
  tokens = Lexer.tokenize("a\n  <%# c %>\nb\n", "t")
  assert_equal ["a\n", "c", "b\n"], texts(tokens)
end

test "output tags are never trimmed automatically" do
  tokens = Lexer.tokenize("  <%= x %>\nb", "t")
  assert_equal ["  ", "x", "\nb"], texts(tokens)
end

test "a code tag sharing its line with text is not trimmed" do
  tokens = Lexer.tokenize("a <% if x %>b\n", "t")
  assert_equal ["a ", "if x", "b\n"], texts(tokens)
end

test "a tag's line is taken as Rails takes it" do
  assert_equal ["a\n", "x", "\nb"], texts(Lexer.tokenize("a\n  <% x -%>\n\nb", "t"))
  # Not alone on its line, <%- and -%> take nothing.
  assert_equal ["a ", "x", " b\n  ", "y", " c\n"], texts(Lexer.tokenize("a <%- x -%> b\n  <%- y -%> c\n", "t"))
  assert_equal ["a", "x", "\nb"], texts(Lexer.tokenize("a<% x -%>\nb", "t"))
  assert_equal ["x", " y\n"], texts(Lexer.tokenize("<%= x -%> y\n", "t"))
  assert_equal ["x", "y", "b"], texts(Lexer.tokenize("<%= x -%>  \n  <% y %>\t\nb", "t"))
  # The end of the source is no line end.
  assert_equal ["a\n  ", "x"], texts(Lexer.tokenize("a\n  <% x %>", "t"))
  assert_equal ["x", "y", "\nb"], texts(Lexer.tokenize("<% x %><% y %>\nb", "t"))
end

test "a line end is a newline in the page, whatever the source has" do
  assert_equal ["a\n", "x", "b\n"], texts(Lexer.tokenize("a\r\n  <% x %>\r\nb\r\n", "t"))
  assert_equal ["a\nb ", "x", "c\n"], texts(Lexer.tokenize("a\r\nb <%= x -%>\r\nc\r\n", "t"))
  tokens = Lexer.tokenize("\r\n<% x %>\r\nb<%=\r\n  y %>", "t")
  assert_equal [1, 2, 3, 3], tokens.map { |t| t.line }
  assert_equal [1, 2, 3, 4], tokens.map { |t| t.code_line }
end

test "explicit <%- -%> trimming" do
  tokens = Lexer.tokenize("a\n    <%- x -%>\nb\n", "t")
  assert_equal "text code text", kinds(tokens)
  assert_equal ["a\n", "x", "b\n"], texts(tokens)
  tokens = Lexer.tokenize("<p>\n  <%= y -%>\n</p>", "t")
  assert_equal ["<p>\n  ", "y", "</p>"], texts(tokens)
end

test "<%% is a literal <% and %%> inside a tag is a literal %>" do
  tokens = Lexer.tokenize("a <%% b %> c", "t")
  assert_equal "text", kinds(tokens)
  assert_equal "a <% b %> c", tokens[0].text
  assert_equal ["<% b %>\n", "x", "c"], texts(Lexer.tokenize("<%% b %>\n  <% x %>\nc", "t"))
  tokens = Lexer.tokenize("<%= \"50%%>\" %>", "t")
  assert_equal "output", kinds(tokens)
  assert_equal "\"50%>\"", tokens[0].text
end

test "unterminated tag is a SyntaxError with the line" do
  msg = assert_raises("SyntaxError") { Lexer.tokenize("a\nb <%= x\n", "posts/show") }
  assert_equal "posts/show:2: unterminated <% tag", msg
end

test "a locals comment makes the locals strict, wherever it stands" do
  tokens = Lexer.tokenize("<%# locals: (post:, title:) %>\n<%= post %>", "t")
  assert_equal "comment output", kinds(tokens)
  assert Lexer.strict_locals?(tokens)
  assert Lexer.strict_locals?(Lexer.tokenize("<%# locals: () -%>\nhi", "t"))
  assert Lexer.strict_locals?(Lexer.tokenize("a\n<%# locals: (a:) %>", "t"))
  refute Lexer.strict_locals?(Lexer.tokenize("<%# just a note %>\nhi", "t"))
  # As in Rails, which reads none of these.
  refute Lexer.strict_locals?(Lexer.tokenize("<%#locals: (a:) %>", "t"))
  refute Lexer.strict_locals?(Lexer.tokenize("<%# locals:(a:) %>", "t"))
  refute Lexer.strict_locals?(Lexer.tokenize("<%# locals: (\n a:\n) %>", "t"))
end

test "a tag's src_at is where its code starts in the source, on its own line" do
  src = "é\n<p class=\"<%=\n  post.title %>\">\n  <%- if x -%>\nb<%# note %>"
  tokens = Lexer.tokenize(src, "t").select { |t| t.kind != :text }
  assert_equal ["post.title", "if x", "note"], tokens.map { |t| src[t.src_at, t.tag_text.length].to_s }
  # line stays the first line of the tag.
  assert_equal [2, 4, 5], tokens.map { |t| t.line }
  texts = Lexer.tokenize("ab<%= x %>cd", "t").select { |t| t.kind == :text }
  assert_equal [0, 10], texts.map { |t| t.src_at }
end

# Where the SyntaxError of src is, as the rest of its line from there.
def fault(src)
  at = -1
  begin
    Lexer.tokenize(src, "t")
  rescue Cybertrain::Template::SyntaxError => e
    at = e.src_at
  end
  src[at, src.length - at].to_s
end

test "a lexer error says where it is" do
  assert_equal "<%= x\n", fault("a\nb <%= x\n")
end

Cybertrain::Test.run!
