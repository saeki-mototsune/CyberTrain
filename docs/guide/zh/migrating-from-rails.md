---
description: "把 Rails 应用迁移到 CyberTrain：用 cybertrain-rails gem 逐个路由迁移，或作为接管 Rails 数据库的新应用一次性迁移。"
source_sha256: 51dc11f1170cdd9b6bd77aef5b1ac0c1f72b789eef865a8f99537ac144da3c33
---
# 从 Rails 迁移

如何把 Rails 应用迁移到 CyberTrain：可以借助 [cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) gem 让新代码在 Rails 应用旁边运行、逐个路由迁移，也可以作为接管 Rails 数据库的新应用一次全部迁移。

## 选择路线

迁移有两种方式，前一种最后也可以走到后一种：

| | 渐进迁移（cybertrain-rails） | 完整迁移 |
| --- | --- | --- |
| 生产环境运行什么 | Rails，以及在它旁边作为第二个进程运行的 CyberTrain 二进制文件 | 只有 CyberTrain 二进制文件 |
| 先迁移什么 | 一个路径，比如 `/articles` 或 `/api/v2`，其余仍由 Rails 处理 | 整个应用，在某一天切换过去 |
| 数据库 | 共享 Rails 自己的数据库；schema 的来源仍是 Rails 的迁移 | 由新应用接管，此后由它编写迁移 |
| 已登录用户 | 由 Rails 完成登录，并通过请求头传递用户 | 由新应用完成登录，用户沿用现有密码 |
| 测试 | Rails 的集成测试和系统测试，经由 `cybertrain` 路由运行 | 改写为 CyberTrain 的测试类 |

应用很大、部分功能依赖 CyberTrain 没有对应物的 gem，或者希望每一步都上线后再做下一步时，选择渐进迁移。应用较小，或者它用到的东西指南里都已覆盖时，一次迁移。

### 不能直接带过来的东西

无论走哪条路线，先确认以下几点：

