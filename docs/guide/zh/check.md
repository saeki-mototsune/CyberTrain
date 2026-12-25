---
source_sha256: e719f5073ed71eb6c2b74d41c396eb096ea72e2c347ba985fda869124945ad65
description: "cybertrain check 不用编译，约一秒就能找出不存在的局部模板、辅助方法、路由、动作、列、方法和翻译：全部规则、供程序或 AI 代理据以修复的 JSON，以及它不能证明什么。"
---
# 检查应用

`cybertrain check` 读取应用的代码，找出写了名字却不存在的东西：局部模板、辅助方法、路由、动作、列、模型的方法、翻译。在 examples/blog 上大约需要一秒，在有 300 个控制器、3,000 个动作的应用上大约七到九秒；它不编译任何东西，也不执行应用的任何请求，所以人和 AI 代理都可以在每次编辑之后运行它。

## 运行

```shell terminal — 应用目录
cybertrain check                                        # 给人看
cybertrain check --format=json                          # 给程序读
cybertrain check --strict                               # 有警告也算失败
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
| `route-unknown-helper` | 错误 | 没有任何路由提供的 `_path` 或 `_url` 辅助方法 |
| `route-helper-arguments` | 错误 | 没有为每个路径段提供值的路由辅助方法 |
| `route-missing-action` | 错误 | 指向不存在的控制器或动作的路由 |
| `callback-undefined-method` | 错误 | 指定了控制器中没有的方法的回调 |
| `model-undefined-method` | 错误 | 模型、记录或关系没有的方法 |
| `model-unknown-column` | 错误 | 指定了模型没有的列或关联的查询 |
| `model-unassignable-key` | 错误 | 传给 `new`、`create` 或 `update`、而没有列或写入方法接受的键 |
| `query-unsupported` | 错误 | 以其方法拒绝的写法写出的查询 |
| `i18n-missing-key` | 错误 | 任何词典中都没有的翻译 |
| `i18n-missing-argument` | 错误 | 文本中有 `%{name}`，而调用没有给出值的翻译 |
| `gen-refused` | 错误 | 生成器不接受的声明 |
| `stale-lock` | 错误 | `spin.lock` 不是 `cybertrain spin lock` 会写出的内容 |
| `stale-gen` | 错误 | `gen/` 中的某个文件不是生成器会写出的内容 |
| `unknown-rule` | 错误 | 停用注释写了不存在的规则 |
| `unused-disable` | 警告 | 没有隐藏任何发现的停用注释 |
| `disable-without-reason` | 警告 | 没有写理由的停用注释 |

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
show.html.erb: unexpected 'do' in 'admin? do' [template-syntax]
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

`resources` 为七个动作各画出路由，每个动作都需要控制器中有对应的方法：只有模板是不够的。控制器没有的动作，请用 `only:` 或 `except:` 去掉。回调指 `before_action`、`after_action`，以及带 `with:` 的 `rescue_from`。

### 翻译

```erb app/views/articles/show.html.erb
<%= t(".mange") %>
<%= t("articles.index.count", count: 2) %>
```

```text 输出 — cybertrain check
no dictionary has the translation articles.show.mange (en, ja) [i18n-missing-key]
the translation articles.index.count needs %{number}, which the call does not give [i18n-missing-argument]
```

只在部分语言区域中缺失的键不会报告。带有 `default:` 或 `locale:` 的调用，以及键由计算得出的调用，不作检查。

### 模型、列与查询

```ruby app/controllers/articles_controller.rb
@latest = Article.recnt.first
@titles = Article.recent.map { |article| article.title }
@hello = Article.find_by(titel: "Hello")
@names = Article.pluck(:title)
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
a relation of Article has no method "map" [model-undefined-method]
Article has no column "titel" [model-unknown-column]
pluck takes two or more columns [query-unsupported]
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

检查通过表示上述名字都存在，并不表示应用能正常工作：

- **值。** 为 nil 的变量、不存在的记录、写错的条件。模板中拼错的 `@ivar` 也只是 nil，不会报告。
- **模型与数据库。** `permit` 放行或漏掉的参数，慢查询，缺少的索引：没有规则检查这些。
- **代码中看不出的值的类型。** 模板中对类型未知的值调用的方法计入 `unjudged`；Ruby 代码中的这类调用不计入，因为它们大多作用于规则不了解的值。
- **计算得出的名字。** `render @kind`、`t("status.#{state}")`、`define_method` 和 `method_missing` 不会被追踪，使用它们的类可能整个都不检查。
- **能否编译。** 检查在 CRuby 下运行，不编译任何东西：它只为了找出名字而追踪模型及其值的类型。Spinel 会拒绝一些 Ruby 接受的代码（[CRuby 运行发现不了的问题](testing.md#what-the-cruby-run-does-not-find)）。

所以它在测试之前，而不是代替测试：每次编辑后检查，用 `cybertrain test` 验证行为，在说修改完成之前运行 `cybertrain test --compiled`。
