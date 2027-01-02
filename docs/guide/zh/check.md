---
source_sha256: ba25bee70d800eb244dc7da7ad578421bf9ea82f757568f982e96b1c50e264b5
description: "cybertrain check 不用编译，约一秒就能找出不存在的局部模板、辅助方法、路由、动作、列、方法和翻译，并对慢查询、缺少的索引和被丢弃的表单字段给出警告：全部规则、供程序或 AI 代理据以修复的 JSON，以及它不能证明什么。"
---
# 检查应用

`cybertrain check` 读取应用的代码，找出写了名字却不存在的东西：局部模板、辅助方法、路由、动作、列、模型的方法、翻译。对于能运行、却没有做到字面所写的事或代价过高的代码，它也给出警告：列表的每一行都执行一次查询、缺少索引、被动作丢弃的表单字段。在 examples/blog 上大约需要一秒，在有 300 个控制器、3,000 个动作的应用上大约 12 到 16 秒；它不编译任何东西，也不执行应用的任何请求，所以人和 AI 代理都可以在每次编辑之后运行它。

## 运行

```shell terminal — 应用目录
cybertrain check                                        # 给人看
cybertrain check --format=json                          # 给程序读
cybertrain check --strict                               # 有警告也算失败
cybertrain check --enable=index-where                   # 加上一条默认关闭的规则
```

它不写任何文件，不需要 Spinel，也不需要数据库。它需要 `PATH` 上有 3.2 或更新的 `ruby`，以及 Prism；Prism 从 Ruby 3.3 起随 Ruby 提供（3.2 上请运行 `gem install prism`）。

每个发现占一行，后面每种修复方法各占一行：

```text 输出 — cybertrain check
app/views/articles/show.html.erb:34:15: error: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
  fix: render "comments/form"
  fix: create app/views/comments/_from.html.erb
1 error, 0 warnings
```

这一行以文件、行号和列号开头，以规则的 ID 结尾。没有问题时，命令输出以 `no problems:` 开头的一行。如果有规则未能完成工作，则改为说明：在 `not checked:` 行列出是哪些规则及原因，然后输出 `nothing found, but only N of M rules checked everything`。

| 退出状态 | 含义 |
| --- | --- |
| 0 | 没有错误；可能有警告 |
| 1 | 有错误；使用 `--strict` 时，有警告也算 |
| 2 | 无法检查：未知的选项、没有可用的 `ruby`、不在应用目录中。会输出原因 |

### 错误与警告

**错误**是一执行就会失败的代码行，或者肯定会丢失的文本或值。只有当这一行所依赖的一切都能读到时，检查才会报告错误。

**警告**是同样的失误，但检查不能确定它有实际影响：例如它位于一个似乎没有任何地方渲染的局部模板中，位于没有任何路由确定会执行的控制器方法中，查询里写错了列名但并不向数据库询问该列，或者某个翻译只在部分语言区域里缺少一个值。

另一些规则总是警告，因为代码能运行：只是慢，或者其中一部分不起作用。表格把它们列在错误之后。

无法判断时，它什么也不说，只把这个位置计入 JSON 中的 `unjudged`。

## 规则