<!-- list: points -->
- CyberTrain 的代码是用 Spinel 的 Ruby 子集、针对 CyberTrain 的 API 编写的，而不是原样运行的 Rails 代码：没有 `eval`，不能在运行中的方法里调用 `define_method`，运行时除了 Spinel 自己的包之外也没有 gem。每个控制器、模型和视图都要改写，通常是逐行对应（[移植代码](#porting-the-code)）。
- 数据库是 SQLite 或 MySQL 8.0。PostgreSQL 数据库既不能共享也不能接管：先把数据迁到这两者之一，或者把需要它的部分留在 Rails 里。
- Rails 有而 CyberTrain 没有的东西列在 [与 Rails 的差异](how-it-works.md#differences-from-rails) 中，例如 Rack 中间件和路由中的 `mount`。

### 先出一份报告

`cybertrain port --report` 读取一个 Rails 应用，并以 Markdown 输出移植需要做什么。它只把文件当作文本来读：不启动应用，也不往里面写任何东西。

```shell 终端 — 任意目录
cybertrain port --report ~/src/shop > report.md
```

<!-- list: points -->
- 每个文件和生产环境的 gem 都归为 *as is*（照搬）、*rewrite*（改写）、*unsupported*（不支持）或 *check*（需要人来判断）；找到的每一项都附有替代写法和大小：一行、局部改写，或需要做决定。大小不是工时。
- 不报错却给出不同结果的改动标为 **Silent**。
- 最后给出工作顺序，一次一个资源，以及每个资源要比较的路由。
- 移植后的内存、启动时间和体积是估算值，来自 [docs/benchmark.md](../benchmark.md) 中两个应用实测的比率，不是对你的应用的测量。`--rails-rss MB`、`--rails-boot SECONDS` 和 `--rails-size MB` 把这些比率用到你的应用自己的数字上。

`--full` 列出每一处的文件和行号，`--json` 把同样的内容写给程序读，其中带有源代码行，可能含有机密。只在运行时发生的事，例如用计算出的名称调用方法，报告看不到。它用 Prism 读取 Ruby，Ruby 3.3 及以后自带；在 Ruby 3.2 上请先运行 `gem install prism`。

### 把移植交给代理

`cybertrain port --setup` 为 CyberTrain 应用做好准备，让 AI 编码代理能够一次一个资源地完成移植的大部分工作：

```shell 终端 — 任意目录
cybertrain new shop && cd shop
cybertrain port --setup ~/src/shop-rails
```

它写出 `port/`，并在 `AGENTS.md` 中加入指向那里的一节：

<!-- list: points -->
- `RUNBOOK.md`：如何移植并检查一个资源，从模型到测试，以及代理必须问你、而不能自行决定的事。
- `progress.md`：由你做的决定，以及按移植顺序排列的资源。它由代理维护；再次运行该命令不会改动它，只更新其余文件。
- `resources/`：每个资源的文件、路由，以及找到的每一行的替代写法。
- `report.md`：上面的报告。

然后告诉代理：“按照 `port/RUNBOOK.md` 移植这个 Rails 应用。”当一个资源对记录下来的请求给出与 Rails 相同的回答时，它才算完成（[比较响应](#compare-the-answers)），所以代理首先需要一份记录。舍弃什么、哪些差异可以保留，由你决定。渐进迁移时，请在 Rails 应用的 `app/ctrain` 中运行该命令。

## 渐进迁移

[cybertrain-rails](https://github.com/saeki-mototsune/cybertrain-rails) 把 CyberTrain 应用放在 Rails 应用（Rails 7.1 或更新）的 `app/ctrain` 中。在 Rails 的 `config/routes.rb` 里用 `cybertrain` 声明的路由，是一条端点为反向代理的普通 Rails 路由：Rails 匹配请求，然后通过回环 HTTP 把它转发给 CyberTrain 服务器，并把响应以流的方式传回。其余的一切，会话、资源和其他路由，仍属于 Rails。

```text
browser ──> Rails (Puma) ──┬── Rails controllers
                           └── cybertrain routes ──HTTP──> app/ctrain binary (127.0.0.1:3100)
```

下面各节按顺序把一个功能迁移过去。gem 的 [README](https://github.com/saeki-mototsune/cybertrain-rails#readme) 列出了所有设置和选项。

### 安装 gem

先安装 `cybertrain` 命令（[安装](install.md#install-the-cli)），然后添加 gem 并运行它的生成器：

```ruby Gemfile
gem "cybertrain-rails", github: "saeki-mototsune/cybertrain-rails"
```

```shell 终端 — Rails 应用的目录
bundle install
bin/rails generate cybertrain:install
```

生成器在 `app/` 中运行 `cybertrain new ctrain`，写入 `config/initializers/cybertrain.rb`，并添加一条被注释掉的路由。如果 Rails 的主数据库是 SQLite 或 MySQL，它会为同一个数据库创建 CyberTrain 应用并共享它（[共享数据库](#share-the-database)）；加上 `--skip-database` 则让 CyberTrain 使用自己的数据库。在 `app/ctrain` 中，像在任何 CyberTrain 应用中一样使用 `cybertrain` 命令工作；`bin/rails server` 会在第一个需要 CyberTrain 服务器的请求到来时启动它。

### 把路径交给 CyberTrain

每一行 `cybertrain` 都把一个路径及其下的所有 HTTP 方法交给 CyberTrain 应用：

```ruby config/routes.rb
Rails.application.routes.draw do
  resources :users                      # 仍是 Rails

  cybertrain "/articles"                # /articles 及其下的一切

  cybertrain do                         # 只有这些路由
    get  "/feed/:id", as: :feed
    post "/ingest"
  end
end
```

路径原样转发，所以 CyberTrain 应用自己的 `config/routes.rb` 写同样的路径（`resources :articles`）。由于 `cybertrain` 路由就是 Rails 路由，它会出现在 `bin/rails routes` 中，有供链接到它的 Rails 视图使用的路径辅助方法（`articles_path`），也能放在 `scope` 和 Rails 的 `constraints` 里。

接收实时更新的页面（[实时](realtime.md)）还需要为流端点声明路由：`cybertrain "/cybertrain/stream"`。代理以流的方式传递 Server-Sent Events，并中继 WebSocket 连接（在 Puma 和其他支持 `rack.hijack` 的服务器上）。打开的 `EventSource` 在页面打开期间一直占用 Rails 服务器的一个线程；打开的 WebSocket 不占用线程。

### 共享数据库

有了 `config.cybertrain.database = :primary`（生成器会写入），CyberTrain 服务器和 gem 的 rake 任务就使用 Rails 的 `config/database.yml` 中的数据库。schema 由 Rails 负责：照旧在 Rails 中编写迁移，让 CyberTrain 读取结果。

```shell 终端 — Rails 应用的目录
bin/rails generate migration AddPublishedAtToArticles published_at:datetime
bin/rails db:migrate          # 在开发环境中也会运行 ctrain:schema
```

`ctrain:schema` 运行 `cybertrain db schema`，按数据库的现状写出 `app/ctrain/db/schema.rb`，CyberTrain 由这个文件生成模型。Rails 的列类型、datetime、boolean 和 json 列都能原样读取（[接管由 Rails 创建的数据库](models.md#taking-over-a-database-rails-created)）。CyberTrain 自己的服务把数据存放在名为 `cybertrain_*` 的表中，gem 会把这些表排除在 Rails 的 `db/schema.rb` 之外。

### 移植一个功能

对于 Rails 已有的表，可以手写 CyberTrain 的模型、控制器和视图，也可以在 `app/ctrain` 中运行 `cybertrain generate scaffold`，然后删除它写出的迁移（`db/migrate/*_create_articles.rb`）：表已经存在了。接着按 [移植代码](#porting-the-code) 所述把代码搬过来，再把路径交过去。

新功能可以直接从 CyberTrain 开始：

```shell 终端 — Rails 应用的目录
bin/rails generate cybertrain:scaffold report title:string body:text
bin/rails ctrain:migrate
bin/rails db:schema:dump
```

这个脚手架在 `app/ctrain` 中运行 `cybertrain generate scaffold`，并在 Rails 的路由中加上 `cybertrain "/reports"`；`db:schema:dump` 让新表出现在 Rails 的 `db/schema.rb` 中。

### 传递已登录用户

CyberTrain 应用有自己的 Cookie 和密钥，所以打不开 Rails 的会话 Cookie。像保护其他 Rails 路由一样在 Rails 中保护这条路由，并通过请求头告诉 CyberTrain 它应代表哪个用户行事：

```ruby config/routes.rb（节选）
authenticate :user do                   # Devise；或者一个 constraints 块
  cybertrain "/reports"
end
```

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_headers = {
  "X-User-Id" => ->(request) { request.env["warden"]&.user&.id }
}
```

```ruby app/ctrain/app/controllers/reports_controller.rb（节选）
user_id = request.header("x-user-id").to_s   # Rails 没有发送时为 ""
```

代理会丢弃浏览器发送的同名请求头，所以这个值来自 Rails 本身，前提是只有 Rails 能访问 CyberTrain 的端口（它监听 127.0.0.1）。

如果要迁移的代码读取多个会话值，或者 Rails 以外的程序也能访问该端口，就直接转发会话的键。Rails 会为这些值签名，而 gem 的生成器写入 `app/ctrain` 的 concern `RailsSession` 只读取 Rails 签过名的内容：

```ruby config/initializers/cybertrain.rb
Rails.application.config.cybertrain.forward_session = %w[user_id locale]
```

```ruby app/ctrain/app/controllers/reports_controller.rb（节选）
include RailsSession                    # 写在类体中

user_id = rails_session["user_id"]      # 在 action 中；Rails 没有发送时为 ""
```

这些值是只读的 String，并且只发送你列出的键。由 Rails 计算的值（例如 Devise 的用户 id），以及你自行启动的服务器所需的密钥，见 gem 的 README。

共享数据库期间，不要在 `app/ctrain` 中运行 `cybertrain generate authentication`：Rails 的 `users` 和 `sessions` 表已经存在。

### 部署两者

构建二进制文件，并把它作为 Rails 旁边的一个进程运行：

```shell 终端 — Rails 应用的目录
bin/rails ctrain:build      # 在 app/ctrain 中运行 cybertrain build
bin/rails ctrain:migrate    # 它自己的迁移（如果有的话）
bin/rails ctrain:server     # 在 127.0.0.1:3100 上运行 dist/ctrain server
```

也可以让 Puma 来运行它：`config/puma.rb` 中有 `plugin :cybertrain`（生成器会加上这一行）且设置了 `CYBERTRAIN_IN_PUMA=1` 时，Puma 启动完成后启动服务器，服务器退出时重启它，并随 Puma 一起停止它，因此一个容器镜像仍然装着整个应用。

二进制文件从环境变量读取设置（[配置](configuration.md)）；`config.cybertrain.env` 可以添加变量，也可以从 Rails 自己的密钥派生出 `CYBERTRAIN_SECRET_KEY_BASE`。服务器无法访问时，代理会在 Rails 内部抛出 502 或 503，`config.cybertrain.on_unreachable` 可以代为应答，或者把 `GET` 交给定义在该路由之后的 Rails 控制器。

有多台 Rails 主机时，每台主机都在旁边运行自己的 CyberTrain 服务器。在 MySQL 上，这些服务器作为一个应用共享作业、流、计划任务和数据订阅；在 SQLite 上，数据库是一台主机上的文件，所以请保持一台（[多个进程与服务器](scaling.md)）。

### 完成迁移

最后一个路径交给 CyberTrain 之后，Rails 只负责转发请求和运行迁移。要最终只剩 CyberTrain：

<!-- list: checklist -->
- 迁移登录：在 Rails 的 `users` 表之上生成 CyberTrain 的认证，由于表已经存在，先替换它的两个建表迁移（[用户登录](#signing-users-in)），并停止通过请求头发送用户。
- 让 CyberTrain 负责 schema：再运行一次 `bin/rails ctrain:schema`，此后新的迁移只写在 `app/ctrain/db/migrate` 中。
- 把 Rails 仍在后台运行的东西（作业、邮件、定时任务）迁移到 CyberTrain 的对应功能上（[作业、邮件和缓存](#jobs-mail-and-the-cache)）。已经在 Rails 队列中的作业会留在那里：先让 Rails 停止入队，等 Rails 的 worker 把队列处理完，再停掉它们。
- 把 `app/ctrain` 作为应用部署（[部署](#deploy)），并把前端代理从 Rails 改为指向它。

## 完整迁移

完整迁移是编写一个新的 CyberTrain 应用并切换过去。新应用接管 Rails 的数据库，因此不需要在不同的 schema 之间复制数据，用户也沿用现有密码。

### 创建应用

```shell 终端 — 任意目录
cybertrain new shop                     # 或者：cybertrain new shop --database mysql
cd shop
```

在切换之前，让 Rails 应用保持运行、不做改动：它既是检验新代码的参照，也是回退的退路。

### 接管数据库

把 Rails 的 SQLite 数据库复制到新应用的数据库路径（或者把 `DATABASE_URL` 指向 MySQL 数据库），然后运行 `cybertrain db schema`。用 SQLite 的备份来复制（`sqlite3 storage/production.sqlite3 ".backup copy.sqlite3"`），或者在 Rails 停止后复制，不要在 Rails 运行时直接复制文件：已提交的写入可能还在它的 `-wal` 文件里。它从数据库写出 `db/schema.rb`，模型由此生成。`cybertrain test` 只用 `db/migrate` 建立它的数据库，所以也要以相同的文件名复制 Rails 的迁移。它们可以原样运行（[Rails 的迁移](models.md#rails-migrations)），而数据库里已经有它们的版本，所以不会在那里再次运行。哪些能直接转换、哪些不能（包括连接表和非整数主键），见 [接管由 Rails 创建的数据库](models.md#taking-over-a-database-rails-created)。

### 用户登录

添加软件包 cybertrain-authentication，并运行它的生成器：

```shell 终端 — CyberTrain 应用的目录
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
cybertrain generate authentication
```

`cybertrain generate authentication` 以 Rails 8 生成器的形式，把登录、注册、密码重置和账户页面写成应用自己拥有的代码（[认证](authentication.md#generating-it)）。它的迁移会创建 `users` 和 `sessions` 表；如果 Rails 已有同名的表，就把这两个迁移换成只添加生成的模型要用而 Rails 的表缺少的列的迁移。生成的模型读取 `email_address` 和 `password_digest`：如果 Rails 用别的名字保存地址和摘要（Devise 的 `email` 和 `encrypted_password`），就在同一个迁移中把它们复制到新列。只要没有设置 `config.pepper`，Devise 的摘要也是 bcrypt。如果要移植 Rails 自己的登录页面，就在 `User` 中保留 `has_secure_password`（[密码与签名令牌](models.md#passwords-and-signed-tokens)）。

用户沿用现有密码。`Cybertrain::Password.verify?` 能读取 `has_secure_password` 写下的 bcrypt 摘要，生成的登录逻辑会在每个用户第一次登录时把它换成 PBKDF2 摘要。只要 Rails 应用还在用同一个数据库让用户登录，或者还可能切回 Rails，就设置 `Cybertrain::Password.rehash_bcrypt = false`：Rails 读不了新的摘要。这个设置只阻止这一次重新计算。在 CyberTrain 中注册、修改密码或重置密码仍会写入 PBKDF2 摘要，该用户就无法再登录 Rails，所以在 Rails 停止让用户登录之前，把这些页面留在 Rails 上。

### 作业、邮件和缓存

它们都是应用在 `bin/<app>.rb` 中 require 的子系统（[子系统](how-it-works.md#subsystems)）：

<!-- list: points -->
- Active Support 加在 Ruby 类上的方法：`present?`、`in?`、`index_by`、`try(:name)` 等保持原样（[Active Support 的方法](#active-supports-methods)）。
- Active Job 的类原样留在 `app/jobs` 中：`perform` 及其参数、`queue_as`、带块的 `retry_on` 和 `discard_on`、回调、`limits_concurrency` 以及 concern。`config/recurring.yml` 也可以保留。队列是应用数据库中的一张表（[后台任务](background-and-operations.md#background-work)）。
- Action Mailer 的类原样留在 `app/mailers`：带视图、邮件头和块的 `mail`、`default`、回调、`rescue_from`、`helper_method`、concern 和 `deliver_later`，以及它们的测试和预览（[邮件类](external-services.md#mailer-classes)）。
- `Rails.cache.fetch` 变成 `Cybertrain::Cache.fetch`，值为 String（[缓存存储](background-and-operations.md#the-cache-store)）。
- Action Cable 和 Turbo Streams 的广播位于软件包 cybertrain-hotwire 中，保留辅助方法的名字，通过 Server-Sent Events 或 WebSocket 传送（[实时](realtime.md)）。
- `Net::HTTP` 和 Faraday 的调用变成 `Cybertrain::HttpClient`（[出站 HTTP](external-services.md#outbound-http)）。

`has_one_attached`、`has_many_attached` 和 `has_rich_text` 直接读写 Rails 的 Active Storage 与 Action Text 表，以及 Rails 的磁盘服务或 S3 服务保存的文件（[附加文件与富文本](attachments.md)）；借助软件包 cybertrain-mailbox，Action Mailbox 的邮箱和中继入口也可以沿用 Rails 的表迁移过来（[接收电子邮件](external-services.md#receiving-e-mail)）。

### 测试

Rails 的 minitest 类大多可以带过来：`ActiveSupport::TestCase`、`ActionDispatch::IntegrationTest`、fixture、`assert_select` 和时间旅行都有，`cybertrain test` 会运行它们，加上 `--compiled` 则像发布版本一样编译后运行（[测试应用](testing.md)）。把模型测试和集成测试连同它们覆盖的代码一起迁移；RSpec 的 spec 改写为测试类。

切换之前，也可以用 Rails 应用的集成测试和系统测试从外部检验新应用：给 Rails 应用加上 cybertrain-rails，把新应用作为它的 `app/ctrain`，并在测试类中 include `Cybertrain::Rails::TestHelper`，它会在每个测试进程中启动一次测试环境的 CyberTrain 服务器（[从另一个测试套件驱动服务器](testing.md#driving-the-server-from-another-test-suite)）。

### 部署

`cybertrain build` 组装出 `dist/`：包含视图和 `public/` 文件的二进制文件、`public/` 的副本、`storage/` 和 `tmp/`。Kamal、Caddy 后面的 systemd、AWS Fargate 和 Google Cloud 的做法见 [部署页面](site:deploy.html)。切换步骤：

<!-- list: checklist -->
- 停止所有会写入的 Rails 进程：Web 服务器（或者显示维护页面）、作业 worker 和定时任务，等它们的队列清空后再停。
- 按 [接管数据库](#take-over-the-database) 所述复制数据库的最终版本。
- 运行二进制文件的 `migrate`，并把前端代理指向它。

之后如果切回 Rails，只有摘要仍是 bcrypt 的用户能登录：在关闭 `rehash_bcrypt` 的情况下，就是此后没有在 CyberTrain 中设置新密码的用户（[用户登录](#signing-users-in)）。

### Active Support 的方法

每个应用都有下面这些方法，结果与 Rails 8.1 相同：

```ruby app/controllers/articles_controller.rb (excerpt)
name = params[:name].presence || "Anonymous"
head :forbidden unless Current.user.role.in?(%w[admin editor])
tags = params[:tags].to_a.compact_blank
by_slug = Article.recent.to_a.index_by(&:slug)
moderator = Current.user.try(:moderator?)
```

<!-- list: points -->
- 任何值：`blank?`、`present?`、`presence`、`presence_in`、`in?`、`try` 和 `try!`。只含空白的文本视为空，Unicode 的空白也算，例如全角空格。
- 数组、哈希、范围以及其他 Enumerable：`many?`、`exclude?`、`index_by`、`index_with`、`compact_blank`、`without`、`excluding`、`including`、`sole`、`in_groups_of`，从 `second` 到 `fifth`，以及 `second_to_last` 和 `third_to_last`。`compact_blank!` 属于数组和哈希，字符串也有 `exclude?`。
- `try(:name)` 按名称调用方法，而编译后的程序无法对任意名称这样做。gen 读取 `app/`、`lib/`、`config/`、`db/` 和 `test/` 中的调用，把它们的对照表写入 `gen/try.rb`。因此 `try(field)` 只对某个 `try(:name)` 写出过的名称有效，其他名称会抛出 `ArgumentError`。对带有 splat、关键字参数，或在名称之外还带块的 `try`，gen 会指出所在的行；只有块的 `try { |user| user.name }` 可以使用。
- 尚未保存的记录的 `id` 是 0 而不是 nil，而 0 不算空：`article.id.present?` 总是 true。请改问 `article.persisted?`。所有带 `null: false` 的整数列都是如此；`cybertrain check` 会对此给出警告（`integer-never-blank`）。
- 字符串：`squish`、`truncate`、`truncate_words`、`truncate_bytes`、`humanize`、`titleize`、`parameterize`、`pluralize`、`singularize`、`camelize`、`underscore`、`dasherize`、`demodulize`、`tableize`、`classify`、`inquiry`、`starts_with?`、`ends_with?`、`strip_heredoc`、`upcase_first` 和 `downcase_first`。词形变化采用 Rails 默认的英语规则，不认识应用用 `inflect.irregular` 添加的单词。对 `inquiry` 的提问（`role.inquiry.admin?`）由 gen 写入 `gen/inquiry.rb`，请提交该文件。
- 数字：从 `kilobytes` 到 `petabytes`、`ordinalize`，以及 `to_fs`（`:delimited`、`:rounded`、`:currency`、`:percentage`、`:human` 或 `:human_size`，不接受数字辅助方法的选项）。
- 哈希：`symbolize_keys`、`stringify_keys`、`deep_symbolize_keys`、`deep_stringify_keys`、`deep_transform_keys`、`deep_transform_values`、`deep_merge`、`reverse_merge`、`with_defaults`、`assert_valid_keys` 和 `to_query`。数组有 `to_sentence`（使用当前语言环境的连接词）和 `in_groups`，任何值都有 `deep_dup`。
- 没有 `symbolize_keys!`、`stringify_keys!` 及其 deep 形式：编译后的哈希会保持键的类。请写 `options = options.symbolize_keys`。
- Time 和 Date：`to_fs(:short)` 及其他格式名。记录的 UTC 时间按 `Time.zone` 书写，`:db` 按 UTC 书写。应用可用 `Time::DATE_FORMATS[:clock] = "%H:%M"` 添加格式，但不接受 lambda。
- Time 和 Date：`past?`、`all_day`、`next_week` 等，以及 `1.month`、`1.year` 和 `Time.zone.now`（[时间与时区](models.md#times-and-the-time-zone)）。
- `delegate`、`class_attribute`、`mattr_accessor` 和 `cattr_accessor` 在 `app/` 下的类和 concern 中可以原样保留。gen 把它们的方法写进该文件的副本（`gen/lifted/`），因此名称必须写在这一行里，或写在同一文件的常量里；无法读取的行，gen 会指出来。委托目标为 nil 时会引发 `Cybertrain::DelegationError`，写了 `allow_nil: true` 则返回 nil。
- `gen/app.rb` 不加载的文件（例如 `app/services` 中的文件），由 `app/` 下的文件 require 时会加载它的副本。从 `config/` 或 `lib/` 中请 require 副本：`require_relative "../gen/lifted/services/importer"`。
- 在 `lib/` 中，以及代替 `delegate_missing_to` 和 `thread_mattr_accessor` 时，请直接写方法：`def name = user.name`。
- 没有 `with_indifferent_access`、`extract_options!` 等其余方法。`cybertrain port --report` 会列出调用它们的行。

## 移植代码

Rails 的文件和对应的 CyberTrain 文件路径相同，代码行也大多相同。下面是几乎每个文件都需要的改动；完整列表见 [与 Rails 的差异](how-it-works.md#differences-from-rails)。

```ruby app/controllers/articles_controller.rb（节选）
class ArticlesController < ApplicationController
  before_action :set_article, only: [:show, :edit, :update, :destroy]

  def new
    @article = Article.new
  end

  def create
    @article = Article.new(article_params)
    if @article.save
      redirect_to @article, notice: "Article was created."
    else
      render :new, status: :unprocessable_content
    end
  end
end
```

<!-- list: points -->
- 路由：把 `config/routes.rb` 和 `config/routes/` 原样复制过来。gen 画出与 Rails 相同的路径、辅助方法和次序，并指出它不接受的行：`mount`、Rack 应用、Devise 的调用、读取周围变量的 lambda（[路由](requests.md#routing)）。约束的类还要在 `config/app.rb` 中 require。
- 控制器：类的声明行、`def new` 和回调都保持不变，包括它们的块、lambda 和条件；块不能读取周围的局部变量（[回调](requests.md#callbacks)）。concern 放在 `app/controllers/concerns` 中，在构建时展开（[Concern](requests.md#concerns-and-helper_method)）。
- 模型：`ApplicationRecord`、校验、作用域、枚举、回调、属性和 concern 都保持原样；对少数不接受的形式，gen 会指出所在的行（[模型文件](models.md#the-models-file)）。其中有使用自定义类型的 `attribute`。Arel 的 `arel_table`、`find_by_sql` 和 `connection` 也可以使用（[自己编写的 SQL](models.md#sql-of-your-own)）。模块中的模型保留其名字、表和夹具（[模块中的模型与表名](models.md#models-in-modules-and-table-names)）。关联连同其作用域和选项也保持原样，包括 `has_and_belongs_to_many`（[与 Rails 的不同](associations.md#differences-from-rails)）。自己的校验器放在 `app/validators`。针对关联或方法的规则与 Rails 一样读取它；针对没有任何东西回应的名字的规则会让 gen 停下。`where`、`order`、`merge`、查找方法和分批方法保持原来的写法，只有少数形式例外（[会抛出异常的写法](models.md#forms-that-raise)）。`pluck`、`sum`、`maximum`、`group` 和 `having` 也是如此（[聚合](models.md#aggregates)），还有 `map`、`group_by` 等列表的方法（[把记录当作列表](models.md#the-records-as-a-list)）。relation 不保存记录，所以要读两次的 `to_a` 请存入变量；`page` 会收窄它的 relation，请最后调用。`has_secure_password` 和 `generates_token_for` 保持原样（[密码与签名令牌](models.md#passwords-and-signed-tokens)）。
- 异常：`rescue ActiveRecord::RecordNotFound`、`RecordInvalid`、`RecordNotUnique` 等保持原样（[异常](models.md#exceptions)）。对在这里不会被抛出的异常，gen 会指出所在的行。
- 表单对象：带有 `include ActiveModel::Model` 的类在 `app/forms` 或 `app/models` 中保持原样；放在别处的请移到那里（[表单对象](models.md#form-objects)）。
- 迁移：原样复制 `db/migrate`。没有对应写法的操作，例如数组列或应用的模型，会让 `cybertrain db migrate` 停止；应该怎么写，见 [Rails 的迁移](models.md#rails-migrations)。
- 视图：块、lambda、赋值、范围、正则表达式、`local_assigns` 以及带默认值的 `locals:` 注释都保持原样，含义也与 Rails 中相同。视图能调用的内容是一份清单：模型的属性、辅助方法，以及[各类型的方法](template-language.md#per-type-method-table)。常量（`Time.now`、`Post::STATES`）、heredoc、`$1` 和 `begin ... rescue` 要移到辅助方法或控制器中（[模板中不能写的内容](template-language.md#what-a-template-cannot-say)）。内置的辅助方法和表单构建器接受 Rails 的参数并写出相同的 HTML；会抛出异常或有所不同的写法见[链接与按钮](template-language.md#links-and-buttons)和[表单](template-language.md#forms)。你自己的辅助方法若与内置的同名（`j`、`u`、`capture`），gen 会拒绝。
- 资源：目录布局与 Propshaft 和 importmap-rails 相同，用 `cybertrain importmap pin` 代替 `bin/importmap pin`（[资源](assets.md)）。
- 翻译：`config/locales/*.yml` 和 `t(".title")` 保持原有的键（[国际化](i18n.md)）。
- 配置：用 `config/app.rb`、`config/environments/*.rb`（[环境](configuration.md#environments)）和环境变量代替 `config/application.rb` 和 credentials。
- Rake 任务：`lib/tasks/*.rake` 中的 `namespace`、`desc` 和 `task` 行保持不变，`rails runner` 脚本则变成任务。用 `args[:email]` 而不是 `args.email` 读取参数，任务之外的代码只放 `def`、模块和常量，并以 `./<app> user:admin EMAIL` 的形式运行任务（[任务](background-and-operations.md#tasks)）。

移植期间让 `cybertrain server` 一直运行：Ruby 的改动会立即由 CRuby 预览应答；Spinel 无法编译的改动会在页面中显示编译器输出，同时预览继续提供服务（[开发循环](how-it-works.md#the-development-loop)）。

## 比较响应

当移植后的应用给出与 Rails 相同的回答时，移植才算完成。`cybertrain port` 记录 Rails 应用收到的请求，把它们发给 CyberTrain 应用，并列出所有差异。

### 在 Rails 上记录

```shell 终端 — 任意目录
cybertrain port --record ~/src/shop
cd ~/src/shop && CYBERTRAIN_RECORD=first bin/rails server
```

第一条命令在 Rails 应用中写入一个初始化文件；没有 `CYBERTRAIN_RECORD` 时它什么也不做，并且拒绝在生产环境中运行。在浏览器的隐私窗口中打开 3000 端口上的应用，登录，并使用移植后必须保留的每个页面和表单。记录保存在 `tmp/cybertrain_record/first` 中，其中包含第一个请求之前的 SQLite 数据库副本。

<!-- list: points -->
- 响应按原样保存，包括其中显示的个人数据：请用开发数据来记录。Git 会忽略这个目录。
- `filter_parameters` 隐藏的值（例如密码）记录为 `[FILTERED]`，而重放登录需要这些值。把它们写进记录中的 `secrets.json`，如 `{"password": "..."}`；或者启动服务器时再加上 `CYBERTRAIN_RECORD_SECRETS=1`，由它写出这个文件。
- 让服务器以单个进程运行：有多个进程时只有一个会记录，重放会拒绝这样的记录。
- 最后删除 `config/initializers/cybertrain_recorder.rb`。

### 在 CyberTrain 上重放

```shell 终端 — CyberTrain 应用的目录
cybertrain port --compare ~/src/shop/tmp/cybertrain_record/first
```

它在 CRuby 下以测试环境运行应用，使用所记录数据库的副本，并按顺序发送请求，每个请求都处于它被记录的时刻。每次响应都会变化的值（CSRF 令牌、资源摘要、签名 ID）以及含义相同的不同写法视为相等，报告末尾给出它们的数量。报告还会列出从未记录过的路由，以及只记录到重定向或失败的路由。重放中的上传和邮件不会外流，也不会触及应用自己的文件。

在应用中逐一修正差异；导致 500 响应的异常在 `tmp/port-compare.log` 中。决定保留的差异，按报告打印的样子加上理由，写入 `port/accepted.yml`：

```yaml port/accepted.yml
- request: "*"
  difference: header x-xss-protection
  rails: '0'
  cybertrain: ''
  reason: 0 turns off a filter that browsers no longer have
```

没有未说明的差异时，命令以 0 退出。不再匹配任何差异的条目也会导致失败，以免它掩盖下一个差异。`--only '/articles*'` 只比较一部分，适合一次移植一个资源；所有请求仍会发送，因为后面的请求依赖前面的写入。`--full` 打印报告省略的全部内容。

<!-- list: points -->
- 使用 MySQL 时没有数据库副本。请恢复一份记录之前的副本，用 `CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1` 在其上启动应用，并把它的地址传给 `--url`。这时使用的是该应用自己配置的文件和邮件服务器。
- 只复制数据库：Active Storage 保存的文件不会复制。
- 应用设置了 `Cybertrain.url_root` 时，`*_url` 写出的每个链接都以它开头。在其他主机或端口上记录时，它们会不同。
- Rails 因 CSRF 令牌而拒绝的请求不会发送：测试环境不要求令牌。如果你的应用自己处理这种拒绝（`rescue_from`、`:null_session`），请不要把这样的请求录进去。
- WebSocket、事件流、作业、邮件以及脚本在浏览器中的行为都不比较，CSS 和 JavaScript 文件的内容也不比较。请用测试来检查它们（[测试](testing.md)）。
