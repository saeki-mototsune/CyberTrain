---
description: "CyberTrain 视图里可以写什么：Rails 的 ERB 标签和 Ruby 的语法，在运行时解释执行，以及模板可以调用的方法、辅助方法、组件和表单构建器。"
source_sha256: 8e8e96cdaa499d3fb2ae55a8f0562c2f4f9e48ab2e686ea9d22b9e1f7ba06b8d
---
# Cybertrain 模板语言参考

Cybertrain 的视图（`app/views/**/*.html.erb`）和 Rails 的视图写法相同：标签、几乎全部的 Ruby 语法，以及行为与 Rails 8.1 一致的局部模板、局部变量和 Hash。它们不是编译后的 Ruby，而是解释执行的，所以模板能调用的内容是一份固定的清单。本页就是这份清单，也写明了缺少什么。

## 这里什么是 Ruby，什么不是

编译器 Spinel 没有 `eval`，所以模板先被解析，再由解释器执行（`docs/design.md` 中的 D9），开发环境和生产环境都是如此。语法是 Ruby 的，方法则不是：每种类型有一张固定的方法表（[各类型的方法表](#per-type-method-table)），没有 `send`，也没有 `method_missing`。调用表中没有的方法会得到一个指出其名称的错误；没有任何东西会被悄悄跳过。

### 模板中不能写的内容

下面每一项都是带行号的 `SyntaxError`，由 [`cybertrain check`](check.md) 发现，二进制文件启动时也会发现：

| 不能写在模板中 | 改写为 |
| --- | --- |
| 常量：`Time.now`、`Post::STATES`、`when String` | 来自控制器的值，或[辅助方法](#application-helpers) |
| `begin ... rescue ... end`、`ensure` | `value rescue other`（[`rescue`](#rescue)），或辅助方法 |
| `def`、`class`、`module`、`return`、`self` | 辅助方法；用 `next if x` 离开块 |
| heredoc | 跨多行的 String |
| `$1`、`$~` 和其他全局变量 | `m = text.match(/(\d+)/)`，然后 `m[1]` |
| 块或 lambda 的关键字参数和 `&block` 参数 | 位置参数 |
| `record.title = "x"` | 局部变量，或控制器 |
| `case ... in` 模式、`3r`、`2i` | `when`、Float |
| `defined?(post.title)`、`defined?(yield)` | `defined?(title)`、`defined?(@title)`：只能是变量的名称 |

另有三点差异在模板运行时才出现：

- **String 不是共享的。** 执行 `b = a; a << "x"` 之后，`b` 保留原来的文本，而 Ruby 会让两者都改变。对 String 使用 `<<` 时，左边必须是局部变量或实例变量。Array 和 Hash 与 Ruby 中一样是共享的。
- **`rescue` 不会捕获解释器没有的方法**（[`rescue`](#rescue)）。
- **一次 lambda 调用的外面最多有 24 层**块和 lambda，所以调用自身的 lambda 也不能更深。

<details><summary>这些代码在源码中的位置 — 模板流水线的各个文件</summary>

这条流水线位于 `cybertrain/template/` 中：

| 文件 | 作用 |
| --- | --- |
| `lexer.rb` | 把源代码切分为 `<% %>`/`<%= %>`/`<%== %>`/`<%# %>` 标签和文本，并像 Rails 那样去除空白 |
| `parser.rb`、`expr_parser.rb`、`expr_lexer.rb`、`expr_literals.rb`、`statements.rb`、`control_flow.rb` | 把一个模板的所有标签当作一个 Ruby 程序来读，生成 AST |
| `local_names.rb` | 解析器已经见过赋值的局部变量 |
| `ast.rb` | 解析器生成的 AST 节点类 |
| `inode.rb` | `Compile` 把 AST 展平为单态的 `INode`（一个整数“种类”加上带类型的槽位），以便快速解释执行 |
| `interpreter.rb` | 遍历 `INode`；掌管每种类型“有哪些方法”的表格 |
| `rare_values.rb`、`control.rb`、`closures.rb`、`pattern_methods.rb`、`value_methods.rb` | 解释器中较少用到的运算符、语句、lambda，范围和正则表达式的方法，以及每个值都有的方法和 `nil`、`true`、`false` 的方法 |
| `helpers.rb`, `link_helpers.rb`, `asset_helpers.rb`, `text_helpers.rb`, `form_helpers.rb`, `form_tags.rb`, `render_helpers.rb` | `link_to`、`form_with`、`render`、`pluralize` 等——模板不带接收者调用的一切 |
| `form_builder.rb` | `form_with(...) do \|f\| ... end` 传给块的 `f` |
| `engine.rb` | 加载 `.html.erb` 源代码——从某个根目录下的磁盘，或从嵌入的 `gen/views.rb` 表（`Engine.embedded`）——解析它们（并可选择缓存），连同布局一起渲染 |
| `limits.rb` | `MAX_RENDER_DEPTH`，渲染嵌套层数的默认上限 |
| `helper_object.rb` | `HelperObject`，子系统的辅助对象（`turbo_stream` 构建器）的基类 |
| `turbo_stream_builder.rb`、`stream_helpers.rb` | 位于软件包 cybertrain-hotwire 中，由 `cybertrain/streams` 加载：`turbo_stream` 构建器，以及 `turbo_stream_from`、`signed_stream_name`、`stream_source_path` |

</details>

## 标签

| 标签 | 含义 |
| --- | --- |
| `<% code %>` | 执行语句；自身不输出任何内容 |
| `<%= expr %>` | 输出值，并做 HTML 转义 |
| `<%== expr %>` | 输出值，**不**转义 |
| `<%# comment %>` | 被忽略，[`locals:` 注释](#the-strict-locals-comment)除外 |

空白和换行的处理与 Rails 相同：

- 独占一行的 `<% %>` 或 `<%# %>` 标签会连同整行一起消失，所以控制流不会在 HTML 中留下空行。
- `<%= x -%>` 去掉它后面的换行。在其他标签上，`-%>` 和 `<%-` 不改变任何东西。
- 文本中的 `<%%` 是字面的 `<%`，直到下一个 `%>` 为止；标签内的 `%%>` 是字面的 `%>`，不会结束标签；Rails 没有这种写法。
- 标签可以以注释结尾（`<% x = 1 # note %>`）。

一个标签里可以写任意多条语句，用换行或 `;` 分隔；一条语句也可以在一个标签中开始，在后面的标签中结束。

### 严格局部变量注释

以 `locals:` 开头的注释声明模板接受的局部变量，这种模板几乎总是局部模板：

```erb
<%# locals: (post:, size: 1, label: "No. #{size}", **options) %>
<%= tag.h2 post.title, **options %>
```

- 没有默认值的名称是必需的，默认值可以使用写在它前面的名称，`**options` 把其余的收进一个键为 Symbol 的 Hash。`<%# locals: () %>` 表示这个局部模板不接受局部变量。
- 缺少局部变量或出现未知的局部变量都是错误：`"missing local 'post' for posts/_form.html.erb"`、`"unknown local 'extra' for posts/_form.html.erb"`。
- 和 Rails 中一样，这条注释可以放在文件的任何位置，但要写在一行内，并且 `<%#` 之后要有空格。`<%#locals: ... %>` 以及跨多行的注释都只是普通注释。
- 没有这条注释时，局部模板接受传给它的任何内容；`local_assigns` 就是这些内容的 Hash（`local_assigns[:size]`、`local_assigns.key?(:size)`、`local_assigns.fetch(:size, 1)`）。

## 表达式

### 字面量

数字、String、Symbol、Array、Hash、范围和正则表达式的写法与 Ruby 相同：`1_000`、`0xff`、`1e3`、`"a #{b}"`、`%w[a b]`、`%i[a b]`、`:"a b"`、`[*list, 4]`、`{ id:, "data-x" => 1, **rest }`、`1..5`、`/ab+/i`。

和 Ruby 中一样，Hash 的键就是所写的键。`{ size: 1 }` 的键是 Symbol `:size`，`{ "size" => 1 }` 的键是文本，用其中一个找不到另一个：

```erb
<% h = { size: 1 } %>
<%= h[:size] %>         <%# 1 %>
<%= h["size"] %>        <%# nothing: there is no such key %>
<%= counts[post.id] %>  <%# the key 7 of Comment.group(:post_id).count %>
```

`params` 和 `flash` 用 Symbol 或文本都能读取。

### 变量

- **`@title` 和 `title` 是两个变量。** `@title` 是动作设置的实例变量，没有设置过时为 `nil`。`title` 是局部变量，或者是对辅助方法 `title` 的调用。
- 两者都不是的名称是错误；如果有同名的实例变量，还会给出提示：`"undefined helper 'title' (did you mean @title?)"`。
- 局部变量来自赋值、块参数、`render "form", post: @post` 以及控制器的 `render locals:`。哪个模板能看到哪些变量，见[局部模板能看到什么](#what-a-partial-sees)。

### 方法调用

```erb
post.title
post.comments.first(3)
post.author&.name               <%# nil when there is no author %>
link_to "Show", post_path(post), class: "button"
link_to("Show", post, **options)
names.map(&:upcase)
```

空白和括号按 Ruby 的方式解读，这在两个地方看得出来。`items.size -1` 是以 `-1` 为参数调用 `size`，因此是错误：请写 `items.size - 1`。而 `show (1), 2` 和 `list [0]` 的含义与 Ruby 中相同，取决于该名称是不是局部变量。

辅助方法的选项可以写成关键字、`**options`，或者在 Rails 有选项参数的位置写成花括号里的 Hash：`link_to "Show", post, { class: "button" }`。与关键字并列时，花括号里的 Hash 是单独的一个参数，与 Ruby 相同：`link_to "All", { action: :index }, class: "button"`。

键为文本的 Hash（例如客户端发来的内容）不能设置会改变辅助方法行为的选项：含有键 `"partial"` 的 `render(**hash)` 是错误，而路径辅助方法中的 `"host"` 是查询参数。

### 运算符

Ruby 的全部运算符，优先级也与 Ruby 相同：算术运算和 `**`、`==` `!=` `<=>` `===` `<` `>` `<=` `>=`、`=~` `!~`、`&&` `||` `!`、`and` `or` `not`、`? :`、`..` `...`、`&.`、`<<`、`& | ^ ~`、`defined?`（只接受变量的名称）。

- 算术运算接受 Integer 和 Float。`+` 还可以连接 String 和 Array，`-`、`&` 和 `|` 可用于 Array，`*` 重复一个 String 或 Array，`"%d of %d" % [1, 2]` 进行格式化。
- Integer 的负数次幂是错误，因为没有有理数；Integer 除以 0 得到错误 `"divided by 0"`。
- 两条已保存的记录用 `==` 比较时，比较的是模型和 `id`。`SafeString` 与文本相同的 String 相等。

## 语句

### 条件与 `case`

```erb
<% if @posts.empty? %>None<% elsif @posts.size > 9 %>Many<% else %>Some<% end %>
<%= link_to "Edit", edit_post_path(@post) if admin? %>

<% case @post.status %>
<% when "draft", "review" %>unpublished
<% when /\Apub/ %>live
<% else %>?
<% end %>
```

`if`、`unless` 和 `case` 也是值：`<% css = if @on then "on" else "off" end %>`。`when` 对值、范围和正则表达式的比较方式与 Ruby 的 `===` 相同；类是常量，模板无法引用。没有比较对象的 `case` 接受条件。

### 循环

```erb
<% @posts.each_with_index do |post, i| %>
  <% next if post.hidden? %>
  <%= i + 1 %>. <%= post.title %>
  <% break if i == 9 %>
<% end %>
```

`each` 及其同类、`3.times`、`1.upto(5)`、`for x in list`、`while`、`until` 和 `loop do` 每一轮都输出其主体，可以使用 `next` 和 `break`，并且可以带一个值。`next` 和 `break` 要写成单独的语句：写 `<% next if x %>`，而不是 `y = x || next`。

对整数范围的循环不会建立这些数的列表，因此范围再长也没有额外开销，`(1..).each` 会一直运行到它的 `break`。`map`、`select` 和 `to_a` 会建立列表。

### 块

块写作 `{ |x| ... }` 或 `do |x| ... end`，可以在一个标签内，也可以跨多个标签，并支持 Ruby 的位置参数：`|a, b = 1, *rest|`、`|(key, value), i|`、`it`、`_1`。`&:name`、`&method(:helper)` 和 `&block` 用来传递一个块。

| 调用对象 | 接受块的方法 |
| --- | --- |
| Array、范围 | `each` `each_with_index` `each_with_object` `each_slice` `each_cons` `reverse_each` `map`/`collect` `select`/`filter` `reject` `find`/`detect` `any?` `all?` `none?` `count` `sum` `sort_by` `min_by` `max_by` `group_by` `index_by` `to_h` |
| Hash | 同上，作用于它的键值对；`each_pair` `each_key` `each_value`；`fetch(key) { }` |
| Integer | `times` `upto` `downto` `step` |
| String | `sub` `gsub` |
| 辅助方法 | `form_with`、`content_for`、`content_tag`、`tag.div` 等，以及[你自己的辅助方法](#application-helpers) |

- `with_index` 跟在 `each`、`map` 等之后：`<% posts.each.with_index(1) do |post, n| %>`。
- Hash 的 `select` 和 `reject` 返回 Hash。`group_by` 以块的值作为键，Symbol 或数字保持原样。
- `sum` 用于数字求和；String 请用 `join`。
- 没有 `inject`、`reduce`、`flat_map`、`filter_map`、`partition` 和 `sort { }`。请使用 `each_with_object`、`sum`、`map` 和 `sort_by`，或在辅助方法中计算该值。
- 与 Ruby 中一样，首次在块内赋值的变量随块一起结束；来自外面的变量在块内是同一个变量。

### Lambda

```erb
<% row = ->(name, value = "-") do %>
  <tr><th><%= name %></th><td><%= value %></td></tr>
<% end %>
<% row.call("Author", @post.author) %>
<% row.("Views") %>
```

`lambda { }`、`proc { }` 和 `->(x) { }` 能看到周围的变量。用 `.call`、`.()` 或 `[]` 调用，或者作为 `&row` 传递。

### 赋值

```erb
<% total = 0 %>
<% @posts.each { |post| total += post.views } %>
<% first, *rest = @posts.to_a %>
<% @title ||= "Posts" %>
<% options[:class] = "wide" %>
```

局部变量、实例变量以及 Array 或 Hash 的元素都可以使用 `=` 和所有 `op=`；`a, (b, *c) = list` 拆开一个列表。赋值也是值：`<% if (user = @post.author) %>`。

### `rescue`

`<%= @post.author.name rescue "unknown" %>` 捕获与值有关的错误：对 `nil` 调用方法、String 与数字比较、除以零，以及辅助方法抛出的错误。

它不会捕获这里不存在的方法，也不会捕获带参数调用的不存在的辅助方法（`title.titleise rescue "-"`）：否则缺失的功能或拼写错误就会被后备值掩盖。这时的错误是 `Cybertrain::Template::UnknownCall`。

## 各类型的方法表

除了[运算符](#operators)和[块](#blocks)一节中的方法，还可以在值上调用下列方法。每个值都有 `nil?`、`present?`、`blank?`、`presence` 和 `in?(list)`；只含空白的文本算 blank，包括 Unicode 的空白。

| 类型 | 方法 | 示例 |
| --- | --- | --- |
| `String` | `upcase` `downcase` `capitalize` `strip` `size`/`length` `empty?` `to_s` `to_i` `html_safe` `html_safe?` `include?(s)` `start_with?(s, ...)` `end_with?(s, ...)` `match?(re)` `match(re)` `sub` `gsub` `scan` `split`、`s[0]`、`s[0..3]`、`s[/re/]` | `title.strip.upcase` |
| `SafeString` | `html_safe` `html_safe?` `to_s`，以及 String 的方法，其结果不再是安全的 | `raw('<b>').size` |
| `Integer` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` | `post.comments.size.zero?` |
| `Float` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` `round` `round(n)` `floor` `ceil` | `price.round(2)` |
| `Time` | `year` `month` `day` `hour` `min` `sec` `strftime(fmt)` `to_s` `to_i` | `post.created_at.strftime('%Y-%m-%d')` |
| `Array` | `size`/`length`/`count` `empty?` `any?` `none?` `first` `first(n)` `last` `last(n)` `take(n)` `drop(n)` `reverse` `include?(x)` `join(sep)` `to_a` `to_h` `tally` `sum` `min` `max` `sort` `uniq` `compact` `flatten` `zip(other)` `to_s`、`a[0]`、`a[1..]`、`a[0, 2]` | `post.comments.any?` |
| `Hash` | `h[key]` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `key?(k)` `size`/`length`/`count` `empty?` `any?` `none?` `keys` `values` `compact` `to_a` `to_s` | `options.fetch(:size, 1)` |
| `Range` | `begin` `end` `first(n)` `last(n)` `include?(x)` `cover?(x)` `step(n)` `to_a`，以及 Array 的方法 | `(1..5).to_a.join(" ")` |
| `Regexp`、`MatchData` | `match?(s)` `match(s)` `source`；`m[1]` `m[:name]` `captures` `named_captures` `pre_match` `post_match` `to_a` | `title.match(/(\d+)/)` |
| lambda 或 proc | `call(...)` `.(...)` `[...]` | `row.call(1)` |
| `Errors` | `any?` `empty?` `count`/`size` `full_messages` `full_messages_for(a)` `messages` `details` `attribute_names` `key?(a)`/`include?(a)` `added?(a, type)` `of_kind?(a, type)` `objects` `first`，以及 `errors[:attr]` 和[块](#blocks)中的块方法 | `post.errors.full_messages.join(', ')` |
| `Error`（`errors` 中的一个） | `attribute` `type` `message` `full_message` `options` `details` | `error.full_message` |
| `Params` | `key?(k)`/`has_key?(k)`/`include?(k)` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `empty?`，以及 `params[key]` | `params[:id]` |
| `Page`（`Relation#page`） | `number` `per` `row_offset` `next?` `prev?` `next_number` `prev_number` | `@page.next?` |
| `Symbol` | `to_s` | `:draft.to_s` |
| `true`、`false` | `to_s` `inspect` `try` | `admin?.to_s` |
| `nil` | `to_s` `to_a` `to_h` `to_i` `to_f` `inspect`，以及返回 `nil` 的 `try` | `@posts.to_a.size` |

调用未列出的方法是 `RuntimeError`（`"undefined method 'first' for Time"`），给已列出的方法传入它不接受的参数也是如此。

用 `<%= %>` 输出时，Array 和 Hash 显示为 `inspect` 的形式，其中的引号会被转义（`{size: 1, "a" => nil}`，即 Ruby 3.4 的写法）；记录输出为 `#<Post id: 7>`，在 Array 或 Hash 中也一样，从不带属性；其他值输出其 `to_s`。

## 模板中的模型

`Cybertrain::Model` 的子类（生成的 `Post`、`Note` 等）按以下顺序解析不带修饰的名称（`Interpreter#model_method`）：

1. 七个内置方法，始终可用：`id`、`persisted?`、`new_record?`、`destroyed?`、`marked_for_destruction?`、`to_param`（`id.to_s`）、`errors`（一个 `Errors`，见[各类型的方法表](#per-type-method-table)）。
2. `read_attribute(:name)`——生成的列。
3. `read_association(:name)`——生成的 `has_many`、`has_one` 或 `belongs_to`。
4. `call_view_method(:name)`——模型生成器在 `app/models/**/*.rb` 中找到的手写的、无参数的 `def`（永远不带参数）。

```erb
<%= post.title %>            <%# read_attribute %>
<% post.comments.each do |c| %>...<% end %>   <%# read_association %>
<%= post.summary %>          <%# call_view_method %>
<%= post.errors.full_messages.join(", ") %>
```

如果这三种查找（第 2 到 4 项）都返回 `nil`，就由 `attribute_or_method?(:name)` 判断这是一个只是值为 `nil` 的合法名称（返回 `nil`），还是一个拼写错误（`"undefined method 'bogus' for Post"`）。

**生成的模型根据其 schema 来回答。** `spin run gen` 会在每个模型中生成 `attribute_or_method?`，它是一个针对该模型的列（重命名的列以两个名称出现）、关联和公开视图方法的 `case`。因此，对生成的模型写 `<%= post.titel %>` 会得到 `"posts/show:3: undefined method 'titel' for Post"`，而值为 `nil` 的列则渲染为空。*基类* `Cybertrain::Model#attribute_or_method?`（位于 `model.rb`）仍然返回 `true`：没有覆盖它的手写 `Cybertrain::Model` 子类会把未知名称渲染为空。

两个已保存的模型用 `==` 按模型名和 `id` 比较（`Model#==`）；未保存的记录（id 为 0）与任何对象都不相等，包括它自己。该运算符通过普通的 `==` 运算符即可使用（原生的相等分派，而不是 `call_method`）。

## 辅助方法与表单构建器

每个不带接收者的调用都交给 `Helpers#helper_call`（`helpers.rb`），它依次尝试：下面的内置辅助方法；已加载子系统的辅助方法（`turbo_stream_from`、`turbo_stream`、`signed_stream_name` 和 `stream_source_path` 在有软件包 [cybertrain-hotwire](realtime.md#adding-the-package) 的 `require "cybertrain/streams"` 时才存在）；在[组件](#components)的模板中，该组件的视图方法（调用不带块时）；在请求中，控制器的 `helper_method` 方法（[Concern 与 `helper_method`](requests.md#concerns-and-helper_method)）；把以 `_path`/`_url` 结尾的名称当作生成的路由辅助方法（通过 `Cybertrain::Views.url_resolver`，在应用安装解析器之前会抛出 `"no routes"`）；[应用的辅助方法](#application-helpers)；否则抛出 `"undefined helper 'name'"`。

| 辅助方法 | 签名 | 说明 / 示例 |
| --- | --- | --- |
| `link_to` | `link_to(text, address, **attributes)`, `link_to(address, **attributes) do ... end` | `text` 会被转义，除非它是 `SafeString`；其他选项都成为属性（`target:`、`rel:`）；`method:` 写出 `data-method`，没有读取它的 JavaScript 就不起作用（[链接与按钮](#links-and-buttons)） |
| `button_to` | `button_to(text, address, method:, params:, form:, form_class:, **attributes)`, `button_to(address, ...) do ... end` | `<form class="button_to">` 中的一个按钮；其他选项是按钮的属性（[链接与按钮](#links-and-buttons)） |
| `form_with` | `form_with(model:, url:, scope:, method:, **options) do \|f\| ... end` | `model:` 为新记录 → 集合路由 + POST，已持久化 → 成员路由 + PATCH；嵌套路由用 `[parent, child]`，命名空间路由用 `[:admin, @article]`；`url:`/`method:` 会覆盖它们；`scope: :q` 把字段命名为 `q[term]`；其余见[表单](#forms) |
| `select_tag` | `select_tag(name, option_tags = nil, include_blank:, prompt:, multiple:)` | `select_tag "order", options_for_select([["Newest", "new"], ["Oldest", "old"]], "old")` → `<select name="order" id="order">...</select>`；不是 `SafeString` 的 `option_tags` 会被转义；`multiple: true` 把名称变为 `order[]`；其他关键字作为属性 |
| `options_for_select` | `options_for_select(choices, selected = nil)` | 由值、`[text, value]` 对或 Hash（`options_for_select("A" => 1)`）生成的 `<option>` 行；`selected` 是一个值或值的 Array，按 String 比较；分组用 `grouped_options_for_select` |
| `options_from_collection_for_select` | `options_from_collection_for_select(records, :id, :name, selected = nil)` | 每条记录一个 `<option>`，其值和文本的读取方式与 `f.collection_select` 相同 |
| `t`, `translate` | `t(key, scope:, default:, count:, locale:, name: value)` | 请求语言区域中 `key` 的文本，经过转义；`posts/index.html.erb` 中的 `t(".title")` 读取 `posts.index.title`，局部模板 `posts/_form.html.erb` 中读取 `posts.form.title`；以 `_html` 结尾的键输出其 HTML 并转义值（[国际化](i18n.md#looking-up-text)）。`scope: "posts"` 放在键的前面。`default:` 是文本、Symbol（另一个键）、复数形式的 Hash，或它们的列表。传入块会抛出异常 |
| `l`, `localize` | `l(time_or_date, format: :short, locale:, zone:)` | 语言区域的 `time.formats` / `date.formats`，或使用语言区域星期名和月份名的 strftime 模式（[日期和时间](i18n.md#dates-and-times)） |
| `label_tag`, `text_field_tag`, `hidden_field_tag`, `submit_tag` | `label_tag(name, text = nil)`, `text_field_tag(name, value = nil)`, `hidden_field_tag(name, value = nil)`, `submit_tag(value = "Save changes")` | 不带模型的表单标签：`label_tag(:term)` → `<label for="term">Term</label>`；`submit_tag` 的名称是 `commit`，并写出 `data-disable-with`（`data: { disable_with: false }` 省略它）；其他选项作为属性；其余标签列在[表单](#forms)中 |
| `check_box_tag` | `check_box_tag(name, value = "1", checked = false)` | 没有模型也没有隐藏字段的复选框，不勾选时什么都不发送：`check_box_tag :remember_me` → `<input type="checkbox" name="remember_me" id="remember_me" value="1">`；其他关键字参数是属性 |
| `render` | `render "name"` / `render "name", k: v` / `render partial: "name", locals: { k: v }` / `render partial: "comment", collection: @comments` / `render @comments` / `render component: "card", k: v` | 参见[布局、`yield`、`content_for`、局部模板](#layouts-yield-content_for-partials)、[集合](#collections)和[组件](#components) |
| `h`、`escape` | `h(text)` | 进行转义；`SafeString` 不经转义直接通过 |
| `raw` | `raw(text)` | 把文本包装为 `SafeString`（不转义输出） |
| `pluralize` | `pluralize(count, singular, plural = nil, plural:, locale:)` | `pluralize(1, "comment")` → `"1 comment"`；`pluralize(2, "mouse")` → `"2 mice"`（Rails 默认的英语词形变化规则，经由 `Cybertrain::Inflector`，仅在英语页面中：其他语言区域中词保持不变；不支持应用自定义的词形变化）；显式给出的第三个参数总是优先 |
| `truncate` | `truncate(text, length: 30, omission: "...", separator:, escape: true)` | `truncate("Hello world", length: 8)` → `"Hello..."`；按字符计数；返回的是转义后的 HTML（`escape: false` 则不转义）；文本被截断时，后面接上块的输出。按字节限制时，Ruby 代码有 `String#truncate_bytes(limit)`：最多 `limit` 字节，包括截断文本末尾的 "…"，绝不会切开一个字符（`omission: ""` 则没有标记） |
| `sanitize` | `sanitize(html, tags: [...], attributes: [...])` | Rails 的允许列表（`b`、`i`、`a`、`p`、`ul`、`img` …以及 `href`、`src`、`class`、`title` …）：其他标签被去掉但保留文本，`script`、`style`、`iframe` 等连同内容一起去掉，注释也去掉；`href`/`src` 在解码字符引用后读取，只保留 `http`、`https`、`mailto`、`tel`、`ftp` 或相对 URL（`java&#x09;script:` 被去掉）；未闭合的标签会被闭合；`attributes:` 中有 `style` 时，保留 Rails 保留的 CSS，去掉可以有两种读法的声明 |
| `strip_tags`、`strip_links` | `strip_tags(html)`、`strip_links(html)` | 去掉所有标签后的文本（`script` 和 `form` 元素也去掉）；只去掉 `<a>` 标签的 HTML |
| `simple_format` | `simple_format(text, attributes = {}, sanitize: true, wrapper_tag: "p")` | `"a\nb\n\nc"` → `<p>a\n<br />b</p>\n\n<p>c</p>`，文本先经过清理（`sanitize: false` 按原样输出）；属性属于外层元素，两个选项写在它们后面：`simple_format(text, {}, wrapper_tag: "div")` |
| `highlight` | `highlight(text, phrases, highlighter: '<mark>\1</mark>')` | 包裹标签之外的每个短语（忽略 ASCII 大小写）或 Regexp 匹配到的部分；文本会被清理；与 Rails 不同，传入块会抛出异常 |
| `excerpt` | `excerpt(text, phrase, radius: 100, omission: "...", separator: "")` | `excerpt("This is an example", "an", radius: 5)` → `"...s is an exam..."`；找不到短语时为 nil（不输出） |
| `word_wrap` | `word_wrap(text, line_width: 80, break_sequence: "\n")` | 在能放下的最后一个空白处换行 |
| `mail_to`, `phone_to`, `sms_to` | `mail_to(email, name = nil, subject:, cc:, bcc:, body:, reply_to:, **attributes)` | `<a href="mailto:me@x.test?subject=Hi%20there">...</a>` |
| `cycle`、`current_cycle`、`reset_cycle` | `cycle("odd", "even", name: "default")` | 一次渲染中每次调用返回下一个值；换了值则从头开始 |
| `link_to_if`, `link_to_unless`, `link_to_unless_current` | `link_to_if(condition, name, url, **attributes)` | 链接，或只有名称（经过转义）；块写出代替链接的内容 |
| `form_for`, `form_tag`, `fields_for`, `fields` | `form_for(record, as:, url:, html: {}) do \|f\| ... end`, `form_tag(url, method:) do ... end`, `fields_for(:person, record) do \|f\| ... end` | Rails 中早于 `form_with` 的写法，以及在表单之外把字段命名为 `person[...]` 的构建器（[表单](#forms)） |
| `number_with_delimiter` | `number_with_delimiter(n, delimiter: ",", separator: ".", minor_units: 0)` | `1234567` → `"1,234,567"`； `-1000` → `"-1,000"`； `1234.5` → `"1,234.5"` |
| `number_with_precision` | `number_with_precision(n, precision: 3, delimiter: "", separator: ".", strip_insignificant_zeros: false, minor_units: 0)` | `111.2345` → `"111.235"`； `precision: 0` → `"111"` |
| `number_to_human` | `number_to_human(n, precision: 3, units: {}, format:, delimiter:, separator:, minor_units: 0)` | `1234` → `"1.23 Thousand"`, `1234567` → `"1.23 Million"`； `units: { thousand: "K" }` 替换单位的名称（`unit`、`thousand` … `quadrillion`） |
| `number_to_percentage` | `number_to_percentage(n, precision: 3, format: "%n%", delimiter: "", separator: ".")` | `100` → `"100.000%"` |
| `number_to_currency` | `number_to_currency(n, unit: "$", precision: 2, format: "%u%n", delimiter: ",", separator: ".", minor_units: 0)` | `1234.5` → `"$1,234.50"`； `1999` 加 `minor_units: 2` → `"$19.99"`； 负数会在格式前写出 `-` |
| `number_to_human_size` | `number_to_human_size(n, precision: 3, delimiter:, separator:)` | `1234` → `"1.21 KB"` (以 1024 为底)； `1` → `"1 Byte"` |
| `time_ago_in_words` | `time_ago_in_words(time)` | Rails 风格的区间，不精确到秒：`"less than a minute"` … `"about 1 hour"` … `"3 days"` … `"about 1 year"`，取自语言区域的 `datetime.distance_in_words`（日语为 `"2分"`） |
| `distance_of_time_in_words` | `distance_of_time_in_words(from, to = 0, include_seconds: false, scope:, locale:)` | 两个 Time、Date 或秒数之间的同样区间，顺序不限：相差两小时 → `"about 2 hours"` |
| `content_for` / `content_for?` | `content_for(:key) do...end`、`content_for(:key, "text")`、`content_for?(:key)` | 参见[布局、`yield`、`content_for`、局部模板](#layouts-yield-content_for-partials) |
| `capture`, `concat`, `provide` | `capture do ... end`, `concat(text)`, `provide(:key, "text")` | 把块输出的内容作为值返回；在 `<% %>` 标签中输出；单个文本的 `content_for` |
| `j`, `escape_javascript`; `u`, `url_encode`; `html_escape` | `j(text)` | 用于 JavaScript 字符串的文本、用于 URL 的文本，以及 `h` 的长名称 |
| `request`, `response`, `controller`, `controller_name`, `controller_path`, `action_name` | `request.path`, `request.headers["Accept"]` | 读取本次请求的一份固定方法清单；后三个是文本。没有 `session`、`cookies` 和 `headers`：把值传给模板，或编写 [`helper_method`](requests.md#concerns-and-helper_method) |
| `csrf_meta_tags` / `csrf_token` | | 没有控制器会话时为空 / 不存在 |
| `csp_meta_tag` / `content_security_policy_nonce` | | `<meta name="csp-nonce" content="...">` / 只有 nonce，即本次请求的 [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts) nonce；没有策略生效时为 `""` |
| `javascript_tag` | `javascript_tag(nonce: true) do ... end`, `javascript_tag(js, **attributes)` | 把内容放进 `<script>`，夹在 Rails 的 CDATA 注释行之间（不转义：绝不要把请求数据放进去），`nonce: true` 且有策略生效时带上 nonce。JSON 请用 `tag.script` |
| `asset_path`, `image_path`, `asset_url`, `path_to_image`, ... | `asset_path("logo.svg")`, `image_url("logo.svg", host:, protocol:)` | `/assets/logo-1a2b3c4d.svg`（参见[资源](assets.md#helpers)）；URL 或以 `/` 开头的路径原样返回 |
| `stylesheet_link_tag` | `stylesheet_link_tag("application", media:, nonce:, data: {...})` | `<link rel="stylesheet" href="/assets/application-1a2b3c4d.css">`（缺少时加上 `.css`）；其他选项写成属性 |
| `javascript_include_tag` | `javascript_include_tag("legacy", nonce:, defer: true)` | `<script src="/assets/legacy-1a2b3c4d.js"></script>`（缺少时加上 `.js`）；其他选项写成属性 |
| `image_tag` | `image_tag(source, alt:, size:, srcset:, **attributes)` | `size: "16x16"`（或 `"16"`）得到 `<img src="/assets/logo-1a2b3c4d.svg" alt="Logo" width="16" height="16">`，与 `width:` 或 `height:` 一起使用会抛出异常；不会自动编造 `alt`，`alt: ""` 会写出 |
| `video_tag`, `audio_tag`, `picture_tag`, `favicon_link_tag`, `preload_link_tag`, `auto_discovery_link_tag` | `video_tag("intro.mp4", controls: true)` | Rails 的标签，参数也与它相同 |
| `javascript_importmap_tags` | `javascript_importmap_tags(entry = "application")` | import map、每个预加载 pin 的 `modulepreload` 链接以及 `import "application"`，有策略生效时每个都带 nonce（[资源](assets.md#the-import-map)）；需要请求 |
| `flash`、`notice`、`alert` | | 类似 `Hash`：`flash[:notice]`；`notice` 与 `flash.notice` 是同一条消息，`alert` 与 `flash.alert` 是 `:alert` 的消息。如果有名为 `notice` 或 `alert` 的局部变量或你自己的辅助方法，则优先使用它们 |
| `params` | | 当前的 `Cybertrain::Params` |
| `request_path` | | 当前路径，没有控制器时为 `""` |
| `url_for` | `url_for(target, format:, anchor:, k: v)` | `String` 原样返回，`Model` → 成员路由，`[parent, child]` → 嵌套路由，`[:admin, record]` → 命名空间路由，`:articles` → 该名称的路由，`url_for(action: :index)` → 该动作（不写控制器时取请求的控制器）；`host:` 给出完整 URL；其他关键字按路径辅助方法的方式附加（`url_for("/x", format: :csv)` → `/x.csv`） |
| `current_page?` | `current_page?(path, check_parameters: false, method:)` | 这个 GET 或 HEAD 请求是否针对 `path`（不计末尾的斜杠；`path` 中有查询时，查询也必须一致）；记录或 Array 会经过 `url_for`；其他方法一律为 false；需要请求；`method:` 询问其他方法（一个 Symbol 或列表），也可以用 `controller:` 和 `action:` 代替 `path` |
| `paginate` | `paginate(page, path, param:)` | `page` 是一个 `Cybertrain::Page`（来自 `Relation#page`）；渲染 `<nav class="pager">`，其中有 “Newer”（`rel="prev"`）、`<span class="pager-current">Page N</span>` 和 “Older”（`rel="next"`），没有对应页面时省略相应链接。每个链接都是 `path` 加上当前请求的查询字符串，其中 `page` 被替换（第 1 页时去掉），并重新编码和进行 HTML 转义；带有自己 `?query` 的 `path` 则改用它自己的查询字符串。在模板中，`Page` 还响应 `number`、`per`、`row_offset`、`next?`、`prev?`、`next_number`、`prev_number`（`<% if @page.next? %>`）。对于 `Cybertrain::KeysetPage`（来自 `Relation#keyset_page`），在第一页以外渲染 “First”，在还有下一页时渲染 “Older”，用 `after` 代替 `page`；它响应 `per`、`next?`、`next_cursor` 和 `first?`。`param:`（String 或 Symbol）指定代替 `page` 或 `after` 的参数名，用于该名字已被占用或含有两个列表的页面（[分页](models.md#pagination)） |
| `*_path` / `*_url` | 例如 `post_path(post)`, `posts_path(page: 2, format: :json)` | 由应用生成，通过 `Cybertrain::Views.url_resolver` 解析；关键字进入查询字符串，`format:` 添加扩展名，`anchor:` 添加片段（[重定向与查询字符串](requests.md#redirects-and-query-strings)） |
| `tag` | `tag.div(content, attrs) do ... end` | tag 构建器：参见[tag 构建器](#the-tag-builder) |
| `content_tag` | `content_tag(name, content = nil, attrs, escape = true)`，或带 `do` 块 | `content_tag "p", "<i>", class: "n"` → `<p class="n">&lt;i&gt;</p>`；规则与 `tag` 相同 |
| `safe_join` | `safe_join(array, sep = "")` | 连接成 `SafeString`；每个元素（包括嵌套列表中的元素）和分隔符只要不是 `SafeString` 都会被转义：`safe_join([tag.b("a"), "<"], " ")` → `<b>a</b> &lt;` |
| `class_names`, `token_list` | `class_names(*values)` | Rails 的 `class_names`/`token_list`：String 和 Symbol 中的单词、Array（包括嵌套的）中的单词，以及值为真的每个 Hash 键的单词，每个单词只出现一次；关键字参数相当于再多一个这样的 Hash：`class_names("btn", active: @on, big: false)` → `"btn active"` |
| `dom_id` | `dom_id(record, prefix = "")`（前缀是位置参数，与 Rails 相同） | `"article_12"`，未保存的记录为 `"new_article"`，`dom_id(@article, "edit")` → `"edit_article_12"`（Ruby 中为 `Cybertrain::Html.dom_id`） |
| `dom_class`, `dom_target` | `dom_class(record, prefix = nil)`, `dom_target(record, :comments)` | `"article"`，带前缀时为 `"edit_article"`；后者把 `dom_id` 和文本合成一个 id：`"article_12_comments"` |
| `field_id`, `field_name` | `field_id(:post, :title, :hint, index:, namespace:)`, `field_name(:post, :tags, multiple: true, index:)` | 在表单之外得到表单字段的 `id` 和 `name`：`"post_title_hint"`、`"post[tags][]"` |
| `to_sentence` | `to_sentence(list, words_connector:, two_words_connector:, last_word_connector:, locale:)` | 用语言区域的词连接成的 `"a, b, and c"`，每一项都会转义；`list.to_sentence` 以文本返回同样的内容 |
| `escape_once` | `escape_once(text)` | 保留文本中已有实体的 `h`：`"1 < 2 &amp; 3"` → `1 &lt; 2 &amp; 3` |
| `turbo_stream_from` | `turbo_stream_from(*stream, streams: [], ws: false, **attributes)` | 一个 `<turbo-stream-source>`，让页面订阅由各参数共同命名的流（String、Symbol 和记录：`turbo_stream_from @article, :comments` 就是 `"articles:12:comments"`）；`streams:` 改为接受一个流的列表；`ws: true` 给出 `ws://`/`wss://` URL，并且需要请求；其他选项是属性。参见[实时](realtime.md#turbo-streams) |
| `signed_stream_name` | `signed_stream_name(*stream, streams: [])` | 只有签名令牌，供手写的 JavaScript 使用 |
| `stream_source_path` | `stream_source_path(*stream, streams: [], mode: "json")` | 带令牌和 `mode=json`（或 `"raw"`）的流端点路径 |
| `turbo_frame_tag` | `turbo_frame_tag(*ids, src:, **attributes) do ... end` | `<turbo-frame id="article_3" src="...">...</turbo-frame>`；记录给出它的 `dom_id`，后面带前缀时为 `edit_article_3`（`turbo_frame_tag @article, "edit"`）；多个名称用 `_` 连接。没有 id 或使用 `id:` 会抛出异常 |
| `turbo_stream` | `turbo_stream.replace(target, content, partial:, locals:, method:)`, `.update(target, html:)`, `.append(target) do ... end`, `.prepend`, `.before`, `.after`, `.remove(target)`, `.replace_all(selector, ...)` (`_all`), `.refresh` | 一个 `<turbo-stream action="...">` 元素，用于 `*.turbo_stream.erb` 模板；目标是 DOM id、记录或 `[record, :prefix]`，`_all` 形式的目标是 CSS 选择器；第二个参数、块、`partial:`（带 `locals:` 或 `collection:`）、`template:` 和 `html:` 至多其一 |
| `turbo_stream_action_tag` | `turbo_stream_action_tag(action, target:, targets:, template:, **attributes)` | 任意动作的元素，用于你自己的动作 |
| `turbo_refreshes_with` | `turbo_refreshes_with(method: :morph, scroll: :preserve)` | Turbo 刷新页面的方式，放入布局的 `<head>`（`content_for :head`） |
| `turbo_exempts_page_from_cache`, `turbo_exempts_page_from_preview`, `turbo_page_requires_reload` | `turbo_exempts_page_from_cache` | Turbo 如何缓存、预览和重新加载页面，放入布局的 `<head>` |
| `cache` | `cache key, expires_in:, skip_digest: do ... end`；`cache_if cond, key do`、`cache_unless cond, key do` | 块的 HTML，保存在 `views/<模板>:<摘要>/<键>` 下，键不变时从缓存返回（[片段缓存](background-and-operations.md#fragment-caching)） |
| `time_tag` | `time_tag(time, text = nil, format:, zone:, **attributes)`，或带块 | `<time datetime="2026-11-10T12:00:00Z">November 10, 2026 12:00</time>`；Date 给出 `2026-11-10`；没有 `format:` 时文本是语言区域的 `:long` 格式；`format:` 是格式名（`:short`、`:long` 或词典中的任何其他格式，由 `l` 按请求的语言区域格式化），或 strftime 的 String（使用英语的星期名和月份名；未知的指令会抛出异常，strftime 会读成别的意思的宽度或标志也一样：`%6L`，请用 `%6N`；`:` 只能用在 `%:z` 中；`%F %T %D %R %r %c %x %X %v` 不能带填充标志；数字上的宽度会替换它的填充，`%5e` 得到 `"    5"`） |

每个辅助方法的文本参数都遵循同一条规则：`SafeString` 不经转义直接通过，其他任何内容都会被转义——`link_to raw('<b>raw</b>'), post` 会原样输出加粗标签，而 `link_to post.title, post` 会转义它。

六个数字辅助方法来自 `Cybertrain::NumberHelper`，Ruby 代码可以用相同的关键字把它们作为模块函数调用（`Cybertrain::NumberHelper.number_to_currency(price, unit: "€")`）。它们接受 Integer、Float 或数字 String（decimal 列是 Float），并按其十进制文本的数字四舍五入，所以两种运行时的结果相同；其他任何值都会抛出 `ArgumentError`（`"number_with_delimiter: \"abc\" is not a number"`），超出 0 到 100 的精度也一样。在模板中，`nil` 渲染为 `""`（可为空的 decimal 列显示为空，和 Rails 一样）；从 Ruby 调用的 `Cybertrain::NumberHelper` 对 `nil` 仍会抛出 `ArgumentError`（`"number_with_delimiter: nil is not a number"`）。在模板中，默认值来自请求的语言区域（词典中的 `number.*`：日语的 `number_to_currency(1234)` 是 `"1,234円"`），给出的关键字参数优先；从 Ruby 调用时则是上面所示的英语默认值。其中四个，`number_with_delimiter`、`number_with_precision`、`number_to_human` 和 `number_to_currency`，还接受 `minor_units: n`，用于以分等最小单位计数的数字：小数点直接在数字上左移 `n` 位，所以任意大小的 Integer 都能精确显示。它不改变其他任何设置：`precision:` 保持自己的默认值，因此在货币没有小数的语言区域（ja）中显示美元还需要 `precision: 2`。

### 链接与按钮

- 辅助方法接受 Rails 8.1 的参数，写出与它相同的 HTML：Rails 写成属性的选项，这里也是属性。不写属性的辅助方法（如 `truncate`）遇到未知选项时，会抛出指出其名称的 `ArgumentError`。
- **名称。** 链接和 `button_to` 上的 `data_confirm: "Sure?"` 是 `data-confirm="Sure?"`。其他名称与 Rails 一样保留下划线：请写 `data: { turbo_frame: "f" }`，而不是 `data_turbo_frame:`。
- **带方法的链接。** `link_to "Delete", @post, data: { turbo_method: :delete }` 是 Turbo 的写法，`method: :delete` 是 rails-ujs 的写法。没有相应的 JavaScript，两者都只是普通的 GET 链接，所以最好用 `button_to`。
- **`button_to`** 对已保存的记录发送 PATCH，除非 `method:` 另有指定。`params:` 成为隐藏字段，`form:` 是表单的属性，`form_class:` 是表单的类。
- **地址。** 未保存的记录指向它的集合（`/posts`），`nil` 指向页面自己的动作。
- **请求能指定什么。** `method`、`remote`、`params`、`form` 和 `authenticity_token` 必须写成 Symbol：带文本键 `"method"` 的 `**hash` 是错误。
- **资源。** `stylesheet_link_tag` 的 `:app` 和 `:all`、`integrity: true`、`preload_links_header: true` 以及含 `%d` 的 `host:` 都会抛出异常：请逐个写出样式表，写出哈希值本身，并只写一个主机。不会发送 `Link` 头。
- **没有的。** `json_escape`、`cdata_section`、`number_to_phone`，数字辅助方法的选项 `significant:`、`locale:` 和 `negative_format:`，以及模板中带 `template:` 或 `variants:` 的 `render`。

### 表单

```erb
<%= form_with model: @post, class: "wide" do |f| %>
  <%= f.label :title %>
  <%= f.text_field :title, autofocus: true %>
  <%= f.submit %>
<% end %>
```

- `form_with`、`form_for` 和 `form_tag` 接受 Rails 的选项，其中包括 `html:`、`namespace:`、`index:`、`format:` 和 `authenticity_token:`。其他选项都是表单的属性。没有块时它们写出开始标签，但 `form_for` 必须有块。
- 既没有 `model:` 也没有 `url:` 时，`form_with` 向所在的页面发送 POST。
- 只要有文件字段，表单就会自动成为 `multipart/form-data`。只有用 HTML 写的 `<input type="file">` 才需要 `multipart: true`。
- 只有名称而没有记录的表单（`scope: :post`、`form_for :post`、`fields_for :post`），在有 `@post` 时显示它的值。
- 不用构建器的标签也与 Rails 相同：`text_area_tag`、`radio_button_tag`、`file_field_tag`、`button_tag`、`field_set_tag`、`image_submit_tag`、`email_field_tag` 及其他 `*_field_tag`、`grouped_options_for_select` 和 `option_groups_from_collection_for_select`。没有 `time_zone_options_for_select` 和 `weekday_options_for_select`。

CSRF 令牌是每个非 GET 表单的隐藏字段：

- 发往其他站点的表单没有令牌，而 Rails 会发送：其他站点是指另一个主机（包括应用的子域名），或浏览器可能读成另一个主机的地址。你自己的令牌 `authenticity_token: "text"` 总会写出。
- `form_for ..., remote: true` 保留令牌，而 Rails 会省略它。
- 表单内按钮上的 `formaction:` 不会去掉表单的令牌，与 Rails 相同。绝不要从请求中取得这个地址。

会抛出异常的写法，消息会说明该写什么：`form_with` 中的 `model: nil`、`builder:`、`action:`、`as:` 和 `remote:`，以及 `form_for` 中的 `scope:`、`model:` 和 `local:`，还有应写在 `html:` 中的 `class:` 和 `id:`。

### tag 构建器

`tag` 求值为一个构建器（`Cybertrain::Html::TagBuilder`）；对它调用的任何方法都是一个元素，由 `Cybertrain::Html.tag` 渲染（也可以在 Ruby 中调用：`Html.tag("a", { href: "/x" }, "Go")`）：

```erb
<%= tag.div(class: "card") do %>
  <%= tag.h2 @article.title, id: dom_id(@article) %>
<% end %>
<%= tag.input type: "text", name: "q", disabled: true %>   <%# <input type="text" name="q" disabled="disabled"> %>
<%= tag.path d: "M0 0 L10 10" %>                         <%# <path d="M0 0 L10 10" /> %>
<%= tag.my_widget data: { turbo_frame: "f" } %>          <%# <my-widget data-turbo-frame="f"></my-widget> %>
```

- 单独的 `<%= tag %>` 什么都不输出。
- 元素名是把方法名中的 `_` 换成 `-` 后的名称。含其他字符的名称交给 `content_tag`：可以有大写字母、`:`、`_` 和 `.`（`content_tag "foreignObject"`），其他字符是错误（`"invalid element name 'a b'"`）。
- 内容是唯一的位置参数（除非是 `SafeString`，否则会被转义，所以 `tag.script("alert(1)")` 输出的是转义后的文本），或块的**输出**（`do ... end`，或值会被转义输出的 `{ expr }`）；块优先。两者都没有时，`tag.div` 为 `<div></div>`。
- 空元素（`area base br col embed hr img input link meta source track wbr`）渲染时没有结束标签；给它们内容或块是错误（`"br is a void element"`）。
- 属性就是关键字参数，写法与 Rails 相同。`nil` 省略该属性；对 HTML 的布尔属性（`disabled`、`hidden`），`false` 也会省略；`title: false` 则是 `title="false"`。设置了的布尔属性写成 `disabled="disabled"`。
- Array 用空格连接，`class:` 接受 `class_names` 所接受的内容（`class: ["btn", { active: @on }]`）。`data:` 和 `aria:` 的 Hash 给出 `data-key="v"` / `aria-key="v"`，下划线变为连字符。
- 在 `data:` 中，String、Symbol 和数字按原样写出，其他值写成 JSON：`data: { ids: [1, 2] }` 是 `data-ids="[1,2]"`。
- 每个值只转义一次：`SafeString` 保留它的实体，其 `"` 变为 `&quot;`。`tag.x` 上的 `escape: false` 什么都不转义；在 `content_tag` 上它是一个属性，与 Rails 相同，起这个作用的是第四个参数。
- 有两种情况在 Rails 会写出内容的地方抛出异常：为其他属性传入 Hash（`"attribute 'style' cannot be a Hash"`），以及属性不可能有的名称（`"invalid attribute name 'data-a b'"`）。可以使用 `"@click"`。

### FormBuilder（`form_with ... do |f|` 中的 `f`）

每个方法都返回 `SafeString`；未列出的方法会引发 `RuntimeError`（`"undefined method 'color_wheel' for FormBuilder"`）。

| 方法 | 渲染结果 |
| --- | --- |
| `f.label :title` / `f.label :title, "Text"` | `<label for="post_title">Title</label>`——默认文本是人性化后的属性名（`published_at` → “Published at”，`author_id` → “Author”）；显式给出的文本会被转义，除非它是 `SafeString`；块写出内容，并得到默认文本 `label.translation` |
| `f.text_field :title` (还有  `email_field`, `password_field`, `number_field`, `date_field`, `datetime_field`, `datetime_local_field`, `month_field`, `week_field`, `phone_field`, `time_field`, `range_field`, `color_field`, `search_field`, `telephone_field`, `url_field`, `hidden_field`) | `<input type="..." name="post[title]" id="post_title" value="...">`；`password_field` 从不输出 `value=`；`telephone_field` 是 `type="tel"`；Time 按浏览器读取的格式写出（`2026-11-10`、`2026-11-10T12:00:00`、`12:00:00.000`） |
| `f.select :status, ["draft", "published"]` (还有  `include_blank:`, `prompt:`, `selected:`, `disabled:`, `multiple:`) | `<select name="post[status]" id="post_status">`，每个选项一个 `<option>`，当前值被选中；选项可以是值、`[text, value]` 对，或用于 `<optgroup>` 的 Hash 或 `[label, [choices]]` 分组；`multiple: true` 把名称变为 `post[status][]` 并先写出一个空的隐藏输入框；属性写在选项后面的 Hash 中（`f.select :status, list, { prompt: "-" }, { class: "wide" }`），或与选项写在一起；块则自己写出 `<option>` |
| `f.collection_select :author_id, @authors, :id, :name` | 一个 `<select>`，每条记录一个 `<option>`，其值和文本从两个方法读取；`f.grouped_collection_select :city_id, @countries, :cities, :name, :id, :name` 为每条记录写出一个 `<optgroup>` |
| `f.fields_for :address, record do \|af\| ... end` | 同一表单中字段名为 `post[address][street]` / `id="post_address_street"`、读取 `record`（省略则无值）的构建器；对于模型[接受嵌套属性](associations.md#nested-attributes)的关联，字段名为 `post[comments_attributes][0][body]`，块对每条记录重复一次，已保存的记录会加上隐藏的 `id` 字段；`f.fields :address, model: record` 是它的简短写法，使用 `form_with` 的关键字 |
| `f.collection_check_boxes :tag_ids, @tags, :id, :name` / `f.collection_radio_buttons :author_id, @authors, :id, :name` | 一个空的隐藏字段（`include_hidden: false` 省略），然后每条记录一个 `<input type="checkbox" name="post[tag_ids][]">`（或 `radio`、`name="post[author_id]"`）及其 `<label>`；选中的是 `checked:`（一个值或 Array）或属性的值；块得到每一项（`box.check_box`、`box.label`、`box.text`、`box.value`、`box.object`）并写出它 |
| `f.date_select :published_on`（还有 `datetime_select`、`time_select`） | 名为 `post[published_on(1i)]`（年）、`(2i)`（月，除非 `use_month_numbers: true` 否则为英文月名）、`(3i)`（日），时间还有 `(4i)`（时）和 `(5i)`（分）的 select；`start_year:`、`end_year:`（默认值前后 5 年）、`include_blank:`、`discard_day:`、`minute_step:`；`time_select` 把日期放在隐藏字段中。`params.permit(:published_on)`（以及 `expect`）把各部分组合为 `"2026-03-07"` 或 `"2026-03-07 09:30:00"`（日期部分为空时为 nil）——Rails 在模型赋值时做这件事 |
| `f.radio_button :status, "draft"` | `<input type="radio" name="post[status]" id="post_status_draft" value="draft">`，值一致时被勾选（`checked:` 优先） |
| `f.file_field :cover`（还可以加 `accept: "image/*"`、`required: true`） | `<input type="file" name="post[cover]" id="post_cover">`——从不输出 `value=`，属性也不必是列；所在的表单会自动成为 multipart；`multiple: true` 把名称变为 `post[cover][]`，加上 `multiple="multiple"`，并先写出一个空的隐藏输入框（`include_hidden: false` 省略它），用 `attachables` 读取（[附加文件](attachments.md#attached-files)）；`direct_upload: true` 加上 Rails 的 `data-direct-upload-url` |
| `f.text_area :body`, `f.textarea :body, size: "40x5"` | `<textarea name="post[body]" id="post_body">\n...</textarea>`（开头有 `\n`，与 Rails 一样——浏览器会吞掉第一个换行符） |
| `f.check_box :published`, `f.checkbox`, `f.check_box :role, {}, "admin", "member"` | 先是隐藏的 `value="0"` 输入框，然后是真正的复选框，所以未勾选的复选框仍会提交 `"0"`；`include_hidden: false` 不写出隐藏输入框；最后两个参数是勾选和未勾选时发送的值 |
| `f.submit` / `f.submit "Text"` | 默认文本为 `"Create Post"`/`"Update Post"`（根据 `persisted?`），只有名称的表单为 `"Save Post"`，否则为 `"Save changes"`；带有 `data-disable-with`，用 `data: { disable_with: false }` 省略 |
| `f.button` / `f.button "Text", class: "x"` / `f.button do ... end` | 文本与 `f.submit` 相同的 `<button type="submit">`；`f.button :draft, value: "1"` 发送 `post[draft]` |
| `f.object`, `f.object_name`, `f.id`, `f.index`, `f.field_id(:title, :hint)`, `f.field_name(:title)` | 表单的记录、名称、`id` 和索引，以及字段具有的 `id`（`post_title_hint`）和 `name`（`post[title]`） |

有模型时，字段的值是模型中同名的列，没有时则是同名的视图方法（`app/models/<model>.rb` 中无参数的 public 方法，即 Rails 的 `public_send` 能找到的方法）。字段命名为 `post[title]`/`id="post_title"`（以 `Inflector.underscore(model.model_name)` 作为作用域）；`form_with(..., scope: :q)` 则改用 `q[title]`/`id="q_title"`；使用 `form_with(url: ...)` 且没有模型和作用域时，两者都直接使用属性名。每个属性值和选项文本都只转义一次（`SafeString` 原样使用，但在属性中其 `"` 会变为 `&quot;`，与 Rails 相同，因此无法闭合引号）。

其他关键字都是字段的属性，写法与[标签构建器](#the-tag-builder)相同，也可以放在单独的 Hash 中。`id:`、`name:`、`value:` 以及标签的 `for:` 会替换表单推导出的值。

属性有错误时，它的标签和字段各自放在一个 `<div class="field_with_errors">` 中；隐藏字段和按钮不会。`<div>` 会另起一行，所以要让标签与字段并排，需要样式：`.field_with_errors { display: contents; }`。

与 Rails 的不同：

- 字段上的 `object:`、`skip_default_ids:` 和 `allow_method_names_outside_object:` 会抛出异常，日期选择上的 `year_format:` 之类以及 `search_field` 的 `autosave: true` 也一样。
- 没有 `f.weekday_select` 和 `f.time_zone_select`。
- `f.select` 的关键字中不是选项的会成为属性；Rails 会丢弃它。
- `form_with` 或 `form_for` 不认识的选项会成为表单的属性；Rails 会丢弃它。名称与某个选项几乎相同时（如 `modle:`），`cybertrain check` 会发出警告。
- `multiple:` 的 select 的隐藏输入框位于错误的 `<div>` 之外。
- 在没有名称的表单中，嵌套构建器把字段命名为 `tags[name]`；Rails 写成 `[tags][name]`。

## 应用的辅助方法

`app/helpers/` 下的模块就是辅助方法模块，与 Rails 相同：其中的每个公开方法都可以在任何模板中不带接收者地调用。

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

- **生成的分派。** 模板不能 `send`，所以 `spin run gen` 把 `app/helpers/**/*.rb` 当作文本读取（[生成器读取什么](how-it-works.md#what-the-generator-reads)），并写出 `gen/helpers.rb`：一个 include 了每个模块（以及路由辅助方法）的 `ApplicationHelpers` 类，和一个按辅助方法名称分派的 `case`。添加辅助方法或修改其签名后，下一次构建会重新生成它（开发服务器两件事都会做）。`cybertrain generate helper prices` 会写出一个空的 `PricesHelper` 和一个测试。
- **什么是辅助方法。** `module` 的公开实例方法（`def self.x`、setter 以及 `private` 或 `protected` 之后的一切都不算），不论在哪个文件中。模板按位置或关键字传值，所以每个参数都必须有名称：`*rest`、`**opts`、`...` 是生成器错误，可选参数之后的必需参数也是。一个辅助方法最多有三个可选参数（生成的 `case` 对每种给出的组合有一个分支，因此省略的关键字会得到方法自身的默认值）。错误的调用在渲染时是 `ArgumentError`：`"wrong number of arguments for 'price' (given 0, expected 1)"`、`"unknown keyword 'cur' for 'price' (known: unit, precision)"`。
- **保留的名称。** 辅助方法不能使用框架辅助方法的名称（`link_to`、`render`、`tag`、`dom_id`、`params`、`content` 等）、`Cybertrain::Template::Helpers` 的方法名（无论公开还是私有：`include` 会连框架的那个方法也一起替换掉）、`yield`，也不能以 `_path` / `_url` 结尾（这些由路由辅助方法回答）；同一个名称出现在两个模块中也是错误。`spin run gen` 会停下来，指出文件、行号和原因。
- **值。** 参数以模板中的值（String、Integer、Float、`nil`、记录、Array、Hash）传入；做算术之前，请用 `Cybertrain::Cast`（`Cast.str`、`Cast.int`、`Cast.float`）收窄类型。辅助方法的返回值像其他值一样输出：`String` 会被转义，`SafeString` 不会，因此请用 `Cybertrain::Html.tag(name, attrs, content)`、`Html.safe_join`、`Html.class_names`、`Html.dom_id`、`Html.escape`、`Cybertrain::SafeString.of`，或链接辅助方法的 Ruby 形式 `link_to_path(text, path, attrs)` 和 `button_to_path(text, path, attrs)`（`method:` 放在 `attrs` 中）构造 HTML。
- **块。** 带 `&block` 参数的辅助方法接收一个 `do ... end` 块；`yield`（不带参数）以 `SafeString` 的形式返回块输出的内容。

## 组件

组件是一个接收关键字参数的类，旁边配一个模板，采用 [ViewComponent](https://viewcomponent.org) 的形式：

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

- 模板读取组件的实例变量（`@title`），按名称看到它不带参数的公开方法和 `attr_reader`（`value_text`；要写 `title`，需要有 `attr_reader :title`），以调用的形式看到它带参数的公开方法，参数像辅助方法一样被检查（`label_for(user, tone: "warm")`），以及 `content`，即 `do` 块输出的内容（没有块时为 `""`）。它在没有布局的情况下渲染，可以渲染局部模板和其他组件，并像局部模板一样计入 `max_render_depth`。它渲染的局部模板能看到组件的实例变量，但看不到组件的方法。它看不到 `ApplicationComponent` 这样的父类中的任何内容：方法、`attr_reader` 和实例变量都看不到。框架辅助方法的名称优先，因此 `spin run gen` 会拒绝与其同名（如 `tag`）的公开方法或 `attr_reader`：请换一个名称，或者读取 `@tag`。组件模板中不带目录的局部模板名（`render "chip"`）在 `app/components/` 下查找（`app/components/_chip.html.erb`）；带目录的名字（`render "shared/note"`）照常在 `app/views/` 下查找。
- 组件用去掉 `_component` 的 snake_case 名称来指定，就像局部模板用路径来指定一样：`CardComponent` 为 `"card"`，`Admin::UserRowComponent`（`app/components/admin/user_row_component.rb`）为 `"admin/user_row"`。模板不能指名常量。
- `spin run gen` 像处理辅助方法一样，通过词法扫描写出 `gen/components.rb`：类定义行、`@x =` 赋值、公开的 `def` 及其参数（像辅助方法一样读取；接受块、`*rest` 或 `...` 的会被拒绝），以及 `initialize` 的关键字。`initialize` 只接受关键字参数（其中最多三个可选），并且它的模板必须存在；缺少关键字或出现未知关键字在渲染时是 `ArgumentError`。未知的组件是 `Cybertrain::Component::Unknown`：`` "no component 'crad' (app/components/crad_component.rb, then `spin run gen`)" ``。`content` 是保留名：同名的 `initialize` 关键字或 `@content` 实例变量会被块的输出覆盖，所以 `spin run gen` 会拒绝它，并指出文件和行号。`app/views/components/` 仍然是和其他目录一样的视图目录（属于 `ComponentsController`）；只有 `app/views/__components/` 是保留的，组件模板就存放在这个名称下。
- `cybertrain generate component card title value:integer` 会写出这个类、它的模板，以及一个用 `render_inline` 渲染它、用 `assert_select` 检查它的测试（[测试流和组件](testing.md#testing-streams-and-components)）。

### 在请求之外渲染

广播、作业或邮件正文在没有请求的情况下渲染：

```ruby
html = Cybertrain::Views.render_partial("articles/article", article: article)   # app/views/articles/_article.html.erb
card = Cybertrain::Views.render_component(CardComponent.new(title: "Visitors", value: 12))
```

两者都会使用应用的辅助方法，以 String 返回 HTML。路径辅助方法可以使用（`article_path(article)`），`*_url` 辅助方法以 `Cybertrain.url_root` 开头（`config/app.rb` 未设置时为 `http://localhost:3000`），strict locals 会被检查，表单（`form_with`、`button_to`）渲染时不带真实性令牌（Turbo 页面会提交来自 `csrf_meta_tags` 的令牌）。需要请求的辅助方法会抛出 `Cybertrain::Views::OutsideRequest`（`"csrf_token needs a request"`）：`csrf_token`、`csrf_meta_tags`、`params`、`flash`、`request_path`、`request`、`response`、`controller`、`controller_name`、`controller_path`、`action_name`、`current_page?`、`content_security_policy_nonce`（因此还有 `csp_meta_tag` 和传入 `nonce: true` 的标签辅助方法）、`javascript_importmap_tags`，以及 `turbo_stream_from ... ws: true`。`paginate` 的链接只带路径自身的查询字符串。（单元测试可能构造的裸 `Cybertrain::Template::Helpers.new(nil)` 则对它们不抛出异常：返回空值，但 `javascript_importmap_tags` 仍会渲染其标签；`turbo_stream_from ... ws: true` 在那里同样抛出 `OutsideRequest`。）

## 布局、`yield`、`content_for`、局部模板

先渲染页面，再渲染包在它外面的布局：

```erb
<title><%= yield :title %></title>
<%= yield %>
```

`yield` 输出页面；`yield :key` 输出 `content_for :key` 收集的内容，没有时是空文本。布局能读取实例变量（包括页面赋值的）和控制器 `render locals:` 的局部变量，但看不到页面赋值的局部变量：请用 `@heading` 或 `content_for` 传给它。页面用 `content_for` 填充一个槽位，可以写在页面主体的任何位置（相对于 `yield` 的顺序无关紧要——页面会在布局之前完整渲染）：

```erb
<% content_for :title do %>Post: <%= @post.title %><% end %>
<% content_for :title, " (draft)" %>   <%# appends: calls accumulate, they don't replace %>
```

### 按控制器的布局

动作在 `app/views/layouts/application.html.erb`（存在时）中渲染，除非它的控制器、父类或包含的 concern 选择了另一个：

```ruby
class AdminController < ApplicationController
  layout :choose_layout                 # 一个方法：名称，false 表示不用，nil 表示父类的

  private

  def choose_layout
    return "print" if action_name == "receipt"   # app/views/layouts/print.html.erb

    request.header("Turbo-Frame").to_s.empty? ? nil : "frame"
  end
end
```

单独的 `layout "admin"` 为所有动作指定一个布局。`spin run gen` 读取 `layout` 行（带引号的名称、`false`、方法的 Symbol、lambda 或 `nil`，可带 `only:` / `except:`），并写出控制器的 `controller_layout(action)`。与 Rails 一样，**只有最后一行有效**：被它的 `only:` 或 `except:` 排除的动作使用父类的布局，`layout nil` 也是如此。concern 的行在其 `include` 处计入。`render layout: "x"` 在一次调用中使用 `layouts/x`，`render layout: false` 则不用布局；开头的 `layouts/` 是被接受的（`layout "layouts/x"` 就是 `layouts/x`）。指向不存在布局的 `layout` 行或 `render layout:` 会抛出 `Cybertrain::MissingTemplate`（`"missing layout layouts/x for AdminController"`，与 `Cybertrain::Template::MissingTemplate` 是不同的类）；只有默认的 `application` 布局是可选的（此时动作不带布局渲染）。只有 html 在布局中渲染；其他格式的模板不带布局渲染。gen 会拒绝常量、`if:` 以及类方法中的 `layout` 行。

### 局部模板与 `render`

```erb
<%= render "form", post: @post %>
<%= render partial: "form", locals: { post: @post } %>
<%= render "comments/comment", comment: c %>
```

- 不含 `/` 的名称在**当前模板自己的目录**中解析（通过渲染机制设置的一个 env 键 `__template_dir`）：在 `posts/show` 中 `render "form"` 会查找 `posts/_form.html.erb`。含有 `/` 的名称是显式路径；只有它的最后一段会加上 `_` 前缀（`"comments/comment"` → `comments/_comment.html.erb`）。
- 局部变量也可以用 Hash 传入：`render "form", options`，或 `render "form", **options`。
- `render partial:` 接受 Rails 的选项：`locals:`、`object:` 和 `as:`（一个值，以局部模板的名称或其他名称传入）、`collection:`、`spacer_template:`、`layout:`（包在外面的局部模板）、`formats:` 和 `cached:`。其他选项都会抛出异常，`variants:` 和 `handlers:` 也是：`render partial: "row", post: @post` 会提示把 `post` 放进 `locals:`。
- 带块时，局部模板就是布局：它的 `yield` 输出块的内容，还可以把值交给块。

```erb app/views/posts/_table.html.erb
<table><% posts.each do |post| %><tr><%= yield post %></tr><% end %></table>
```

```erb app/views/posts/index.html.erb
<%= render "table", posts: @posts do |post| %><td><%= post.title %></td><% end %>
<%= render layout: "box", locals: { title: "Posts" } do %><p><%= @posts.size %></p><% end %>
```

把块与 `partial:` 或集合一起使用是错误，用 `break` 跳出块也是错误。

### 局部模板能看到什么

- 实例变量、`params`、`flash`，以及传给它的局部变量。看不到调用者的局部变量：请传入 `post: post`。
- 它带回给调用者的，是它赋值的实例变量和它的 `content_for`。它自己的局部变量随它结束。[组件](#components)除了 HTML 什么都不带回。

### 集合

```erb
<%= render partial: "comment", collection: @comments, as: :comment, spacer_template: "divider" %>
<%= render @comments %>      <%# each record's comments/_comment.html.erb %>
<%= render @comment %>       <%# one record, no counter %>
<%= render component: "comment", collection: @comments %>
```

- `collection:` 对 Array 或关系（会被加载） 的每个元素渲染一次局部模板，元素作为 `as:` 指定的局部变量（默认是局部模板自己的名称），`<as>_counter` 从 0 开始计数，`locals:` 传给每一次，`spacer_template:`（一个局部模板）放在元素之间；空集合什么都不渲染并返回 `nil`，因此 `<%= render(@posts) || "None yet" %>` 会输出后备文本。使用严格局部变量的局部模板只有声明了计数器才会得到它，并且元素优先于同名的局部变量。
- 除了计数器，还有 `<as>_iteration`，它有 `index`、`size`、`first?` 和 `last?`；使用严格局部变量的局部模板同样只有声明了才会得到它。`layout:` 在每个元素外面套一个局部模板。
- `cached: true` 把每个元素的 HTML 保存在缓存中（[片段缓存](background-and-operations.md#fragment-caching)）。
- `render @comments` 根据每条记录的模型选择局部模板：`<plural>/_<singular>`（`Admin::Note` 对应 `admin/notes/_note`），所以列表可以混合不同的模型。
- 唯一必需关键字以自身命名的组件（带 `comment:` 的 `CommentComponent`）会得到 `CommentComponent.with_collection(items)`，`render component: "comment", collection: @comments` 会为每个元素渲染一次，在 `initialize` 声明了 `comment_counter:` 时传入它。`collection:` 不接受其他关键字（`render component: "comment", collection: @comments, extra: 1` 是一个点出该关键字的错误）；块的内容不会被传入。

### 文件解析（`engine.rb`）

`"posts/show"` 和 `"posts/show.html.erb"` 指的是同一个模板。开发环境以 `cache: false` 从磁盘读取 `app/views/`（文件的 mtime 或大小一旦变化，就重新读取并重新解析；这次重新解析会写入引擎的缓存，所以开发服务器总是只用一个 worker 运行，忽略 `SPINEL_WORKERS`，并在启动横幅中说明这一点）；测试环境以 `cache: true` 从磁盘读取（只解析一次）。生产环境的二进制文件从不访问磁盘：`cybertrain build` 运行 `spin run gen -- --embed-views`，它把 `app/views/` 下的每个 `*.erb`（跳过点文件和符号链接目录）写入 `gen/views.rb`，`Engine.embedded(sources)` 在二进制文件启动时把每个条目解析一次（错误消息保持同样的 `posts/show.html.erb:12` 形式），因此有语法错误的模板会让启动失败，而不是让它的页面失败；表为空的二进制文件在生产环境中拒绝启动。缺失的模板会引发 `Cybertrain::Template::MissingTemplate`——来自磁盘时为 `"Missing template <full path>"`，来自表时为 `"Missing template posts/nope.html.erb (embedded)"`。

文件查找会通过符号链接解析视图根目录和模板路径，并且只加载该根目录内的普通文件。逃出该目录的路径（包括通过符号链接）会引发 `MissingTemplate`；对于这些路径，`exists?` 返回 false。

## 错误

这些异常类位于 `ast.rb` 的 `Cybertrain::Template` 命名空间中（与 `::SyntaxError`/`::RuntimeError` 不同）：

- **`SyntaxError`**——在解析模板时、模板的任何部分执行之前抛出。形式：`"<template>:<line>: <what>"`，例如 `"posts/show:2: 'if' without 'end'"`、`"posts/show:1: unterminated <% tag"`、`"posts/show:1: constants are not supported: 'Time'"`。当页面或布局文件解析失败时，由 `Engine#template`（因而也由 `#render`/`#render_with_layout`）直接抛出——从不被解释器捕获或重新包装。
- **`RuntimeError`**——在求值期间抛出，消息形式相同，但 `<template>` 是*当前正在渲染*的那个模板（`Interpreter#render` 会切换 `@name`）——局部模板自己的错误保留局部模板的名称和行号，而不是调用者的：`"posts/_row:1: undefined method 'bogus' for String"`。
- **`UnknownCall`**——针对这里不存在的方法或辅助方法，或者方法不接受的参数的 `RuntimeError`。模板中的 `rescue` 会放过它（[`rescue`](#rescue)）。

来自辅助方法或 `FormBuilder`/自定义对象方法调用的任何普通 `StandardError`（单纯的 `raise "text"`、`ArgumentError`、`KeyError`，甚至来自嵌套 `render` 的 `Cybertrain::Template::RuntimeError`）都会被捕获并“重新定位”：改写为 `"<current template>:<current line>: <original message>"`，除非它恰好已经是上一次重新定位的消息（嵌套的 `render` 已经标上了它自己更具体的位置），这种情况下它原样通过。由辅助方法抛出的 `Cybertrain::Template::SyntaxError`（在渲染中途解析失败的局部模板）从不被重新包装——它保留自己的 `"<partial>:<line>: ..."` 消息和类，所以损坏的局部模板总是被报告为关于它自身的 `SyntaxError`，而不是关于渲染它的那个模板的 `RuntimeError`。

`Cybertrain::Views::OutsideRequest` 和 `Cybertrain::Component::Unknown` 同样不经包装、保留各自的类传递出去，所以 `Views.render_partial` 的调用者可以 rescue 它们。

`MissingTemplate`（`StandardError`，`engine.rb`）从顶层的 `Engine#template`/`#render`/`#render_with_layout` 调用中（例如控制器渲染缺失的动作模板）**不经包装**地抛出，不带 `template:line` 前缀：`"Missing template <path>"`。同一个异常如果是在模板*内部*通过 `render` 辅助方法查找局部模板时抛出的，则会经过重新定位，最终成为 `RuntimeError`：`"posts/inline:1: Missing template test/fixtures/views/posts/_nope.html.erb"`。

## 与 Rails ERB 的差异

| Rails ERB | Cybertrain |
| --- | --- |
| 编译为 Ruby 方法；任意对象的任意方法都能用 | 解释执行：值拥有[各类型的方法表](#per-type-method-table)中的方法 |
| 常量、heredoc、`$1`、`begin ... rescue ... end`、`def` | 都没有（[模板中不能写的内容](#what-a-template-cannot-say)） |
| 块或 lambda 可以有关键字参数和 `&block` | 只有位置参数 |
| 执行 `b = a; a << "x"` 后，两个 String 都变了 | `b` 保留原来的文本 |
| `x.typo rescue "-"` 输出 `-` | 仍然是错误：`rescue` 不会捕获解释器没有的方法（[`rescue`](#rescue)） |
| lambda 可以调用自身成千上万次 | 一次 lambda 调用的外面最多有 24 层块和 lambda |
| `ActiveSupport::SafeBuffer` 是 `String` 的子类 | `SafeString` 是一个独立的类，只有 String 的少数方法 |
| `form_with url: "https://other.example/"` | 表单没有 CSRF 令牌；Rails 会把会话的令牌发过去（[表单](#forms)） |
| 未定义的名称会到视图上下文中查找 | 是错误（`"undefined helper 'x'"`），除非它是局部变量或已列出的[辅助方法](#helpers-and-the-form-builder) |
| `when String` | `when` 接受值、范围和正则表达式；类是常量 |
| 未声明/拼错的属性必定会抛出 `NoMethodError` | 生成的模型会抛出 `"undefined method 'x' for Post"`（`Template::RuntimeError`），而存在但为 `nil` 的属性渲染为空；没有覆盖 `attribute_or_method?` 的手写模型会把未知名称渲染为空 |
| `1 / 0` 抛出 `ZeroDivisionError`；`1.0 / 0` 为 `Infinity` | 相同，只是 `Integer` 除以零或对零取模会抛出 `Template::RuntimeError`（`"divided by 0"`）；`Float` 除法遵循 IEEE-754（`Infinity`/`NaN`），不报错；`Float` 对零取模交给 `Float#%`（CRuby 上抛出 `ZeroDivisionError`） |
| `distance_of_time_in_words`/复数化支持 i18n 语言区域 | `time_ago_in_words`、`distance_of_time_in_words`、数字辅助方法和 `time_tag` 读取语言区域的词典；`pluralize` 只做英语的词形变化（[国际化](i18n.md#helpers-that-follow-the-locale)） |
| `app/helpers` 中的每个模块都会被混入；签名任意；辅助方法可以覆盖框架的辅助方法 | 模块在构建时被扫描为生成的 `case`：只能用具名参数，最多三个可选参数，不能使用框架辅助方法的名称，也不能以 `_path`/`_url` 结尾（[应用的辅助方法](#application-helpers)） |
| ViewComponent：`render CardComponent.new(title: "x")`、`with_collection`、插槽 | 按名称 `render component: "card", title: "x"`，`content` 来自块，以唯一必需关键字命名的组件可用 `collection:`；没有插槽（[组件](#components)、[集合](#collections)） |
| 辅助方法不认识的选项会被丢弃，例如 `truncate`、`auto_discovery_link_tag` | 会抛出指出其名称的异常 |