| 规则 | 级别 | 找出什么 |
| --- | --- | --- |
| `ruby-syntax` | 错误 | `app/`、`lib/`、`config/` 或 `bin/` 中无法解析的 Ruby 文件 |
| `template-syntax` | 错误 | 无法解析或不是 UTF-8 的模板 |
| `template-missing-partial` | 错误 | 对不存在的局部模板的 `render` |
| `template-strict-locals` | 错误 | 与局部模板的 `locals:` 注释声明不符的局部变量 |
| `template-component` | 错误 | 不存在的组件，或组件不接受的、缺少的关键字 |
| `render-missing-template` | 错误 | 控制器的 `render` 或布局没有对应的文件 |
| `render-missing-template` | 警告 | 不作任何响应、也没有模板的动作 |
| `template-unknown-helper` | 错误 | 模板中既不是局部变量也不是辅助方法的名字 |
| `template-helper-arguments` | 错误 | 用辅助方法不接受的参数调用它 |
| `template-unknown-method` | 错误 | 模板中，值在那里没有的方法 |
| `template-hash-key` | 错误 | Hash 中写作 `a:` 的键用 `"a"` 读取，或者相反；Hash 或读取方式无法确定时为警告 |
| `route-unknown-helper` | 错误 | 没有任何路由提供的 `_path` 或 `_url` 辅助方法 |
| `route-helper-arguments` | 错误 | 没有为每个路径段提供值的路由辅助方法 |
| `route-unloaded-class` | 错误 | `config/routes.rb` 的约束、重定向或 `direct` 调用，但服务器没有任何文件加载的类 |
| `route-encoded-pattern` | 警告 | 要求 `%40` 等编码字符的路由：路径是解码后再比较的 |
| `route-missing-action` | 错误 | 指向不存在的控制器或动作的路由 |
| `callback-undefined-method` | 错误 | 指定了控制器中没有的方法、或带有它不接受的选项的回调 |
| `render-refused-option` | 错误 | Rails 的 `render` 有、而在这里会抛出异常的选项：`file:`、`inline:`、`variants:`、`callback:` 或 `nothing:` |
| `answered-twice` | 错误 | 没有 `return`，在第一次响应之后又调用 `render`、`redirect_to`、`head` 等；如果两者之间的调用可能离开动作，则为警告 |
| `model-undefined-method` | 错误 | 模型、记录或关系没有的方法 |
| `model-unknown-column` | 错误 | 指定了模型没有的列或关联的查询 |
| `model-unassignable-key` | 错误 | 传给 `new`、`create` 或 `update`、而没有列或写入方法接受的键 |
| `params-name-on-value` | 错误 | 把 `params.expect` 返回的值或列表当作 Hash：向它询问名字，如 `params.expect(:id)["id"]`，或作为属性传入，如 `Post.create(params.expect(:title))` |
| `query-unsupported` | 错误 | 以其方法拒绝的写法写出的查询，或写在 `group` 与聚合之间的 scope |
| `relation-result-unused` | 错误 | 对 relation 调用的串联方法，其返回值没有被使用：单独成行的 `posts.where(draft: false)`；值可能是别的东西时为警告 |
| `query-ambiguous-column` | 错误 | through 或 `has_and_belongs_to_many` 上的 SQL 文本，使用了所连接的表中有两个都有的列，却没有写表名：`post.tags.where("created_at > ?", day)` |
| `i18n-missing-key` | 错误 | 任何词典中都没有的翻译 |
| `i18n-missing-argument` | 错误 | 文本中有 `%{name}`，而调用没有给出值的翻译 |
| `job-old-call` | 错误 | 作业类的 `perform_in` 或 `perform_at`，它们已由 `set(wait:)` 和 `set(wait_until:)` 取代 |
| `gen-refused` | 错误 | 生成器不接受的声明 |
| `stale-lock` | 错误 | `spin.lock` 不是 `cybertrain spin lock` 会写出的内容 |
| `stale-gen` | 错误 | `gen/` 中的某个文件不是生成器会写出的内容 |
| `query-request-sql` | 警告 | 请求中的值直接作为查询条件，会被当作 SQL 文本：`where(params[:q])`、`find_by(params.fetch(:q))`、`update_all(params[:post])`，经局部变量或方法传递的也算，还有 `joins(params[:j])`，以及会抛出异常的 `where(params.list(:ids))`；当 `title` 是列时，`find_by(params.expect(:title))` 是错误 |
| `association-keeps-rows` | 警告 | 在没有 `dependent:` 的 `has_many` 上调用 `delete_all`、`clear` 或 `delete`：它会把键设为 NULL，而该列不允许 NULL |
| `integer-never-blank` | 警告 | 对不接受 NULL 的整数列（包括 `id`）调用 `present?`、`blank?`、`presence` 或 `nil?`：保存之前它是 0，不是 nil |
| `request-format-symbol` | 警告 | `request.format` 是对象，却经局部变量或在 String 中被当作 Symbol 或名称使用，如 `"export.#{request.format}"` |
| `errors-each-pair` | 错误 | `errors.each` 的块接收属性和消息，而它得到的是一个错误；对象可能是别的东西时为警告 |
| `session-value-text` | 警告 | 会话的值与文本比较，而保存时并不是文本，如 `session[:admin] == "true"` |
| `truncate-bytes-omission` | 警告 | 没有 `omission:` 的 `truncate_bytes(20)`：被截断的文本现在以 "…" 结尾 |
| `redirect-other-host` | 警告 | `redirect_to` 给出另一台主机的 URL，却没有 `allow_other_host: true`；既不是路径也不是 URL 的文本（`redirect_to "articles"`）是错误 |
| `json-empty-only` | 警告 | `as_json(only: [])` 或 `to_json(only: [])`，它们会写出所有的列 |
| `answer-is-true` | 警告 | `return unless require_admin`、`return if !require_admin` 或 `require_admin or return`，而应用的这个方法以返回 true 的 `redirect_to`、`render` 或 `head` 结尾：动作会继续执行 |
| `n-plus-one` | 警告 | 对列表的每条记录各读取一次的关联或查询 |
| `index-foreign-key` | 警告 | 列上没有索引的 `belongs_to` |
| `index-uniqueness` | 警告 | 没有唯一索引的 `uniqueness` 验证 |
| `index-order-limit` | 警告 | 按没有索引的日期或时间取最新的几行 |
| `index-where` | 警告，关闭 | 对没有索引的列的条件 |
| `form-field-dropped` | 警告 | 目标动作既不读取也不允许的表单字段 |
| `form-missing-scope` | 警告 | 没有发送动作所要求的那一层参数的表单 |
| `form-unknown-field` | 警告 | 表单的记录所没有的属性的字段 |
| `params-unassignable` | 警告 | 记录没有对应属性的已允许参数 |
| `params-never-sent` | 警告，关闭 | 没有任何表单发送的已允许参数 |
| `validates-unknown-attribute` | 警告 | 对模型没有的东西的验证 |
| `callback-unknown-action` | 警告 | 没有指明控制器任何动作的 `only:` 或 `except:` |
| `callback-declared-again` | 警告 | 在一个类中声明了两次的回调，第二行漏掉了第一行有的动作 |
| `callback-after-order` | 警告 | 一个类中使用同一个值的两个 `after_action`，它们因此依赖从最后声明的开始执行 |
| `csrf-unprotected-session` | 警告 | `ActionController::API` 之下、通过会话或 cookie 查找记录（多半是用户）却没有 `protect_from_forgery` 的控制器 |
| `job-hidden-policy` | 警告 | 写在另一行之上的 `retry_on`、`discard_on` 或 `rescue_from`，而下面那行（例如 `StandardError`）也处理它的错误：在匹配的各行中使用最后一行 |
| `job-constant-key` | 警告 | `limits_concurrency` 的 `key:` 以文本写出了 `perform` 某个参数的名字：它对每个作业都是同一个键 |
| `template-unassigned-ivar` | 警告 | 没有任何东西传给模板的实例变量 |
| `template-helper-for-ivar` | 警告 | 像 `notice` 这样读取内置辅助方法的名称，而该页面的每个动作都设置了 `@notice`，却没有模板读取它 |
| `template-ignored-argument` | 警告 | 模板的辅助方法忽略的选项 |
| `i18n-locale-gap` | 警告 | 部分可用语言区域没有的文本 |
| `i18n-argument-mismatch` | 警告 | 各语言区域之间 `%{name}` 不同的文本 |
| `unknown-rule` | 错误 | 停用注释写了不存在的规则 |
| `unused-disable` | 警告 | 没有隐藏任何发现的停用注释 |
| `disable-without-reason` | 警告 | 没有写理由的停用注释 |

