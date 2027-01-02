---
description: "CyberTrain 应用如何构建与运行：构建时代码生成、解释执行的视图、服务器、经由 FFI 的 SQLite，以及与 Rails 的差异。"
source_sha256: de9867eb2e36dd0e68cc53aefb7ae131d3440d1db0fa9d43b46f1ecf69ac3c4d
---
# 工作原理

本页说明 CyberTrain 应用如何构建和运行：构建时生成的代码、应用 require 的子系统、请求时解释执行的视图、HTTP 服务器、通过 FFI 使用 SQLite 以及开发循环，然后是一张与 Rails 的差异表。首页的[性能一节](site:index.html#performance)把 `cybertrain new` 生成的应用加上文章脚手架，与 Rails 8.1 中同样的脚手架作了对比。测量方法、全部数字以及如何重新测量，见 [docs/benchmark.md](../benchmark.md)。

## 构建时代码生成

`spin run gen`（`bin/gen.rb`）执行 `db/schema.rb` 的 `create_table` DSL 和 `config/routes.rb` 的 `Routes.draw` DSL，以获得表和路由的*数据*。另外，它还对 `app/controllers/**/*.rb` 和 `app/models/**/*.rb` 进行**词法扫描**（用正则表达式，而不是解析器——Spinel 在运行时不提供解析器），查找 `@ivar =` 赋值、回调和 `rescue_from` 及其块、`helper_method`、`layout` 和 `rate_limit` 行、对 concern 的 `include` 以及无参数的 `def`。它以同样的方式扫描 `app/helpers`、`app/components`、`app/jobs`、`app/mailers` 和 `test/`，并读取 `bin/<app>.rb` 中的 `require "cybertrain/..."` 行（[子系统](#subsystems)）。它还给 `app/assets/`、`app/javascript/` 和 `vendor/javascript/` 下的文件加上摘要，把 `config/importmap.rb` 当作文本读取，并用自己的 YAML 读取器读取 `config/locales/` 中的词典。

据此，它在 `gen/` 下写出朴素、易读的 Ruby 代码：

- `gen/models/<name>.rb`：访问器、类型转换、查找方法、由外键推导出的关联；
- `gen/routes.rb`：路由表、分派器、`*_path`/`*_url` 辅助方法；
- `gen/controllers.rb`：每个控制器的 `view_assigns`、`run_callback`、`helper_method` 表和 `controller_layout`；
- `gen/lifted/controllers/**`：给回调传了块或 lambda 的控制器的副本，其中的块换成了方法，加载时用它代替原文件（[回调](requests.md#callbacks)）；
- `gen/concerns.rb` 和 `gen/concerns/**`：插入到每个包含类中的 concern 的 `included` 块，以及清空了这些块的 concern 模块（[Concern](requests.md#concerns-and-helper_method)）；
- `gen/helpers.rb`：把模板中的调用分派到应用的辅助方法模块（[应用的辅助方法](template-language.md#application-helpers)）；
- `gen/components.rb`：每个组件的 `view_assigns` 和方法表，以及从组件名到其类的表（[组件](template-language.md#components)）；
- `gen/jobs.rb`：每个作业类的 `perform_later`、策略和回调；
- `gen/recurring.rb`：存在 `config/recurring.yml` 时，其中的任务；
- `gen/mailers.rb`：每个邮件类的动作（作为类方法）、`with(params)` 和 `view_assigns`（[邮件类](external-services.md#mailer-classes)）；
- `gen/console.rb`：控制台可以按名称引用的模型（[控制台](background-and-operations.md#the-console)）；
- `gen/assets.rb`：带摘要的资源路径和 import map（[资源](assets.md)），带摘要的文件放在 `public/assets/` 中；
- `gen/locales.rb`：应用的词典，存为两个 Hash，供 `I18n.t` 读取（[国际化](i18n.md#dictionaries)）；
- `gen/migrations.rb`；
- `gen/views.rb`：内嵌视图表，除非为部署而构建，否则为空；
- `gen/public.rb`：内嵌的 `public/` 文件表，平时同样为空；
- `gen/app.rb`：`require_relative` 清单；
- `gen/tests.rb` 和 `gen/test/**`：把 `test/` 的所有测试合成一个程序，每个测试类改写成方法，`gen/test/data.rb` 中是表和夹具（[测试应用](testing.md#running-the-tests)）。

`gen/` 要提交，而不是加入 gitignore：`spin build`/`spin test` 没有先运行生成的钩子，所以签入的输出必须已经是可以编译的代码。`cybertrain new` 写出的 CI 工作流运行 `spin run gen -- --check`：它什么也不写，列出每个过时的文件并失败，因此过时的生成代码无法合并。

### 生成器读取什么

gen 把应用的文件当作文本读取，从不运行它们。它在每个文件中寻找下表所列的声明；其余都是普通的 Ruby，由 Spinel 编译，gen 不去处理。注释、String、Regexp 或 heredoc 里的内容都不是声明。

| 位置 | gen 读取的内容 | 能否跨多行 |
| --- | --- | --- |
| `app/controllers/**/*.rb` | 回调及其 skip、`with_options`、`rescue_from`、`helper_method`、`layout`、`rate_limit`、`allow_browser`、`protect_from_forgery`、concern 的 `include`，以及方法中的每个 `@x =`（包括多重赋值的每个目标） | 能，`include` 除外 |
| `app/controllers/**/*.rb` 中由路由以 `agent:` 开放的动作 | 其 `permit` 或 `expect` 中的名字（[gen 拒绝什么](agents.md#what-gen-refuses)） | 是 |
| `app/controllers/concerns`、`app/models/concerns` | 写有包含类声明的 `included do` 块、`class_methods do` 块以及方法 | 与类中相同 |
| `app/models/*.rb` | 关联、`scope`、`enum`、`validates` 及其同类、`attribute`、回调和其他类层级的宏、`class X < Y` 的类，以及不带参数的公开 `def` | 能 |
| `app/models/current.rb` | `attribute` | 能 |
| `app/helpers/**/*.rb` | 公开的 `def` 及其参数 | 参数列表能 |
| `app/components/**/*.rb` | 类定义行（直接继承 `Cybertrain::Component` 或 `ApplicationComponent`）、公开的 `def`、`initialize` 的关键字和 `@x =` | 参数列表能 |
| `app/jobs/**/*.rb`、`app/jobs/concerns` | `perform` 的参数、`queue_as`、`queue_with_priority`、`retry_on`、`discard_on`、`rescue_from`、`limits_concurrency`、回调、concern 的 `include` | 能 |
| `config/recurring.yml` | [周期性任务](background-and-operations.md#configrecurringyml) | 作为 YAML |
| `app/mailers/**/*.rb`、`app/mailers/concerns` | `default`、`layout`、回调、`rescue_from`、`helper_method`、`append_view_path`、concern 的 `include`、public 的 `def` 和 `@x =` | 能 |
| `app/mailboxes/**/*.rb`（使用软件包 [cybertrain-mailbox](external-services.md#receiving-e-mail) 时） | 顶层类中缩进两个空格的 `routing`、`before_processing`、`after_processing` | 不能 |

声明这样书写：

- 在类层级从单独一行的开头写起：不能写在 `;` 之后、`class` 那一行上，也不能写在 `each` 的块里（只有模型的 `validates` 可以）。后面可以带注释。
- 名称直接写成 Symbol：不能用 String、常量、`*NAMES` 或 `%i[...]` 代替。模型的回调还接受 String 和 `*%i[...]`，`validates` 则接受以上所有写法，但 `confirmation:` 和 `acceptance:` 需要把属性名直接写出来。
- 在表中允许的地方，以逗号结尾或让括号保持打开，就可以续到下一行。
- 周围的代码按通常方式缩进。类、模块或方法，gen 以与开始那一行缩进相同的第一个 `end` 作为结尾。
- 一个文件只放一个控制器、一个组件或一个模型；模型直接放在 `app/models` 中，不放在它下面的目录里。不含声明的类可以放在同一个文件中。

```ruby
class PostsController < ApplicationController
  before_action :set_post, # 后面可以带注释
                only: [:show]
  helper_method :page

  def show
    @author, (@first, @last) = summary(@post)
  end

  private def set_post
    @post = Post.find(params[:id])
  end
end
```

遇到其他写法的声明，`spin run gen` 会停下，指出它在哪里以及应该怎么写：

```text
app/controllers/posts_controller.rb:4: helper_method takes the methods' names as Symbols: helper_method :name, :other
app/models/post.rb:9: gen reads scope only at the start of a line of its own in the class body
```

有些 Ruby 是合法的，但含义超出了 gen 能看到的范围。下列情况 gen 不会报告：

- `if` 里面的声明，或后面带 `if` 的声明，无论条件如何都会被读取。
- `def` 之后的 `private :name` 不会对视图隐藏该方法；`private def name` 或写在上面一行的 `private` 会。
- 不经过对 `@x` 的赋值而设置的实例变量（`instance_variable_set`、`attr_writer`）不会传到视图。
- 在你自己的类方法中调用 `helper_method` 或 `layout` 不起任何作用。

声明或模板中写到的名字是否存在（控制器回调的方法、路由的动作、局部模板、辅助方法、翻译），gen 不检查。`cybertrain check` 会检查，并且在每次构建和测试之前运行（[检查应用](check.md)）。

## 子系统

Spinel 会分析程序 require 的每个文件，而这种对整个程序的分析占了每次构建的大部分时间。所以应用可能用不到的框架部分是分开的，由 `bin/<app>.rb` 指明应用用到哪些，就像 Rails 的 `config/application.rb` 列出 railtie 一样：

| 行 | 加载的内容 |
| --- | --- |
| `require "cybertrain/core"` | HTTP、路由、控制器、模型、视图与辅助方法（包括 `turbo_frame_tag`、`dom_id`、`render turbo_stream:` 和 `format.turbo_stream`）、资源、会话、CSRF、CSP、控制台、`db` 与 `migrate` |
| `require "cybertrain/jobs"` | `Job` 与作业类、`Scheduler`（`every`、`cron`）、`worker` 角色、`jobs` 命令和作业页面 |
| `require "cybertrain/streams"` | `Stream.broadcast_*`、流端点（SSE 与 WebSocket）、`Controller#turbo_stream`，以及辅助方法 `turbo_stream_from`、`turbo_stream`、`signed_stream_name` 和 `stream_source_path`；来自软件包 [cybertrain-hotwire](realtime.md#adding-the-package) |
| `require "cybertrain/feeds"` | `Background`、`feeds` 角色及其健康检查；`require "cybertrain/websocket"`（`WebSocket.subscribe`）会加载它 |
| `require "cybertrain/mailer"` | `Mailer.deliver`，通过 `starttls`（默认）、`tls` 或 `none` 发送；会链接系统的 libssl |
| `require "cybertrain/mailer/later"` | `Mailer.deliver_later`；同时加载邮件发送器和作业 |
| `require "cybertrain/cache"` | `Cache` |
| `require "cybertrain/rate_limit"` | 控制器中的 `rate_limit`；同时加载缓存 |
| `require "cybertrain/agent"` | 供 AI 代理和其他程序使用的访问令牌、`/mcp` 上的 MCP 服务器，以及 `/openapi.json`（[AI 代理与其他程序](agents.md)）；加载 `rate_limit` 和缓存；来自软件包 [cybertrain-agent](agents.md#setting-it-up) |
| `require "cybertrain/telemetry"` | 遥测发送器：`CYBERTRAIN_TELEMETRY_DSN` 把每个错误报告发送到接受 envelope 协议的收集器（GlitchTip，或与 Sentry 兼容的服务）（[错误报告](logs-and-errors.md#error-reporting)）；加载 `HttpClient` 和 TLS。只写在 `bin/<app>.rb` 中 |
| `require "cybertrain"` | 以上除 `cybertrain/streams` 和 `cybertrain/agent` 之外所有的行（因此也通过遥测发送器加载 `HttpClient` 和 TLS）；`cybertrain/websocket` 和 `cybertrain/sse` 仍需各写一行 |

每一行都写在 `require "cybertrain/core"` 之后（`cybertrain/jobs` 和 `cybertrain/feeds` 会自己加载核心，其他行不会），行的顺序无关紧要：框架按自己的固定顺序启动和停止各子系统。在一个用脚手架生成的应用上，只用核心时编译 4,085 个方法而不是 5,301 个，分析用 95 秒而不是 148 秒；完整构建用 183 秒而不是 261 秒，修改一次控制器约 114 秒而不是约 172 秒（[docs/performance-next.md](../performance-next.md)）。较大的数字是 `require "cybertrain"` 还加载流时测得的。

`cybertrain new` 在 `bin/<app>.rb` 和 `bin/db.rb`（它加载 `config/app.rb`，所以需要相同的行）中写入 `require "cybertrain/core"`，并在它下面为每个子系统写一行注释掉的 require：在两个文件中取消注释你用到的行，想让某个子系统不参与构建时再把它注释掉。`cybertrain generate job` 在两者中取消注释 `require "cybertrain/jobs"`，`generate mailer` 取消注释 `cybertrain/mailer` 和 `cybertrain/mailer/later`，软件包 cybertrain-authentication 自带的 `generate authentication` 取消注释其代码用到的四行（`cybertrain/jobs`、`cybertrain/mailer`、`cybertrain/mailer/later` 和 `cybertrain/rate_limit`：作业页面、用 `deliver_later` 发送的邮件、有速率限制的登录）；软件包 cybertrain-hotwire 自带的 `generate hotwire` 取消注释 `cybertrain/streams`，cybertrain-agent 自带的 `generate agent_tokens` 取消注释 `cybertrain/agent`；其余的行由你自己取消注释。如果文件里没有这些注释行（0.7.0 之前创建的应用），生成器会添加所需的行。用 `cybertrain new --database=mysql` 创建的应用改为 require `cybertrain/mysql`，它会加载框架的所有子系统，所以只有 `generate hotwire` 和 `generate agent_tokens` 会向它添加一行（[配置中的“MySQL”](configuration.md#mysql)）。`bin/<app>.rb` 中有 `require "cybertrain"` 的应用加载的内容相同；把这一行换成核心加上用到的行，构建就会变快。

`cybertrain/net/tls` 是 `HttpClient` 和 `WebSocket` 的 TLS 层，它不在这张表里，也没有哪个生成器会添加它。`require "cybertrain"` 会加载它；基于 `cybertrain/core` 的应用如果打开 `https://` 或 `wss://` 的 URL，就要自己把这一行加到 `bin/<app>.rb` 中（邮件发送器不需要它）（[发送电子邮件](external-services.md#sending-e-mail)）。

缺少一行时会发生什么：

<!-- list: points -->
- 引用了缺失子系统的 Ruby 代码（`ReportJob.perform_later`、`Cybertrain::Stream.broadcast_append_to`、`Cybertrain::Mailer.deliver`）可以编译，执行到时抛出 `NameError`；编译器还会打印 `warning: uninitialized constant Cybertrain::Cache: defined nowhere in the program (raises NameError when reached)`。两者都会指出常量，上表给出对应的行。
- 调用子系统辅助方法的视图会让 `spin run gen`（以及 `spin run gen -- --check`）以退出状态 1 停止：`app/views/articles/show.html.erb:3: turbo_stream_from needs require "cybertrain/streams" in bin/blog.rb, from the package cybertrain-hotwire (cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.2.0)`。如果模板仍被渲染，会抛出 `undefined helper 'turbo_stream_from'`。控制器中的 `rate_limit` 行缺少 `cybertrain/rate_limit` 时，也会同样让 gen 停止；`bin/gen.rb` 缺少相应软件包的那一行时，带 `agent:` 的路由（[gen 拒绝什么](agents.md#what-gen-refuses)）和 mailbox（[接收电子邮件](external-services.md#receiving-e-mail)）也是如此。
- `./<app> worker`、`./<app> jobs` 和 `./<app> feeds` 会打印例如 `the worker role needs require "cybertrain/jobs" in bin/<app>.rb`，并以 1 退出。
- `/up` 只报告已加载的部分：没有作业就不检查 worker 是否停滞，没有 feed 就不检查 feed 是否停滞。
- 设置了 DSN 却没有遥测发送器的那一行，会拒绝启动：`error: CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: add require "cybertrain/telemetry" to bin/<app>.rb`。错误报告器本身、它的订阅者以及日志的请求 ID 都在核心中。

gen 把 `bin/<app>.rb` 当作文本读取，只看其中字面写出的 `require "cybertrain"` 和 `require "cybertrain/..."` 行：把它们移到 `bin/<app>.rb` 用 `require_relative` 加载的文件里，gen 就会拒绝本来能用的辅助方法。请把它们留在 `bin/<app>.rb` 中。

没有作业时，缓存自己清除过期的行：进程的第一次写入，以及每过 `cache_prune_interval` 后的第一次写入，最多删除一千行。有作业时，由计划任务 `"cybertrain cache prune"` 完成（[缓存存储](background-and-operations.md#the-cache-store)）。

有三种情况 gen 不会发现：`spin.toml` 中没有软件包却写了 `require "cybertrain/streams"` 或 `require "cybertrain/agent"`，编译器会停下；没有 `cybertrain/jobs` 时在 `config/routes.rb` 中写了 `jobs_page` 行，会成为生成的控制器的编译错误，而不是 gen 的提示；`retry_on` 或 `discard_on` 引用了 `Cybertrain::Mailer` 错误的作业，会让生成的 `gen/app.rb` 自己 require `cybertrain/mailer`。

测试也按这些行裁剪：`cybertrain test` 运行的程序（`gen/tests.rb`）require `bin/<app>.rb` 所 require 的内容，以及这些子系统的测试辅助方法（`perform_enqueued_jobs`、`assert_emails`、`assert_broadcasts`、`Test::TelemetryReceiver`）。测试执行到引用了某个子系统却没有其 require 行的代码时会失败，而缺少相应行的测试辅助方法会被点名拒绝（[运行测试](testing.md#running-the-tests)）。

## 视图是解释执行的

`app/views/**/*.html.erb` 文件看起来像 Rails 的 ERB，但在请求时被解析为 AST，然后由一个遍历树的解释器执行。Spinel 没有 `eval`，所以这是一套封闭的语法（字面量、`@ivar`/局部变量查找、对局部变量的赋值、通过按类型固定的分派表进行的调用、`if`/`unless`/`case`、`each`/`each_with_index`/`each_slice` 循环、传给一组固定的 Array 和 Hash 方法、`tag` 构建器以及辅助方法的块），而不是真正的 Ruby。完整的语法、辅助方法和缺失功能见[模板语言参考](template-language.md)。

源代码来自哪里取决于模式：

- 在开发（和测试）模式下，引擎从磁盘读取 `app/views/`，并且在开发模式下，模板改动后会重新解析，所以修改视图无需重新构建。
- `cybertrain build` 会运行 `./build/bin/gen --embed-views --embed-public`，为那一次 `spin build` 把每个模板的源代码作为字符串表写入 `gen/views.rb`，然后再次运行 `./build/bin/gen`，恢复已提交的空表（只有当 gen 的某个源文件变了时，才会先用 `SPIN_DEBUG=1 spin build gen` 构建 gen；`gen/views.rb` 不是它的源文件）。
- 生产环境的二进制文件只渲染这张表（每个模板解析一次），表为空时拒绝启动（`error: views are not embedded in this binary`）。
- `--embed-public` 以同样的方式把 `public/` 的文件写入 `gen/public.rb`。二进制文件先从这张表提供文件，表中没有的再从磁盘上的 `public/` 提供，所以在装有它所链接的共享库的机器上，只需部署这一个二进制文件（[静态二进制文件](#static-binaries)则不需要任何共享库）。修改已嵌入文件在磁盘上的副本，在下次构建之前不会有任何效果。`public/` 中指向目录的符号链接不会被嵌入：构建会为它输出一行 `skipped`，其中的文件只从磁盘提供。`cybertrain build --no-embed-public` 把整个 `public/` 留在磁盘上。

## 静态二进制文件

普通的 `cybertrain build` 构建出的二进制文件使用运行它的机器上的 SQLite、OpenSSL、zlib 和 C 库。加上 `--static` 后，这些库都包含在二进制文件里，不再需要任何共享库（在 macOS 上只使用系统自带的库）：

```shell 终端 — 在应用目录中
cybertrain build --static
```

- **运行环境：** 可在与构建机器相同的操作系统和 CPU 上运行，也可以在您指定的操作系统和 CPU 上运行（[为其他系统构建](#building-for-another-system)）。在 Linux 上不限发行版：已经在 Ubuntu、Debian 12 和 Alpine 3.20 镜像，以及不含其他任何内容的镜像中运行过。在 macOS 上，它只使用每台 Mac 都有的库。
- **安全修复：** 服务器的发行版安装的 OpenSSL 或 SQLite 修复不会进入静态二进制文件。只有使用固定了修复版本的 CyberTrain 发布版本重新构建，修复才能到达服务器。普通构建则只需更新服务器上的软件包。
- **首次构建**会下载 C 编译器和各个库的源码，并在 `~/.cybertrain/static` 下构建，需要几分钟，还需要 `git`、`make`、`curl`、`perl` 和 `unzip`。固定了其他版本的 CyberTrain 发布版本会另外安装一份，并列出旧的副本，旧副本可以删除。
- **CA 证书**仍然来自所在的机器，用于访问 `https` URL、发送邮件以及其他对外的 TLS 连接。二进制文件会在各 Linux 发行版和 macOS 存放证书的位置查找。如果镜像中没有证书，请安装 `ca-certificates`，或用 `SSL_CERT_FILE` 指定一个证书文件。
- **时区：** 使用 UTC 以外的时区时，仍然需要机器上的时区文件 `/usr/share/zoneinfo`（`tzdata` 软件包）。
- **图片变体**在 Linux 上无法使用，因为那里的静态二进制文件不能加载 libvips。处理变体会抛出 `Cybertrain::Storage::Error`。
- **内存分配：** 在 Linux 上，当多个线程同时大量分配内存时，比普通构建慢。小型应用的页面则几乎同样快，而且占用的内存更少。
- **主机名和用户**在 Linux 上只在 `/etc/hosts`、`/etc/resolv.conf` 中的 DNS 服务器和 `/etc/passwd` 中查找。二进制文件不读取 `/etc/nsswitch.conf`，因此找不到来自 mDNS 的名称（`.local`）或来自 LDAP 的用户。
- **构建前就会拒绝的应用：** `spin.toml` 中有 `allocator = "jemalloc"` 的应用、使用 C 扩展包的应用，以及使用 `require "ffi"` 的应用。

`./<app> licenses` 会打印二进制文件所含软件的许可证。把二进制文件交给他人时，必须附上这些许可证。您自己添加的包的许可证不在其中。

## 为其他系统构建

`--target` 为与您的机器不同的操作系统和 CPU 构建静态二进制文件：

```shell 终端 — 在应用目录中
cybertrain build --target=linux-arm64
```

| `--target=` | 运行环境 |
| --- | --- |
| `linux-x86_64` | x86_64 上的 Linux，不限发行版 |
| `linux-arm64` | arm64 上的 Linux，不限发行版 |
| `macos-arm64` | Apple 芯片上的 macOS 13 或更高版本 |
| `macos-x86_64` | Intel 上的 macOS 13 或更高版本 |

生成的二进制文件是 `dist/<app>-linux-arm64`：文件名以目标结尾，所以多个目标的二进制文件可以并排存放。它只有一个文件，复制到另一台机器上即可运行。关于[静态二进制文件](#static-binaries)的所有说明对它同样适用。

- **可以在哪里构建：** 在 x86_64 或 arm64 的 Linux 和 macOS 上，四个目标都可以构建。Mac 需要 Xcode 的命令行工具。
- **每个目标的首次构建**会为该目标编译各个库，需要几分钟。C 编译器只下载一次，供所有目标使用。
- **在 Mac 上：** 用浏览器下载的文件，要等用户在“系统设置”的“隐私与安全性”中允许之后才能启动，因为该二进制文件没有用 Apple 开发者证书签名，也没有经过公证。用 `scp` 或 `curl` 复制的文件可以直接启动。
- **Windows** 目前还不是可用的目标，因为框架没有在 Windows 上测试过。在 Windows 上，请在 WSL2 中运行 Linux 的二进制文件。

## 在用户自己的电脑上运行的应用

加上 `--desktop`，应用会构建成一个程序，由收到它的人在自己的机器上启动，不需要安装或设置任何东西：

```shell 终端 — 在应用目录中
cybertrain build --desktop --target=macos-arm64
```

不加 `--target` 时，它适用于与你的机器同类的机器。要交给用户的只有一个文件：

| 适用于 | 文件 | 用户如何启动 |
| --- | --- | --- |
| Linux | `dist/<app>-desktop-linux-x86_64` | 赋予执行权限（`chmod +x`），然后运行它 |
| macOS | `dist/<app>-desktop-macos-arm64.tar.gz` | 打开它，再打开 `<app>.app` |

不带命令启动时，程序会：

1. 创建一个只有该用户能读取的数据目录：macOS 上是 `~/Library/Application Support/<app>`，Linux 上是 `~/.local/share/<app>`（设置了 `$XDG_DATA_HOME` 时在其下）。数据库、上传的文件，以及 cookie 和加密列的密钥都在其中；
2. 创建数据库；如果新版本带来了迁移，则先把数据库复制到该目录的 `backups/` 中，再运行迁移。保留最近的五份副本；更新失败时，会保留更新之前的那份副本；
3. 在 127.0.0.1 的一个空闲端口上监听，其他机器无法访问；下次启动时，如果同一端口仍空闲，就继续使用它；
4. 打开浏览器。

在它运行时再次启动，只会在浏览器中打开正在运行的那一个。如果文件与正在运行的不是同一次构建（例如新版本），它会停止正在运行的那一个并取而代之。旧版本会拒绝已由新版本迁移过的数据。

浏览器打开 `/`。要指定其他页面，请写在 `bin/<app>.rb` 的最后一行之前；代码块中可以查询数据库：

```ruby bin/shop.rb
Cybertrain::Desktop.first_page { User.all.exists? ? "/" : "/setup?token=#{SetupController.setup_token}" }
```

- **退出：** 程序没有自己的窗口或菜单。请在应用中提供一个按钮，让它的动作调用 `Cybertrain::Desktop.quit`，并在 `Cybertrain::Desktop.active?` 时显示它。在终端中可以用 `./<app> --stop` 停止它。
- **选项**写在命令之前：`--data-dir DIR` 把数据放在另一个目录，`--no-browser` 不打开浏览器。`./<app> db status` 和应用的任务使用同一份数据。
- **环境变量中的设置**（`PORT`、`CYBERTRAIN_DATABASE` 等）仍然有效。由于地址是明文 `http`，`force_ssl` 和 `session_secure` 会关闭。
- **同一台电脑上的其他账户**也能访问这个地址，并且能在进程列表中看到浏览器打开的地址（包括其中的令牌）。如果数据是私密的，请保留登录，并让首个页面的令牌只能使用一次。
- **在 Mac 上，** 程序把日志写入数据目录中的 `log/server.log`，无法启动时会显示对话框。上文关于用浏览器下载的文件的说明，同样适用于这个归档文件。`<app>.app` 带有临时（ad hoc）签名，其中没有开发者的名字；如果你有 Developer ID，请用 `codesign` 重新签名。
- **仅支持 SQLite：** 使用 MySQL 的应用在构建之前就会被拒绝。

## HTTP 服务器

`Cybertrain::Server` 是纯 Ruby 实现的 HTTP/1.1，以及明文 TCP 上的 HTTP/2（基于先验知识的 h2c，同一端口）：`TCPServer#accept` 加上每个连接一个 Spinel 绿色线程（M:N 调度，没有 GVL），带类型的 `Request`/`Response`，没有 Rack 层。TLS 以及面向浏览器的 HTTP/2 交给反向代理处理。`SPINEL_WORKERS` 默认为 `1`——实验发现，对于这种 I/O 密集型、100 个并发连接的场景，这样更快且不会卡顿。

服务器调用一个 `HttpHandler`（`call(request) -> Response`）；`ContextHandler` 把它与中间件栈连接起来。HTTP 层是一个独立的库 [spinel-http](https://github.com/saeki-mototsune/spinel-http)，它不加载框架的任何部分；spin 把它作为框架的依赖一起获取。它的类保留 `Cybertrain::` 的名字：`Cybertrain::Server` 就是 `SpinelHttp::Server`，一个类有两个名字，它的 `name` 返回 `"SpinelHttp::Server"`。

## 通过 FFI 使用 SQLite

模型直接通过 Spinel 的 `ffi_func`/`ffi_lib` 与 SQLite 通信——没有 C 扩展，也没有 gem。条件中的值和模型写入的行中的值使用绑定参数，从不插值到 SQL 文本中。SQLite 是默认适配器；另一个是 MySQL 8.0，在构建应用时选定（[MySQL](models.md#mysql)）。

一个连接池（`SizedQueue`，默认 4 个连接）分发连接，这些连接带有：

- WAL，以及 `synchronous = NORMAL`：WAL 在检查点时同步，而不是每次提交都同步，因此进程崩溃不会丢失任何数据，但断电或操作系统崩溃可能丢失上一次检查点之后的提交（文件仍保持一致）；
- 约五秒的忙等待超时。等待在 SQLite 调用内部由 C 完成，在 Spinel 的 offload 线程上（而不是在 worker 上）每 100 µs 重试一次，因此即使只有一个 worker，持有锁的连接也能继续运行。在 WAL 模式下，等待每一毫秒交还一次 offload 线程再继续，所以持锁者的下一条语句不会排在它后面。超过一秒的等待会记录一条警告，写出正在等待的语句和连接池中打开的事务（其线程、已持续时间和最后一条语句）；
- 最多 64 条缓存的预编译语句；
- 开启的外键。

事务如何取出其中一个连接，以及在它上面运行什么：[事务](models.md#transactions)。

## 开发循环

在 `development` 模式下（默认的 `CYBERTRAIN_ENV`，`cybertrain build` 构建的二进制文件除外），`cybertrain server` 是一个监管进程。它运行在 CRuby 上，也就是运行 `cybertrain` 命令的那个 Ruby，自己持有监听套接字，并在上面一次只运行一个子进程：改动之后立刻是 CRuby 上的应用，等 Spinel 在后台构建完成后则是编译好的二进制文件。Ruby 的修改会立即由 CRuby 预览响应（在 examples/blog 上约一秒；`script/preview-e2e` 超过 1.5 秒即判失败），随后编译好的程序会接管端口，你什么都不用做。

启动时，监管进程用 CRuby 运行 gen（`ruby bin/gen.rb`，写出的 `gen/` 与 `spin run gen` 相同），用 CRuby 启动应用（`ruby -r cybertrain/preview bin/NAME.rb`），并开始构建。两者都由 `PATH` 上的 `ruby` 运行，也就是 `cybertrain doctor` 检查能否加载 `fiddle` 的那个 Ruby，它可能与运行 `cybertrain` 命令的 Ruby 不是同一个。预览通过 Ruby 的 `fiddle` 之上的一层垫片为框架提供 FFI（SQLite、zlib），这层垫片把二进制文件所用的同一份 C 代码一次性编译到 `tmp/cybertrain-dev/ffi/`。第一次构建是 `spin build NAME`，所以自二进制文件构建以来没有改动过的应用什么都不编译，二进制文件在一秒内就开始响应。当二进制文件比某个 Ruby 文件旧时的第一次构建，以及之后的每一次构建，都是 `spin build NAME -- --incremental`：Spinel 的增量构建，只重新编译这次编辑改动了的 C 单元。不支持 `--incremental` 的 Spinel 版本会拒绝这个参数，此时构建不带它进行。输出写入 `tmp/rebuild.log`。

监管进程每秒十次轮询 `app/**/*.rb`、`config/**/*.rb`、`db/schema.rb`、`gen/**/*.rb`、词典（`config/locales/**/*.yml`）以及资源的根（`app/assets/**`、`app/javascript/**`、`vendor/javascript/**`）。视图被排除在外（两种运行时都会从磁盘重新读取它们），`gen/views.rb` 也被排除，它在开发模式下为空。发生改动时，会取消正在进行的构建，用 CRuby 运行 gen，把子进程换成新的 CRuby 子进程，并开始新的构建。当构建成功且期间没有新的改动时，监管进程停止 CRuby 子进程，并在同一个套接字上启动 `build/bin/NAME`：先停止，再启动，期间套接字一直保持打开，因此切换过程中到来的请求会稍等片刻再得到响应。不会拒绝任何请求。

应用的每个响应都带有 `X-Cybertrain-Runtime: cruby` 或 `spinel`，每个 HTML 页面的右下角都有一行不起眼的文字：

- `CRuby preview · Spinel building…`：构建进行中时由 CRuby 渲染了这个页面。
- `Spinel ready — reload`：现在由编译好的二进制文件响应；重新加载即可看到它的页面。
- `CRuby preview · Spinel build failed`：CRuby 继续响应，页面以横幅显示编译器输出。
- `CRuby preview · Spinel binary failed`：二进制文件没有启动，或者已经退出；CRuby 重新响应，横幅显示二进制文件报告的内容，下一次改动会重新构建并再次尝试它。
- `Spinel`：由编译好的二进制文件渲染了这个页面。
- `Source changed — reload`：页面渲染之后有文件发生了改动。
- `CRuby preview`：由 CRuby 渲染了这个页面，且以上情况都不适用。

这一行会自己保持最新；应用的页面从不自动重新加载，所以正在填写的表单不会丢失。当 gen 失败，或应用无法在 CRuby 上启动（例如 `SyntaxError`）时，监管进程自己用 503 页面响应每个请求，页面显示错误以及它在等待什么；这个属于监管进程自己的页面每 2 秒自动重新加载一次，直到有子进程能够响应，保存修正错误的文件后应用就会回来。`cybertrain build` 持有 `tmp/cybertrain-build.lock` 期间，不会重新生成也不会重启；锁消失后服务器会自己跟上。监管进程把它的文件放在 `tmp/cybertrain-dev/`；每个应用只运行一个，Ctrl-C 会停止构建、子进程和服务器。

预览看不到的东西：

- 代码能否编译。后台构建结束时会告诉你。
- [spikes/NOTES.md](../../spikes/NOTES.md) 中记录的运行时差异（异常的继承关系、套接字上 String 的编码、收窄后的 Float 上的 `Float#round` 等）。它们在二进制文件开始响应后才会出现。
- 时序和并发：CRuby 有 GVL 和操作系统线程，`SPINEL_WORKERS` 对它没有意义。

后台工作（作业、调度器、流的轮询器、WebSocket 订阅源）在正在响应的那个子进程中运行，所以一次编辑会让它们重启两次，先进入 CRuby，再进入二进制文件，Server-Sent Events 和 WebSocket 客户端也会重连两次。在预览中能用的页面，只有当二进制文件也能提供它时才算完成，并且只有编译后的测试（`cybertrain test --compiled`）才算数。

`cybertrain server --spinel` 则运行编译版的循环，直接输入的 `spin run NAME` 和 `spin install` 构建的原生 CLI 也是如此：先 `./build/bin/gen`（只有当它的某个源文件变了时，才先用 `SPIN_DEBUG=1 spin build gen` 构建它）；若有 Ruby 文件比 `build/bin/NAME` 新，则运行 `spin build NAME -- --incremental`；再 `spin run NAME`。二进制文件自己每半秒轮询同样的文件，发生改动时在后台运行 `SPIN_DEBUG=1 spin run gen && spin build NAME -- --incremental`，成功后停止监听并等待进行中的请求完成，然后在同一端口和 PID 上 `execv` 新的二进制文件。构建失败时继续用旧的二进制文件提供服务，并在 HTML 响应上以横幅显示编译器输出（下载（`Content-Disposition: attachment`）和应用已编码的响应体（`Content-Encoding`）除外），`cybertrain build` 持有它的锁期间会跳过重新构建。

CLI 和这个循环以 spin 的调试模式（`SPIN_DEBUG=1`，`-O0`）构建 gen，CLI 还以同样的模式构建 `bin/db.rb`：它们只运行几毫秒，而 gen 的编译时间只是 `-O2` 时的一小部分。应用本身始终是发布构建。

gen 也从 `config/routes.rb` 和 `db/schema.rb` 编译，所以修改路由或执行迁移会让它的二进制文件过时，重新编译需要几分钟。如果有 Fluxpinel（Spinel 的 Ruby 解释器：`CYBERTRAIN_FLUXPINEL`、`PATH` 上 `spinel` 旁边的那个，或 `cybertrain setup --fluxpinel` 安装的副本），过时的 gen 不会重新编译：CLI 改为运行 `fluxpinel -I... bin/gen.rb`，几秒内写出相同的文件，`cybertrain server` 也把这条命令交给二进制文件的重新构建。没有 Fluxpinel 时，由 `PATH` 上的 `ruby`（3.2 或更高版本）以同样的方式运行。仍然新鲜的 gen 二进制文件则直接运行。过时的 `bin/db.rb` 也由这个 `ruby` 运行（前提是它能加载 `fiddle`），不用 Fluxpinel。`CYBERTRAIN_GEN=compiled` 可以关闭此行为：此时会编译 gen 和 db，和两者都没有的机器上一样。

预览无法运行时，`cybertrain server` 会输出一行以 `preview unavailable:` 开头的信息，然后运行编译版的循环。这一行给出以下情况中最先成立的一个：

- `CYBERTRAIN_ENV` 指定了 `development` 以外的环境；
- 应用的框架比预览旧（缺少 `cybertrain/preview.rb` 或 `cybertrain/dev/supervision.rb`）；
- `PATH` 上没有 `ruby`；
- 那个 `ruby` 无法启动、10 秒内没有响应，或无法加载 `fiddle`（`cybertrain doctor` 会检查）。

这些在生产环境中都不会加载。

## 与 Rails 的差异

各行按领域排列：先是命令、工具和开发循环，然后是控制器和路由、模型、视图和资源、应用用到的服务，最后是运维。如何把应用迁移过来、每个文件需要怎样改写，见 [从 Rails 迁移](migrating-from-rails.md)。

<!-- table: cmp -->
| Rails | CyberTrain |
| --- | --- |
| `rails console`、`rails dbconsole` | `./<app> console` 在模型上求值模板的表达式语言（Spinel 没有 `eval`，所以不是 Ruby）；`./<app> dbconsole` 打开 `sqlite3`（MySQL 上为 `mysql`）（[控制台](background-and-operations.md#the-console)）；开发时 `cybertrain console` 是由 Fluxpinel 运行的 IRB（[开发环境中的 Ruby 控制台](background-and-operations.md#a-ruby-console-in-development)） |
| `rails runner`、`lib/tasks/*.rake` | 用 Rake 的 DSL（`namespace`、`desc`、`task`）编写的 `lib/tasks/*.rake`，编译进二进制文件：`./<app> ns:name ARGS` 在连接好数据库的情况下运行任务（[任务](background-and-operations.md#tasks)） |
| `config/application.rb` require 应用用到的 railtie | `bin/<app>.rb` 和 `bin/db.rb` require `cybertrain/core` 以及应用用到的[子系统](#subsystems)；`require "cybertrain"` 是除 Turbo Streams 和代理访问之外的全部 |
| 修改代码，正在运行的应用会自动采用 | Ruby 的改动立即通过 CRuby 预览生效；构建完成后，编译好的二进制文件接管端口（`cybertrain server`） |
| 修改视图，无需重新加载 | 相同——开发时视图在每次请求时从磁盘解析 |
| Rack、它的中间件，以及 `Gemfile` 中的任意 gem | 不兼容 Rack；一小组固定的中间件；Spinel 自己的 `spin-index`，仅限能在其 Ruby 子集下编译的内容 |
| minitest / RSpec | Rails 风格的测试类（`ActiveSupport::TestCase`、`ActionDispatch::IntegrationTest`、`ViewComponent::TestCase`）和夹具，`spin run gen` 把它们改写成一个程序，`cybertrain test` 用 CRuby 运行它，`cybertrain test --compiled` 编译后运行；基于反射的运行器无法在提前编译下工作（[测试应用](testing.md)） |
| 异常时的完整回溯 | 类名、消息、raise 的位置（`file:line:in 'Class#method'`）、请求行、模板名和行号——Spinel 的发布构建只保留 raise 位置的一帧，内置方法自身的错误（`nil.foo`）则没有 |
| `before_action`、`rescue_from`、`layout -> { }` | 相同，块和 lambda 以控制器自身的身份运行；读取周围局部变量的会被拒绝（[回调](requests.md#callbacks)） |
| 带回调、校验、scope 和枚举的 `class Article < ApplicationRecord` | 相同，由 `spin run gen` 按 Rails 的写法读取（[模型文件](models.md#the-models-file)）；读不了的声明会被拒绝，并给出所在的行。用到记录的块或 lambda 会成为方法，所以读取周围局部变量的会被拒绝（[回调](models.md#callbacks)） |
| 在运行时包含的 `ActiveSupport::Concern` | `app/controllers/concerns` 和 `app/models/concerns` 中的 concern 由 `spin run gen` 展开到包含它们的类中；`include` 指向 concern，模型 concern 的 `class_methods` 方法名不能是该模型的 scope，也不能是每个模型都有的类方法（[Concern](requests.md#concerns-and-helper_method)） |
| `config/routes.rb` | 同一个文件，路径、辅助方法和次序也相同：嵌套块、`draw`、`match`、可选的段和与文本相邻的段、`direct`、`redirect` 的块（[路由](requests.md#routing)） |
| `resource :session` | 同样是 `SessionsController` 上的六个动作；块可以添加成员路由和嵌套资源（[路由](requests.md#routing)） |
| 先 `get "/x"` 再 `post "/x"` | 两者都可以：第二条路由推导出的名称已被占用，所以它没有名称，与 Rails 相同；重复的 `as:` 仍然是错误 |
| `namespace`、`scope`、格式与 `respond_to` | 相同（[路由](requests.md#routing)、[格式](requests.md#formats-and-respond_to)）；JSON 用 `render json:` 返回（没有 jbuilder 模板） |
| `constraints`、glob 段、`mount` | 以模式、请求的值、lambda、类或写在调用中的对象为约束，以及 glob 段；段在解码后比较（[glob 与约束](requests.md#globs-and-constraints)）。没有 Rack，所以没有 `mount` |
| Rack 对 gzip 压缩的请求体保持原样 | 以 `Content-Encoding: gzip` 发送的请求体通过 `request.decoded_body` 获取，在 10 MiB 的上限内解压；损坏或过大的请求体返回 400；`request.body` 仍然是发送时的原样（[查询字符串与请求体](requests.md#query-strings-and-bodies)） |
| 签名和加密的 cookie 可保存任何 JSON 值及其到期时间 | 它们保存一个 String，到期只由浏览器执行（[Cookie 与会话](requests.md#cookies-and-the-session)） |
| `config.filter_parameters += [:passw, /\Apin\z/, ->(k, v) { ... }]` | `config.filter_parameters` 是一个 String 数组，按子串不区分大小写地匹配（不支持正则表达式或 lambda）；它作用于请求日志和开发时的错误页面（[过滤的参数](configuration.md#configuration-and-environment-variables)） |
| 多种数据库适配器 | 通过 FFI 的 SQLite，或通过框架自带客户端的 MySQL 8.0；每次构建一种，由 `bin/NAME.rb` require 的入口决定（[MySQL](models.md#mysql)） |
| `Article.transaction { ... }` 返回块的值；`raise ActiveRecord::Rollback`；`requires_new: true` 保存点 | 相同；块会得到连接（[事务](models.md#transactions)） |
| `ActiveRecord::RecordNotFound`、`RecordNotUnique` 等异常 | CyberTrain 的类的别名；在这里不会被抛出的 Rails 名称会被拒绝（[异常](models.md#exceptions)） |
| 在普通类上写 `include ActiveModel::Model` 及同类模块 | 相同，用于 `app/forms` 或 `app/models` 中的类，由 `spin run gen` 读取（[表单对象](models.md#form-objects)） |
| `class X < ActiveRecord::Migration[8.0]` | 相同，从 4.2 到 8.2；PostgreSQL 的类型、索引和扩展以及应用的模型会被拒绝（[Rails 的迁移](models.md#rails-migrations)） |
| `has_many :through`、枚举、STI、多态关联 | STI 是以表的 `type` 列区分的模型子类（[单表继承](associations.md#single-table-inheritance)）；枚举写作 `enum :role, %i[...]`，支持 Rails 的选项（[枚举](models.md#enums)）；`has_many`、`has_one` 和 `belongs_to` 来自外键或声明，支持 Rails 的选项和作用域、可经由中间模型写入的 `has_many ... through:`、只读的 `has_one ... through:`、`has_and_belongs_to_many`、`delegated_type`、多态的 `belongs_to ... polymorphic: true` 与 `has_many ... as:`，以及嵌套的 `includes`（[关联](associations.md)、[不同之处](associations.md#differences-from-rails)） |
| `pluck(:a)`、`maximum(:a)`、`group(:a).sum(:b)`、`having` | 相同（[聚合](models.md#aggregates)、[分组](models.md#groups-group-and-having)）；另有写明类型的读取方法 `pluck_int`、`sum_float_by`（[带类型的读取方法](models.md#typed-readers)） |
| `update_counters`、`increment!`、`upsert` | 前两个相同（[单列写入](models.md#single-column-writes-counters-and-touch)）；relation 另有 `increment(:col, by: n)`，`upsert` 的更新内容用 SQL 书写（[超出 `where` 的查询](models.md#querying-beyond-where)） |
| `where`、`order`、`merge`、`find_or_create_by`、`find_each` 等查询方法 | 写法相同，只有[会抛出异常的写法](models.md#forms-that-raise)中的少数形式例外。串联会返回新的 relation（[串联得到新的 relation](models.md#a-chain-answers-a-new-relation)）；`page` 收窄被调用的那个 |
| 任意列名；关联可以遮蔽 `errors` | 只允许 ASCII 标识符；与框架方法或 Ruby 关键字同名的列会以 `<column>_column` 的名字生成，名称冲突的关联则以后备名称生成（[列名](models.md#column-names)） |
| `order("lower(title)")`、`order("posts.title")`、`order(params[:sort])` | 相同；请求数据要先经过允许列表，其他 SQL 用 `Arel.sql` 标记（[排序](models.md#ordering)）。格式错误或嵌套过深的参数返回 400（[查询字符串与请求体](requests.md#query-strings-and-bodies)） |
| ERB 编译为方法；任意对象、任意方法 | 按固定的语法和分派表解释执行（[模板语言](template-language.md)） |
| Propshaft、importmap-rails | 相同的目录布局（`app/assets`、`app/javascript`、`vendor/javascript`、`config/importmap.rb`），由 `spin run gen` 加上摘要写入 `public/assets/`；用 `cybertrain importmap pin [--download]` 代替 `bin/importmap pin`，不内置 Turbo（[资源](assets.md)） |
| Rails 的 i18n、rails-i18n 的词典、`I18n.t`、`t(".title")` | 相同的 API 和键，捆绑英语和日语；`config/locales/*.yml` 由 `spin run gen` 从一个 YAML 子集（没有锚点、别名或标签）编译进程序，列表通过 `I18n.translate_list` 获取（[国际化](i18n.md)） |
| Action Cable、`turbo_stream_from`、`broadcast_append_to` | 相同的辅助方法名称，位于软件包 cybertrain-hotwire 中，基于签名的流，从应用数据库中的一张表通过 Server-Sent Events 或 WebSocket 投递；没有频道类（[实时](realtime.md)） |
| `bin/rails generate authentication`、`has_secure_password` + bcrypt | 软件包 cybertrain-authentication 的 `cybertrain generate authentication` 写出同样的结构，外加一个注册页面，模型也可以自己声明 `has_secure_password`（[密码与签名令牌](models.md#passwords-and-signed-tokens)）；密码使用 PBKDF2-HMAC-SHA256（Rails 写入的 bcrypt 摘要可以校验，并在登录时被替换）；密码重置、确认、锁定和保持登录也会像 Devise 所增加的那样一并生成（[认证](authentication.md)） |
| Active Storage、`has_one_attached :cover` | 基于 Rails 的表和磁盘布局的 `has_one_attached` / `has_many_attached`，存储在磁盘或兼容 S3 的存储桶中，有 `variant` 和直接上传（[附加文件](attachments.md#attached-files)、[图像变体](attachments.md#image-variants)、[直接上传](attachments.md#direct-uploads)）；或者由 `cybertrain generate attachment` 写出五个 `cover_*` 列和归应用所有的模型方法，由 `send_blob` 提供（[添加封面图片](advanced-tutorial.md#attachments)） |
| Action Text、`has_rich_text :content` | 基于 Rails 的 `action_text_rich_texts` 表的 `has_rich_text`，配合 `f.rich_text_area` 和来自 import map 的 Trix，显示时清理；没有嵌入附件（[富文本](attachments.md#rich-text)） |
| `Net::HTTP`、Faraday | 用于 webhook 和 API 的 `Cybertrain::HttpClient`：每次等待都有上限，默认拒绝非公网目标，只在要求时跟随重定向，支持流式和 gzip 响应，带有 Server-Sent Events 解析器，只在要求时使用 keep-alive（参见[出站 HTTP](external-services.md#outbound-http)）；`Net::HTTP` 也能编译，但不限制整个请求的时间 |
| Action Mailer（`deliver_later`、邮件程序类、视图） | `Cybertrain::Mailer.deliver(to:, subject:, body:, html:)` 通过 SMTP 发送纯文本，或带有从局部模板渲染的 HTML 部分（`Views.render_mail`）的 `multipart/alternative`（STARTTLS、隐式 TLS，或明文，明文不会向非环回地址发送凭据；AUTH PLAIN；每次等待都有上限）；`Mailer.deliver_later` 从一个内置作业发送；邮件程序类（`class UserMailer < ApplicationMailer`、`default`、`layout`、回调、`rescue_from`、`helper_method`、带邮件头和各部分块的 `mail(to:, subject:)`、视图 `user_mailer/welcome.html.erb` 和 `.text.erb`、`with(params)`、`deliver_now`、`deliver_later`，它在作业中渲染）通过 `gen/mailers.rb` 工作；方法返回 `Cybertrain::MailMessage` 的模块同样可用，生成的 `PasswordsMailer` 就是如此；有附件和内嵌附件（`multipart/mixed`、`multipart/related`）；支持 `cc:`、`bcc:`、`reply_to:`、显示名称、拦截器和预览（参见[邮件程序类](external-services.md#mailer-classes)和[Cc、Bcc、显示名称、拦截器与预览](external-services.md#cc-bcc-display-names-interceptors-and-previews)） |
| Action Mailbox（`routing`、mailbox、relay ingress） | `class ApplicationMailbox < Cybertrain::Mailbox::Base`，支持 Regexp、String 和 `all:` 路由，mailbox 有 `process`、`before_processing` / `after_processing` 和 `bounce_with`，使用 Rails 的 relay ingress 和表；没有 lambda 路由、各服务的 ingress 和 incineration；来自软件包 cybertrain-mailbox（[接收电子邮件](external-services.md#receiving-e-mail)） |
| Active Job、`perform_later`、`solid_queue`、周期性任务、Mission Control | `app/jobs` 中的作业类（`class ReportJob < ApplicationJob`，`perform` 带有自己的参数，包括记录，`perform_later`、`set`、队列和优先级、回调、`retry_on`、`discard_on`、`rescue_from`、`limits_concurrency`），`Job.handle(kind)` 作为简短形式；`config/recurring.yml`，以及带时区和保存在数据库中的时间表的 `Scheduler.every` 与 `Scheduler.cron`；作业页面（路由中的 `jobs_page`）和 `./<app> jobs`；每个进程 `job_threads` 个线程，在服务器或 `./<app> worker` 进程中运行，至少投递一次（[后台任务](background-and-operations.md#background-work)） |
| `Rails.cache.fetch(key, expires_in:, race_condition_ttl:)` | 应用数据库中的 `Cybertrain::Cache.fetch`，选项相同；值是 String，其他类型用 `fetch_hash`、`fetch_array` 和 `fetch_int`；没有内存或 Redis 存储（[缓存存储](background-and-operations.md#the-cache-store)） |
| ActionCable 客户端、faye-websocket、websocket-client-simple | `Cybertrain::WebSocket.subscribe(name, url)` 在服务器运行期间保持订阅连接（重连、ping、静默检测）；`WebSocket::Client` 用于单个同步连接；仅限出站（[订阅 WebSocket 数据流](external-services.md#consuming-websocket-feeds)） |
| `Time.zone = "Asia/Tokyo"`、`time.in_time_zone`、ActiveSupport 自带的时区数据 | `Cybertrain::TimeZone.find("Asia/Tokyo")` 读取系统的 TZif 文件（`/usr/share/zoneinfo`，或 `TZDIR`），并转换 Integer 类型的纪元秒数（`utc_offset_at`、`utc_to_local`、`local_to_utc`）；`c.time_zone` 为整个应用设置 `Time.zone`，`in_time_zone` 返回带墙上时间字段及其边界（`beginning_of_day` 等）的小值对象，Time 仍是 UTC 瞬间（没有 TimeWithZone，`time.hour` 是 UTC）（[时区](configuration.md#time-zones)） |
| `get "up" => "rails/health#show"`（指向控制器的路由） | `GET /up` 是内置的，在静态文件、会话和路由器之前就作出响应，所以不会运行任何 `before_action`；它检查数据库、后台工作线程、WebSocket 数据订阅以及应用自己的 `health_checks`，返回 `200 ok` 或 `503`（[运维](background-and-operations.md#operations-backups-vacuum-health-check)） |
| 用于备份的 `bin/rails db:...` 任务（没有内置） | `./<app> db backup PATH` / `db backup DIR/ --keep N`（`VACUUM INTO`，权限 0600，重命名到位）和 `./<app> db vacuum` |

<!-- table-foot: 并不详尽：`docs/design.md` §8（“What was deliberately left out”）是更完整的记录。 -->
