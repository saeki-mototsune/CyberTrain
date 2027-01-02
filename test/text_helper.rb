require "cybertrain/test"
require "cybertrain/text_helper"

T = Cybertrain::TextHelper

test "sanitize keeps the allowed tags and attributes and drops the rest" do
  assert_equal "<b>Hi</b>", T.sanitize("<b onclick=\"x()\">Hi</b><script>alert(1)</script>")
  assert_equal "<p class=\"a\">x <i>y</i></p>", T.sanitize("<p class=a style=\"color:red\">x <i>y</i></p>")
  assert_equal "<div title=\"a&quot;b\">日本</div>ok",
               T.sanitize("<STYLE>x</style><div title='a\"b'>日本</div><SCRIPT>bad</SCRIPT >ok")
  assert_equal "keep text", T.sanitize("<blink>keep</blink> <form>text</form>")
  assert_equal "<b>a</b>", T.sanitize("<b>a<!-- c --><!DOCTYPE x><?php x ?></b>")
  assert_equal "<em>x</em>", T.sanitize("<em>x</b></em>")
end

test "sanitize drops URL attributes with other schemes" do
  assert_equal "<a>x</a>", T.sanitize("<a href=\"javascript:alert(1)\">x</a>")
  assert_equal "<a>x</a>", T.sanitize("<a href=\"java&#x09;script:alert(1)\">x</a>")
  assert_equal "<a>x</a>", T.sanitize("<a href=\" JAVASCRIPT:1\">x</a>")
  assert_equal "<a>x</a>", T.sanitize("<a href=\"javascript&colon;1\">x</a>")
  assert_equal "<a>x</a>", T.sanitize("<a href=\"&#106;avascript:1\">x</a>")
  assert_equal "<img>", T.sanitize("<img src=\"data:text/html;base64,xx\">")
  assert_equal "<a href=\"/ok?a=1&amp;b=2\">y</a>", T.sanitize("<a href=\"/ok?a=1&b=2\">y</a>")
  assert_equal "<a href=\"https://x.test/a:b\">y</a>", T.sanitize("<a href=\"https://x.test/a:b\">y</a>")
  assert_equal "<a href=\"mailto:a@x.test\">m</a>", T.sanitize("<a href=\"mailto:a@x.test\">m</a>")
end

def styled(style) = T.sanitize("<p style='#{style}'>x</p>", ["p"], ["style"]).delete_prefix("<p style=\"").delete_suffix("\">x</p>")

# What Rails writes is in test/fixtures/rails_views, text/sanitize_styles. Of
# these it keeps more, or writes it in another way.
test "sanitize leaves out of a style what it cannot be sure of" do
  assert_equal "", styled("color:r\\65 d")
  assert_equal "width:1px;", styled("width:1px;color:\\72 ed;height:2px")
  assert_equal "", styled("background:\\75 rl(x)")
  assert_equal "", styled("width:1px /* x */ 2px")
  assert_equal "color:red;", styled("color:red;}position:fixed;height:1px")
  assert_equal "color:red;", styled("color:red;@import url(x);width:1px")
  assert_equal "", styled("background:linear-gradient(url(x), blue)")
  assert_equal "", styled("width:calc(expression(a))")
  assert_equal "", styled("width:a=b")
  assert_equal "height:1px;", styled("color:&lt;b&gt;;height:1px")
  assert_equal "", styled("color:red\u0000")
  assert_equal "", styled("color:\"a\nb\";width:1px")
  assert_equal "", styled("width:calc(1px")
  assert_equal "", styled("background:url(x")
  assert_equal "", styled("margin:1px,url\"x\"(y)")
end

# A step of the size of the text for each element would take minutes.
test "many elements and many tags that do not end take no longer each" do
  n = 20_000
  titles = "<title></title>" * n
  assert_equal "", T.sanitize(titles)
  assert_equal titles, T.strip_links(titles)
  assert_equal "", T.strip_tags("<script></script>" * n)
  assert_equal "<b>" * n + "</b>" * n, T.sanitize("<b>" * n + "</i>" * n)
  assert_equal "", T.sanitize("<title>" * n)
  assert_equal "x<TITLE>a</TiTlE>y", T.strip_links("x<TITLE>a</TiTlE>y")
  assert_equal "xy", T.sanitize("x<SCRIPT>a</ScRiPt>y")
end

test "sanitize escapes stray markup and closes what is left open" do
  assert_equal "<img src=\"x\"><p>unclosed <i>it</i></p> &amp; 1 &lt; 2 &gt; 0 &amp;",
               T.sanitize("<img src=x onerror=alert(1)><p>unclosed <i>it</p> & 1 < 2 > 0 &amp;")
  assert_equal "<ul><li>a</li></ul>", T.sanitize("<ul><li>a")
  assert_equal "<b>x</b>", T.sanitize("<b>x", ["b"], ["title"])
  assert_equal "x", T.sanitize("<i>x</i>", ["b"], ["title"])
end

test "strip_tags and strip_links" do
  assert_equal "Fish &amp; chips", T.strip_tags("<p>Fish &amp; <b>chips</b></p><script>x</script>")
  assert_equal "a &lt; b", T.strip_tags("a < b<!-- no -->")
  assert_equal "link and <abbr>A</abbr>", T.strip_links("<a href=\"x\">link</a> and <abbr>A</abbr>")
