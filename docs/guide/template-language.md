---
description: "What a CyberTrain view may say: Rails' ERB tags and Ruby's grammar, interpreted at run time, with the methods, helpers, components and form builder that a template can call."
---
# Cybertrain Template Language Reference

Cybertrain views (`app/views/**/*.html.erb`) are written as Rails views are: the tags, nearly all of Ruby's grammar, and partials, locals and Hashes that behave as in Rails 8.1. They are not compiled Ruby but interpreted, so what a template may call is a list, and this page is that list, with what is missing.

## What is, and is not, Ruby here

Spinel, the compiler, has no `eval`, so a template is parsed and then run by an interpreter (D9 in `docs/design.md`), in development and in production alike. Its grammar is Ruby's, and its methods are not: each type has a fixed table of them ([Per-type method table](#per-type-method-table)), and there is no `send` and no `method_missing`. A method outside the table is an error that names it; nothing is skipped silently.

### What a template cannot say

Each of these is a `SyntaxError` with the line, found by [`cybertrain check`](check.md) and when the binary starts:

| Not in a template | Write instead |
| --- | --- |
| constants: `Time.now`, `Post::STATES`, `when String` | a value from the controller, or a [helper](#application-helpers) |
| `begin ... rescue ... end`, `ensure` | `value rescue other` ([`rescue`](#rescue)), or a helper |
| `def`, `class`, `module`, `return`, `self` | a helper; `next if x` leaves a block |
| heredocs | a String over several lines |
| `$1`, `$~` and other globals | `m = text.match(/(\d+)/)`, then `m[1]` |
| keyword parameters and a `&block` parameter of a block or a lambda | positional parameters |
| `record.title = "x"` | a local, or the controller |
| `case ... in` patterns, `3r`, `2i` | `when`, a Float |
| `defined?(post.title)`, `defined?(yield)` | `defined?(title)`, `defined?(@title)`: the name of a variable only |

Three more differ when the template runs:

- **A String is not shared.** After `b = a; a << "x"`, `b` keeps the old text, where Ruby changes both. `<<` on a String needs a local or an instance variable on its left. Arrays and Hashes are shared, as in Ruby.
- **`rescue` does not catch a method that the interpreter does not have** ([`rescue`](#rescue)).
- **At most 24 levels** of blocks and lambdas around a lambda's call, so a lambda that calls itself goes no deeper.

<details><summary>Where this lives in the source — the files of the template pipeline</summary>

The pipeline lives in `cybertrain/template/`:

| File | Role |
| --- | --- |
| `lexer.rb` | Splits source into `<% %>`/`<%= %>`/`<%== %>`/`<%# %>` tags and text, and trims blanks as Rails does |
| `parser.rb`, `expr_parser.rb`, `expr_lexer.rb`, `expr_literals.rb`, `statements.rb`, `control_flow.rb` | Read all tags of a template as one Ruby program, into an AST |
| `local_names.rb` | The locals the parser has seen assigned |
| `ast.rb` | The AST node classes the parser produces |
| `inode.rb` | `Compile` flattens the AST into monomorphic `INode`s (an integer "kind" plus typed slots) for fast interpretation |
| `interpreter.rb` | Walks the `INode`s; owns the "what methods exist" table of each type |
| `rare_values.rb`, `control.rb`, `closures.rb`, `pattern_methods.rb`, `value_methods.rb` | The interpreter's rarer operators, its statements, its lambdas, the methods of Ranges and regular expressions, and those of every value and of `nil`, `true` and `false` |
| `helpers.rb`, `link_helpers.rb`, `asset_helpers.rb`, `text_helpers.rb`, `form_helpers.rb`, `form_tags.rb`, `render_helpers.rb` | `link_to`, `form_with`, `render`, `pluralize`, ... — everything a template calls without a receiver |
| `form_builder.rb` | The `f` yielded by `form_with(...) do \|f\| ... end` |
| `engine.rb` | Loads `.html.erb` sources — from disk under a root, or from the embedded `gen/views.rb` table (`Engine.embedded`) — parses (and optionally caches) them, renders with a layout |
| `limits.rb` | `MAX_RENDER_DEPTH`, the default limit on nested renders |
| `helper_object.rb` | `HelperObject`, the base of a subsystem's helper object (the `turbo_stream` builder) |
| `turbo_stream_builder.rb`, `stream_helpers.rb` | In the package cybertrain-hotwire, loaded by `cybertrain/streams`: the `turbo_stream` builder, and `turbo_stream_from`, `signed_stream_name`, `stream_source_path` |

</details>

## Tags

| Tag | Meaning |
| --- | --- |
| `<% code %>` | Runs statements; prints nothing itself |
| `<%= expr %>` | Prints the value, HTML-escaped |
| `<%== expr %>` | Prints the value **without** escaping |
| `<%# comment %>` | Ignored, but for the [`locals:` comment](#the-strict-locals-comment) |

Blanks and line ends are Rails':

- A `<% %>` or `<%# %>` tag alone on its line takes the whole line with it, so control flow leaves no blank lines in the HTML.
- `<%= x -%>` drops the line end behind it. On the other tags `-%>` and `<%-` change nothing.
- `<%%` in the text is a literal `<%`, up to the next `%>`; `%%>` inside a tag is a literal `%>` that does not close it, which Rails does not have.
- A comment may end a tag (`<% x = 1 # note %>`).

A tag holds as many statements as you like, on lines or behind `;`, and a statement may begin in one tag and end in a later one.

### The strict-locals comment

A comment that starts with `locals:` declares the locals a template takes, almost always a partial:

```erb
<%# locals: (post:, size: 1, label: "No. #{size}", **options) %>
<%= tag.h2 post.title, **options %>
```

- A name without a default is required, a default may use the names before it, and `**options` takes the rest as a Hash with Symbol keys. `<%# locals: () %>` means that the partial takes none.
- A missing or an unknown local is an error: `"missing local 'post' for posts/_form.html.erb"`, `"unknown local 'extra' for posts/_form.html.erb"`.
- As in Rails, the comment may stand anywhere in the file, on one line, with a space after `<%#`. `<%#locals: ... %>`, and a comment over several lines, are plain comments.
- Without it a partial takes whatever it is given; `local_assigns` is the Hash of that (`local_assigns[:size]`, `local_assigns.key?(:size)`, `local_assigns.fetch(:size, 1)`).

## Expressions

### Literals

Numbers, Strings, Symbols, Arrays, Hashes, Ranges and regular expressions are written as in Ruby: `1_000`, `0xff`, `1e3`, `"a #{b}"`, `%w[a b]`, `%i[a b]`, `:"a b"`, `[*list, 4]`, `{ id:, "data-x" => 1, **rest }`, `1..5`, `/ab+/i`.

A Hash has the keys that are written, as in Ruby. `{ size: 1 }` has the Symbol `:size` and `{ "size" => 1 }` the text, and one does not find the other:

```erb
<% h = { size: 1 } %>
<%= h[:size] %>         <%# 1 %>
<%= h["size"] %>        <%# nothing: there is no such key %>
<%= counts[post.id] %>  <%# the key 7 of Comment.group(:post_id).count %>
```

`params` and `flash` are read by Symbol and by text alike.

### Variables

- **`@title` and `title` are two variables.** `@title` is the instance variable that the action set, and `nil` when nothing did. `title` is a local, or a call of the helper `title`.
- A bare name that is neither is an error, with a hint when there is an instance variable of that name: `"undefined helper 'title' (did you mean @title?)"`.
- Locals come from assignments, block parameters, `render "form", post: @post` and a controller's `render locals:`. Which template sees which is under [What a partial sees](#what-a-partial-sees).

### Method calls

```erb
post.title
post.comments.first(3)
post.author&.name               <%# nil when there is no author %>
link_to "Show", post_path(post), class: "button"
link_to("Show", post, **options)
names.map(&:upcase)
```

Blanks and parentheses are read as Ruby reads them, which shows in two places. `items.size -1` calls `size` with `-1` and is an error: write `items.size - 1`. And `show (1), 2` or `list [0]` mean what they mean in Ruby, by whether the name is a local.

A helper takes its options as keywords, as `**options` or, where Rails has an options argument, as a Hash in braces: `link_to "Show", post, { class: "button" }`. Beside keywords a Hash in braces is an argument of its own, as in Ruby: `link_to "All", { action: :index }, class: "button"`.

A Hash whose keys are text, such as what the client sent, cannot set an option that changes what a helper does: `render(**hash)` with the key `"partial"` is an error, and `"host"` in a path helper is a query parameter.

### Operators

All of Ruby's, with Ruby's precedence: arithmetic and `**`, `==` `!=` `<=>` `===` `<` `>` `<=` `>=`, `=~` `!~`, `&&` `||` `!`, `and` `or` `not`, `? :`, `..` `...`, `&.`, `<<`, `& | ^ ~`, `defined?` (of a variable's name only).

- Arithmetic takes Integers and Floats. `+` also joins Strings and Arrays, `-`, `&` and `|` take Arrays, `*` repeats a String or an Array, and `"%d of %d" % [1, 2]` formats.
- An Integer to a negative power is an error, since there are no Rationals; an Integer divided by 0 is the error `"divided by 0"`.
- `==` of two saved records compares model and `id`. A `SafeString` equals a String of the same text.

## Statements

### Conditionals and `case`

```erb
<% if @posts.empty? %>None<% elsif @posts.size > 9 %>Many<% else %>Some<% end %>
<%= link_to "Edit", edit_post_path(@post) if admin? %>

<% case @post.status %>
<% when "draft", "review" %>unpublished
<% when /\Apub/ %>live
<% else %>?
<% end %>
```

`if`, `unless` and `case` are values too: `<% css = if @on then "on" else "off" end %>`. `when` compares as Ruby's `===` does with a value, a Range or a regular expression; a class is a constant, which a template cannot name. A `case` without a subject takes conditions.

### Loops

```erb
<% @posts.each_with_index do |post, i| %>
  <% next if post.hidden? %>
  <%= i + 1 %>. <%= post.title %>
  <% break if i == 9 %>
<% end %>
```

`each` and its kin, `3.times`, `1.upto(5)`, `for x in list`, `while`, `until` and `loop do` print their body at each turn, with `next` and `break`, which may carry a value. `next` and `break` stand as statements of their own: write `<% next if x %>`, not `y = x || next`.

A loop over a Range of Integers keeps no list of them, so its length costs nothing and `(1..).each` runs until its `break`. `map`, `select` and `to_a` make the list.

### Blocks

A block is `{ |x| ... }` or `do |x| ... end`, in one tag or over several, with Ruby's positional parameters: `|a, b = 1, *rest|`, `|(key, value), i|`, `it`, `_1`. `&:name`, `&method(:helper)` and `&block` pass one on.

| Called on | Methods that take a block |
| --- | --- |
| Array, Range | `each` `each_with_index` `each_with_object` `each_slice` `each_cons` `reverse_each` `map`/`collect` `select`/`filter` `reject` `find`/`detect` `any?` `all?` `none?` `count` `sum` `sort_by` `min_by` `max_by` `group_by` `index_by` `to_h` |
| Hash | the same, over its pairs; `each_pair` `each_key` `each_value`; `fetch(key) { }` |
| Integer | `times` `upto` `downto` `step` |
| String | `sub` `gsub` |
| a helper | `form_with`, `content_for`, `content_tag`, `tag.div` and others, and [your own](#application-helpers) |

- `with_index` follows `each`, `map` and the others: `<% posts.each.with_index(1) do |post, n| %>`.
- `select` and `reject` of a Hash answer a Hash. `group_by` has the block's values as its keys, a Symbol or a number as it is.
- `sum` adds numbers; for Strings use `join`.
- `inject`, `reduce`, `flat_map`, `filter_map`, `partition` and `sort { }` are not there. Use `each_with_object`, `sum`, `map` and `sort_by`, or compute the value in a helper.
- A variable first assigned in a block ends with the block; one from outside is the same variable inside, as in Ruby.

### Lambdas

```erb
<% row = ->(name, value = "-") do %>
  <tr><th><%= name %></th><td><%= value %></td></tr>
<% end %>
<% row.call("Author", @post.author) %>
<% row.("Views") %>
```

`lambda { }`, `proc { }` and `->(x) { }` see the variables around them. Call one with `.call`, `.()` or `[]`, or pass it as `&row`.

### Assignment

```erb
<% total = 0 %>
<% @posts.each { |post| total += post.views } %>
<% first, *rest = @posts.to_a %>
<% @title ||= "Posts" %>
<% options[:class] = "wide" %>
```

Locals, instance variables and items of an Array or a Hash take `=` and every `op=`; `a, (b, *c) = list` takes a list apart. An assignment is also a value: `<% if (user = @post.author) %>`.

### `rescue`

`<%= @post.author.name rescue "unknown" %>` catches what goes wrong with a value: a method called on `nil`, a comparison of a String with a number, a division by zero, an error that a helper raises.

It does not catch a method, or a helper called with arguments, that does not exist here (`title.titleise rescue "-"`): that would hide a gap or a typo behind the fallback. The error is `Cybertrain::Template::UnknownCall`.

## Per-type method table

These methods can be called on a value, beside the [operators](#operators) and the methods of [Blocks](#blocks). `nil?`, `present?`, `blank?`, `presence` and `in?(list)` are there on every value; text of white space alone is blank, Unicode's included.

| Type | Methods | Example |
| --- | --- | --- |
| `String` | `upcase` `downcase` `capitalize` `strip` `size`/`length` `empty?` `to_s` `to_i` `html_safe` `html_safe?` `include?(s)` `start_with?(s, ...)` `end_with?(s, ...)` `match?(re)` `match(re)` `sub` `gsub` `scan` `split`, `s[0]`, `s[0..3]`, `s[/re/]` | `title.strip.upcase` |
| `SafeString` | `html_safe` `html_safe?` `to_s`, and the methods of a String, whose answer is no longer safe | `raw('<b>').size` |
| `Integer` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` | `post.comments.size.zero?` |
| `Float` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` `round` `round(n)` `floor` `ceil` | `price.round(2)` |
| `Time` | `year` `month` `day` `hour` `min` `sec` `strftime(fmt)` `to_s` `to_i` | `post.created_at.strftime('%Y-%m-%d')` |
| `Array` | `size`/`length`/`count` `empty?` `any?` `none?` `first` `first(n)` `last` `last(n)` `take(n)` `drop(n)` `reverse` `include?(x)` `join(sep)` `to_a` `to_h` `tally` `sum` `min` `max` `sort` `uniq` `compact` `flatten` `zip(other)` `to_s`, `a[0]`, `a[1..]`, `a[0, 2]` | `post.comments.any?` |
| `Hash` | `h[key]` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `key?(k)` `size`/`length`/`count` `empty?` `any?` `none?` `keys` `values` `compact` `to_a` `to_s` | `options.fetch(:size, 1)` |
| `Range` | `begin` `end` `first(n)` `last(n)` `include?(x)` `cover?(x)` `step(n)` `to_a`, and an Array's methods | `(1..5).to_a.join(" ")` |
| `Regexp`, `MatchData` | `match?(s)` `match(s)` `source`; `m[1]` `m[:name]` `captures` `named_captures` `pre_match` `post_match` `to_a` | `title.match(/(\d+)/)` |
| a lambda or proc | `call(...)` `.(...)` `[...]` | `row.call(1)` |
| `Errors` | `any?` `empty?` `count`/`size` `full_messages` `full_messages_for(a)` `messages` `details` `attribute_names` `key?(a)`/`include?(a)` `added?(a, type)` `of_kind?(a, type)` `objects` `first`, plus `errors[:attr]` and the block methods of [Blocks](#blocks) | `post.errors.full_messages.join(', ')` |
| `Error` (one of `errors`) | `attribute` `type` `message` `full_message` `options` `details` | `error.full_message` |
| `Params` | `key?(k)`/`has_key?(k)`/`include?(k)` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `empty?`, plus `params[key]` | `params[:id]` |
| `Page` (`Relation#page`) | `number` `per` `row_offset` `next?` `prev?` `next_number` `prev_number` | `@page.next?` |
| `Symbol` | `to_s` | `:draft.to_s` |
| `true`, `false` | `to_s` `inspect` `try` | `admin?.to_s` |
| `nil` | `to_s` `to_a` `to_h` `to_i` `to_f` `inspect`, and `try`, which answers `nil` | `@posts.to_a.size` |

An unlisted method is a `RuntimeError` (`"undefined method 'first' for Time"`), and so are arguments that a listed one does not take.

Printed with `<%= %>`, an Array and a Hash show as `inspect` shows them, with the quotes escaped (`{size: 1, "a" => nil}`, as Ruby 3.4 writes it); a record prints as `#<Post id: 7>`, in an Array or a Hash too, never with its attributes; anything else prints its `to_s`.

## Models in templates

A `Cybertrain::Model` subclass (a generated `Post`, `Note`, ...) resolves a bare name in this order (`Interpreter#model_method`):

1. Seven built-ins, always available: `id`, `persisted?`, `new_record?`, `destroyed?`, `marked_for_destruction?`, `to_param` (`id.to_s`), `errors` (an `Errors`, [Per-type method table](#per-type-method-table)).
2. `read_attribute(:name)` — a generated column.
3. `read_association(:name)` — a generated `has_many`, `has_one` or `belongs_to`.
4. `call_view_method(:name)` — a hand-written, argument-less `def` the model generator found in `app/models/**/*.rb` (no arity, ever).

```erb
<%= post.title %>            <%# read_attribute %>
<% post.comments.each do |c| %>...<% end %>   <%# read_association %>
<%= post.summary %>          <%# call_view_method %>
<%= post.errors.full_messages.join(", ") %>
```

If the three lookups (2 to 4) all answer `nil`, `attribute_or_method?(:name)` decides whether that was a legitimate name that just holds `nil` (returns the `nil`) or a typo (`"undefined method 'bogus' for Post"`).

**Generated models answer it from their schema.** `spin run gen` emits `attribute_or_method?` in every model as a `case` over its columns (a renamed column under both names), its associations and its public view methods, so `<%= post.titel %>` on a generated model is `"posts/show:3: undefined method 'titel' for Post"`, while a column that holds `nil` renders empty. The *base* `Cybertrain::Model#attribute_or_method?` (in `model.rb`) still returns `true`: a hand-written `Cybertrain::Model` subclass that does not override it renders an unknown name as empty.

Two saved models compare with `==` by model name and `id` (`Model#==`); a record that is not saved (id 0) is equal to nothing, itself included. The operator is reachable as the ordinary `==` operator (native equality dispatch, not `call_method`).

## Helpers and the form builder

Every receiverless call goes to `Helpers#helper_call` (`helpers.rb`), which tries, in order: the built-ins below; the helpers of a loaded subsystem (`turbo_stream_from`, `turbo_stream`, `signed_stream_name` and `stream_source_path` exist with `require "cybertrain/streams"`, from the package [cybertrain-hotwire](realtime.md#adding-the-package)); inside a [component's](#components) template, that component's view methods (for a call without a block); in a request, the controller's `helper_method` methods ([Concerns and `helper_method`](requests.md#concerns-and-helper_method)); a name ending in `_path`/`_url` as a generated route helper (via `Cybertrain::Views.url_resolver`, raising `"no routes"` until the app installs one); the [application's helpers](#application-helpers); or it raises `"undefined helper 'name'"`.

| Helper | Signature | Notes / example |
| --- | --- | --- |
| `link_to` | `link_to(text, address, **attributes)`, `link_to(address, **attributes) do ... end` | `text` is escaped unless it is a `SafeString`; every other option is an attribute (`target:`, `rel:`); `method:` writes `data-method`, which does nothing without JavaScript that reads it ([Links and buttons](#links-and-buttons)) |
| `button_to` | `button_to(text, address, method:, params:, form:, form_class:, **attributes)`, `button_to(address, ...) do ... end` | one button in a `<form class="button_to">`; the other options are the button's attributes ([Links and buttons](#links-and-buttons)) |
| `form_with` | `form_with(model:, url:, scope:, method:, **options) do \|f\| ... end` | `model:` new → collection route + POST, persisted → member route + PATCH; `[parent, child]` for a nested route, `[:admin, @article]` for a namespaced one; `url:`/`method:` override them; `scope: :q` names the fields `q[term]`; the rest is in [Forms](#forms) |
| `select_tag` | `select_tag(name, option_tags = nil, include_blank:, prompt:, multiple:)` | `select_tag "order", options_for_select([["Newest", "new"], ["Oldest", "old"]], "old")` → `<select name="order" id="order">...</select>`; `option_tags` that is not a `SafeString` is escaped; `multiple: true` names it `order[]`; other keywords are attributes |
| `options_for_select` | `options_for_select(choices, selected = nil)` | the `<option>` lines of values, `[text, value]` pairs or a Hash (`options_for_select("A" => 1)`); `selected` is a value or an Array of them, compared as Strings; groups are `grouped_options_for_select`'s |
| `options_from_collection_for_select` | `options_from_collection_for_select(records, :id, :name, selected = nil)` | one `<option>` per record, its value and text read as `f.collection_select` reads them |
| `t`, `translate` | `t(key, scope:, default:, count:, locale:, name: value)` | the text at `key` in the request's locale, escaped; `t(".title")` in `posts/index.html.erb` reads `posts.index.title`, in the partial `posts/_form.html.erb` `posts.form.title`; a key ending in `_html` prints its HTML and escapes the values ([Internationalization](i18n.md#looking-up-text)). `scope: "posts"` goes before the key. `default:` is a text, a Symbol (another key), a Hash of plural forms, or a list of these. A block raises |
| `l`, `localize` | `l(time_or_date, format: :short, locale:, zone:)` | the locale's `time.formats` / `date.formats`, or a strftime pattern with the locale's day and month names ([Dates and times](i18n.md#dates-and-times)) |
| `label_tag`, `text_field_tag`, `hidden_field_tag`, `submit_tag` | `label_tag(name, text = nil)`, `text_field_tag(name, value = nil)`, `hidden_field_tag(name, value = nil)`, `submit_tag(value = "Save changes")` | the form tags without a model: `label_tag(:term)` → `<label for="term">Term</label>`; `submit_tag` is named `commit` and writes `data-disable-with` (`data: { disable_with: false }` leaves it out); other options are attributes; the others are listed in [Forms](#forms) |
| `check_box_tag` | `check_box_tag(name, value = "1", checked = false)` | a checkbox without a model and without a hidden field, so an unchecked box sends nothing: `check_box_tag :remember_me` → `<input type="checkbox" name="remember_me" id="remember_me" value="1">`; other keywords are attributes |
| `render` | `render "name"` / `render "name", k: v` / `render partial: "name", locals: { k: v }` / `render partial: "comment", collection: @comments` / `render @comments` / `render component: "card", k: v` | see [Layouts, `yield`, `content_for`, partials](#layouts-yield-content_for-partials), [Collections](#collections) and [Components](#components) |
| `h`, `escape` | `h(text)` | escapes; a `SafeString` passes through unescaped |
| `raw` | `raw(text)` | wraps text in a `SafeString` (prints unescaped) |
| `pluralize` | `pluralize(count, singular, plural = nil, plural:, locale:)` | `pluralize(1, "comment")` → `"1 comment"`; `pluralize(2, "mouse")` → `"2 mice"` (Rails' default English inflections, via `Cybertrain::Inflector`, in an English page only: in another locale the word is kept; app-defined inflections are not supported); explicit third arg always wins |
| `truncate` | `truncate(text, length: 30, omission: "...", separator:, escape: true)` | `truncate("Hello world", length: 8)` → `"Hello..."`; counts characters; the answer is escaped HTML (`escape: false` for none); a block's output follows a text that was cut. For a limit in bytes, Ruby code has `String#truncate_bytes(limit)`: at most `limit` bytes, the "…" at the end of a cut text included, never half a character (`omission: ""` for no mark) |
| `sanitize` | `sanitize(html, tags: [...], attributes: [...])` | Rails' allowlist (`b`, `i`, `a`, `p`, `ul`, `img` ... with `href`, `src`, `class`, `title` ...): other tags are dropped with their text kept, `script`, `style`, `iframe` and the like with their content, comments too; `href`/`src` keep only `http`, `https`, `mailto`, `tel`, `ftp` or a relative URL, read after character references are decoded (`java&#x09;script:` is dropped); unclosed tags are closed; `style` among the `attributes:` keeps the CSS that Rails keeps, and drops a declaration that can be read in two ways |
| `strip_tags`, `strip_links` | `strip_tags(html)`, `strip_links(html)` | the text without any tag (and without `script` and `form` elements); the HTML without its `<a>` tags |
| `simple_format` | `simple_format(text, attributes = {}, sanitize: true, wrapper_tag: "p")` | `"a\nb\n\nc"` → `<p>a\n<br />b</p>\n\n<p>c</p>`, the text sanitized first (`sanitize: false` prints it as given); the attributes are the wrapper's, and the two options stand behind them: `simple_format(text, {}, wrapper_tag: "div")` |
| `highlight` | `highlight(text, phrases, highlighter: '<mark>\1</mark>')` | each phrase (ASCII case ignored), or what a Regexp matches, outside a tag wrapped; the text is sanitized; a block raises, unlike in Rails |
| `excerpt` | `excerpt(text, phrase, radius: 100, omission: "...", separator: "")` | `excerpt("This is an example", "an", radius: 5)` → `"...s is an exam..."`; nil (prints nothing) when the phrase is absent |
| `word_wrap` | `word_wrap(text, line_width: 80, break_sequence: "\n")` | lines broken at the last blank that fits |
| `mail_to`, `phone_to`, `sms_to` | `mail_to(email, name = nil, subject:, cc:, bcc:, body:, reply_to:, **attributes)` | `<a href="mailto:me@x.test?subject=Hi%20there">...</a>` |
| `cycle`, `current_cycle`, `reset_cycle` | `cycle("odd", "even", name: "default")` | the next value on each call during one render; other values start the cycle again |
| `link_to_if`, `link_to_unless`, `link_to_unless_current` | `link_to_if(condition, name, url, **attributes)` | the link, or the name alone (escaped); a block writes what stands in place of the link |
| `form_for`, `form_tag`, `fields_for`, `fields` | `form_for(record, as:, url:, html: {}) do \|f\| ... end`, `form_tag(url, method:) do ... end`, `fields_for(:person, record) do \|f\| ... end` | Rails' older forms of `form_with`, and a builder whose fields are named `person[...]` outside a form ([Forms](#forms)) |
| `number_with_delimiter` | `number_with_delimiter(n, delimiter: ",", separator: ".", minor_units: 0)` | `1234567` → `"1,234,567"`; `-1000` → `"-1,000"`; `1234.5` → `"1,234.5"` |
| `number_with_precision` | `number_with_precision(n, precision: 3, delimiter: "", separator: ".", strip_insignificant_zeros: false, minor_units: 0)` | `111.2345` → `"111.235"`; `precision: 0` → `"111"` |
| `number_to_human` | `number_to_human(n, precision: 3, units: {}, format:, delimiter:, separator:, minor_units: 0)` | `1234` → `"1.23 Thousand"`, `1234567` → `"1.23 Million"`; `units: { thousand: "K" }` replaces a unit's name (`unit`, `thousand` ... `quadrillion`) |
| `number_to_percentage` | `number_to_percentage(n, precision: 3, format: "%n%", delimiter: "", separator: ".")` | `100` → `"100.000%"` |
| `number_to_currency` | `number_to_currency(n, unit: "$", precision: 2, format: "%u%n", delimiter: ",", separator: ".", minor_units: 0)` | `1234.5` → `"$1,234.50"`; a negative number `1999` with `minor_units: 2` → `"$19.99"`; writes `-` before the format |
| `number_to_human_size` | `number_to_human_size(n, precision: 3, delimiter:, separator:)` | `1234` → `"1.21 KB"` (base 1024); `1` → `"1 Byte"` |
| `time_ago_in_words` | `time_ago_in_words(time)` | Rails-style buckets, no seconds precision: `"less than a minute"` … `"about 1 hour"` … `"3 days"` … `"about 1 year"`, from the locale's `datetime.distance_in_words` (ja `"2分"`) |
| `distance_of_time_in_words` | `distance_of_time_in_words(from, to = 0, include_seconds: false, scope:, locale:)` | the same buckets between two Times, Dates or numbers of seconds, in either order: two hours apart → `"about 2 hours"` |
| `content_for` / `content_for?` | `content_for(:key) do...end`, `content_for(:key, "text")`, `content_for?(:key)` | see [Layouts, `yield`, `content_for`, partials](#layouts-yield-content_for-partials) |
| `capture`, `concat`, `provide` | `capture do ... end`, `concat(text)`, `provide(:key, "text")` | what a block printed, as a value; a print from a `<% %>` tag; `content_for` of one text |
| `j`, `escape_javascript`; `u`, `url_encode`; `html_escape` | `j(text)` | a text for a JavaScript string, for a URL, and `h` under its long name |
| `request`, `response`, `controller`, `controller_name`, `controller_path`, `action_name` | `request.path`, `request.headers["Accept"]` | a fixed list of readers of this request; the last three are texts. `session`, `cookies` and `headers` are not there: give the template the value, or write a [`helper_method`](requests.md#concerns-and-helper_method) |
| `csrf_meta_tags` / `csrf_token` | | empty / absent with no controller session |
| `csp_meta_tag` / `content_security_policy_nonce` | | `<meta name="csp-nonce" content="...">` / the nonce alone, this request's [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts) nonce; `""` when no policy applies |
| `javascript_tag` | `javascript_tag(nonce: true) do ... end`, `javascript_tag(js, **attributes)` | the content in a `<script>`, between Rails' CDATA comment lines (not escaped: never put request data in it), with the nonce when `nonce: true` and a policy applies. For JSON write `tag.script` |
| `asset_path`, `image_path`, `asset_url`, `path_to_image`, ... | `asset_path("logo.svg")`, `image_url("logo.svg", host:, protocol:)` | `/assets/logo-1a2b3c4d.svg` (see [Assets](assets.md#helpers)); a URL or a path starting with `/` comes back as given |
| `stylesheet_link_tag` | `stylesheet_link_tag("application", media:, nonce:, data: {...})` | `<link rel="stylesheet" href="/assets/application-1a2b3c4d.css">` (`.css` added when missing); any other option is written as an attribute |
| `javascript_include_tag` | `javascript_include_tag("legacy", nonce:, defer: true)` | `<script src="/assets/legacy-1a2b3c4d.js"></script>` (`.js` added when missing); any other option is written as an attribute |
| `image_tag` | `image_tag(source, alt:, size:, srcset:, **attributes)` | `<img src="/assets/logo-1a2b3c4d.svg" alt="Logo" width="16" height="16">` for `size: "16x16"` (or `"16"`), which raises beside `width:` or `height:`; no `alt` is made up, `alt: ""` is written |
| `video_tag`, `audio_tag`, `picture_tag`, `favicon_link_tag`, `preload_link_tag`, `auto_discovery_link_tag` | `video_tag("intro.mp4", controls: true)` | Rails' tags, with its arguments |
| `javascript_importmap_tags` | `javascript_importmap_tags(entry = "application")` | the import map, a `modulepreload` link per preloaded pin and `import "application"`, each with the nonce when a policy applies ([Assets](assets.md#the-import-map)); needs a request |
| `flash`, `notice`, `alert` | | `Hash`-like: `flash[:notice]`; `notice` and `flash.notice` are the same message, `alert` and `flash.alert` that of `:alert`. A local or a helper of yours named `notice` or `alert` goes first |
| `params` | | the current `Cybertrain::Params` |
| `request_path` | | current path, `""` with no controller |
| `url_for` | `url_for(target, format:, anchor:, k: v)` | `String` as-is, `Model` → member route, `[parent, child]` → nested route, `[:admin, record]` → namespaced route, `:articles` → the route of that name, `url_for(action: :index)` → that action, the controller of the request unless given; `host:` makes the whole URL; the other keywords are appended as a path helper appends them (`url_for("/x", format: :csv)` → `/x.csv`) |
| `current_page?` | `current_page?(path, check_parameters: false, method:)` | whether this GET or HEAD request is for `path` (a trailing slash aside; with a query in `path`, the query must match too); a record or an Array goes through `url_for`; false for any other method; needs a request; `method:` asks for other methods (a Symbol or a list), and `controller:` with `action:` may stand in place of `path` |
| `paginate` | `paginate(page, path, param:)` | `page` is a `Cybertrain::Page` (from `Relation#page`); renders `<nav class="pager">` with "Newer" (`rel="prev"`), `<span class="pager-current">Page N</span>` and "Older" (`rel="next"`), a link left out when there is no such page. Each link is `path` plus the current request's query string with `page` replaced (dropped for page 1), re-encoded and HTML-escaped; a `path` with its own `?query` uses that instead. A `Page` also answers `number`, `per`, `row_offset`, `next?`, `prev?`, `next_number`, `prev_number` in a template (`<% if @page.next? %>`). A `Cybertrain::KeysetPage` (from `Relation#keyset_page`) renders "First", except on the first page, and "Older" with `after` in place of `page`; it answers `per`, `next?`, `next_cursor` and `first?`. `param:` (a String or a Symbol) names another parameter than `page` or `after`, for a page where that name is taken or that holds two lists ([Pagination](models.md#pagination)) |
| `*_path` / `*_url` | e.g. `post_path(post)`, `posts_path(page: 2, format: :json)` | generated by the app, resolved via `Cybertrain::Views.url_resolver`; keywords go to the query string, `format:` adds the extension and `anchor:` the fragment ([Redirects and query strings](requests.md#redirects-and-query-strings)) |
| `tag` | `tag.div(content, attrs) do ... end` | the tag builder: see [The tag builder](#the-tag-builder) |
| `content_tag` | `content_tag(name, content = nil, attrs, escape = true)`, or with a `do` block | `content_tag "p", "<i>", class: "n"` → `<p class="n">&lt;i&gt;</p>`; the same rules as `tag` |
| `safe_join` | `safe_join(array, sep = "")` | joins into a `SafeString`; every item, those of lists within it too, and the separator are escaped unless they are one: `safe_join([tag.b("a"), "<"], " ")` → `<b>a</b> &lt;` |
| `class_names`, `token_list` | `class_names(*values)` | Rails' `class_names`/`token_list`: the words of Strings and Symbols, of Arrays (nested too) and of each Hash key whose value is truthy, each word once; keyword arguments are one more such Hash: `class_names("btn", active: @on, big: false)` → `"btn active"` |
| `dom_id` | `dom_id(record, prefix = "")` (the prefix is positional, as in Rails) | `"article_12"`, `"new_article"` for an unsaved record, `dom_id(@article, "edit")` → `"edit_article_12"` (`Cybertrain::Html.dom_id` in Ruby) |
| `dom_class`, `dom_target` | `dom_class(record, prefix = nil)`, `dom_target(record, :comments)` | `"article"`, with a prefix `"edit_article"`; the `dom_id`s and the texts as one id, `"article_12_comments"` |
| `field_id`, `field_name` | `field_id(:post, :title, :hint, index:, namespace:)`, `field_name(:post, :tags, multiple: true, index:)` | the `id` and the `name` of a form's field, outside the form: `"post_title_hint"`, `"post[tags][]"` |
| `to_sentence` | `to_sentence(list, words_connector:, two_words_connector:, last_word_connector:, locale:)` | `"a, b, and c"` in the words of the locale, each item escaped; `list.to_sentence` is the same as a text |
| `escape_once` | `escape_once(text)` | `h` that leaves the entities of the text: `"1 < 2 &amp; 3"` → `1 &lt; 2 &amp; 3` |
| `turbo_stream_from` | `turbo_stream_from(*stream, streams: [], ws: false, **attributes)` | one `<turbo-stream-source>` subscribing the page to the stream that the arguments name together (Strings, Symbols and records: `turbo_stream_from @article, :comments` is `"articles:12:comments"`); `streams:` takes a list of streams instead; `ws: true` gives a `ws://`/`wss://` URL and needs a request; other options are attributes. See [Realtime](realtime.md#turbo-streams) |
| `signed_stream_name` | `signed_stream_name(*stream, streams: [])` | the signed token alone, for hand-written JavaScript |
| `stream_source_path` | `stream_source_path(*stream, streams: [], mode: "json")` | the stream endpoint's path with the token and `mode=json` (or `"raw"`) |
| `turbo_frame_tag` | `turbo_frame_tag(*ids, src:, **attributes) do ... end` | `<turbo-frame id="article_3" src="...">...</turbo-frame>`; a record gives its `dom_id`, with a prefix behind it `edit_article_3` (`turbo_frame_tag @article, "edit"`); several names are joined by `_`. No id, or `id:`, raises |
| `turbo_stream` | `turbo_stream.replace(target, content, partial:, locals:, method:)`, `.update(target, html:)`, `.append(target) do ... end`, `.prepend`, `.before`, `.after`, `.remove(target)`, `.replace_all(selector, ...)` (`_all`), `.refresh` | one `<turbo-stream action="...">` element, for a `*.turbo_stream.erb` template; the target is a DOM id, a record or `[record, :prefix]`, and for the `_all` forms a CSS selector; at most one of a second argument, a block, `partial:` (with `locals:` or `collection:`), `template:` and `html:` |
| `turbo_stream_action_tag` | `turbo_stream_action_tag(action, target:, targets:, template:, **attributes)` | the element of any action, for actions of your own |
| `turbo_refreshes_with` | `turbo_refreshes_with(method: :morph, scroll: :preserve)` | how Turbo refreshes the page, in the layout's `<head>` (`content_for :head`) |
| `turbo_exempts_page_from_cache`, `turbo_exempts_page_from_preview`, `turbo_page_requires_reload` | `turbo_exempts_page_from_cache` | how Turbo caches, previews and reloads the page, in the layout's `<head>` |
| `cache` | `cache key, expires_in:, skip_digest: do ... end`; `cache_if cond, key do`, `cache_unless cond, key do` | the block's HTML, stored under `views/<template>:<digest>/<key>` and answered from the cache while the key holds ([Fragment caching](background-and-operations.md#fragment-caching)) |
| `time_tag` | `time_tag(time, text = nil, format:, zone:, **attributes)`, or with a block | `<time datetime="2026-11-10T12:00:00Z">November 10, 2026 12:00</time>`; a Date gives `2026-11-10`; without `format:` the text is the locale's `:long` format; `format:` is a format name (`:short`, `:long`, or any other the dictionaries hold), formatted by `l` in the request's locale, or a strftime String (with English day and month names) (an unknown directive raises, and so does a width or flag strftime would read differently: `%6L`, use `%6N`; `:` only in `%:z`; no padding flag on `%F %T %D %R %r %c %x %X %v`; a width on a number replaces its padding, `%5e` gives `"    5"`) |

Every helper text argument follows one rule: a `SafeString` passes through unescaped, anything else is escaped — `link_to raw('<b>raw</b>'), post` prints the bold tag literally, but `link_to post.title, post` escapes it.

The six number helpers are `Cybertrain::NumberHelper`'s, which Ruby code calls as module functions with the same keywords (`Cybertrain::NumberHelper.number_to_currency(price, unit: "€")`). They take an Integer, a Float or a numeric String (decimal columns are Floats) and round half up on the digits of its decimal text, so the output is the same on both runtimes; anything else raises `ArgumentError` (`"number_with_delimiter: \"abc\" is not a number"`), as does a precision outside 0 to 100. In a template `nil` renders `""` (a nullable decimal column prints as empty, as in Rails); `Cybertrain::NumberHelper` called from Ruby still raises `ArgumentError` for `nil` (`"number_with_delimiter: nil is not a number"`). In a template the defaults come from the request's locale (`number.*` in the dictionaries: ja's `number_to_currency(1234)` is `"1,234円"`), and a keyword given wins; from Ruby they are the English ones shown above. Four of them, `number_with_delimiter`, `number_with_precision`, `number_to_human` and `number_to_currency`, also take `minor_units: n` for a number that counts cents or the like: its decimal point moves `n` digits to the left, on the digits, so an Integer of any size prints exactly. It changes nothing else: `precision:` keeps its own default, so in a locale whose currency has none (ja) dollars need `precision: 2` as well.

### Links and buttons

- The helpers take Rails 8.1's arguments and write its HTML: an option that Rails writes as an attribute is an attribute. An unknown option of a helper that writes no attributes, such as `truncate`, raises an `ArgumentError` that names it.
- **Names.** `data_confirm: "Sure?"` on a link or a `button_to` is `data-confirm="Sure?"`. Any other name keeps its underscore, as in Rails: write `data: { turbo_frame: "f" }`, not `data_turbo_frame:`.
- **A link with a method.** `link_to "Delete", @post, data: { turbo_method: :delete }` is Turbo's spelling, `method: :delete` that of rails-ujs. Without the JavaScript either one is a plain GET link, so prefer `button_to`.
- **`button_to`** of a saved record sends PATCH unless `method:` says otherwise. `params:` become hidden fields, `form:` are the attributes of the form and `form_class:` its class.
- **Addresses.** An unsaved record leads to its collection (`/posts`), and `nil` to the page's own action.
- **What a request may name.** `method`, `remote`, `params`, `form` and `authenticity_token` must be written as Symbols: a `**hash` with the text key `"method"` is an error.
- **Assets.** `stylesheet_link_tag :app` and `:all`, `integrity: true`, `preload_links_header: true` and a `host:` with `%d` raise: name each stylesheet, write the hash itself and one host. No `Link` header is sent.
- **Not there.** `json_escape`, `cdata_section`, `number_to_phone`, the options `significant:`, `locale:` and `negative_format:` of the number helpers, and `render` with `template:` or `variants:` in a template.

### Forms

```erb
<%= form_with model: @post, class: "wide" do |f| %>
  <%= f.label :title %>
  <%= f.text_field :title, autofocus: true %>
  <%= f.submit %>
<% end %>
```

- `form_with`, `form_for` and `form_tag` take Rails' options, among them `html:`, `namespace:`, `index:`, `format:` and `authenticity_token:`. Any other is an attribute of the form. Without a block they write the opening tag, but for `form_for`, which needs one.
- Without `model:` and `url:`, `form_with` posts to the page it is on.
- A file field makes its form `multipart/form-data` by itself. `multipart: true` is needed only for an `<input type="file">` written as HTML.
- A form with a name and no record (`scope: :post`, `form_for :post`, `fields_for :post`) shows the values of `@post` when there is one.
- The tags without a builder are Rails' too: `text_area_tag`, `radio_button_tag`, `file_field_tag`, `button_tag`, `field_set_tag`, `image_submit_tag`, `email_field_tag` and the other `*_field_tag`, `grouped_options_for_select` and `option_groups_from_collection_for_select`. `time_zone_options_for_select` and `weekday_options_for_select` are not there.

The CSRF token is a hidden field of each form that is not GET:

- A form to another site gets none, where Rails sends it: another host, a subdomain of the application included, or an address that browsers may read as one. A token of your own, `authenticity_token: "text"`, is always written.
- `form_for ..., remote: true` keeps the token, which Rails leaves out.
- `formaction:` on a button inside a form does not remove the form's token, as in Rails. Never take that address from a request.

What raises, with a message that says what to write: `model: nil`, `builder:`, `action:`, `as:` and `remote:` in `form_with`, and `scope:`, `model:` and `local:` in `form_for`, as do its `class:` and `id:`, which belong in `html:`.

### The tag builder

`tag` evaluates to a builder (`Cybertrain::Html::TagBuilder`); any method called on it is an element, rendered by `Cybertrain::Html.tag` (also callable from Ruby: `Html.tag("a", { href: "/x" }, "Go")`):

```erb
<%= tag.div(class: "card") do %>
  <%= tag.h2 @article.title, id: dom_id(@article) %>
<% end %>
<%= tag.input type: "text", name: "q", disabled: true %>   <%# <input type="text" name="q" disabled="disabled"> %>
<%= tag.path d: "M0 0 L10 10" %>                         <%# <path d="M0 0 L10 10" /> %>
<%= tag.my_widget data: { turbo_frame: "f" } %>          <%# <my-widget data-turbo-frame="f"></my-widget> %>
```

- `<%= tag %>` alone prints nothing.
- The element name is the method name with `_` turned into `-`. A name of other letters goes to `content_tag`: capitals, `:`, `_` and `.` may stand in it (`content_tag "foreignObject"`), another character is an error (`"invalid element name 'a b'"`).
- Content is the one positional argument (escaped unless a `SafeString`, so `tag.script("alert(1)")` prints its text escaped) or the block's **output** (`do ... end`, or `{ expr }` whose value is printed escaped); the block wins. With neither, `tag.div` is `<div></div>`.
- Void elements (`area base br col embed hr img input link meta source track wbr`) render without a closing tag; content or a block for one is an error (`"br is a void element"`).
- Attributes are the keyword arguments, written as Rails writes them. `nil` leaves one out, and `false` too where HTML has a boolean attribute (`disabled`, `hidden`); `title: false` is `title="false"`. A boolean attribute that is set is `disabled="disabled"`.
- An Array is joined with spaces, and `class:` takes what `class_names` takes (`class: ["btn", { active: @on }]`). `data:` and `aria:` Hashes give `data-key="v"` / `aria-key="v"`, with underscores turned into dashes.
- Under `data:` a String, a Symbol and a number are written as they are, and anything else as JSON: `data: { ids: [1, 2] }` is `data-ids="[1,2]"`.
- Every value is escaped once: a `SafeString` keeps its entities, and its `"` becomes `&quot;`. `escape: false` on `tag.x` escapes nothing; on `content_tag` it is an attribute, as in Rails, whose fourth argument does it.
- Two things raise where Rails writes something: a Hash for another attribute than these (`"attribute 'style' cannot be a Hash"`), and a name that no attribute can have (`"invalid attribute name 'data-a b'"`). `"@click"` is allowed.

### FormBuilder (`f` in `form_with ... do |f|`)

Every method returns a `SafeString`; an unlisted one is a `RuntimeError` (`"undefined method 'color_wheel' for FormBuilder"`).

| Method | Renders |
| --- | --- |
| `f.label :title` / `f.label :title, "Text"` | `<label for="post_title">Title</label>` — default text is the humanized attribute (`published_at` → "Published at", `author_id` → "Author"); explicit text is escaped unless a `SafeString`; a block writes the content, and gets `label.translation`, the default text |
| `f.text_field :title` (also `email_field`, `password_field`, `number_field`, `date_field`, `datetime_field`, `datetime_local_field`, `month_field`, `week_field`, `phone_field`, `time_field`, `range_field`, `color_field`, `search_field`, `telephone_field`, `url_field`, `hidden_field`) | `<input type="..." name="post[title]" id="post_title" value="...">`; `password_field` never emits `value=`; `telephone_field` is `type="tel"`; a Time is written as the browser reads it (`2026-11-10`, `2026-11-10T12:00:00`, `12:00:00.000`) |
| `f.select :status, ["draft", "published"]` (also `include_blank:`, `prompt:`, `selected:`, `disabled:`, `multiple:`) | `<select name="post[status]" id="post_status">` with one `<option>` per choice, the current value selected; choices are values, `[text, value]` pairs, or a Hash or `[label, [choices]]` groups for `<optgroup>`; `multiple: true` names it `post[status][]` and writes a hidden empty input first; the attributes stand in a Hash behind the options (`f.select :status, list, { prompt: "-" }, { class: "wide" }`) or among them; a block writes the `<option>`s itself |
| `f.collection_select :author_id, @authors, :id, :name` | a `<select>` with one `<option>` per record, its value and text read from the two methods; `f.grouped_collection_select :city_id, @countries, :cities, :name, :id, :name` has an `<optgroup>` per record |
| `f.fields_for :address, record do \|af\| ... end` | a builder for the same form whose fields are named `post[address][street]` / `id="post_address_street"` and read `record` (none without it); for an association the model [accepts nested attributes](associations.md#nested-attributes) for, the fields are named `post[comments_attributes][0][body]`, the block repeats for each record and a saved one gets a hidden `id` field; `f.fields :address, model: record` is its shorter form, with `form_with`'s keywords |
| `f.collection_check_boxes :tag_ids, @tags, :id, :name` / `f.collection_radio_buttons :author_id, @authors, :id, :name` | a hidden empty input (`include_hidden: false` leaves it out), then per record an `<input type="checkbox" name="post[tag_ids][]">` (or `radio`, `name="post[author_id]"`) and its `<label>`; checked are the values of `checked:` (one or an Array) or of the attribute; a block gets each item (`box.check_box`, `box.label`, `box.text`, `box.value`, `box.object`) and writes it |
| `f.date_select :published_on` (also `datetime_select`, `time_select`) | selects named `post[published_on(1i)]` (year), `(2i)` (month, English names unless `use_month_numbers: true`), `(3i)` (day), and for times `(4i)` (hour) and `(5i)` (minute); `start_year:`, `end_year:` (5 years around the value by default), `include_blank:`, `discard_day:`, `minute_step:`; `time_select` keeps the date in hidden inputs. `params.permit(:published_on)` (and `expect`) puts the parts back together as `"2026-03-07"` or `"2026-03-07 09:30:00"` (nil when a date part is blank) — Rails does that when the model assigns them |
| `f.radio_button :status, "draft"` | `<input type="radio" name="post[status]" id="post_status_draft" value="draft">`, checked when the value matches (`checked:` overrides) |
| `f.file_field :cover` (also `accept: "image/*"`, `required: true`) | `<input type="file" name="post[cover]" id="post_cover">` — never a `value=`, and the attribute need not be a column; its form becomes multipart by itself; `multiple: true` names it `post[cover][]` with `multiple="multiple"` after a hidden empty input (`include_hidden: false` leaves it out), read with `attachables` ([Attached files](attachments.md#attached-files)); `direct_upload: true` adds Rails' `data-direct-upload-url` |
| `f.text_area :body`, `f.textarea :body, size: "40x5"` | `<textarea name="post[body]" id="post_body">\n...</textarea>` (leading `\n`, as Rails does — browsers eat the first newline) |
| `f.check_box :published`, `f.checkbox`, `f.check_box :role, {}, "admin", "member"` | hidden `value="0"` input then the real checkbox, so an unchecked box still submits `"0"`; `include_hidden: false` leaves the hidden input out; the last two arguments are the values sent for a checked and an unchecked box |
| `f.submit` / `f.submit "Text"` | default text `"Create Post"`/`"Update Post"` (by `persisted?`), `"Save Post"` for a form with a name alone, or `"Save changes"`; it has `data-disable-with`, which `data: { disable_with: false }` leaves out |
| `f.button` / `f.button "Text", class: "x"` / `f.button do ... end` | a `<button type="submit">` with the text of `f.submit`; `f.button :draft, value: "1"` sends `post[draft]` |
| `f.object`, `f.object_name`, `f.id`, `f.index`, `f.field_id(:title, :hint)`, `f.field_name(:title)` | the form's record, name, `id` and index, and the `id` (`post_title_hint`) and `name` (`post[title]`) that a field has |

With a model, a field's value is the model's column of that name, or else its view method (an argument-less public method of `app/models/<model>.rb`, as Rails' `public_send` would find it). With a model, fields are named `post[title]`/`id="post_title"` (`Inflector.underscore(model.model_name)` as scope); `form_with(..., scope: :q)` uses `q[title]`/`id="q_title"` instead; with `form_with(url: ...)` and no model or scope, the bare attribute name is used for both. Every attribute value and option text is escaped once (a `SafeString` as it is, except that in an attribute its `"` becomes `&quot;`, as in Rails, so it cannot close the quotes).

Any other keyword is an attribute of the field, written as [the tag builder](#the-tag-builder) writes it, and may stand in a Hash of its own. `id:`, `name:`, `value:` and a label's `for:` replace the ones that the form works out.

When the attribute has errors, its label and its field each stand in `<div class="field_with_errors">`; hidden fields and buttons do not. The `<div>` starts a new line, so a label beside its field needs a style: `.field_with_errors { display: contents; }`.

What differs from Rails:

- `object:`, `skip_default_ids:` and `allow_method_names_outside_object:` on a field raise, as do `year_format:` and its kin on a date select, and `autosave: true` of `search_field`.
- `f.weekday_select` and `f.time_zone_select` are not there.
- A keyword of `f.select` that is no option becomes an attribute; Rails drops it.
- An option that `form_with` or `form_for` does not know becomes an attribute of the form; Rails drops it. `cybertrain check` warns of one that is nearly an option's name, such as `modle:`.
- The hidden input of a `multiple:` select stands outside the `<div>` of an error.
- A nested builder in a form without a name has the fields `tags[name]`; Rails writes `[tags][name]`.

## Application helpers

A module under `app/helpers/` is a helper module, as in Rails: every public method in it can be called from any template, without a receiver.

```ruby app/helpers/prices_helper.rb
module PricesHelper
  def price(value, unit: "USD", precision: 2)
    amount = Cybertrain::Cast.float(value).round(Cybertrain::Cast.int(precision))
    Cybertrain::Html.tag("span", { class: "price" }, "#{amount} #{unit}")
  end

  def panel(title, &block)
    Cybertrain::Html.tag("section", { class: "panel" }, Cybertrain::Html.safe_join([Cybertrain::Html.tag("h2", {}, title), yield]))
  end
end
```

```erb
<%= price @item.cost %>                  <%# <span class="price">12.5 USD</span> %>
<%= price @item.cost, unit: "EUR" %>
<%= panel "Totals" do %><p><%= @total %></p><% end %>
```

- **Generated dispatch.** Templates cannot `send`, so `spin run gen` reads `app/helpers/**/*.rb` as text ([What the generator reads](how-it-works.md#what-the-generator-reads)) and writes `gen/helpers.rb`: an `ApplicationHelpers` class that includes every module (and the route helpers) and a `case` over the helper names. Add or change a helper's signature, and the next build regenerates it (the development server does both). `cybertrain generate helper prices` writes an empty `PricesHelper` and a test.
- **What is a helper.** Public instance methods of a `module` (`def self.x`, setters and everything after `private` or `protected` are not), whatever their file. A template passes values by position or keyword, so every parameter is named: `*rest`, `**opts`, `...` are generator errors, as is a required parameter after an optional one. A helper takes at most three optional parameters (the generated `case` has one arm per combination given, so an omitted keyword gets the method's own default). A wrong call is an `ArgumentError` at render time: `"wrong number of arguments for 'price' (given 0, expected 1)"`, `"unknown keyword 'cur' for 'price' (known: unit, precision)"`.
- **Reserved names.** A helper may not be named like a framework helper (`link_to`, `render`, `tag`, `dom_id`, `params`, `content`, ...), like a method of `Cybertrain::Template::Helpers` (public or private: the `include` would replace it for the framework too), `yield`, or with a `_path` / `_url` ending (the route helpers answer those); the same name in two modules is an error as well. `spin run gen` stops with the file, the line and the reason.
- **Values.** Arguments arrive as the template's values (String, Integer, Float, `nil`, a record, an Array, a Hash); narrow them with `Cybertrain::Cast` (`Cast.str`, `Cast.int`, `Cast.float`) before arithmetic. What a helper returns is printed like any value: a `String` is escaped, a `SafeString` is not, so build HTML with `Cybertrain::Html.tag(name, attrs, content)`, `Html.safe_join`, `Html.class_names`, `Html.dom_id`, `Html.escape`, `Cybertrain::SafeString.of` or the Ruby forms of the link helpers, `link_to_path(text, path, attrs)` and `button_to_path(text, path, attrs)` (`method:` inside `attrs`).
- **Blocks.** A helper with a `&block` parameter takes a `do ... end` block; `yield` (no arguments) returns what the block printed, as a `SafeString`.

## Components

A component is a class with keyword arguments and a template beside it, in [ViewComponent](https://viewcomponent.org)'s shape:

```ruby app/components/card_component.rb
class CardComponent < Cybertrain::Component
  def initialize(title:, value: 0, tone: "neutral")
    @title = title
    @value = value
    @tone = tone
  end

  def value_text = "#{@value} pts"
  def tone_class = "card--#{@tone}"
end
```

```erb app/components/card_component.html.erb
<%= tag.div(class: class_names("card", tone_class)) do %>
  <h3><%= @title %></h3><p><%= value_text %></p><%= content %>
<% end %>
```

```erb
<%= render component: "card", title: "Visitors", value: @count %>
<%= render component: "card", title: "Notes", tone: "warm" do %>
  <p><%= @note %></p>
<% end %>
```

- The template reads the component's instance variables (`@title`), its public methods without parameters and its `attr_reader`s by name (`value_text`; `title` needs an `attr_reader :title`), its public methods with parameters as calls whose arguments are checked as a helper's are (`label_for(user, tone: "warm")`), and `content`, what the `do` block printed (`""` without one). It renders without a layout, can render partials and other components, and counts toward `max_render_depth` like a partial. A partial it renders sees the component's instance variables, not its methods. Of a parent class such as `ApplicationComponent` it sees nothing: no method, no reader and no instance variable. A framework helper's name goes first, so `spin run gen` refuses a public method or an `attr_reader` named like one (`tag`): give it another name, or read `@tag`. A bare partial name in a component template (`render "chip"`) is looked up under `app/components/` (`app/components/_chip.html.erb`); a name with a directory (`render "shared/note"`) under `app/views/` as usual.
- A component is named by its snake-case name without `_component`, as a partial is named by its path: `"card"` for `CardComponent`, `"admin/user_row"` for `Admin::UserRowComponent` (`app/components/admin/user_row_component.rb`). Templates cannot name constants.
- `spin run gen` writes `gen/components.rb` from a lexical scan, as for helpers: the class line, the `@x =` assignments, the public `def`s with their parameters (read as a helper's; one that takes a block, `*rest` or `...` is refused) and the `initialize` keywords. `initialize` takes keywords only (at most three of them optional), and its template must exist; a missing keyword or an unknown one is an `ArgumentError` at render time. An unknown component is `Cybertrain::Component::Unknown`: `` "no component 'crad' (app/components/crad_component.rb, then `spin run gen`)" ``. `content` is reserved: an `initialize` keyword or an `@content` instance variable of that name would be overwritten by the block's output, so `spin run gen` refuses it, naming the file and line. `app/views/components/` stays a view directory like any other (a `ComponentsController`'s); only `app/views/__components/` is reserved, the names component templates are kept under.
- `cybertrain generate component card title value:integer` writes the class, its template and a test that renders it with `render_inline` and checks it with `assert_select` ([Testing streams and components](testing.md#testing-streams-and-components)).

### Rendering outside a request

A broadcast, a job or a mail body renders without a request:

```ruby
html = Cybertrain::Views.render_partial("articles/article", article: article)   # app/views/articles/_article.html.erb
card = Cybertrain::Views.render_component(CardComponent.new(title: "Visitors", value: 12))
```

Both return the HTML as a String, with the application's helpers. Path helpers work (`article_path(article)`), a `*_url` helper starts with `Cybertrain.url_root` (`http://localhost:3000` unless `config/app.rb` sets it), strict locals are checked, and forms (`form_with`, `button_to`) render without the authenticity token (a Turbo page submits the one from `csrf_meta_tags`). A helper that needs a request raises `Cybertrain::Views::OutsideRequest` (`"csrf_token needs a request"`): `csrf_token`, `csrf_meta_tags`, `params`, `flash`, `request_path`, `request`, `response`, `controller`, `controller_name`, `controller_path`, `action_name`, `current_page?`, `content_security_policy_nonce` (so `csp_meta_tag` and a tag helper given `nonce: true`), `javascript_importmap_tags` and `turbo_stream_from ... ws: true`. `paginate` links carry only the path's own query string. (A bare `Cybertrain::Template::Helpers.new(nil)`, as a unit test might build, answers those without raising: with empty values, except that `javascript_importmap_tags` still renders its tags; `turbo_stream_from ... ws: true` raises `OutsideRequest` there too.)

## Layouts, `yield`, `content_for`, partials

The page renders first, then its layout around it:

```erb
<title><%= yield :title %></title>
<%= yield %>
```

`yield` prints the page; `yield :key` prints what `content_for :key` collected, or an empty text. The layout reads the instance variables, those that the page assigned too, and the locals of the controller's `render locals:`, but not a local that the page assigned: give it `@heading` or `content_for`. A page fills a slot with `content_for`, anywhere in its body (order relative to `yield` does not matter — the page fully renders before the layout does):

```erb
<% content_for :title do %>Post: <%= @post.title %><% end %>
<% content_for :title, " (draft)" %>   <%# appends: calls accumulate, they don't replace %>
```

### Per-controller layouts

An action renders inside `app/views/layouts/application.html.erb` (when it
exists) unless its controller, a parent or a concern it includes chooses
another:

```ruby
class AdminController < ApplicationController
  layout :choose_layout                 # a method: a name, false for none, nil for the parent's

  private

  def choose_layout
    return "print" if action_name == "receipt"   # app/views/layouts/print.html.erb

    request.header("Turbo-Frame").to_s.empty? ? nil : "frame"
  end
end
```

`layout "admin"` alone names one layout for every action. `spin run gen`
reads the `layout` line (a quoted name, `false`, a method's Symbol,
a lambda or `nil`, with `only:` / `except:`) and writes the controller's
`controller_layout(action)`. **The last line alone counts**, as in Rails: an
action that its `only:` or `except:` leaves out has the parent's layout, and
so has `layout nil`. A concern's lines count at its `include`. `render layout: "x"` uses
`layouts/x` for one call and `render layout: false` none; a leading `layouts/`
is accepted (`layout "layouts/x"` is `layouts/x`). A `layout` line or
`render layout:` that names a layout that does not exist raises
`Cybertrain::MissingTemplate` (`"missing layout layouts/x for AdminController"`,
a class distinct from `Cybertrain::Template::MissingTemplate`); only the
default `application` layout is optional (an action renders bare without it). Only html is
rendered in a layout; another format's template renders without one. gen
refuses a constant, an `if:`, and a `layout` line in a class method.

### Partials and `render`

```erb
<%= render "form", post: @post %>
<%= render partial: "form", locals: { post: @post } %>
<%= render "comments/comment", comment: c %>
```

- A bare name with no `/` resolves in the **current template's own directory** (via an env key the rendering machinery sets, `__template_dir`): `render "form"` from `posts/show` looks for `posts/_form.html.erb`. A name containing `/` is an explicit path; only its last segment gets the `_` prefix (`"comments/comment"` → `comments/_comment.html.erb`).
- Locals may come as a Hash too: `render "form", options`, or `render "form", **options`.
- `render partial:` takes Rails' options: `locals:`, `object:` and `as:` (one value, under the partial's name or another), `collection:`, `spacer_template:`, `layout:` (a partial around it), `formats:` and `cached:`. Any other raises, `variants:` and `handlers:` too: `render partial: "row", post: @post` says to put `post` into `locals:`.
- With a block the partial is a layout: its `yield` prints the block, and may hand it values.

```erb app/views/posts/_table.html.erb
<table><% posts.each do |post| %><tr><%= yield post %></tr><% end %></table>
```

```erb app/views/posts/index.html.erb
<%= render "table", posts: @posts do |post| %><td><%= post.title %></td><% end %>
<%= render layout: "box", locals: { title: "Posts" } do %><p><%= @posts.size %></p><% end %>
```

A block with `partial:` or with a collection is an error, and so is a `break` out of the block.

### What a partial sees

- The instance variables, `params`, `flash`, and the locals it is given. Not the caller's locals: pass `post: post`.
- What it gives back to its caller: the instance variables it assigns and its `content_for`. Its own locals end with it. A [component](#components) gives back nothing but its HTML.

### Collections

```erb
<%= render partial: "comment", collection: @comments, as: :comment, spacer_template: "divider" %>
<%= render @comments %>      <%# each record's comments/_comment.html.erb %>
<%= render @comment %>       <%# one record, no counter %>
<%= render component: "comment", collection: @comments %>
```

- `collection:` renders the partial once per item of an Array or a relation, which it loads, as the local named by `as:` (the partial's own name by default), with `<as>_counter` counting from 0, the `locals:` given to each and `spacer_template:` (a partial) between items; an empty collection renders nothing and answers `nil`, so `<%= render(@posts) || "None yet" %>` prints the fallback. A partial with strict locals gets the counter only when it declares it, and the item wins over a local of the same name.
- Beside the counter there is `<as>_iteration`, with `index`, `size`, `first?` and `last?`; a partial with strict locals gets it, too, only when it declares it. `layout:` puts a partial around each item.
- `cached: true` keeps each item's HTML in the cache ([Fragment caching](background-and-operations.md#fragment-caching)).
- `render @comments` picks each record's partial from its model, `<plural>/_<singular>` (`admin/notes/_note` for an `Admin::Note`), so a list may mix models.
- A component whose one required keyword is named after it (`CommentComponent` with `comment:`) gets `CommentComponent.with_collection(items)`, and `render component: "comment", collection: @comments` renders it once per item, passing `comment_counter:` when `initialize` declares it. `collection:` takes no other keyword (`render component: "comment", collection: @comments, extra: 1` is an error naming it); the block's content is not passed.

### File resolution (`engine.rb`)

`"posts/show"` and `"posts/show.html.erb"` name the same template. Development reads `app/views/` from disk with `cache: false` (a file is re-read and re-parsed whenever its mtime or size changes, and that re-parse writes the engine's cache, so the development server always serves with one worker and ignores `SPINEL_WORKERS`, saying so in its boot banner); the test environment reads from disk with `cache: true` (parsed once). A production binary never touches disk: `cybertrain build` runs `spin run gen -- --embed-views`, which writes every `*.erb` under `app/views/` (dotfiles and symlinked directories skipped) into `gen/views.rb`, and `Engine.embedded(sources)` parses every entry once, when the binary boots (error messages keep the same `posts/show.html.erb:12` shape), so a template with a syntax error stops the boot instead of failing its page; a binary whose table is empty refuses to boot in production. A missing template raises `Cybertrain::Template::MissingTemplate` — `"Missing template <full path>"` from disk, `"Missing template posts/nope.html.erb (embedded)"` from the table.

File lookups resolve the view root and template path through symlinks and only load regular files inside that root. Paths that escape it (including through symlinks) raise `MissingTemplate`; `exists?` returns false for those paths.

## Errors

The exception classes, in `ast.rb`'s `Cybertrain::Template` namespace (distinct from `::SyntaxError`/`::RuntimeError`):

- **`SyntaxError`** — raised while a template is parsed, before any of it runs. Shape: `"<template>:<line>: <what>"`, e.g. `"posts/show:2: 'if' without 'end'"`, `"posts/show:1: unterminated <% tag"`, `"posts/show:1: constants are not supported: 'Time'"`. Raised directly by `Engine#template` (hence `#render`/`#render_with_layout`) when a page or layout file fails to parse — never caught or rewrapped by the interpreter.
- **`RuntimeError`** — raised while evaluating, same message shape, but `<template>` is whichever template is *currently rendering* (`Interpreter#render` swaps `@name` in and out) — a partial's own error keeps the partial's name and line, never the caller's: `"posts/_row:1: undefined method 'bogus' for String"`.
- **`UnknownCall`** — a `RuntimeError` for a method or a helper that does not exist here, or arguments that a method does not take. A `rescue` in a template lets it through ([`rescue`](#rescue)).

Any plain `StandardError` from a helper or `FormBuilder`/custom-object method call (a bare `raise "text"`, `ArgumentError`, `KeyError`, even a `Cybertrain::Template::RuntimeError` from a nested `render`) is caught and "relocated": rewritten to `"<current template>:<current line>: <original message>"`, unless it is already exactly the last-relocated message (a nested `render` already stamped its own, more specific location), in which case it passes through unchanged. A `Cybertrain::Template::SyntaxError` raised by a helper (a partial that fails to parse, mid-render) is never rewrapped — it keeps its own `"<partial>:<line>: ..."` message and class, so a broken partial is always reported as a `SyntaxError` about itself, not a `RuntimeError` about whoever rendered it.

`Cybertrain::Views::OutsideRequest` and `Cybertrain::Component::Unknown` also pass through unwrapped, keeping their class, so a caller of `Views.render_partial` can rescue them.

`MissingTemplate` (`StandardError`, `engine.rb`) is raised **unwrapped**, no `template:line` prefix, from a top-level `Engine#template`/`#render`/`#render_with_layout` call (e.g. a controller rendering a missing action template): `"Missing template <path>"`. The same exception raised *inside* a template via the `render` helper's partial lookup goes through relocation instead and comes out a `RuntimeError`: `"posts/inline:1: Missing template test/fixtures/views/posts/_nope.html.erb"`.

## Differences from Rails ERB

| Rails ERB | Cybertrain |
| --- | --- |
| Compiled to a Ruby method; any method of any object works | Interpreted: a value has the methods of the [per-type method table](#per-type-method-table) |
| Constants, heredocs, `$1`, `begin ... rescue ... end`, `def` | None of them ([What a template cannot say](#what-a-template-cannot-say)) |
| A block or a lambda takes keyword parameters and `&block` | Positional parameters only |
| After `b = a; a << "x"` both Strings have changed | `b` keeps the old text |
| `x.typo rescue "-"` prints `-` | The error stays: `rescue` does not catch a method that the interpreter does not have ([`rescue`](#rescue)) |
| A lambda may call itself thousands of times | At most 24 levels of blocks and lambdas around a lambda's call |
| `ActiveSupport::SafeBuffer` is a `String` subclass | `SafeString` is a class of its own, with few of a String's methods |
| `form_with url: "https://other.example/"` | The form has no CSRF token; Rails sends the session's there ([Forms](#forms)) |
| An undefined name is looked for in the view context | It is an error (`"undefined helper 'x'"`), unless it is a local or a listed [helper](#helpers-and-the-form-builder) |
| `when String` | `when` takes values, Ranges and regular expressions; a class is a constant |
| An undeclared/misspelled attribute reliably raises `NoMethodError` | A generated model raises `"undefined method 'x' for Post"` (a `Template::RuntimeError`) and renders an existing `nil` attribute empty; a hand-written model that does not override `attribute_or_method?` renders an unknown name empty |
| `1 / 0` raises `ZeroDivisionError`; `1.0 / 0` is `Infinity` | The same, except that `Integer` division/modulo by zero raises a `Template::RuntimeError` (`"divided by 0"`); `Float` division follows IEEE-754 (`Infinity`/`NaN`), no error; `Float` modulo by zero is left to `Float#%` (CRuby raises `ZeroDivisionError`) |
| `distance_of_time_in_words`/pluralization support i18n locales | `time_ago_in_words`, `distance_of_time_in_words`, the number helpers and `time_tag` read the locale's dictionary; `pluralize` inflects English only ([Internationalization](i18n.md#helpers-that-follow-the-locale)) |
| Every module in `app/helpers` is mixed in; any signature; a helper may override a framework one | Modules are scanned at build time into a generated `case`: named parameters only, at most three optional, no framework helper name and no `_path`/`_url` ending ([Application helpers](#application-helpers)) |
| ViewComponent: `render CardComponent.new(title: "x")`, `with_collection`, slots | `render component: "card", title: "x"` by name, `content` from the block, `collection:` for a component named after its one required keyword; no slots ([Components](#components), [Collections](#collections)) |
| An option that a helper does not know is dropped, as by `truncate` and `auto_discovery_link_tag` | It raises and is named |