标有*关闭*的两条规则只有在 `--enable=` 写出它们的名字（以逗号分隔）时才运行：它们找到的往往是有意为之。

在似乎没有任何地方渲染的模板中，关于模板、辅助方法、方法和翻译的错误降为警告。关于控制器渲染什么（包括声明的布局）的错误也一样：如果没有动作确定会这样做，就降为警告。`template-syntax` 在任何地方都是错误：发布版本启动时会解析每个模板，只要有一个是坏的就不会启动。

### 模板及其渲染的内容

```erb app/views/articles/show.html.erb
<% if admin? do %>
<%= render "comments/from", comment: @comment %>
<%= render component: "comment", coment: comment %>
```

```erb app/views/articles/new.html.erb
<%= render "form", post: @article %>
```

```ruby app/controllers/articles_controller.rb
render :edti, status: :unprocessable_entity
```

```text 输出 — cybertrain check
show.html.erb: 'admin?' without 'end' [template-syntax]
show.html.erb: no partial "comments/from": app/views/comments/_from.html.erb does not exist [template-missing-partial]
show.html.erb: component comment takes no keyword coment: [template-component]
new.html.erb: partial articles/form misses article and is given post, which it does not declare [template-strict-locals]
articles_controller.rb: no template "edti": app/views/articles/edti.html.erb does not exist [render-missing-template]
```

此处和下文的输出都缩短了位置，并省略了 `fix:` 行。只要有一个模板无法解析，就不知道它渲染什么，因此关于局部模板、局部变量和辅助方法的规则在整个应用中都不作声：请先修复 `template-syntax`，再检查一次。`ruby-syntax` 也是如此，那时关于 Ruby 的规则同样不作声。

### 辅助方法与路由辅助方法