end

test "simple_format makes paragraphs and line breaks" do
  assert_equal "<p>Hi\n<br />there</p>\n\n<p>Next </p>", T.simple_format("Hi\nthere\n\n\nNext <script>x</script>")
  assert_equal "<p></p>", T.simple_format("")
  assert_equal "<div class=\"x\">a</div>", T.simple_format("a", " class=\"x\"", true, "div")
  assert_equal "<p><u>a</u></p>", T.simple_format("<u>a</u>", "", false)
  assert_equal "<p>a\n<br />b</p>", T.simple_format("a\r\nb\n\n")
end

test "strip_links writes a bare & as a reference and leaves the others" do
  assert_equal "a &amp; b &amp; &#38; &#x26; &amp;nope", T.strip_links("a & b &amp; &#38; &#x26; &nope")
  assert_equal "x &amp;", T.strip_links("<a href='/'>x</a> &")
end

test "strip_links makes no tag of what stood around one" do
  assert_equal "&lt;script&gt;x&lt;/script&gt;", T.strip_links("<<a>script>x<</a>/script>")
  assert_equal "&lt;img src=x onerror=y&gt;", T.strip_links("<<a href='>'>img src=x onerror=y>")
  assert_equal "x", T.strip_links("x<b title='<a>y")
  assert_equal "<i x\">j</i> k\"", T.strip_links("<i x\">j</i> k\"")
  assert_equal "a b&gt;", T.strip_links("a <!DOCTYPE x><?y?></ z></<a>b>")
  assert_equal "<style>a > b</style> <textarea><a>", T.strip_links("<style>a > b</style> <textarea><a>")
  assert_equal "日本 <em>語</em>", T.strip_links("<A HREF=x>日本</A> <em>語</em>")
  assert_equal "&lt;", T.strip_links("<")
  assert_equal "&lt;/", T.strip_links("</")
end

test "excerpt keeps the separator only where something stands" do
  assert_equal "a,b...", T.excerpt("a,b,c,d", "a", 1, "...", ",")
  assert_equal "...b,c,d", T.excerpt("a,b,c,d", "c", 1, "...", ",")
end

test "escape_javascript" do
  assert_equal "a\\\\b \\\"q\\\" \\'s\\' \\`t\\` \\$1", T.escape_javascript("a\\b \"q\" 's' `t` $1")
  assert_equal "<script>x<\\/script> </ b / c", T.escape_javascript("<script>x</script> < / b / c").sub("< / b", "</ b")
  assert_equal "1\\n2\\n3\\n\\n4", T.escape_javascript("1\n2\r\n3\r\r4")
  assert_equal "\u00E9&#x2028;x&#x2029;\u2027\u202A", T.escape_javascript("\u00E9\u2028x\u2029\u2027\u202A")
  assert_equal "", T.escape_javascript("")
end

test "simple_format of a text without words, and a cycle's HTML" do
  assert_equal "<p></p>", T.simple_format("")
  assert_equal "<div class=\"a\"></div>", T.simple_format(" \n\n ", " class=\"a\"", true, "div")
  cycle = Cybertrain::TextCycle.new(["a", "b"], [true, false])
  assert_equal ["a", true, "b", false, "a", true],
               [cycle.next_value, cycle.marked?, cycle.next_value, cycle.marked?, cycle.next_value, cycle.marked?]
end

test "highlight, excerpt and word_wrap" do
  assert_equal "You searched for: <mark>rails</mark> and <mark>Rails</mark>", T.highlight("You searched for: rails and Rails", ["rails"])
  assert_equal "<a href=\"/rails\"><mark>rails</mark></a>", T.highlight("<a href=\"/rails\">rails</a>", ["rails"])
  assert_equal "<b>x</b> y", T.highlight("x y", ["x"], "<b>\\1</b>")
  assert_equal "...s is an exam...", T.excerpt("This is an example", "an", 5)
  assert_equal "...also an example", T.excerpt("This is also an example", "an", 1, "...", " ")
  assert_equal "This is a...", T.excerpt("This is an example", "is", 5)
  assert_nil T.excerpt("This is an example", "zz", 5)
  assert_equal "Once\nupon\na\ntime", T.word_wrap("Once upon a time", 4)
  assert_equal "Once\nupon a\ntime", T.word_wrap("Once upon a time", 8)
  assert_equal "averyverylongword\nx", T.word_wrap("averyverylongword x", 5)
  assert_equal "a b\n\nc", T.word_wrap("a b\n\nc", 10)
end

test "word_wrap with a break of more than a new line" do
  assert_equal "aaa bbb\n> ccc ddd", T.word_wrap("aaa bbb ccc ddd", 7, "\n> ")
  assert_equal "a b\n> \n> c", T.word_wrap("a b\n\nc\n", 10, "\n> ")
  assert_equal "", T.word_wrap("", 10, "\n> ")
end

test "url_encode and cycle" do
  assert_equal "a%20b%26c%3D%C3%A9", T.url_encode("a b&c=é")
  c = Cybertrain::TextCycle.new(["odd", "even"])
  assert_nil c.current_value
  assert_equal "odd", c.next_value
  assert_equal "even", c.next_value
  assert_equal "odd", c.next_value
  assert_equal "odd", c.current_value
  c.restart
  assert_equal "odd", c.next_value
end

Cybertrain::Test.run!
