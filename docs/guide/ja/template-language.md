---
description: "CyberTrain のビューに書けるもの：Rails の ERB のタグと Ruby の文法を、実行時に解釈します。テンプレートから呼べるメソッド、ヘルパー、コンポーネント、フォームビルダー。"
source_sha256: 8e8e96cdaa499d3fb2ae55a8f0562c2f4f9e48ab2e686ea9d22b9e1f7ba06b8d
---
# Cybertrain テンプレート言語リファレンス

Cybertrain のビュー（`app/views/**/*.html.erb`）は、Rails のビューと同じように書きます。タグも、Ruby の文法のほぼすべても使え、パーシャル、ローカル変数、Hash は Rails 8.1 と同じように振る舞います。ただし、コンパイルされた Ruby ではなく、解釈されるものです。そのため、テンプレートから呼べるものは決まった一覧になります。このページがその一覧で、ないものも挙げています。

## ここで Ruby であるもの、そうでないもの

コンパイラの Spinel には `eval` がないので、テンプレートはパースされたあと、インタープリターが実行します（`docs/design.md` の D9）。これは開発環境でも本番環境でも同じです。文法は Ruby のものですが、メソッドは違います：型ごとに決まったテーブルがあり（[型ごとのメソッドテーブル](#per-type-method-table)）、`send` も `method_missing` もありません。テーブルにないメソッドは、その名前を示すエラーになります。黙って無視されるものはありません。

### テンプレートに書けないもの

次のものはどれも、行番号の付いた `SyntaxError` になります。[`cybertrain check`](check.md) と、バイナリの起動時に見つかります：

| テンプレートに書けないもの | 代わりに書くもの |
| --- | --- |
| 定数：`Time.now`、`Post::STATES`、`when String` | コントローラーから渡した値か、[ヘルパー](#application-helpers) |
| `begin ... rescue ... end`、`ensure` | `value rescue other`（[`rescue`](#rescue)）か、ヘルパー |
| `def`、`class`、`module`、`return`、`self` | ヘルパー。ブロックから抜けるには `next if x` |
| ヒアドキュメント | 複数行にわたる String |
| `$1`、`$~` などのグローバル変数 | `m = text.match(/(\d+)/)` としてから `m[1]` |
| ブロックやラムダのキーワードパラメーターと `&block` パラメーター | 位置パラメーター |
| `record.title = "x"` | ローカル変数か、コントローラー |
| `case ... in` のパターン、`3r`、`2i` | `when`、Float |
| `defined?(post.title)`、`defined?(yield)` | `defined?(title)`、`defined?(@title)`：変数の名前だけ |

さらに 3 つ、テンプレートの実行時に違いが出るものがあります：

- **String は共有されません。** `b = a; a << "x"` のあと、Ruby では両方が変わりますが、ここでは `b` は元のテキストのままです。String への `<<` は、左辺がローカル変数かインスタンス変数でなければなりません。Array と Hash は、Ruby と同じく共有されます。
- **`rescue` は、インタープリターにないメソッドを捕まえません**（[`rescue`](#rescue)）。
- **ラムダの呼び出しを囲むブロックとラムダは、最大 24 段です。** 自分自身を呼ぶラムダも、それより深くは進めません。

<details><summary>ソースのどこにあるか — テンプレートのパイプラインを成すファイル</summary>

このパイプラインは `cybertrain/template/` にあります：

| ファイル | 役割 |
| --- | --- |
| `lexer.rb` | ソースを `<% %>`/`<%= %>`/`<%== %>`/`<%# %>` のタグとテキストに分割し、Rails と同じように空白を取り除く |
| `parser.rb`、`expr_parser.rb`、`expr_lexer.rb`、`expr_literals.rb`、`statements.rb`、`control_flow.rb` | テンプレートのすべてのタグを 1 つの Ruby プログラムとして読み、AST にする |
| `local_names.rb` | パーサーがこれまでに代入を見たローカル変数 |
| `ast.rb` | パーサーが生成する AST ノードのクラス |
| `inode.rb` | `Compile` が AST を、高速に解釈できるよう単相の `INode`（整数の「種類」と型付きのスロット）に平坦化する |
| `interpreter.rb` | `INode` を辿る。型ごとの「どのメソッドがあるか」のテーブルを持つ |
| `rare_values.rb`、`control.rb`、`closures.rb`、`pattern_methods.rb`、`value_methods.rb` | インタープリターのうち、使う機会の少ない演算子、文、ラムダ、範囲と正規表現のメソッド、どの値にもあるメソッドと `nil`、`true`、`false` のメソッド |
| `helpers.rb`, `link_helpers.rb`, `asset_helpers.rb`, `text_helpers.rb`, `form_helpers.rb`, `form_tags.rb`, `render_helpers.rb` | `link_to`、`form_with`、`render`、`pluralize` など — テンプレートがレシーバーなしで呼ぶものすべて |
| `form_builder.rb` | `form_with(...) do \|f\| ... end` が渡す `f` |
| `engine.rb` | `.html.erb` のソースを読み込み — ルート以下のディスクから、または埋め込まれた `gen/views.rb` のテーブル（`Engine.embedded`）から — パースし（必要ならキャッシュし）、レイアウト付きでレンダリングする |
| `limits.rb` | `MAX_RENDER_DEPTH`。レンダリングの入れ子の既定の上限 |
| `helper_object.rb` | `HelperObject`。サブシステムのヘルパーオブジェクト（`turbo_stream` ビルダー）の基底 |
| `turbo_stream_builder.rb`、`stream_helpers.rb` | パッケージ cybertrain-hotwire にあり、`cybertrain/streams` が読み込む：`turbo_stream` ビルダーと、`turbo_stream_from`、`signed_stream_name`、`stream_source_path` |

</details>

## タグ

| タグ | 意味 |
| --- | --- |
| `<% code %>` | 文を実行する。それ自体は何も出力しない |
| `<%= expr %>` | 値を HTML エスケープして出力する |
| `<%== expr %>` | 値をエスケープ**せずに**出力する |
| `<%# comment %>` | 無視される（[`locals:` のコメント](#the-strict-locals-comment)を除く） |

空白と改行の扱いは Rails と同じです：

- 行に単独で置いた `<% %>` や `<%# %>` のタグは、その行ごと消えます。そのため、制御構文が HTML に空行を残すことはありません。
- `<%= x -%>` は、直後の改行を取り除きます。ほかのタグでは、`-%>` と `<%-` は何も変えません。
- テキスト中の `<%%` は、次の `%>` までを含めてリテラルの `<%` です。タグの中の `%%>` はリテラルの `%>` で、タグを閉じません。これは Rails にはありません。
- タグの末尾にコメントを書けます（`<% x = 1 # note %>`）。

1 つのタグには、改行か `;` で区切って、いくつでも文を書けます。あるタグで始めた文を、後ろのタグで終えることもできます。

### strict locals のコメント

`locals:` で始まるコメントは、テンプレート（ほとんどの場合パーシャル）が受け取るローカル変数を宣言します：

```erb
<%# locals: (post:, size: 1, label: "No. #{size}", **options) %>
<%= tag.h2 post.title, **options %>
```

- デフォルト値のない名前は必須です。デフォルト値では、それより前の名前を使えます。`**options` は、残りを Symbol のキーを持つ Hash として受け取ります。`<%# locals: () %>` は、ローカル変数を取らないパーシャルという意味です。
- 足りないローカル変数や知らないローカル変数はエラーです：`"missing local 'post' for posts/_form.html.erb"`、`"unknown local 'extra' for posts/_form.html.erb"`。
- Rails と同じく、このコメントはファイルのどこにあってもかまいませんが、1 行に収め、`<%#` の後に空白を置きます。`<%#locals: ... %>` や、複数行にわたるコメントは、ただのコメントです。
- このコメントがなければ、パーシャルは渡されたものを何でも受け取ります。`local_assigns` はその Hash です（`local_assigns[:size]`、`local_assigns.key?(:size)`、`local_assigns.fetch(:size, 1)`）。

## 式

### リテラル

数値、String、Symbol、Array、Hash、範囲、正規表現は Ruby と同じように書きます：`1_000`、`0xff`、`1e3`、`"a #{b}"`、`%w[a b]`、`%i[a b]`、`:"a b"`、`[*list, 4]`、`{ id:, "data-x" => 1, **rest }`、`1..5`、`/ab+/i`。

Hash のキーは、Ruby と同じく、書いたとおりのものです。`{ size: 1 }` のキーは Symbol の `:size`、`{ "size" => 1 }` のキーは文字列で、一方でもう一方を引くことはできません：

```erb
<% h = { size: 1 } %>
<%= h[:size] %>         <%# 1 %>
<%= h["size"] %>        <%# nothing: there is no such key %>
<%= counts[post.id] %>  <%# the key 7 of Comment.group(:post_id).count %>
```

`params` と `flash` は、Symbol でも文字列でも読めます。

### 変数

- **`@title` と `title` は別の変数です。** `@title` はアクションが設定したインスタンス変数で、どこでも設定していなければ `nil` です。`title` は、ローカル変数か、ヘルパー `title` の呼び出しです。
- そのどちらでもない素の名前はエラーです。同じ名前のインスタンス変数があれば、ヒントが付きます：`"undefined helper 'title' (did you mean @title?)"`。
- ローカル変数になるのは、代入、ブロックのパラメーター、`render "form", post: @post`、コントローラーの `render locals:` です。どのテンプレートから何が見えるかは、[パーシャルから見えるもの](#what-a-partial-sees)にあります。

### メソッド呼び出し

```erb
post.title
post.comments.first(3)
post.author&.name               <%# nil when there is no author %>
link_to "Show", post_path(post), class: "button"
link_to("Show", post, **options)
names.map(&:upcase)
```

空白と括弧は、Ruby と同じように読まれます。それが表に出るのは 2 か所です。`items.size -1` は `size` を引数 `-1` で呼ぶのでエラーです：`items.size - 1` と書きます。`show (1), 2` や `list [0]` は、その名前がローカル変数かどうかによって、Ruby と同じ意味になります。

ヘルパーのオプションは、キーワード、`**options`、または Rails がオプションの引数を持つ場所では波かっこの Hash で渡せます：`link_to "Show", post, { class: "button" }`。キーワードと並べた波かっこの Hash は、Ruby と同じく独立した引数です：`link_to "All", { action: :index }, class: "button"`。

クライアントが送ったもののように、キーが文字列の Hash では、ヘルパーの動作を変えるオプションを設定できません：キー `"partial"` を持つ `render(**hash)` はエラーで、パスヘルパーでの `"host"` はクエリパラメーターになります。

### 演算子

Ruby の演算子がすべて、Ruby と同じ優先順位で使えます：四則演算と `**`、`==` `!=` `<=>` `===` `<` `>` `<=` `>=`、`=~` `!~`、`&&` `||` `!`、`and` `or` `not`、`? :`、`..` `...`、`&.`、`<<`、`& | ^ ~`、`defined?`（変数の名前だけを取ります）。

- 算術の対象は Integer と Float です。`+` は String と Array もつなぎ、`-`、`&`、`|` は Array にも使えます。`*` は String や Array を繰り返し、`"%d of %d" % [1, 2]` は書式を整えます。
- 有理数がないので、Integer の負のべき乗はエラーです。Integer を 0 で割ると、エラー `"divided by 0"` になります。
- 保存済みのレコード同士の `==` は、モデルと `id` を比べます。`SafeString` は、同じテキストの String と等しくなります。

## 文

### 条件分岐と `case`

```erb
<% if @posts.empty? %>None<% elsif @posts.size > 9 %>Many<% else %>Some<% end %>
<%= link_to "Edit", edit_post_path(@post) if admin? %>

<% case @post.status %>
<% when "draft", "review" %>unpublished
<% when /\Apub/ %>live
<% else %>?
<% end %>
```

`if`、`unless`、`case` は値にもなります：`<% css = if @on then "on" else "off" end %>`。`when` は、値、範囲、正規表現に対して Ruby の `===` と同じように比べます。クラスは定数なので、テンプレートには書けません。対象のない `case` には、条件を並べます。

### ループ

```erb
<% @posts.each_with_index do |post, i| %>
  <% next if post.hidden? %>
  <%= i + 1 %>. <%= post.title %>
  <% break if i == 9 %>
<% end %>
```

`each` とその仲間、`3.times`、`1.upto(5)`、`for x in list`、`while`、`until`、`loop do` は、1 回ごとに中身を出力します。`next` と `break` も使え、値を付けられます。`next` と `break` は、単独の文として書きます：`y = x || next` ではなく `<% next if x %>` です。

整数の範囲のループは、数のリストを作りません。範囲が長くてもコストは増えず、`(1..).each` は `break` まで続きます。`map`、`select`、`to_a` はリストを作ります。

### ブロック

ブロックは `{ |x| ... }` か `do |x| ... end` で、1 つのタグに収めても、複数のタグにわたってもかまいません。Ruby の位置パラメーターが使えます：`|a, b = 1, *rest|`、`|(key, value), i|`、`it`、`_1`。`&:name`、`&method(:helper)`、`&block` はブロックを引き渡します。

| 呼び出す相手 | ブロックを取るメソッド |
| --- | --- |
| Array、範囲 | `each` `each_with_index` `each_with_object` `each_slice` `each_cons` `reverse_each` `map`/`collect` `select`/`filter` `reject` `find`/`detect` `any?` `all?` `none?` `count` `sum` `sort_by` `min_by` `max_by` `group_by` `index_by` `to_h` |
| Hash | 同じものを、キーと値のペアに対して。`each_pair` `each_key` `each_value`、`fetch(key) { }` |
| Integer | `times` `upto` `downto` `step` |
| String | `sub` `gsub` |
| ヘルパー | `form_with`、`content_for`、`content_tag`、`tag.div` などと、[自分のヘルパー](#application-helpers) |

- `with_index` は、`each` や `map` などの後に続けます：`<% posts.each.with_index(1) do |post, n| %>`。
- Hash の `select` と `reject` は Hash を返します。`group_by` のキーは、ブロックの値そのものです。Symbol や数値も、そのままキーになります。
- `sum` は数値を足します。String には `join` を使ってください。
- `inject`、`reduce`、`flat_map`、`filter_map`、`partition`、`sort { }` はありません。`each_with_object`、`sum`、`map`、`sort_by` を使うか、ヘルパーで値を計算してください。
- Ruby と同じく、ブロックの中で初めて代入した変数は、ブロックとともに消えます。外側の変数は、ブロックの中でも同じ変数です。

### ラムダ

```erb
<% row = ->(name, value = "-") do %>
  <tr><th><%= name %></th><td><%= value %></td></tr>
<% end %>
<% row.call("Author", @post.author) %>
<% row.("Views") %>
```

`lambda { }`、`proc { }`、`->(x) { }` からは、まわりの変数が見えます。`.call`、`.()`、`[]` で呼び出すか、`&row` として渡します。

### 代入

```erb
<% total = 0 %>
<% @posts.each { |post| total += post.views } %>
<% first, *rest = @posts.to_a %>
<% @title ||= "Posts" %>
<% options[:class] = "wide" %>
```

ローカル変数、インスタンス変数、Array や Hash の要素には、`=` と、`op=` の形のすべてが使えます。`a, (b, *c) = list` はリストを分解します。代入は値にもなります：`<% if (user = @post.author) %>`。

### `rescue`

`<%= @post.author.name rescue "unknown" %>` は、値に関する失敗を捕まえます：`nil` に対するメソッド呼び出し、String と数値の比較、ゼロによる除算、ヘルパーが出したエラーです。

ここに存在しないメソッドや、引数付きで呼んだ存在しないヘルパーは捕まえません（`title.titleise rescue "-"`）。捕まえると、足りない機能や綴りの間違いが、代わりの値の裏に隠れてしまうからです。このときのエラーは `Cybertrain::Template::UnknownCall` です。

## 型ごとのメソッドテーブル

値に対しては、[演算子](#operators)と[ブロック](#blocks)のメソッドのほかに、次のメソッドを呼べます。`nil?`、`present?`、`blank?`、`presence`、`in?(list)` はどの値にもあります。空白だけのテキストは blank で、Unicode の空白も含みます。

| 型 | メソッド | 例 |
| --- | --- | --- |
| `String` | `upcase` `downcase` `capitalize` `strip` `size`/`length` `empty?` `to_s` `to_i` `html_safe` `html_safe?` `include?(s)` `start_with?(s, ...)` `end_with?(s, ...)` `match?(re)` `match(re)` `sub` `gsub` `scan` `split`、`s[0]`、`s[0..3]`、`s[/re/]` | `title.strip.upcase` |
| `SafeString` | `html_safe` `html_safe?` `to_s` と、String のメソッド（その結果はもう安全ではない） | `raw('<b>').size` |
| `Integer` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` | `post.comments.size.zero?` |
| `Float` | `to_s` `to_i` `to_f` `zero?` `positive?` `negative?` `abs` `round` `round(n)` `floor` `ceil` | `price.round(2)` |
| `Time` | `year` `month` `day` `hour` `min` `sec` `strftime(fmt)` `to_s` `to_i` | `post.created_at.strftime('%Y-%m-%d')` |
| `Array` | `size`/`length`/`count` `empty?` `any?` `none?` `first` `first(n)` `last` `last(n)` `take(n)` `drop(n)` `reverse` `include?(x)` `join(sep)` `to_a` `to_h` `tally` `sum` `min` `max` `sort` `uniq` `compact` `flatten` `zip(other)` `to_s`、`a[0]`、`a[1..]`、`a[0, 2]` | `post.comments.any?` |
| `Hash` | `h[key]` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `key?(k)` `size`/`length`/`count` `empty?` `any?` `none?` `keys` `values` `compact` `to_a` `to_s` | `options.fetch(:size, 1)` |
| `Range` | `begin` `end` `first(n)` `last(n)` `include?(x)` `cover?(x)` `step(n)` `to_a` と、Array のメソッド | `(1..5).to_a.join(" ")` |
| `Regexp`、`MatchData` | `match?(s)` `match(s)` `source`。`m[1]` `m[:name]` `captures` `named_captures` `pre_match` `post_match` `to_a` | `title.match(/(\d+)/)` |
| ラムダ、proc | `call(...)` `.(...)` `[...]` | `row.call(1)` |
| `Errors` | `any?` `empty?` `count`/`size` `full_messages` `full_messages_for(a)` `messages` `details` `attribute_names` `key?(a)`/`include?(a)` `added?(a, type)` `of_kind?(a, type)` `objects` `first`、および `errors[:attr]` と[ブロック](#blocks)のメソッド | `post.errors.full_messages.join(', ')` |
| `Error`（`errors` の一つ） | `attribute` `type` `message` `full_message` `options` `details` | `error.full_message` |
| `Params` | `key?(k)`/`has_key?(k)`/`include?(k)` `fetch(k)` `fetch(k, default)` `dig(k, ...)` `empty?`、および `params[key]` | `params[:id]` |
| `Page`（`Relation#page`） | `number` `per` `row_offset` `next?` `prev?` `next_number` `prev_number` | `@page.next?` |
| `Symbol` | `to_s` | `:draft.to_s` |
| `true`、`false` | `to_s` `inspect` `try` | `admin?.to_s` |
| `nil` | `to_s` `to_a` `to_h` `to_i` `to_f` `inspect` と、`nil` を返す `try` | `@posts.to_a.size` |

一覧にないメソッドは `RuntimeError`（`"undefined method 'first' for Time"`）になり、一覧にあるメソッドが取らない引数を渡した場合も同じです。

`<%= %>` で出力すると、Array と Hash は `inspect` と同じ形で、引用符をエスケープして表示されます（`{size: 1, "a" => nil}` のように、Ruby 3.4 の書き方です）。レコードは、Array や Hash の中でも `#<Post id: 7>` と出力され、属性は決して出ません。それ以外のものは `to_s` を出力します。

## テンプレート内のモデル

`Cybertrain::Model` のサブクラス（生成された `Post`、`Note` など）は、素の名前を次の順序で解決します（`Interpreter#model_method`）：

1. 常に使える 7 つの組み込み：`id`、`persisted?`、`new_record?`、`destroyed?`、`marked_for_destruction?`、`to_param`（`id.to_s`）、`errors`（`Errors`。[型ごとのメソッドテーブル](#per-type-method-table)）。
2. `read_attribute(:name)` — 生成されたカラム。
3. `read_association(:name)` — 生成された `has_many`、`has_one`、`belongs_to`。
4. `call_view_method(:name)` — モデルのジェネレーターが `app/models/**/*.rb` で見つけた、手書きの引数なしの `def`（引数を取ることは決してありません）。

```erb
<%= post.title %>            <%# read_attribute %>
<% post.comments.each do |c| %>...<% end %>   <%# read_association %>
<%= post.summary %>          <%# call_view_method %>
<%= post.errors.full_messages.join(", ") %>
```

2 から 4 の 3 つの検索がすべて `nil` を返した場合は、`attribute_or_method?(:name)` が、それがたまたま `nil` を保持している正当な名前なのか（`nil` を返す）、タイプミスなのか（`"undefined method 'bogus' for Post"`）を判断します。

**生成されたモデルはスキーマからこれに答えます。** `spin run gen` はすべてのモデルに `attribute_or_method?` を、そのカラム（名前を変えたカラムは両方の名前）、関連、公開されたビューメソッドに対する `case` として出力します。そのため、生成されたモデルに対する `<%= post.titel %>` は `"posts/show:3: undefined method 'titel' for Post"` になり、`nil` を保持しているカラムは空としてレンダリングされます。*基底の* `Cybertrain::Model#attribute_or_method?`（`model.rb`）は今も `true` を返します：これをオーバーライドしていない手書きの `Cybertrain::Model` サブクラスは、未知の名前を空としてレンダリングします。

保存済みの 2 つのモデルは、モデル名と `id` によって `==` で比較されます（`Model#==`）。保存されていないレコード（id 0）は、自分自身を含め何とも等しくありません。これは普通の `==` 演算子として使えます（`call_method` ではなく、ネイティブの等価性のディスパッチです）。

## ヘルパーとフォームビルダー

レシーバーのない呼び出しはすべて `Helpers#helper_call`（`helpers.rb`）に行きます。これは次の順に試します：以下の組み込み。読み込まれたサブシステムのヘルパー（`turbo_stream_from`、`turbo_stream`、`signed_stream_name`、`stream_source_path` は、パッケージ [cybertrain-hotwire](realtime.md#adding-the-package) の `require "cybertrain/streams"` があるときに存在します）。[コンポーネント](#components)のテンプレートの中なら、そのコンポーネントのビューメソッド（ブロックのない呼び出しのとき）。リクエストの中なら、コントローラーの `helper_method` のメソッド（[コンサーンと `helper_method`](requests.md#concerns-and-helper_method)）。`_path`/`_url` で終わる名前は、生成されたルートヘルパー（`Cybertrain::Views.url_resolver` 経由。アプリがリゾルバーを設定するまでは `"no routes"` を出します）。[アプリケーションのヘルパー](#application-helpers)。どれでもなければ `"undefined helper 'name'"` を出します。

| ヘルパー | シグネチャ | 注記と例 |
| --- | --- | --- |
| `link_to` | `link_to(text, address, **attributes)`, `link_to(address, **attributes) do ... end` | `text` は `SafeString` でなければエスケープされる。ほかのオプションはすべて属性になる（`target:`、`rel:`）。`method:` は `data-method` を書くが、それを読む JavaScript がなければ何も起きない（[リンクとボタン](#links-and-buttons)） |
| `button_to` | `button_to(text, address, method:, params:, form:, form_class:, **attributes)`, `button_to(address, ...) do ... end` | `<form class="button_to">` に入ったボタン 1 つ。ほかのオプションはボタンの属性になる（[リンクとボタン](#links-and-buttons)） |
| `form_with` | `form_with(model:, url:, scope:, method:, **options) do \|f\| ... end` | `model:` が新規 → コレクションのルートと POST、保存済み → メンバーのルートと PATCH。ネストしたルートには `[parent, child]`、namespace のルートには `[:admin, @article]`。`url:`/`method:` はそれらを上書きする。`scope: :q` はフィールドを `q[term]` と名付ける。残りは[フォーム](#forms)にある |
| `select_tag` | `select_tag(name, option_tags = nil, include_blank:, prompt:, multiple:)` | `select_tag "order", options_for_select([["Newest", "new"], ["Oldest", "old"]], "old")` → `<select name="order" id="order">...</select>`。`SafeString` でない `option_tags` はエスケープされる。`multiple: true` で名前は `order[]` になる。ほかのキーワードは属性になる |
| `options_for_select` | `options_for_select(choices, selected = nil)` | 値、`[text, value]` の組、または Hash（`options_for_select("A" => 1)`）の `<option>` の行。`selected` は値かその Array で、String として比べる。グループには `grouped_options_for_select` を使う |
| `options_from_collection_for_select` | `options_from_collection_for_select(records, :id, :name, selected = nil)` | レコードごとに 1 つの `<option>`。値とテキストは `f.collection_select` と同じように読む |
| `t`, `translate` | `t(key, scope:, default:, count:, locale:, name: value)` | リクエストのロケールでの `key` のテキストを、エスケープして返す。`posts/index.html.erb` の `t(".title")` は `posts.index.title` を、パーシャル `posts/_form.html.erb` では `posts.form.title` を読む。`_html` で終わるキーは HTML を出力し、値をエスケープする（[国際化](i18n.md#looking-up-text)）。`scope: "posts"` はキーの前に付く。`default:` はテキスト、Symbol（別のキー）、複数形の Hash、またはそれらのリスト。ブロックを渡すと例外になる |
| `l`, `localize` | `l(time_or_date, format: :short, locale:, zone:)` | ロケールの `time.formats` / `date.formats`、またはロケールの曜日名・月名を使う strftime のパターン（[日付と時刻](i18n.md#dates-and-times)） |
| `label_tag`, `text_field_tag`, `hidden_field_tag`, `submit_tag` | `label_tag(name, text = nil)`, `text_field_tag(name, value = nil)`, `hidden_field_tag(name, value = nil)`, `submit_tag(value = "Save changes")` | モデルなしのフォームのタグ：`label_tag(:term)` → `<label for="term">Term</label>`。`submit_tag` の名前は `commit` で、`data-disable-with` も書く（`data: { disable_with: false }` で省く）。ほかのオプションは属性になる。残りのタグは[フォーム](#forms)に挙げてある |
| `check_box_tag` | `check_box_tag(name, value = "1", checked = false)` | モデルも hidden フィールドもないチェックボックスで、チェックしないと何も送らない：`check_box_tag :remember_me` → `<input type="checkbox" name="remember_me" id="remember_me" value="1">`。ほかのキーワードは属性 |
| `render` | `render "name"` / `render "name", k: v` / `render partial: "name", locals: { k: v }` / `render partial: "comment", collection: @comments` / `render @comments` / `render component: "card", k: v` | [レイアウト、`yield`、`content_for`、パーシャル](#layouts-yield-content_for-partials)、[コレクション](#collections)、[コンポーネント](#components)を参照 |
| `h`、`escape` | `h(text)` | エスケープする。`SafeString` はエスケープされずにそのまま通る |
| `raw` | `raw(text)` | テキストを `SafeString` で包む（エスケープせずに出力される） |
| `pluralize` | `pluralize(count, singular, plural = nil, plural:, locale:)` | `pluralize(1, "comment")` → `"1 comment"`、`pluralize(2, "mouse")` → `"2 mice"`（`Cybertrain::Inflector` による Rails のデフォルトの英語の語形変化。英語のページだけで、ほかのロケールでは語はそのまま。アプリが定義する語形変化はサポートされない）。明示的な 3 つ目の引数が常に優先される |
| `truncate` | `truncate(text, length: 30, omission: "...", separator:, escape: true)` | `truncate("Hello world", length: 8)` → `"Hello..."`。文字数で数える。返すのはエスケープ済みの HTML（`escape: false` ならエスケープしない）。切られたテキストの後にはブロックの出力が続く。バイト数で制限するには、Ruby のコードに `String#truncate_bytes(limit)` がある：切られたテキストの末尾の "…" も含めて最大 `limit` バイトで、文字の途中では切らない（`omission: ""` なら印なし） |
| `sanitize` | `sanitize(html, tags: [...], attributes: [...])` | Rails の許可リスト（`b`、`i`、`a`、`p`、`ul`、`img` …と `href`、`src`、`class`、`title` …）。ほかのタグはテキストを残して外し、`script`、`style`、`iframe` などは中身ごと、コメントも消します。`href`/`src` は、文字参照を解いてから読んで `http`、`https`、`mailto`、`tel`、`ftp` か相対 URL のときだけ残します（`java&#x09;script:` は消えます）。閉じていないタグは閉じます。`attributes:` に `style` があると、Rails が残す CSS を残し、二通りに読める宣言は外します |
| `strip_tags`、`strip_links` | `strip_tags(html)`、`strip_links(html)` | タグを除いたテキスト（`script` と `form` の要素も除く）／`<a>` タグだけを外した HTML |
| `simple_format` | `simple_format(text, attributes = {}, sanitize: true, wrapper_tag: "p")` | `"a\nb\n\nc"` → `<p>a\n<br />b</p>\n\n<p>c</p>`。テキストは先に sanitize される（`sanitize: false` ならそのまま出力する）。属性は外側の要素のもので、2 つのオプションはその後ろに書く：`simple_format(text, {}, wrapper_tag: "div")` |
| `highlight` | `highlight(text, phrases, highlighter: '<mark>\1</mark>')` | タグの外にある各フレーズ（ASCII の大文字小文字は無視）、または Regexp に一致した部分を囲む。テキストは sanitize される。Rails と違い、ブロックを渡すと例外になる |
| `excerpt` | `excerpt(text, phrase, radius: 100, omission: "...", separator: "")` | `excerpt("This is an example", "an", radius: 5)` → `"...s is an exam..."`。フレーズがなければ nil（何も出力しない） |
| `word_wrap` | `word_wrap(text, line_width: 80, break_sequence: "\n")` | 収まる最後の空白で行を折り返します |
| `mail_to`, `phone_to`, `sms_to` | `mail_to(email, name = nil, subject:, cc:, bcc:, body:, reply_to:, **attributes)` | `<a href="mailto:me@x.test?subject=Hi%20there">...</a>` |
| `cycle`、`current_cycle`、`reset_cycle` | `cycle("odd", "even", name: "default")` | 1 回の描画の中で、呼ぶたびに次の値。違う値で呼ぶと最初からやり直します |
| `link_to_if`, `link_to_unless`, `link_to_unless_current` | `link_to_if(condition, name, url, **attributes)` | リンク、または名前だけ（エスケープされる）。ブロックは、リンクの代わりに出すものを書く |
| `form_for`, `form_tag`, `fields_for`, `fields` | `form_for(record, as:, url:, html: {}) do \|f\| ... end`, `form_tag(url, method:) do ... end`, `fields_for(:person, record) do \|f\| ... end` | `form_with` より古い Rails の書き方と、フォームの外でフィールドを `person[...]` と名付けるビルダー（[フォーム](#forms)） |
| `number_with_delimiter` | `number_with_delimiter(n, delimiter: ",", separator: ".", minor_units: 0)` | `1234567` → `"1,234,567"`、 `-1000` → `"-1,000"`、 `1234.5` → `"1,234.5"` |
| `number_with_precision` | `number_with_precision(n, precision: 3, delimiter: "", separator: ".", strip_insignificant_zeros: false, minor_units: 0)` | `111.2345` → `"111.235"`、 `precision: 0` → `"111"` |
| `number_to_human` | `number_to_human(n, precision: 3, units: {}, format:, delimiter:, separator:, minor_units: 0)` | `1234` → `"1.23 Thousand"`, `1234567` → `"1.23 Million"`、 `units: { thousand: "K" }` は単位の名前（`unit`、`thousand` … `quadrillion`）を置き換える |
| `number_to_percentage` | `number_to_percentage(n, precision: 3, format: "%n%", delimiter: "", separator: ".")` | `100` → `"100.000%"` |
| `number_to_currency` | `number_to_currency(n, unit: "$", precision: 2, format: "%u%n", delimiter: ",", separator: ".", minor_units: 0)` | `1234.5` → `"$1,234.50"`、 `1999` に `minor_units: 2` → `"$19.99"`、 負の数は書式の前に `-` を書く |
| `number_to_human_size` | `number_to_human_size(n, precision: 3, delimiter:, separator:)` | `1234` → `"1.21 KB"` (1024 進)、 `1` → `"1 Byte"` |
| `time_ago_in_words` | `time_ago_in_words(time)` | Rails 風の区分で、秒単位の精度はない：`"less than a minute"` … `"about 1 hour"` … `"3 days"` … `"about 1 year"`。ロケールの `datetime.distance_in_words` から（日本語なら `"2分"`） |
| `distance_of_time_in_words` | `distance_of_time_in_words(from, to = 0, include_seconds: false, scope:, locale:)` | 2 つの Time、Date、または秒数の間の同じ区分。順序は問わない：2 時間差 → `"about 2 hours"` |
| `content_for` / `content_for?` | `content_for(:key) do...end`、`content_for(:key, "text")`、`content_for?(:key)` | [レイアウト、`yield`、`content_for`、パーシャル](#layouts-yield-content_for-partials)を参照 |
| `capture`, `concat`, `provide` | `capture do ... end`, `concat(text)`, `provide(:key, "text")` | ブロックが出力したものを値として返す。`<% %>` タグからの出力。1 つのテキストの `content_for` |
| `j`, `escape_javascript`; `u`, `url_encode`; `html_escape` | `j(text)` | JavaScript の文字列用のテキスト、URL 用のテキスト、`h` の長い名前 |
| `request`, `response`, `controller`, `controller_name`, `controller_path`, `action_name` | `request.path`, `request.headers["Accept"]` | このリクエストを読むメソッドの決まった一覧。後の 3 つはテキスト。`session`、`cookies`、`headers` はない：値をテンプレートに渡すか、[`helper_method`](requests.md#concerns-and-helper_method) を書く |
| `csrf_meta_tags` / `csrf_token` | | コントローラーのセッションがなければ空 / なし |
| `csp_meta_tag` / `content_security_policy_nonce` | | `<meta name="csp-nonce" content="...">` / nonce だけ。このリクエストの [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts) の nonce。ポリシーがなければ `""` |
| `javascript_tag` | `javascript_tag(nonce: true) do ... end`, `javascript_tag(js, **attributes)` | 内容を、Rails の CDATA のコメント行に挟んで `<script>` に入れる（エスケープしないので、リクエストのデータは決して入れない）。`nonce: true` でポリシーがあれば nonce を付ける。JSON には `tag.script` を使う |
| `asset_path`, `image_path`, `asset_url`, `path_to_image`, ... | `asset_path("logo.svg")`, `image_url("logo.svg", host:, protocol:)` | `/assets/logo-1a2b3c4d.svg`（[アセット](assets.md#helpers)を参照）。URL や `/` で始まるパスはそのまま返す |
| `stylesheet_link_tag` | `stylesheet_link_tag("application", media:, nonce:, data: {...})` | `<link rel="stylesheet" href="/assets/application-1a2b3c4d.css">`（`.css` がなければ付ける）。ほかのオプションは属性として書く |
| `javascript_include_tag` | `javascript_include_tag("legacy", nonce:, defer: true)` | `<script src="/assets/legacy-1a2b3c4d.js"></script>`（`.js` がなければ付ける）。ほかのオプションは属性として書く |
| `image_tag` | `image_tag(source, alt:, size:, srcset:, **attributes)` | `size: "16x16"`（または `"16"`）なら `<img src="/assets/logo-1a2b3c4d.svg" alt="Logo" width="16" height="16">`。`width:` や `height:` と並べると例外になる。`alt` を勝手に作ることはなく、`alt: ""` は書かれる |
| `video_tag`, `audio_tag`, `picture_tag`, `favicon_link_tag`, `preload_link_tag`, `auto_discovery_link_tag` | `video_tag("intro.mp4", controls: true)` | Rails のタグ。引数も Rails と同じ |
| `javascript_importmap_tags` | `javascript_importmap_tags(entry = "application")` | インポートマップ、プリロードする pin ごとの `modulepreload` のリンク、`import "application"`。ポリシーがあればどれにも nonce を付ける（[アセット](assets.md#the-import-map)）。リクエストが必要 |
| `flash`、`notice`、`alert` | | `Hash` のようなもの：`flash[:notice]`。`notice` と `flash.notice` は同じメッセージ、`alert` と `flash.alert` は `:alert` のメッセージ。`notice` や `alert` という名前のローカル変数や自分のヘルパーがあれば、そちらが優先される |
| `params` | | 現在の `Cybertrain::Params` |
| `request_path` | | 現在のパス。コントローラーがなければ `""` |
| `url_for` | `url_for(target, format:, anchor:, k: v)` | `String` はそのまま、`Model` → メンバーのルート、`[parent, child]` → ネストしたルート、`[:admin, record]` → namespace のルート、`:articles` → その名前のルート、`url_for(action: :index)` → そのアクション（コントローラーを書かなければリクエストのもの）。`host:` を付けると URL 全体になる。ほかのキーワードはパスヘルパーと同じように付く（`url_for("/x", format: :csv)` → `/x.csv`） |
| `current_page?` | `current_page?(path, check_parameters: false, method:)` | この GET か HEAD のリクエストが `path` へのものか（末尾のスラッシュは問わない。`path` にクエリがあればクエリも一致する必要がある）。レコードや Array は `url_for` を通す。ほかのメソッドなら false。リクエストが必要。`method:` でほかのメソッドを尋ねられ（Symbol かリスト）、`path` の代わりに `controller:` と `action:` を渡せる |
| `paginate` | `paginate(page, path, param:)` | `page` は `Cybertrain::Page`（`Relation#page` から）。`<nav class="pager">` をレンダリングし、「Newer」（`rel="prev"`）、`<span class="pager-current">Page N</span>`、「Older」（`rel="next"`）を含める。該当するページがなければリンクは省かれる。各リンクは `path` に、`page` を置き換えた（1 ページ目では取り除いた）現在のリクエストのクエリ文字列を付けたもので、再エンコードされ HTML エスケープされる。独自の `?query` を持つ `path` では代わりにそれを使う。`Page` はテンプレートの中で `number`、`per`、`row_offset`、`next?`、`prev?`、`next_number`、`prev_number` にも応える（`<% if @page.next? %>`）。`Cybertrain::KeysetPage`（`Relation#keyset_page` から）では、最初のページ以外で「First」、次のページがあれば `page` の代わりに `after` を付けた「Older」をレンダリングする。`per`、`next?`、`next_cursor`、`first?` に応える。`param:`（String か Symbol）は `page` や `after` の代わりに使うパラメーター名を指定する。その名前がすでに使われているページや、2 つの一覧を持つページのためのもの（[ページネーション](models.md#pagination)） |
| `*_path` / `*_url` | 例： `post_path(post)`, `posts_path(page: 2, format: :json)` | アプリが生成し、`Cybertrain::Views.url_resolver` 経由で解決される。キーワードはクエリ文字列になり、`format:` は拡張子を、`anchor:` はフラグメントを付ける（[リダイレクトとクエリ文字列](requests.md#redirects-and-query-strings)） |
| `tag` | `tag.div(content, attrs) do ... end` | tag ビルダー：[tag ビルダー](#the-tag-builder)を参照 |
| `content_tag` | `content_tag(name, content = nil, attrs, escape = true)`、または `do` のブロック付き | `content_tag "p", "<i>", class: "n"` → `<p class="n">&lt;i&gt;</p>`。規則は `tag` と同じ |
| `safe_join` | `safe_join(array, sep = "")` | `SafeString` に連結する。どの要素も（中のリストの要素も）区切りも、`SafeString` でなければエスケープされる：`safe_join([tag.b("a"), "<"], " ")` → `<b>a</b> &lt;` |
| `class_names`, `token_list` | `class_names(*values)` | Rails の `class_names`/`token_list`：String と Symbol の単語、Array（入れ子も）の単語、値が真である Hash の各キーの単語を、それぞれ 1 回ずつ。キーワード引数はもう 1 つの Hash になります：`class_names("btn", active: @on, big: false)` → `"btn active"` |
| `dom_id` | `dom_id(record, prefix = "")`（Rails と同じく接頭辞は位置引数） | `"article_12"`、保存されていないレコードなら `"new_article"`、`dom_id(@article, "edit")` → `"edit_article_12"`（Ruby では `Cybertrain::Html.dom_id`） |
| `dom_class`, `dom_target` | `dom_class(record, prefix = nil)`, `dom_target(record, :comments)` | `"article"`、接頭辞を付けると `"edit_article"`。後者は `dom_id` とテキストを一つの id にする：`"article_12_comments"` |
| `field_id`, `field_name` | `field_id(:post, :title, :hint, index:, namespace:)`, `field_name(:post, :tags, multiple: true, index:)` | フォームの外で書く、フォームのフィールドの `id` と `name`：`"post_title_hint"`、`"post[tags][]"` |
| `to_sentence` | `to_sentence(list, words_connector:, two_words_connector:, last_word_connector:, locale:)` | ロケールの言葉でつないだ `"a, b, and c"`。各項目はエスケープされる。`list.to_sentence` は同じものをテキストとして返す |
| `escape_once` | `escape_once(text)` | テキストにあるエンティティを残す `h`：`"1 < 2 &amp; 3"` → `1 &lt; 2 &amp; 3` |
| `turbo_stream_from` | `turbo_stream_from(*stream, streams: [], ws: false, **attributes)` | 引数が合わせて名付けるストリームにページを購読させる `<turbo-stream-source>` を 1 つ（String、Symbol、レコード。`turbo_stream_from @article, :comments` は `"articles:12:comments"`）。`streams:` は代わりにストリームのリストを受け取ります。`ws: true` は `ws://`/`wss://` の URL を返し、リクエストが必要です。ほかのオプションは属性になります。[リアルタイム](realtime.md#turbo-streams)を参照 |
| `signed_stream_name` | `signed_stream_name(*stream, streams: [])` | 署名付きトークンだけ。手書きの JavaScript 用 |
| `stream_source_path` | `stream_source_path(*stream, streams: [], mode: "json")` | トークンと `mode=json`（または `"raw"`）付きのストリームのエンドポイントのパス |
| `turbo_frame_tag` | `turbo_frame_tag(*ids, src:, **attributes) do ... end` | `<turbo-frame id="article_3" src="...">...</turbo-frame>`。レコードはその `dom_id` になり、後ろにプレフィックスを付けると `edit_article_3` になる（`turbo_frame_tag @article, "edit"`）。複数の名前は `_` でつながる。id がない場合と `id:` は例外になる |
| `turbo_stream` | `turbo_stream.replace(target, content, partial:, locals:, method:)`, `.update(target, html:)`, `.append(target) do ... end`, `.prepend`, `.before`, `.after`, `.remove(target)`, `.replace_all(selector, ...)` (`_all`), `.refresh` | `*.turbo_stream.erb` のテンプレート用の `<turbo-stream action="...">` 要素 1 つ。ターゲットは DOM の id、レコード、`[record, :prefix]` のいずれかで、`_all` 付きの形では CSS セレクター。2 番目の引数、ブロック、`partial:`（`locals:` か `collection:` 付き）、`template:`、`html:` のうち多くても 1 つ |
| `turbo_stream_action_tag` | `turbo_stream_action_tag(action, target:, targets:, template:, **attributes)` | 任意のアクションの要素。独自のアクション用 |
| `turbo_refreshes_with` | `turbo_refreshes_with(method: :morph, scroll: :preserve)` | Turbo がページをリフレッシュする方法。レイアウトの `<head>` に入ります（`content_for :head`） |
| `turbo_exempts_page_from_cache`, `turbo_exempts_page_from_preview`, `turbo_page_requires_reload` | `turbo_exempts_page_from_cache` | Turbo によるページのキャッシュ、プレビュー、再読み込みの扱い。レイアウトの `<head>` に入ります |
| `cache` | `cache key, expires_in:, skip_digest: do ... end`。`cache_if cond, key do`、`cache_unless cond, key do` | ブロックの HTML。`views/<テンプレート>:<ダイジェスト>/<キー>` に保存し、キーが変わらない間はキャッシュから返す（[フラグメントキャッシュ](background-and-operations.md#fragment-caching)） |
| `time_tag` | `time_tag(time, text = nil, format:, zone:, **attributes)`、またはブロック付き | `<time datetime="2026-11-10T12:00:00Z">November 10, 2026 12:00</time>`。Date なら `2026-11-10`。`format:` がなければテキストはロケールの `:long` の書式。`format:` は書式名（`:short`、`:long`、そのほか辞書にあるもの。リクエストのロケールで `l` が整形する）か、strftime の String（英語の曜日名と月名。知らない指示子は例外になり、strftime が別の意味に読む幅やフラグも同じ：`%6L` は `%6N` を使う。`:` は `%:z` の中だけ。`%F %T %D %R %r %c %x %X %v` にはパディングのフラグを付けられない。数値の幅はパディングを置き換え、`%5e` は `"    5"` になる） |

ヘルパーのテキスト引数はすべて 1 つの規則に従います：`SafeString` はエスケープされずにそのまま通り、それ以外はエスケープされます — `link_to raw('<b>raw</b>'), post` は太字のタグを文字どおりに出力しますが、`link_to post.title, post` はエスケープします。

六つの数値ヘルパーは `Cybertrain::NumberHelper` のもので、Ruby のコードからは同じキーワードのモジュール関数として呼べます（`Cybertrain::NumberHelper.number_to_currency(price, unit: "€")`）。Integer、Float、数値の String（decimal のカラムは Float です）を受け取り、10 進のテキストの桁で四捨五入するので、どちらのランタイムでも結果は同じです。それ以外の値は `ArgumentError`（`"number_with_delimiter: \"abc\" is not a number"`）になり、0 から 100 の範囲外の精度も同じです。テンプレートでは `nil` は `""` になります（null を許す decimal のカラムは Rails と同じく空で表示されます）。Ruby から呼んだ `Cybertrain::NumberHelper` は、`nil` に対して今も `ArgumentError`（`"number_with_delimiter: nil is not a number"`）を発生させます。テンプレートでは既定値がリクエストのロケール（辞書の `number.*`。日本語の `number_to_currency(1234)` は `"1,234円"`）から来て、渡したキーワードが優先されます。Ruby からでは上に示した英語の既定値です。そのうち `number_with_delimiter`、`number_with_precision`、`number_to_human`、`number_to_currency` の四つは、セントなどを数えた数値のために `minor_units: n` も受け取ります：小数点を桁の上で左へ `n` 桁動かすので、どんな大きさの Integer も正確に表示されます。ほかには何も変えません：`precision:` は自分の既定値のままなので、通貨に小数のないロケール（ja）でドルを表示するには `precision: 2` も必要です。

### リンクとボタン

- ヘルパーは Rails 8.1 の引数を受け取り、Rails と同じ HTML を書きます。Rails が属性として書くオプションは、ここでも属性です。`truncate` のように属性を書かないヘルパーの知らないオプションは、その名前を示す `ArgumentError` になります。
- **名前。** リンクと `button_to` の `data_confirm: "Sure?"` は `data-confirm="Sure?"` になります。ほかの名前は Rails と同じく下線のままです：`data_turbo_frame:` ではなく `data: { turbo_frame: "f" }` と書いてください。
- **メソッド付きのリンク。** `link_to "Delete", @post, data: { turbo_method: :delete }` は Turbo の書き方、`method: :delete` は rails-ujs の書き方です。その JavaScript がなければどちらもただの GET のリンクなので、`button_to` を勧めます。
- **`button_to`** は、保存済みのレコードなら、`method:` を指定しない限り PATCH を送ります。`params:` は hidden フィールドになり、`form:` はフォームの属性、`form_class:` はそのクラスです。
- **アドレス。** 保存していないレコードはそのコレクション（`/posts`）に、`nil` はページ自身のアクションにつながります。
- **リクエストが指定できるもの。** `method`、`remote`、`params`、`form`、`authenticity_token` は Symbol で書かなければなりません：テキストのキー `"method"` を持つ `**hash` はエラーです。
- **アセット。** `stylesheet_link_tag` の `:app` と `:all`、`integrity: true`、`preload_links_header: true`、`%d` を含む `host:` は例外になります：スタイルシートを 1 つずつ書き、ハッシュ値そのものと、1 つのホストを書いてください。`Link` ヘッダーは送られません。
- **ないもの。** `json_escape`、`cdata_section`、`number_to_phone`、数値ヘルパーのオプション `significant:`、`locale:`、`negative_format:`、そしてテンプレートの中の `render` の `template:` と `variants:`。

### フォーム

```erb
<%= form_with model: @post, class: "wide" do |f| %>
  <%= f.label :title %>
  <%= f.text_field :title, autofocus: true %>
  <%= f.submit %>
<% end %>
```

- `form_with`、`form_for`、`form_tag` は Rails のオプションを受け取ります。`html:`、`namespace:`、`index:`、`format:`、`authenticity_token:` もその中にあります。それ以外はフォームの属性になります。ブロックがなければ開始タグを書きます。ただし `form_for` にはブロックが必要です。
- `model:` も `url:` もない `form_with` は、今いるページに POST します。
- ファイルフィールドがあれば、フォームはひとりでに `multipart/form-data` になります。`multipart: true` が要るのは、HTML で書いた `<input type="file">` のときだけです。
- 名前だけでレコードのないフォーム（`scope: :post`、`form_for :post`、`fields_for :post`）は、`@post` があればその値を表示します。
- ビルダーを使わないタグも Rails のものです：`text_area_tag`、`radio_button_tag`、`file_field_tag`、`button_tag`、`field_set_tag`、`image_submit_tag`、`email_field_tag` とほかの `*_field_tag`、`grouped_options_for_select`、`option_groups_from_collection_for_select`。`time_zone_options_for_select` と `weekday_options_for_select` はありません。

CSRF トークンは、GET でない各フォームの hidden フィールドです：

- 別のサイトへのフォームには付きません（Rails は送ります）。別のサイトとは、アプリケーションのサブドメインも含む別のホストと、ブラウザーがそう読むかもしれないアドレスです。自分で渡したトークン `authenticity_token: "text"` は、いつも書かれます。
- `form_for ..., remote: true` はトークンを残します。Rails は省きます。
- フォームの中のボタンの `formaction:` は、Rails と同じく、フォームのトークンを取り除きません。そのアドレスを決してリクエストから取らないでください。

例外になるもの（メッセージが書くべきものを示します）：`form_with` の `model: nil`、`builder:`、`action:`、`as:`、`remote:` と、`form_for` の `scope:`、`model:`、`local:`、それに `html:` に書くべき `class:` と `id:`。

### tag ビルダー

`tag` はビルダー（`Cybertrain::Html::TagBuilder`）に評価されます。それに対して呼んだメソッドはどれも要素で、`Cybertrain::Html.tag` がレンダリングします（Ruby からも呼べます：`Html.tag("a", { href: "/x" }, "Go")`）：

```erb
<%= tag.div(class: "card") do %>
  <%= tag.h2 @article.title, id: dom_id(@article) %>
<% end %>
<%= tag.input type: "text", name: "q", disabled: true %>   <%# <input type="text" name="q" disabled="disabled"> %>
<%= tag.path d: "M0 0 L10 10" %>                         <%# <path d="M0 0 L10 10" /> %>
<%= tag.my_widget data: { turbo_frame: "f" } %>          <%# <my-widget data-turbo-frame="f"></my-widget> %>
```

- `<%= tag %>` だけでは何も出力しません。
- 要素名は、メソッド名の `_` を `-` にしたものです。ほかの文字を含む名前は `content_tag` に渡します：大文字、`:`、`_`、`.` が使え（`content_tag "foreignObject"`）、それ以外の文字はエラーです（`"invalid element name 'a b'"`）。
- 内容は 1 つの位置引数（`SafeString` でなければエスケープされるので、`tag.script("alert(1)")` はテキストをエスケープして出力します）か、ブロックの**出力**（`do ... end`、または値がエスケープされて出力される `{ expr }`）で、ブロックが優先されます。どちらもなければ、`tag.div` は `<div></div>` です。
- 空要素（`area base br col embed hr img input link meta source track wbr`）は閉じタグなしでレンダリングされます。それに内容やブロックを与えるとエラーです（`"br is a void element"`）。
- 属性はキーワード引数で、Rails と同じように書かれます。`nil` は属性を省き、HTML の真偽値の属性（`disabled`、`hidden`）では `false` も省きます。`title: false` は `title="false"` です。指定した真偽値の属性は `disabled="disabled"` になります。
- Array は空白でつなぎ、`class:` は `class_names` と同じものを受け取ります（`class: ["btn", { active: @on }]`）。`data:` と `aria:` の Hash は、下線をダッシュにして `data-key="v"` / `aria-key="v"` になります。
- `data:` の中では、String、Symbol、数値はそのまま、それ以外は JSON で書かれます：`data: { ids: [1, 2] }` は `data-ids="[1,2]"` です。
- 値はどれも一度だけエスケープされます：`SafeString` はエンティティを保ち、その `"` は `&quot;` になります。`tag.x` の `escape: false` は何もエスケープしません。`content_tag` では Rails と同じくこれは属性で、4 番目の引数がその働きをします。
- Rails が何かを書くところで例外になるものが 2 つあります：これら以外の属性に渡した Hash（`"attribute 'style' cannot be a Hash"`）と、属性がとり得ない名前（`"invalid attribute name 'data-a b'"`）です。`"@click"` は使えます。

### FormBuilder（`form_with ... do |f|` の `f`）

どのメソッドも `SafeString` を返します。一覧にないメソッドは `RuntimeError`（`"undefined method 'color_wheel' for FormBuilder"`）です。

| メソッド | レンダリング結果 |
| --- | --- |
| `f.label :title` / `f.label :title, "Text"` | `<label for="post_title">Title</label>` — デフォルトのテキストは属性を人間向けにしたもの（`published_at` → 「Published at」、`author_id` → 「Author」）。明示的なテキストは `SafeString` でなければエスケープされる。ブロックは内容を書き、デフォルトのテキスト `label.translation` を受け取る |
| `f.text_field :title` ( `email_field`, `password_field`, `number_field`, `date_field`, `datetime_field`, `datetime_local_field`, `month_field`, `week_field`, `phone_field`, `time_field`, `range_field`, `color_field`, `search_field`, `telephone_field`, `url_field`, `hidden_field`) | `<input type="..." name="post[title]" id="post_title" value="...">`。`password_field` は決して `value=` を出力しない。`telephone_field` は `type="tel"`。Time はブラウザーが読む形で書く（`2026-11-10`、`2026-11-10T12:00:00`、`12:00:00.000`） |
| `f.select :status, ["draft", "published"]` ( `include_blank:`, `prompt:`, `selected:`, `disabled:`, `multiple:`) | 選択肢ごとに `<option>` を持つ `<select name="post[status]" id="post_status">` で、現在の値が選ばれる。選択肢は値、`[text, value]` の組、`<optgroup>` 用の Hash か `[label, [choices]]` のグループ。`multiple: true` で名前は `post[status][]` になり、先に空の hidden の input を書く。属性は、オプションの後ろの Hash（`f.select :status, list, { prompt: "-" }, { class: "wide" }`）か、オプションと並べて書く。ブロックは `<option>` を自分で書く |
| `f.collection_select :author_id, @authors, :id, :name` | レコードごとに 1 つの `<option>` を持つ `<select>`。値とテキストは二つのメソッドから読む。`f.grouped_collection_select :city_id, @countries, :cities, :name, :id, :name` はレコードごとに `<optgroup>` を書く |
| `f.fields_for :address, record do \|af\| ... end` | 同じフォームで、フィールド名が `post[address][street]` / `id="post_address_street"` になり `record` を読む（省くと値なし）ビルダー。モデルが[ネストした属性](associations.md#nested-attributes)を受け付ける関連では、フィールド名が `post[comments_attributes][0][body]` になり、ブロックはレコードごとに繰り返され、保存済みのレコードには隠し `id` フィールドが付きます。`f.fields :address, model: record` は `form_with` のキーワードを使う短い書き方 |
| `f.collection_check_boxes :tag_ids, @tags, :id, :name` / `f.collection_radio_buttons :author_id, @authors, :id, :name` | 空の隠しフィールド（`include_hidden: false` で省略）、次にレコードごとの `<input type="checkbox" name="post[tag_ids][]">`（または `radio`、`name="post[author_id]"`）と `<label>`。チェックされるのは `checked:`（値 1 つか Array）または属性の値。ブロックは各項目（`box.check_box`、`box.label`、`box.text`、`box.value`、`box.object`）を受け取って書く |
| `f.date_select :published_on`（`datetime_select`、`time_select` も） | `post[published_on(1i)]`（年）、`(2i)`（月。`use_month_numbers: true` でなければ英語の月名）、`(3i)`（日）、時刻には `(4i)`（時）と `(5i)`（分）の select。`start_year:`、`end_year:`（既定は値の前後 5 年）、`include_blank:`、`discard_day:`、`minute_step:`。`time_select` は日付を隠しフィールドに持ちます。`params.permit(:published_on)`（と `expect`）が各部分を `"2026-03-07"` や `"2026-03-07 09:30:00"` に組み立てます（日付の部分が空なら nil）。Rails ではモデルが代入するときに行います |
| `f.radio_button :status, "draft"` | `<input type="radio" name="post[status]" id="post_status_draft" value="draft">`。値が一致すればチェックされる（`checked:` が優先） |
| `f.file_field :cover`（`accept: "image/*"`、`required: true` も） | `<input type="file" name="post[cover]" id="post_cover">` — `value=` は決して付かず、属性はカラムでなくてもよい。フォームはひとりでに multipart になる。`multiple: true` で名前は `post[cover][]` になり、`multiple="multiple"` が付き、先に空の hidden の input を書く（`include_hidden: false` で省く）。`attachables` で読む（[添付ファイル](attachments.md#attached-files)）。`direct_upload: true` は Rails の `data-direct-upload-url` を付ける |
| `f.text_area :body`, `f.textarea :body, size: "40x5"` | `<textarea name="post[body]" id="post_body">\n...</textarea>`（Rails と同じく先頭に `\n` — ブラウザーは最初の改行を食べる） |
| `f.check_box :published`, `f.checkbox`, `f.check_box :role, {}, "admin", "member"` | hidden の `value="0"` の input の後に本物のチェックボックスが続くので、チェックしていないボックスも `"0"` を送信する。`include_hidden: false` なら hidden の input を書かない。最後の 2 つの引数は、チェックしたときとしていないときに送る値 |
| `f.submit` / `f.submit "Text"` | デフォルトのテキストは（`persisted?` によって）`"Create Post"`/`"Update Post"`、名前だけのフォームなら `"Save Post"`、それ以外は `"Save changes"`。`data-disable-with` が付き、`data: { disable_with: false }` で省ける |
| `f.button` / `f.button "Text", class: "x"` / `f.button do ... end` | `f.submit` と同じテキストの `<button type="submit">`。`f.button :draft, value: "1"` は `post[draft]` を送る |
| `f.object`, `f.object_name`, `f.id`, `f.index`, `f.field_id(:title, :hint)`, `f.field_name(:title)` | フォームのレコード、名前、`id`、インデックスと、フィールドが持つ `id`（`post_title_hint`）と `name`（`post[title]`） |

モデルがある場合、フィールドの値はモデルのその名前のカラム、なければそのビューメソッド（`app/models/<model>.rb` の引数なしの public メソッド。Rails の `public_send` が見つけるもの）です。フィールドの名前は `post[title]`/`id="post_title"` になります（スコープは `Inflector.underscore(model.model_name)`）。`form_with(..., scope: :q)` なら代わりに `q[title]`/`id="q_title"` です。モデルもスコープもない `form_with(url: ...)` では、どちらにも素の属性名が使われます。属性の値と選択肢のテキストは、どれも一度だけエスケープされます（`SafeString` はそのまま。ただし属性の中では、Rails と同じく `"` が `&quot;` になり、引用符を閉じられません）。

ほかのキーワードはフィールドの属性になり、[tag ビルダー](#the-tag-builder)と同じように書かれます。属性だけの Hash にまとめても構いません。`id:`、`name:`、`value:` とラベルの `for:` は、フォームが決めるものを置き換えます。

その属性にエラーがあるとき、ラベルとフィールドはそれぞれ `<div class="field_with_errors">` に入ります。hidden フィールドとボタンは入りません。`<div>` は改行されるので、ラベルとフィールドを横に並べるにはスタイルが必要です：`.field_with_errors { display: contents; }`。

Rails と違う点：

- フィールドの `object:`、`skip_default_ids:`、`allow_method_names_outside_object:` は例外になります。日付の select の `year_format:` などと、`search_field` の `autosave: true` も同じです。
- `f.weekday_select` と `f.time_zone_select` はありません。
- `f.select` のキーワードのうち、オプションでないものは属性になります。Rails は捨てます。
- `form_with` や `form_for` の知らないオプションはフォームの属性になります。Rails は捨てます。`modle:` のようにオプションの名前とほとんど同じものは、`cybertrain check` が警告します。
- `multiple:` の select の hidden の input は、エラーの `<div>` の外に置かれます。
- 名前のないフォームの中の入れ子のビルダーは、フィールドを `tags[name]` と名付けます。Rails は `[tags][name]` と書きます。

## アプリケーションのヘルパー

`app/helpers/` の下のモジュールは、Rails と同じくヘルパーモジュールです：その公開メソッドはどれも、レシーバーなしでどのテンプレートからでも呼べます。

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

- **生成されるディスパッチ。** テンプレートは `send` できないので、`spin run gen` が `app/helpers/**/*.rb` をテキストとして読み（[ジェネレーターが読むもの](how-it-works.md#what-the-generator-reads)）、`gen/helpers.rb` を書きます：すべてのモジュール（とルートヘルパー）を include する `ApplicationHelpers` クラスと、ヘルパー名の `case` です。ヘルパーを追加したりシグネチャを変えたりすると、次のビルドがそれを生成し直します（開発サーバーは両方を行います）。`cybertrain generate helper prices` は空の `PricesHelper` とテストを書きます。
- **何がヘルパーか。** `module` の公開インスタンスメソッドです（`def self.x`、セッター、`private` や `protected` の後のものは含みません）。ファイルは問いません。テンプレートは値を位置かキーワードで渡すので、パラメーターにはすべて名前があります：`*rest`、`**opts`、`...` は生成時のエラーで、省略可能なパラメーターの後の必須パラメーターも同様です。省略可能なパラメーターは 3 つまでです（生成される `case` には与えられた組み合わせごとに 1 つの分岐があるので、省略したキーワードにはメソッド自身のデフォルトが使われます）。呼び方の誤りはレンダリング時の `ArgumentError` です：`"wrong number of arguments for 'price' (given 0, expected 1)"`、`"unknown keyword 'cur' for 'price' (known: unit, precision)"`。
- **予約された名前。** ヘルパーには、フレームワークのヘルパーの名前（`link_to`、`render`、`tag`、`dom_id`、`params`、`content` など）、`Cybertrain::Template::Helpers` のメソッドの名前（公開・非公開を問いません：`include` がフレームワークにとってもそれを置き換えてしまいます）、`yield`、`_path` / `_url` で終わる名前（それにはルートヘルパーが応答します）は付けられません。2 つのモジュールに同じ名前があるのもエラーです。`spin run gen` はファイル、行、理由を示して止まります。
- **値。** 引数はテンプレートの値（String、Integer、Float、`nil`、レコード、Array、Hash）として届きます。計算の前に `Cybertrain::Cast`（`Cast.str`、`Cast.int`、`Cast.float`）で絞り込んでください。ヘルパーが返したものは、ほかの値と同じように出力されます：`String` はエスケープされ、`SafeString` はされないので、HTML は `Cybertrain::Html.tag(name, attrs, content)`、`Html.safe_join`、`Html.class_names`、`Html.dom_id`、`Html.escape`、`Cybertrain::SafeString.of`、あるいはリンクヘルパーの Ruby の形 `link_to_path(text, path, attrs)` と `button_to_path(text, path, attrs)`（`method:` は `attrs` の中）で組み立てます。
- **ブロック。** `&block` パラメーターを持つヘルパーは `do ... end` のブロックを取ります。`yield`（引数なし）は、ブロックが出力したものを `SafeString` として返します。

## コンポーネント

コンポーネントは、キーワード引数を取るクラスと、その隣のテンプレートです。[ViewComponent](https://viewcomponent.org) と同じ形です：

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

- テンプレートからは、コンポーネントのインスタンス変数（`@title`）が見え、パラメーターのない公開メソッドと `attr_reader` は名前で（`value_text`。`title` と書くには `attr_reader :title` が必要です）、パラメーターのある公開メソッドはヘルパーと同じく引数を確かめる呼び出し（`label_for(user, tone: "warm")`）で使えます。`content` は、`do` のブロックが出力したものです（ブロックがなければ `""`）。レイアウトなしでレンダリングされ、パーシャルやほかのコンポーネントをレンダリングでき、パーシャルと同じく `max_render_depth` に数えられます。コンポーネントがレンダリングしたパーシャルからは、コンポーネントのインスタンス変数は見えますが、メソッドは見えません。`ApplicationComponent` のような親クラスのものは、メソッドも `attr_reader` もインスタンス変数も見えません。フレームワークのヘルパーの名前が優先されるので、`spin run gen` は、ヘルパーと同じ名前（`tag` など）の公開メソッドや `attr_reader` を拒否します。別の名前にするか、`@tag` を読んでください。コンポーネントのテンプレート内でディレクトリのないパーシャル名（`render "chip"`）は `app/components/` の下（`app/components/_chip.html.erb`）から探され、ディレクトリ付きの名前（`render "shared/note"`）は通常どおり `app/views/` の下から探されます。
- コンポーネントは、パーシャルがパスで指定されるのと同じく、`_component` を除いたスネークケースの名前で指定します：`CardComponent` なら `"card"`、`Admin::UserRowComponent`（`app/components/admin/user_row_component.rb`）なら `"admin/user_row"` です。テンプレートは定数を名指しできません。
- `spin run gen` は、ヘルパーと同じく字句的な走査から `gen/components.rb` を書きます：クラスの行、`@x =` の代入、公開の `def` とそのパラメーター（ヘルパーと同じく読みます。ブロック、`*rest`、`...` を取るものは拒否します）、`initialize` のキーワードです。`initialize` はキーワードだけを取り（省略可能なものは 3 つまで）、テンプレートがなければなりません。キーワードの不足や未知のキーワードはレンダリング時の `ArgumentError` です。未知のコンポーネントは `Cybertrain::Component::Unknown` です：`` "no component 'crad' (app/components/crad_component.rb, then `spin run gen`)" ``。`content` は予約されています：その名前の `initialize` のキーワードや `@content` インスタンス変数はブロックの出力で上書きされてしまうので、`spin run gen` はファイルと行を示して拒否します。`app/views/components/` はほかと同じビューのディレクトリのままです（`ComponentsController` のもの）。予約されているのは、コンポーネントのテンプレートが置かれる名前の `app/views/__components/` だけです。
- `cybertrain generate component card title value:integer` は、クラス、そのテンプレート、そして `render_inline` でそれをレンダリングし `assert_select` で確かめるテストを書きます（[ストリームとコンポーネントのテスト](testing.md#testing-streams-and-components)）。

### リクエストの外でのレンダリング

ブロードキャスト、ジョブ、メールの本文は、リクエストなしでレンダリングします：

```ruby
html = Cybertrain::Views.render_partial("articles/article", article: article)   # app/views/articles/_article.html.erb
card = Cybertrain::Views.render_component(CardComponent.new(title: "Visitors", value: 12))
```

どちらも、アプリケーションのヘルパーを使って HTML を String で返します。パスヘルパーは動き（`article_path(article)`）、`*_url` ヘルパーは `Cybertrain.url_root`（`config/app.rb` で設定しなければ `http://localhost:3000`）で始まり、strict locals は検査され、フォーム（`form_with`、`button_to`）は認証トークンなしでレンダリングされます（Turbo のページは `csrf_meta_tags` のトークンを送信します）。リクエストを必要とするヘルパーは `Cybertrain::Views::OutsideRequest`（`"csrf_token needs a request"`）を出します：`csrf_token`、`csrf_meta_tags`、`params`、`flash`、`request_path`、`request`、`response`、`controller`、`controller_name`、`controller_path`、`action_name`、`current_page?`、`content_security_policy_nonce`（そのため `csp_meta_tag` と、`nonce: true` を渡したタグヘルパーも）、`javascript_importmap_tags`、`turbo_stream_from ... ws: true` です。`paginate` のリンクは、パス自身のクエリ文字列だけを持ちます。（単体テストで作るような素の `Cybertrain::Template::Helpers.new(nil)` は、それらに例外を出さずに応えます：空の値で応えますが、`javascript_importmap_tags` はそれでもタグを出力します。`turbo_stream_from ... ws: true` は、そこでも `OutsideRequest` を出します。）

## レイアウト、`yield`、`content_for`、パーシャル

まずページが、次にそれを囲むレイアウトがレンダリングされます：

```erb
<title><%= yield :title %></title>
<%= yield %>
```

`yield` はページを出力し、`yield :key` は `content_for :key` が集めたものを出力します。なければ空のテキストです。レイアウトからは、インスタンス変数（ページが代入したものも含みます）と、コントローラーの `render locals:` のローカル変数が見えますが、ページが代入したローカル変数は見えません：`@heading` か `content_for` で渡してください。ページは本文のどこででも `content_for` でスロットを埋めます（`yield` との前後関係は問題になりません — ページはレイアウトより前に完全にレンダリングされます）：

```erb
<% content_for :title do %>Post: <%= @post.title %><% end %>
<% content_for :title, " (draft)" %>   <%# appends: calls accumulate, they don't replace %>
```

### コントローラーごとのレイアウト

アクションは、コントローラー、その親、include したコンサーンが別のものを選ばない限り、`app/views/layouts/application.html.erb`（あれば）の中でレンダリングされます：

```ruby
class AdminController < ApplicationController
  layout :choose_layout                 # メソッド：名前、なしなら false、親のものなら nil

  private

  def choose_layout
    return "print" if action_name == "receipt"   # app/views/layouts/print.html.erb

    request.header("Turbo-Frame").to_s.empty? ? nil : "frame"
  end
end
```

`layout "admin"` だけなら、すべてのアクションに一つのレイアウトを指定します。`spin run gen` は `layout` の行（引用符付きの名前、`false`、メソッドの Symbol、ラムダ、`nil` のどれかに、`only:` / `except:`）を読み、コントローラーの `controller_layout(action)` を書きます。Rails と同じく、**効くのは最後の行だけです**。その `only:` や `except:` から外れたアクションには親のレイアウトを使い、`layout nil` も同じです。コンサーンの行はその `include` の位置で数えます。`render layout: "x"` はその呼び出しだけ `layouts/x` を使い、`render layout: false` はレイアウトなしです。先頭の `layouts/` は受け付けます（`layout "layouts/x"` は `layouts/x` です）。存在しないレイアウトを指す `layout` の行や `render layout:` は `Cybertrain::MissingTemplate`（`"missing layout layouts/x for AdminController"`。`Cybertrain::Template::MissingTemplate` とは別のクラスです）を発生させます。省略できるのは既定の `application` レイアウトだけです（そのときアクションはレイアウトなしで描画されます）。レイアウトの中にレンダリングされるのは html だけで、ほかのフォーマットのテンプレートはレイアウトなしです。定数、`if:`、クラスメソッドの中の `layout` の行は gen が拒否します。

### パーシャルと `render`

```erb
<%= render "form", post: @post %>
<%= render partial: "form", locals: { post: @post } %>
<%= render "comments/comment", comment: c %>
```

- `/` を含まない素の名前は、**現在のテンプレート自身のディレクトリ**で解決されます（レンダリングの仕組みが設定する環境のキー `__template_dir` によって）：`posts/show` からの `render "form"` は `posts/_form.html.erb` を探します。`/` を含む名前は明示的なパスで、最後のセグメントにだけ `_` の接頭辞が付きます（`"comments/comment"` → `comments/_comment.html.erb`）。
- ローカル変数は Hash でも渡せます：`render "form", options` か `render "form", **options`。
- `render partial:` は Rails のオプションを受け取ります：`locals:`、`object:` と `as:`（1 つの値を、パーシャルの名前か別の名前で渡す）、`collection:`、`spacer_template:`、`layout:`（外側のパーシャル）、`formats:`、`cached:`。ほかのものは `variants:` と `handlers:` も含めて例外になります：`render partial: "row", post: @post` は、`post` を `locals:` に入れるよう伝えます。
- ブロックを付けると、パーシャルはレイアウトになります：その `yield` がブロックを出力し、値を渡すこともできます。

```erb app/views/posts/_table.html.erb
<table><% posts.each do |post| %><tr><%= yield post %></tr><% end %></table>
```

```erb app/views/posts/index.html.erb
<%= render "table", posts: @posts do |post| %><td><%= post.title %></td><% end %>
<%= render layout: "box", locals: { title: "Posts" } do %><p><%= @posts.size %></p><% end %>
```

`partial:` やコレクションにブロックを付けるとエラーです。ブロックから `break` で抜けるのもエラーです。

### パーシャルから見えるもの

- 見えるのは、インスタンス変数、`params`、`flash` と、渡されたローカル変数です。呼び出し元のローカル変数は見えません：`post: post` と渡してください。
- 呼び出し元に返るのは、代入したインスタンス変数と `content_for` です。パーシャル自身のローカル変数は、そこで終わります。[コンポーネント](#components)が返すのは HTML だけです。

### コレクション

```erb
<%= render partial: "comment", collection: @comments, as: :comment, spacer_template: "divider" %>
<%= render @comments %>      <%# each record's comments/_comment.html.erb %>
<%= render @comment %>       <%# one record, no counter %>
<%= render component: "comment", collection: @comments %>
```

- `collection:` は Array か、読み込まれるリレーション の要素ごとにパーシャルを 1 回レンダリングします。要素は `as:` が指すローカル変数（既定はパーシャル自身の名前）になり、`<as>_counter` が 0 から数え、`locals:` はそれぞれに渡され、要素の間には `spacer_template:`（パーシャル）が入ります。空のコレクションは何も出力せず `nil` を返すので、`<%= render(@posts) || "None yet" %>` は代わりのテキストを出力します。strict locals のパーシャルがカウンターを受け取るのは、それを宣言したときだけで、同じ名前のローカル変数より要素が優先されます。
- カウンターと並んで `<as>_iteration` があり、`index`、`size`、`first?`、`last?` を持ちます。これも、strict locals のパーシャルでは宣言したときだけ渡されます。`layout:` は各要素をパーシャルで囲みます。
- `cached: true` は、要素ごとの HTML をキャッシュに残します（[フラグメントキャッシュ](background-and-operations.md#fragment-caching)）。
- `render @comments` は、各レコードのパーシャルをそのモデルから選びます：`<plural>/_<singular>`（`Admin::Note` なら `admin/notes/_note`）。そのため、一覧に複数のモデルが混ざっていても構いません。
- ただ一つの必須キーワードが自分の名前と同じコンポーネント（`comment:` を取る `CommentComponent`）には `CommentComponent.with_collection(items)` があり、`render component: "comment", collection: @comments` は要素ごとに 1 回レンダリングし、`initialize` が `comment_counter:` を宣言していればそれも渡します。`collection:` はほかのキーワードを受け付けません（`render component: "comment", collection: @comments, extra: 1` は、そのキーワードを挙げるエラーになります）。ブロックの内容は渡されません。

### ファイルの解決（`engine.rb`）

`"posts/show"` と `"posts/show.html.erb"` は同じテンプレートを指します。開発環境は `cache: false` で `app/views/` をディスクから読みます（mtime かサイズが変わるたびに、ファイルを読み直して再パースします。この再パースはエンジンのキャッシュに書き込むので、開発サーバーは `SPINEL_WORKERS` を無視して常に 1 ワーカーで動き、そのことを起動バナーに表示します）。テスト環境は `cache: true` でディスクから読みます（一度だけパースします）。本番用のバイナリは決してディスクに触れません：`cybertrain build` は `spin run gen -- --embed-views` を実行し、`app/views/` 以下のすべての `*.erb`（ドットファイルとシンボリックリンクのディレクトリはスキップ）を `gen/views.rb` に書き込みます。`Engine.embedded(sources)` はバイナリの起動時にすべてのエントリーを一度だけパースします（エラーメッセージは同じ `posts/show.html.erb:12` の形を保ちます）。そのため、構文エラーのあるテンプレートはそのページではなく起動を失敗させます。テーブルが空のバイナリは、本番環境での起動を拒否します。存在しないテンプレートは `Cybertrain::Template::MissingTemplate` を出します — ディスクからなら `"Missing template <full path>"`、テーブルからなら `"Missing template posts/nope.html.erb (embedded)"` です。

ファイルの検索は、ビューのルートとテンプレートのパスをシンボリックリンクを辿って解決し、そのルートの中にある通常のファイルだけを読み込みます。ルートの外に出るパスは（シンボリックリンクを通じたものも含めて）`MissingTemplate` を出し、そうしたパスに対して `exists?` は false を返します。

## エラー

例外クラスは、`ast.rb` の `Cybertrain::Template` 名前空間にあります（`::SyntaxError`/`::RuntimeError` とは別のものです）：

- **`SyntaxError`** — テンプレートのパース中、どの部分も実行されないうちに出ます。形：`"<template>:<line>: <what>"`。例えば `"posts/show:2: 'if' without 'end'"`、`"posts/show:1: unterminated <% tag"`、`"posts/show:1: constants are not supported: 'Time'"`。ページやレイアウトのファイルがパースに失敗したとき、`Engine#template`（したがって `#render`/`#render_with_layout`）から直接出され、インタープリターに捕まえられたり包み直されたりすることは決してありません。
- **`RuntimeError`** — 評価の最中に出ます。メッセージの形は同じですが、`<template>` は*そのときレンダリング中の*テンプレートです（`Interpreter#render` が `@name` を入れ替えます）— パーシャル自身のエラーは、呼び出し元ではなくパーシャルの名前と行を保ちます：`"posts/_row:1: undefined method 'bogus' for String"`。
- **`UnknownCall`** — ここに存在しないメソッドやヘルパー、またはメソッドが取らない引数に対する `RuntimeError` です。テンプレートの `rescue` はこれを通します（[`rescue`](#rescue)）。

ヘルパーや `FormBuilder`・独自オブジェクトのメソッド呼び出しから出た素の `StandardError`（素の `raise "text"`、`ArgumentError`、`KeyError`、さらにはネストした `render` からの `Cybertrain::Template::RuntimeError`）は捕まえられて「再配置」されます：`"<current template>:<current line>: <original message>"` に書き換えられます。ただし、それがすでに最後に再配置したメッセージとまったく同じ場合（ネストした `render` がすでに、より具体的な自分の位置を付けている場合）は、変更されずにそのまま通ります。ヘルパーが出した `Cybertrain::Template::SyntaxError`（レンダリング中にパースに失敗したパーシャル）は決して包み直されません — 自身の `"<partial>:<line>: ..."` のメッセージとクラスを保つので、壊れたパーシャルは常に、それをレンダリングした側についての `RuntimeError` ではなく、自分自身についての `SyntaxError` として報告されます。

`Cybertrain::Views::OutsideRequest` と `Cybertrain::Component::Unknown` も、包まれずにクラスを保ったまま伝わるので、`Views.render_partial` の呼び出し元はそれらを rescue できます。

`MissingTemplate`（`StandardError`、`engine.rb`）は、トップレベルの `Engine#template`/`#render`/`#render_with_layout` の呼び出し（例えば、存在しないアクションのテンプレートをレンダリングするコントローラー）からは、**包まれずに**、`template:line` の接頭辞なしで出されます：`"Missing template <path>"`。同じ例外でも、`render` ヘルパーのパーシャル検索によってテンプレートの*中で*出されたものは、代わりに再配置を経て `RuntimeError` として出てきます：`"posts/inline:1: Missing template test/fixtures/views/posts/_nope.html.erb"`。

## Rails の ERB との違い

| Rails の ERB | Cybertrain |
| --- | --- |
| Ruby のメソッドにコンパイルされる。どんなオブジェクトの、どんなメソッドでも動く | 解釈される。値にあるのは[型ごとのメソッドテーブル](#per-type-method-table)のメソッド |
| 定数、ヒアドキュメント、`$1`、`begin ... rescue ... end`、`def` | どれもない（[テンプレートに書けないもの](#what-a-template-cannot-say)） |
| ブロックやラムダは、キーワードパラメーターと `&block` を取れる | 位置パラメーターだけ |
| `b = a; a << "x"` のあと、両方の String が変わっている | `b` は元のテキストのまま |
| `x.typo rescue "-"` は `-` を出力する | エラーのまま。`rescue` は、インタープリターにないメソッドを捕まえない（[`rescue`](#rescue)） |
| ラムダは自分自身を何千回でも呼べる | ラムダの呼び出しを囲むブロックとラムダは、最大 24 段 |
| `ActiveSupport::SafeBuffer` は `String` のサブクラス | `SafeString` は独立したクラスで、String のメソッドは少ししかない |
| `form_with url: "https://other.example/"` | フォームに CSRF トークンが付かない。Rails はセッションのトークンを送る（[フォーム](#forms)） |
| 定義されていない名前は、ビューのコンテキストから探される | ローカル変数でも、一覧にある[ヘルパー](#helpers-and-the-form-builder)でもなければエラー（`"undefined helper 'x'"`） |
| `when String` | `when` が取るのは、値、範囲、正規表現。クラスは定数 |
| 宣言されていない・綴りを間違えた属性は確実に `NoMethodError` を出す | 生成されたモデルは `"undefined method 'x' for Post"`（`Template::RuntimeError`）を出し、存在する `nil` の属性は空としてレンダリングする。`attribute_or_method?` をオーバーライドしていない手書きのモデルは、未知の名前を空としてレンダリングする |
| `1 / 0` は `ZeroDivisionError` を出し、`1.0 / 0` は `Infinity` | 同じ。ただし `Integer` のゼロによる除算・剰余は `Template::RuntimeError`（`"divided by 0"`）を出す。`Float` の除算は IEEE-754 に従い（`Infinity`/`NaN`）、エラーにならない。`Float` のゼロによる剰余は `Float#%` に任される（CRuby では `ZeroDivisionError`） |
| `distance_of_time_in_words` や複数形化は i18n のロケールをサポートする | `time_ago_in_words`、`distance_of_time_in_words`、数値ヘルパー、`time_tag` はロケールの辞書を読む。`pluralize` の語形変化は英語だけ（[国際化](i18n.md#helpers-that-follow-the-locale)） |
| `app/helpers` のモジュールはすべて混ぜ込まれる。シグネチャは自由で、ヘルパーがフレームワークのものを上書きできる | モジュールはビルド時に走査され、生成された `case` になる：名前付きのパラメーターだけ、省略可能なものは 3 つまで、フレームワークのヘルパー名と `_path`/`_url` で終わる名前は不可（[アプリケーションのヘルパー](#application-helpers)） |
| ViewComponent：`render CardComponent.new(title: "x")`、`with_collection`、スロット | 名前による `render component: "card", title: "x"`、ブロックからの `content`、ただ一つの必須キーワードと同じ名前のコンポーネントには `collection:`。スロットはない（[コンポーネント](#components)、[コレクション](#collections)） |
| ヘルパーの知らないオプションは捨てられる（`truncate`、`auto_discovery_link_tag` など） | 例外になり、その名前が示される |