```erb app/views/articles/index.html.erb
<%= number_with_delimeter(article.comments.size) %>
<%= comment_author(article, 1) %>
<%= link_to t(".edit"), edit_article_path %>
<%= link_to t(".manage"), admin_article_index_path %>
```

```text 输出 — cybertrain check
no helper "number_with_delimeter" [template-unknown-helper]
wrong number of arguments for "comment_author" (given 2, expected 1) [template-helper-arguments]
edit_article_path needs 1 argument (article), 0 given [route-helper-arguments]
no route has the helper admin_article_index_path [route-unknown-helper]
```

`route-unknown-helper` 也会读取控制器、辅助模块、邮件类和组件。

### 路由与回调

```ruby config/routes.rb
get "/articles/:id/cover", to: "articles#covers", as: "article_cover"
```

```ruby app/controllers/articles_controller.rb
before_action :set_artcle, only: [:show, :edit]
```

```text 输出 — cybertrain check
GET /articles/:id/cover leads to ArticlesController#covers, which is not defined [route-missing-action]
before_action names set_artcle, which ArticlesController does not define [callback-undefined-method]
```

`resources` 为七个动作各画出路由，每个动作都需要控制器中有对应的方法：只有模板是不够的。控制器没有的动作，请用 `only:` 或 `except:` 去掉。回调指 [`before_action` 及其同类](requests.md#callbacks)、它们的 `if:` 和 `unless:`，以及 `rescue_from` 或 `rate_limit` 的 `with:`。

```ruby config/routes.rb
constraints(PlanConstraint.new(plan: "pro")) { resources :exports, only: :index }
get "/accounts/:name", to: "accounts#show", constraints: { name: /%40.+/ }
```

```text output — cybertrain check
GET /exports needs PlanConstraint, which lib/plan_constraint.rb defines and no file of the server requires: it is answered 500 [route-unloaded-class]
GET /accounts/:name asks :name for %40, and is compared with the decoded path, in which that is @: it answers no such request [route-encoded-pattern]
```

`config/routes.rb` 在构建应用时运行，所以它所 require 的内容不在服务器中：请在 `config/app.rb` 中也 require 这个类。请求的路径在与模式比较之前已经解码，所以请写 `/@.+/`。如果有文件是用计算出来的名称 require 的，`cybertrain check` 就不对类作任何判断。

再次声明的名称会替换前面那一行，与 Rails 一样，所以 `before_action :check, only: :edit` 之后再写 `before_action :check, only: :update`，`edit` 就不再受检查：`callback-declared-again` 会指出漏掉的动作。请写成一行，`only: [:edit, :update]`。

### 动作的响应

```ruby app/controllers/articles_controller.rb
redirect_to articles_path unless @article.title
render :edit
```

```ruby app/controllers/shops_controller.rb
return redirect_to("https://example.com/shop") if params[:old]
render file: "public/shop.html"
```

```text 输出 — cybertrain check
render raises: redirect_to has answered already (line 40) [answered-twice]
redirect_to raises for example.com unless the request came to that host [redirect-other-host]
render file: raises: it is not supported [render-refused-option]
```

一个动作只响应一次，而这些调用都不会结束动作。`redirect_to ... if` 之后接着 `render`，只要条件成立就会抛出异常：请写 `redirect_to(articles_path) and return if ...`，或把 `return` 单独写一行（[响应](requests.md#answering)）。`answered-twice` 查看同一个方法中的各行，以及它们之前的 `if` 或 `case` 的分支。它看不到动作所调用的方法中的响应，也看不到动作已经 `render` 之后 `rescue_from` 中的 `render`。

`redirect-other-host` 无法知道请求会到达哪台主机，所以它是警告；对于 `config/` 的文件中写有的主机，它不报告。有意离开本站的重定向，请加上 `allow_other_host: true`。

### 翻译

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text 输出 — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

带有 `default:` 或 `locale:` 的调用，以及键由计算得出的调用，不作检查。

各个词典之间也会互相比较：

```text 输出 — cybertrain check
shared.more is in en, and not in ja [i18n-locale-gap]
shared.by takes %{user} in ja and %{name} in en [i18n-argument-mismatch]
```

只看 `config.i18n_available_locales` 中的语言区域。地区性的语言区域（`pt-BR`）可以把自己没有的留给它的语言（`pt`）；文本不到一半的语言区域视为刚开始翻译；框架无论如何都有文本的名称、消息和格式（`activerecord`、`errors`、`number`、`date` 等）不作比较。某个语言区域完全没有的顶层部分（`backoffice:`）不作判断，比另一方说得少的文本也一样：只有两个文本各有对方没有的 `%{name}` 时才报告。

### 模型、列与查询

```ruby app/controllers/articles_controller.rb
@latest = Article.recnt.first
@titles = Article.recent.titles
@hello = Article.find_by(titel: "Hello")
@counts = Article.group(:title).recent.count
@draft = Article.new(titel: "Draft")
@others = Article.recent.limit(5)
```

```erb app/views/articles/show.html.erb
<%= @article.titel %>
<%= @article.created_at.ago %>
<% @others.each do |other| %>
```

```text 输出 — cybertrain check
Article has no class method "recnt" [model-undefined-method]
a relation of Article has no method "titles" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
recent after group: what group answers for a calculation has no scopes [query-unsupported]
Article has no attribute "titel": new raises [model-unassignable-key]
Article has no column, association or method "titel" [template-unknown-method]
a Time has no method "ago" in a template [template-unknown-method]
each loops over an Array or a Hash, not a relation of Article [template-unknown-method]
```

`model-unassignable-key` 就是该行运行时会抛出的 `Cybertrain::UnknownAttributeError`。请像修正拼错的列名那样修正它。

为了知道 `@article` 是什么，检查会追踪给它赋值的代码：模型的类、记录、关系、记录的 Array、String、Time。只有读到了给出这个值的每一处，而且它在那里可能属于的类都没有这个名字时，才会报告。所以，对于看不到调用者的方法参数、由读不到的方法赋值的变量、可能被无法追踪的代码改动的 Array、定义了两次的方法，以及被 `method_missing`、`class_eval` 或未知的 `include` 打开的类，它什么也不说。值可能为 nil 也不会报告。

如果调用所在的 `begin` 有 `rescue` 接住这个错误，就是警告；按名字接住 `NoMethodError` 或 `ArgumentError` 的则不检查。应用在任何地方用 `respond_to?`、`defined?` 或 `column_names.include?` 等询问过的名字也不检查。

`Article.order(:titel).count` 计数时不看排序，`Article.where(titel: [])` 不看列就匹配不到任何行。两者都不会抛出异常，所以这类查询里写错的名字只是警告，消息会说明为什么不会失败。
如果 `db/schema.rb` 还没有的某个迁移提到了缺少的列，第一条 `fix:` 就是命令 `cybertrain db migrate`。这些规则不检查迁移和 `test/`。

串联方法返回一个新的 relation，被调用的那个保持原样（[串联得到新的 relation](models.md#a-chain-answers-a-new-relation)）。所以在这个 action 中条件丢失了，页面会显示草稿：

```ruby app/controllers/articles_controller.rb
articles = Article.recent
articles.where(draft: false) unless signed_in?
@articles = articles.to_a
```

`relation-result-unused` 找出第二行，它的 `fix:` 是 `articles = articles.where(...)`。返回值可能被使用的地方，它不出声：action 和回调以外的方法的末尾，以及值可能被使用的块或分支的末尾。`tap` 的块会被检查，因为没有谁得到它的值。

已知该值是 relation 时，这是错误。对于它不了解的值，例如方法的参数，返回值未被使用的 `where`、`rewhere`、`excluding` 或 `where_sql` 是警告，在 `scope.where(...).order(:id)` 这样更长的链中也是；不含其中任何一个的链不会被报告。这时的消息是“if scope is a relation, it stays as it was”。如果应用的某个类有同名方法，或者该值可能来自 check 不读取的类或方法（例如 `client.search do |q|` 的块参数），就没有警告。在未知值的 `each` 之中的调用也是警告。一个变量在某个分支中是 relation、在另一个分支中是 Array 或 nil 时，是错误；但 `select`、`reverse` 等 Array 也有的方法除外。在模型的类方法中，没有接收者的 `where(...) if name` 也不会被报告，单独对类的查询 `Article.where(...)` 也一样。对返回值未被使用的 `lock`，`fix:` 是会取得锁的 `articles.lock.to_a`。在模板中，这样的行是 `template-unknown-method`，因为 relation 在那里不响应任何方法。

### 循环中的查询与索引

```ruby app/controllers/articles_controller.rb
@articles = Article.recent.limit(20).to_a
```

```erb app/views/articles/index.html.erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

```text 输出 — cybertrain check
Article#comments runs one query for each Article of the list made at app/controllers/articles_controller.rb:40, which does not load it [n-plus-one]
ArticlesController#index reads the first rows of articles by created_at, which has no index: each time the whole table is read and sorted [index-order-limit]
no unique index on articles keeps title unique: of two requests at once, both pass the validation [index-uniqueness]
comments.article_id has no index: the rows of one article are found by reading the whole table [index-foreign-key]
```

`n-plus-one` 标在读取之处，并指出列表是在哪里建立的；修复 `.includes(:comments)` 应写在那里（[用 `includes` 预加载](associations.md#preloading-with-includes)）。它沿着实例变量、模板、局部模板、组件、辅助方法和模型自己的方法跟踪列表。只有列表中的每条记录都会读取整个关联时，修复才是一处编辑。如果某个条件可能使一部分记录不去读取，或者 Ruby 只读取其中一部分（`article.comments.size`、`first`、`limit(3)`），全部加载可能得不偿失：这时 `fix:` 是一条提示，例如为所有记录只查询一次（`count_by`），或使用计数缓存。以下情形它不出声：由针对记录自身的条件挑选出的读取；列表已加载该关联；列表的字面上限不超过五，或上限无法读出；位于缓存片段（`cache`）之中；列表无法跟踪；查询与写入在同一个循环里。`count`、`exists?`、`ids` 和 `sum(:column)` 即使关联已加载也会查询数据库：在那里请用 `size`、`empty?` 或 `to_a`。对列的 `pluck` 和 `pick` 由已加载的记录回答。

只要索引的第一列就是所查询的列，它就算数，无论迁移是用 `add_index` 还是用 SQL 建立的。给出的修复是写进新迁移的那一行。MySQL 会自己为外键建立索引，所以 `index-foreign-key` 在那里不出声。`index-order-limit` 只看日期和时间，也就是不断增长的列表的顺序。如果某张表一直很小，请在注释中说明（[停用一条规则](#switching-a-rule-off)）。

### 表单与参数

```erb app/views/articles/_form.html.erb
<%= form_with(model: article) do |f| %>
  <%= f.text_field :cover_filename %>
  <%= f.text_field :subtitle %>
<% end %>
```

```ruby app/controllers/articles_controller.rb
def article_params
  params.require(:article).permit(:title, :body, :email)
end
```

```text 输出 — cybertrain check
this field sends article[cover_filename] to articles#create and articles#update, and nothing there reads it [form-field-dropped]
Article has no attribute "subtitle": the field is always empty, and nothing reads it [form-unknown-field]
Article has no attribute "email": it raises when a request sends it [params-unassignable]
```

检查从 `model:` 或 `url:` 得知表单发送到哪些动作，并跟踪这些动作读取什么：`permit`、`expect`、`params[:name]`，以及随之运行的回调和 concern。已禁用或只读的字段、只供脚本使用的字段（`data:`）、代码在别处提到名字的字段，都不作检查；把参数交给检查无法跟踪之处的动作也一样。直接用 HTML 写的 `<input>` 不看。

`params.expect(:id)` 返回值本身，所以向它询问名字的 `params.expect(:id)["id"]` 得到 nil 或抛出异常，而收到这个 nil 的查询会去找 `IS NULL`。`params-name-on-value` 既能发现直接写在调用上的，也能发现经由局部变量的（`pin = params.expect(:pin)`，之后 `pin["pin"]`），以及经由只含这一调用的方法的（`def pin_param = params.expect(:pin)`）；第一种 gen 也会拒绝。删掉方括号即可。与名字不同的 String，如 `params.expect(:token)["-"]`，是 Ruby 的子串测试，不会报告。方法询问该值是什么类型时，如 `pin["pin"] if pin.is_a?(Hash)`，也不会报告。

把值整个传入时，`User.find_by(params.expect(:name))` 中的值是客户端写的 SQL 文本，`User.create(params.expect(:name))` 则抛出异常。gen 会拒绝这两种写法。`query-request-sql` 和 `params-name-on-value` 还会跟踪局部变量（`name = params.expect(:name)`，之后 `User.find_by(name)`）以及只含这一调用的方法。请写明列名：`User.find_by(name: name)`。

`request.format` 是一个对象，它的文本是 MIME 类型：`"export.#{request.format}"` 以 `application/json` 结尾，而在 `kind = request.format` 之后，`when :json` 和 `%i[json xml].include?(kind)` 都匹配不到它。请写 `request.format.to_sym`。在本来就需要 MIME 类型的地方，如请求头或响应头、`content_type:`、日志行或错误信息，`request-format-symbol` 不会报告。会话的值保持保存时的类型，所以 `session[:admin] = true` 之后 `session[:admin] == "true"` 为 false，`session[:user_id] = user.id` 之后 `session[:user_id] == params[:id]` 也为 false。`["true", "1"].include?(session[:admin])` 和 `case session[:admin]` 的 `when "true"` 同样匹配不到它。`session-value-text` 会对照保存该名称的每一处，如果每一处保存的都是文本，就不报告。对于能够确定的情况，gen 会先于检查停下。

### 不起作用的名字

```ruby app/models/article.rb
validates :title, uniqueness: { scope: :autor_id }
```

```ruby app/controllers/articles_controller.rb
before_action :set_article, only: [:show, :edit, :updat]
```

```erb app/views/articles/show.html.erb
<%= @artcle&.title %>
<%= link_to "All", articles_path, target: "_blank" %>
```

```text 输出 — cybertrain check
Article has no column "autor_id": validates cannot read it [validates-unknown-attribute]
only: of before_action names updat, which is no action of ArticlesController [callback-unknown-action]
nothing assigns @artcle for this template (ArticlesController): it is always nil [template-unassigned-ivar]
link_to ignores target: (it takes class:, data:, data_confirm:, id:, title:) [template-ignored-argument]
```

uniqueness 的 `scope:` 写列名或 `belongs_to` 的名字。验证本身读取任何能回应该名字的东西，关联和方法也包括在内；没有任何东西回应的名字会让 gen 停下（`gen-refused`）。concern 或上层类可以写资源的七个动作中的任何一个，不论控制器有哪几个。只要渲染该模板的任何一个控制器在动作、回调或 concern 中赋过值，实例变量就算已给出。

### 生成的文件

`gen-refused` 用生成器自己的话说明 `spin run gen` 会在哪里停下（[生成器读取什么](how-it-works.md#what-the-generator-reads)）。需要被拒绝的声明的那些规则不会运行，输出中以 `not checked:` 列出它们，所以修复之后请再检查一次。`config/routes.rb` 或 `db/schema.rb` 中的异常或 `exit` 也是 `gen-refused`。

`stale-lock` 和 `stale-gen` 把 `spin.lock` 和 `gen/` 与工具会写出的内容比较。只有 `cybertrain check` 查看它们，构建和测试之前的检查不看。

## JSON

`--format=json` 在标准输出上只输出一个 JSON 文档；应用自己的 `config/routes.rb` 输出的内容转到标准错误。下例中有一个拼错的局部模板，还有一条改动后没有重新生成的路由（换行有所精简）：

```json 输出 — cybertrain check --format=json
{
  "version": 1,
  "status": "failed",
  "reason": null,
  "summary": { "errors": 2, "warnings": 0, "disabled": 0, "unjudged": 0 },
  "skipped": [],
  "findings": [
    {
      "rule": "template-missing-partial",
      "severity": "error",
      "file": "app/views/articles/show.html.erb",
      "line": 34,
      "column": 15,
      "message": "no partial \"comments/from\": app/views/comments/_from.html.erb does not exist",
      "did_you_mean": ["comments/form"],
      "fixes": [
        {
          "description": "render \"comments/form\"",
          "command": null,
          "edits": [
            {
              "file": "app/views/articles/show.html.erb",
              "start": { "line": 34, "column": 15 },
              "end": { "line": 34, "column": 28 },
              "replacement": "comments/form"
            }
          ]
        },
        { "description": "create app/views/comments/_from.html.erb", "command": null, "edits": [] }
      ],
      "disable": "<%# cybertrain:disable template-missing-partial -- reason %>"
    },
    {
      "rule": "stale-gen",
      "severity": "error",
      "file": "gen/routes.rb",
      "line": 1,
      "column": 1,
      "message": "not what gen would write",
      "did_you_mean": [],
      "fixes": [
        {
          "description": "write gen/ again and commit it",
          "command": "cybertrain gen",
          "edits": []
        }
      ],
      "disable": null
    }
  ]
}
```

### 字段

每个键始终存在。当某个键被去掉或含义改变时，`version` 随之改变。

| 键 | 值 |
| --- | --- |
| `version` | 格式的版本，1 |
| `status` | `passed`、`failed` 或 `unavailable`：对应退出状态 0、1、2。`incomplete` 也是 0：什么也没有发现，但有规则未能完成工作，原因见 `skipped` |
| `reason` | `unavailable` 时为无法检查的原因，否则为 null |
| `summary` | `errors`、`warnings`、被注释停用的发现 `disabled`，以及未作判断的位置 `unjudged` 各自的数量 |
| `skipped` | 没有运行或没有在所有位置运行的规则，每条带有 `rule` 和 `reason` |
| `findings` | 各个发现，按文件、行、列排序 |

一个发现：

| 键 | 值 |
| --- | --- |
| `rule`, `severity` | 规则的 ID；`error` 或 `warning` |
| `file`, `line`, `column` | 位置：从应用目录算起的路径，以及从 1 开始的数字，列按字符计 |
| `message` | 哪里不对 |
| `did_you_mean` | 最多三个可能想写的名字，可能性最大的在前；没有相近的名字时为空 |
| `fixes` | 修复方法 |
| `disable` | 能停用这个发现的注释；没有这样的注释时为 null |

一种修复方法有 `description`、要运行的 `command`（或 null），以及可能为空的 `edits`。一项编辑把 `file` 中从 `start` 到 `end`（不含 `end`）的文本替换为 `replacement`。

### 据此修复

一个发现的各个 `fixes` 是互相替代的，只应用其中一个：

1. 带 `edits` 的修复可以原样应用；只有在相近的名字仅有一个、并且调用它的值只有一种类型时才会给出。同一文件中有多处时，从最后一处往前应用，这样前面的位置保持正确。
2. 带 `command` 的修复在应用目录中运行。对 `stale-gen` 来说是 `cybertrain gen`，不管还有什么其他发现，它都会重新写出 `gen/`；只有 `gen-refused` 会使它停下，所以请先修复它。
3. 两者都没有的修复是一条说明：阅读 `description`，然后编写代码。
4. 再次运行检查，直到 `status` 为 `passed`。

应用编辑后，这个发现就会消失；但它是根据拼写猜测的，并不知道代码的用途。`did_you_mean` 有多个名字时，请先读那一行再选择。

## 停用一条规则

写在发现所在行的注释，或单独写在紧邻上一行的注释，会在那个位置停用规则：

```erb app/views/articles/show.html.erb
<%# cybertrain:disable template-missing-partial -- the next change adds it %>
<%= render "comments/summary", article: @article %>
```

```ruby app/controllers/articles_controller.rb
before_action :set_article # cybertrain:disable callback-undefined-method -- our package defines it
```

多条规则用逗号分隔。请在 `--` 之后写明理由：没有理由的注释是警告，不再隐藏任何发现的注释也是警告。没有办法为整个文件或整个应用停用规则。

`ruby-syntax`、`template-syntax`、`gen-refused`、`stale-lock`、`stale-gen`，以及关于注释本身的规则不能停用。

错误的发现是检查本身的缺陷：请用注释停用它，并[报告它](https://github.com/saeki-mototsune/CyberTrain/issues)。

## 构建和测试之前

`cybertrain build` 和 `cybertrain test`（无论是否带 `--compiled`）都会先运行这些规则。有错误时，它们在构建或测试任何东西之前以退出状态 1 停下；警告会输出，然后继续。发现写到标准错误，没有发现时什么也不输出。

```shell terminal — 应用目录
cybertrain test --skip-check                            # 只运行测试，不检查规则
cybertrain build --skip-check
```

规则在那里无法运行时，会用一行说明（`rules not checked:` 和原因），然后命令继续。

`cybertrain server` 在每次引起重启的改动之后，在应用旁边运行这些规则，并把新的发现输出在 `=> cybertrain check:` 之下。它们绝不会让服务器停下。其他命令，包括 `cybertrain db migrate`，都不检查。

在 CI 中，`cybertrain new` 写出的工作流对每个拉取请求运行 `cybertrain check`（[持续集成](testing.md#continuous-integration)）。

## 它不能证明什么

检查通过表示上述名字都存在，也没有发现任何警告，并不表示应用能正常工作：

- **值。** 为 nil 的变量、不存在的记录、写错的条件。
- **有多快。** 关于查询和索引的规则只看得到代码所显示的，看不到表有多少行，也看不到数据库如何处理。无法跟踪的列表或表单会被略过。
- **谁可以发送什么。** 某个参数被允许并保存，并不说明这个用户应当可以设置它。
- **代码中看不出的值的类型。** 模板中对类型未知的值调用的方法计入 `unjudged`；Ruby 代码中的这类调用不计入，因为它们大多作用于规则不了解的值。
- **计算得出的名字。** `render @kind`、`t("status.#{state}")`、`define_method` 和 `method_missing` 不会被追踪，使用它们的类可能整个都不检查。
- **能否编译。** 检查在 CRuby 下运行，不编译任何东西：它只为了找出名字而追踪模型及其值的类型。Spinel 会拒绝一些 Ruby 接受的代码（[CRuby 运行发现不了的问题](testing.md#what-the-cruby-run-does-not-find)）。

所以它在测试之前，而不是代替测试：每次编辑后检查，用 `cybertrain test` 验证行为，在说修改完成之前运行 `cybertrain test --compiled`。
