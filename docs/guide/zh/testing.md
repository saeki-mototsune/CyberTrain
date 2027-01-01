---
description: "测试 CyberTrain 应用：test/ 下 Rails 风格的测试类，由 cybertrain test 用 CRuby 或编译后运行；另含出站调用、作业、日志和 CI。"
source_sha256: fac7fb87140de5d7868b03e0c25178b53acd9030270f8ac0a297980fe94d736d
---
# 测试应用

应用的测试是 `test/` 下的 Rails 风格的类，`cybertrain test` 把它们全部作为一个程序运行：开发时用 CRuby，只需几秒；`cybertrain test --compiled` 则像发布版本一样，先由 Spinel 编译再运行。Minitest 和 RSpec 通过反射查找测试方法，提前（AOT）编译器做不到这一点，所以 `spin run gen` 把每个测试类改写成普通方法，并写出一张覆盖所有测试的分派表。

## 编写测试

`cybertrain new` 会写出 `test/test_helper.rb`；和 Rails 一样，每个测试文件开头都加载它：

```ruby test/test_helper.rb
ENV["CYBERTRAIN_ENV"] ||= "test"
require_relative "../config/app"
require "cybertrain/test_help"

class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true

  # 所有测试共用的辅助方法写在这里。
end
```

```ruby test/models/article_test.rb
require "test_helper"

class ArticleTest < ActiveSupport::TestCase
  test "title must be present" do
    article = Article.new(body: "a body long enough to pass length")
    assert_not article.save
    assert_includes article.errors.full_messages, "Title can't be blank"
  end
end
```

```ruby test/controllers/articles_controller_test.rb
require "test_helper"

class ArticlesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @article = articles(:one)
  end

  test "shows an article" do
    get article_path(@article)
    assert_response :success
    assert_select "h1", text: @article.title
  end

  test "creates an article" do
    assert_difference -> { Article.count }, 1 do
      post articles_path, params: { article: { title: "New", body: "A body long enough" } }
    end
    assert_redirected_to article_path(Article.last)
  end
end
```

基类有五个，都是 Rails 自己的：`ActiveSupport::TestCase`（模型、作业、邮件程序，以及一切不涉及请求的东西）、`ActionDispatch::IntegrationTest`（请求，见[集成测试](#integration-tests)）、`ViewComponent::TestCase`（`render_inline`，见[测试流和组件](#testing-streams-and-components)）、`ActionMailer::TestCase`（邮件类，见[测试邮件](#testing-mail)）和 `ActionDispatch::SystemTestCase`（真实的浏览器，见[系统测试](#system-tests)）。应用可以在 `test/test_helper.rb` 或 `test/support/` 中放一个自己的基类并继承它。辅助方法、常量和 `private` 像在 Rails 中一样写在类体里；每个测试都在一个新实例上运行，所以在 `setup` 中设置的实例变量属于这个测试。`fixtures :all` 和 `require "test_helper"` 会被接受，但本身不做任何事：每个测试都会加载所有夹具。

每个测试按以下顺序运行：

1. 清空所有表，包括框架的表（作业、缓存、Turbo 消息、计划、订阅、租约），id 从 1 重新开始；
2. 插入夹具（[夹具](#fixtures)）；使用[事务性测试](#transactional-tests)时，第 1、2 步只在数据库可能不恰好是夹具时才运行，并开启一个由第 7 步回滚的事务；
3. 重置 `Mailer.deliveries`、限流计数器和 `I18n.locale`，时区回到 `config/app.rb` 配置的时区；
4. `setup`（先运行父类的；多个 `setup do` 块按顺序运行）；
5. 测试主体，前面没有任何失败时才运行；
6. `teardown`，总会运行：在断言失败、异常或 setup 失败之后也会运行（多个 `teardown do` 块按相反顺序运行，然后是父类的）；
7. 时钟回到真实时间，测试启动的每个接收器都会被停止。

Rails 则是在一个事务中运行每个测试并回滚；这里对应的是 `use_transactional_tests`（[事务性测试](#transactional-tests)），`cybertrain new` 会打开它。

## 运行测试

```sh
cybertrain test                                         # 所有测试
cybertrain test test/controllers                        # 某个目录下的文件
cybertrain test test/models/article_test.rb             # 一个文件
cybertrain test -n "creates an article"                 # 按名称选一个测试
cybertrain test -n test_creates_an_article              # 或按方法名
cybertrain test -n /article/                            # 名称包含 "article" 的测试
cybertrain test --compiled                              # 编译后运行所有测试：发布版本运行的代码
cybertrain test --compiled -O 0                         # 同样编译后运行，编译更快，但不做优化
```

同样的测试有两种运行方式，参数、输出、退出状态以及测试数据库的规则都相同。输出的最后一行说明用的是哪一种。

- `cybertrain test` 用 CRuby 运行。它不需要 Spinel，也不编译任何东西：从 `spin.lock` 读出框架的位置，用 `ruby` 运行 `bin/gen.rb`，再运行 `gen/tests.rb`。修改代码的过程中，以及每个拉取请求上，用的都是这一种。
- `cybertrain test --compiled` 用 Spinel 编译测试并运行得到的二进制文件，也就是发布版本运行的代码。**这一种通过了，修改才算完成**，在此之前都不算。在 CRuby 下通过，仍然漏掉了 [CRuby 运行发现不了的问题](#what-the-cruby-run-does-not-find)，所以它会以还没运行的那条命令结尾：

```text 输出 — cybertrain test 的最后一行
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

无论哪种方式，都会先用大约一秒运行 `cybertrain check` 的规则，有错误时在任何测试之前以退出状态 1 停下；加上 `--skip-check` 则不运行这些规则（[检查应用](check.md#before-a-build-and-a-test)）。

CRuby 无法运行测试时，`cybertrain test` 输出一行原因 `preview unavailable: <reason>`，并以 2 退出：`PATH` 上没有 `ruby` 或它早于 3.2，Ruby 无法加载 `fiddle`，`spin.lock` 中的某个包取不到。它绝不会改为编译测试。

`cybertrain test --compiled` 在 `./build/bin/gen` 仍是最新的时候运行它。当它的某个源文件变了，如果装有 Fluxpinel（`cybertrain setup --fluxpinel`，或 `CYBERTRAIN_FLUXPINEL`），就改为用 Fluxpinel 运行 `bin/gen.rb`，二进制文件保持原样；否则和 CLI 中所有运行 `build/bin/gen` 的命令一样，先以 spin 的调试模式用 `SPIN_DEBUG=1 spin build gen` 构建 gen（`CYBERTRAIN_GEN=compiled` 总是走这条路）。`cybertrain server` 的 CRuby 预览则改为在 CRuby 上运行 `bin/gen.rb`，和不带 `--compiled` 的 `cybertrain test` 一样。gen 写出 `gen/tests.rb`（程序）以及 `gen/test/` 下每个测试类改写后的副本，两者都和 `gen/` 的其余部分一起提交；然后，`--compiled` 只要发现有输入比 `build/test/tests` 新，就把 `gen/tests.rb` 编译成它（发布构建，和 `cybertrain build` 编译应用的方式一样），再运行它。所有 `test/**/*_test.rb`，以及除 `test/test_helper.rb` 和 `test/application_system_test_case.rb` 之外的所有其他 `test/*.rb` 都在其中；`test/support/`（由 `gen/tests.rb` 在测试之前加载）和 `test/fixtures/` 中没有测试。无论哪种方式，程序都在第一个测试之前删除 `storage/test.sqlite3`，迁移出一个新的数据库并在其上启动应用（不启动作业、调度器或订阅线程：作业由测试自己运行）。这个文件的规则见[测试数据库](#the-test-database)。

测试程序 require 的框架部分就是 `bin/<app>.rb` 所 require 的，所以不会编译应用用不到的子系统；测试执行到引用了某个子系统却没有写它那一行的代码时，会像应用一样以 `NameError` 失败（[子系统](how-it-works.md#subsystems)）；没有测试执行到的代码，只会在 `--compiled` 时得到编译器的警告。子系统的测试辅助方法随它那一行一起加载，`test/test_helper.rb` 不需要添加任何内容：

| `bin/<app>.rb` 中的行 | 测试辅助方法 |
| --- | --- |
| `cybertrain/jobs` | `perform_enqueued_jobs`, `clear_enqueued_jobs`, `assert_enqueued_jobs`, `assert_no_enqueued_jobs`, `assert_enqueued_with`, `assert_performed_jobs`, `assert_no_performed_jobs`, `assert_performed_with`, `ActiveJob::TestCase` |
| `cybertrain/mailer` | `assert_emails`, `assert_no_emails`, `capture_emails`, `read_fixture`, `ActionMailer::TestCase` |
| `cybertrain/mailer/later` | 上面两行的，以及 `assert_enqueued_emails`, `assert_no_enqueued_emails`, `assert_enqueued_email_with`, `deliver_enqueued_emails` |
| `cybertrain/streams`，来自软件包 [cybertrain-hotwire](realtime.md#adding-the-package) | `assert_broadcasts`, `assert_no_broadcasts`, `assert_turbo_stream` |
| `cybertrain/telemetry` | `Test::TelemetryReceiver` |

测试用到某个辅助方法却没有相应的行时，会在编译任何东西之前被拒绝：`test/models/user_test.rb:9: assert_emails needs require "cybertrain/mailer" in bin/blog.rb`。基于 `cybertrain` 的应用拥有除 `cybertrain/streams` 之外的全部辅助方法（后者还需要自己的那一行）；`bin/<app>.rb` 中没有 gen 能读到的框架入口行的应用也是如此。

除非 `config/app.rb` 自己设置了同样的东西，程序会像 Rails 那样准备测试环境：关闭防伪造保护，请求日志不输出（级别 `:none`，仍会写出错误行），日志行为文本（不读取导出的 `CYBERTRAIN_LOG_FORMAT`），不向收集器发送错误报告（导出的 `CYBERTRAIN_TELEMETRY_DSN` 会被清空），邮件保存在 `Mailer.deliveries` 中（`:test`），关闭 `force_ssl`（测试时不读取变量 `CYBERTRAIN_MAIL_DELIVERY_METHOD` 和 `CYBERTRAIN_FORCE_SSL`，即使它们的值无效），上传的文件写入 `tmp/test_uploads/`，每次运行时清空，并且不做主机检查，也不使用文件的源（导出的 `CYBERTRAIN_HOSTS` 或 `CYBERTRAIN_FILES_ORIGIN` 不会打开它们）。`*_url` 辅助方法的主机 `www.example.com` 始终是允许的主机。

```text 输出 — cybertrain test
test/controllers/articles_controller_test.rb
  ok   ArticlesControllerTest: shows an article
  FAIL ArticlesControllerTest: creates an article (test/controllers/articles_controller_test.rb:14)
         Expected change of 1, got 0 (from 2 to 2)
test/models/article_test.rb
  ok   ArticleTest: title must be present

3 tests, 6 assertions, 1 failure
ran under CRuby, not compiled: before you call this done, run `cybertrain test --compiled`
```

每个文件一个标题，每个测试一行，然后是合计（不显示耗时），最后说明测试是怎样运行的（`--compiled` 时为 `ran compiled (build/test/tests)`）。给出的行号是测试的 `test "..."` 所在的行：编译后的程序的回溯只保留抛出异常的那一帧，而它在断言内部，所以不知道失败的断言在哪一行；CRuby 运行给出的也是同一行。有测试失败时退出状态为 1，否则为 0，参数不被接受、测试数据库被拒绝清空，或 CRuby 无法运行测试时为 2。被测代码自己输出的内容（比如某个命令的输出行）会出现在测试行之间。测试、setup、teardown 或钩子抛出 `NotImplementedError`、其他 `ScriptError` 或 `SystemStackError` 时，和其他异常一样记为 `ERR`，运行继续；只有 `Interrupt`、`SystemExit` 和 `NoMemoryError` 会结束运行。真正的栈溢出在编译后的程序中也和 CRuby 一样抛出 `SystemStackError`。

参数：`-n NAME` 保留名称或方法名为 NAME 的测试，`-n /TEXT/` 保留名称或方法名中以纯文本形式包含 TEXT 的测试（`.`、`?` 和 `()` 就是它们自己）。包含 `^ $ \ * + [ ] { } |` 之一的 TEXT 不是正则表达式，会以退出状态 2 被拒绝：`-n /^test_create/: the text between the slashes is a plain substring of the test name, not a regexp (^ would be looked for as itself); write the text to look for (-n /test_create/)`。文件或目录保留其中的测试；`FILE:LINE` 会被拒绝（`line filters are not supported; give the file, and -n for the name`）；`--` 结束选项。一个测试都没保留的筛选会在合计之前输出 `no test matched the filter`，并以 0 退出。使用 `--compiled` 时，在 `test/` 下添加或删除文件会重新编译程序。

有三个选项决定 `--compiled` 怎样编译程序。它们是 spinel 自己的选项，会原样传给它；没有 `--compiled` 就不会编译任何东西，所以这时它们会以退出状态 2 被拒绝，不在下表中的值也一样：

| 选项 | 作用 |
| --- | --- |
| `-O LEVEL` | C 编译器的优化级别：`0`、`1`、`2`、`3`、`s`、`g`、`z` 或 `fast`（`-O0` 就是 `-O 0`）。省略时为 2，即发布版本的级别。`-O 0` 花在 C 编译器上的时间最少；无论哪个级别，Spinel 拒绝的代码都相同，但运行的程序不是发布版本那样经过优化的程序 |
| `--jobs=N` | 把生成的 C 分成 N 个部分同时编译；`--jobs=1` 则不拆分。省略时，spinel 只在它达到 4 MB 时才按机器的核心数拆分 |
| `--split-parts=N` | 拆分 C 时切成 N 个部分，每次同时编译的数量等于作业数 |

二进制文件只在选项与构建时相同的情况下才会重用：用过 `-O 0` 之后，以 `-O 2` 或不带 `-O` 运行会重新编译，改变部分的数量也会。`--split-parts` 相同而只改变 `--jobs` 时，得到的二进制文件相同，所以不会编译任何东西。

**一次修改的代价。** 在 CRuby 下，无论改了什么，都是一两秒的 gen 和启动，再加上测试本身：examples/blog 的 161 个测试在一台 4 核云机器上总共约 6 秒（2026-12-23 测量），第一次运行和以后都一样。本段其余部分讲的是 `--compiled`。文件参数和 `-n` 选择运行哪些测试，而不是编译什么：程序总是包含所有测试，所以改变筛选会复用二进制文件；而修改任何一个测试（或构建程序所用的任何其他东西）都会重新编译整个程序。只有当 gen 自己的某个输入（`bin/gen.rb`、`config/routes.rb`、`db/schema.rb`、框架、`spin.toml`、`spin.lock`）变了时，才会先重新构建 gen，修改测试不会。以下是 2026-11-12 和 2026-11-13 在一台共享的 4 vCPU 云机器上测得的数字，对应现在的 `--compiled`（你自己的机器会不同）：examples/blog 的 21 个文件、149 个测试第一次编译用了约 527 秒（第一次运行总共 656 秒，二进制文件 10.2 MB），之后不做改动运行 `cybertrain test test/controllers`，复用了二进制文件，约 1 秒就开始（博客自己的运行，2026-11-13）；博客的应用加上三个测试文件（八个测试）编译用了 162 到 233 秒，内存峰值约 2.2 GB，生成 8.1 MB 的二进制文件（2026-11-12）。自 2026-11-24 起，gen 把每个测试写成一个单独的小方法，C 编译器优化它们比优化以前那一个大方法快得多：在一台 4 核机器上，examples/blog 的 157 个测试第一次完整的编译运行用了约 6 分钟，以前要 31 分钟。所以，修改时用 `cybertrain test`，最后再编译运行一次测试。

当两个测试文件或支持文件定义了同一个顶层方法或常量时（在一个程序中它们会变成一个：把共享的辅助方法移到 `test/support/`，或移进类里），`gen/tests.rb` 会被拒绝，无论哪种方式，`cybertrain test` 都不运行任何测试，给出原因并以 1 退出；[gen 在测试类中拒绝的写法](#what-gen-refuses-in-a-test-class)中的其他情况也一样。

### CRuby 运行发现不了的问题

程序是同一个，但 CRuby 接受 Spinel 不接受的 Ruby，并且对其中一些的理解不同。下面这些在 CRuby 下能通过，只有 `cybertrain test --compiled` 或 `cybertrain build` 才能发现：

- **Spinel 拒绝编译的代码**，即使在没有测试执行到的行上：它无法统一的类型（编译后的代码需要一种类型的地方，一个值却当作两种类型使用）、对象没有的方法调用、对字符串的 `eval`、在实例方法中调用的 `define_method`、gem，以及 Spinel 没有的库或语法。在 CRuby 下，这样的行要么照常工作，要么不会被注意到。
- **编译后含义不同的代码。** 在类体中登记、之后用 `instance_exec` 运行的块可以调用方法，但其中的 `@x` 会读成 nil，而且没有错误。字符串字面量是冻结的：`s = "a"; s << "b"` 编译后会抛出异常（请写 `+"a"`）。
- **并发和时序。** CRuby 同一时刻只运行一个线程的 Ruby；编译后的服务器调度顺序不同，速度也不同。
- **回溯。** 发布版本只保留抛出异常的那一帧。读取 `backtrace` 或 `caller` 的代码在 CRuby 下能看到更多。
- **`bin/<app>.rb`。** 无论是否编译，都没有测试加载它；编译它的是 `cybertrain build`。

反过来的情况很少。早于 3.4 的 Ruby 把 `Hash#inspect` 写成 `{:a=>1}`，而编译后的程序写成 `{a: 1}`，所以测试不应比较这段文本；除此之外，编译后通过而在 CRuby 下失败的测试说明框架有缺陷，值得报告。

### 测试数据库

在 MySQL 上，测试在 `DATABASE_URL` 指定的数据库上运行，它的名字必须以 `_test` 结尾，程序会在自己的保护措施下清空并迁移它（[配置中的“MySQL”](configuration.md#mysql)）；本节其余部分讲的是 SQLite。测试在 `storage/test.sqlite3` 上运行，程序每次运行都会删除它并重新迁移；`CYBERTRAIN_TEST_DATABASE` 可以改为指定另一个文件。已导出的 `CYBERTRAIN_ENV` 和 `CYBERTRAIN_DATABASE` 不会被读取：程序始终在测试环境中运行，`CYBERTRAIN_DATABASE` 不决定所用的文件。由于程序会删除它测试所用的文件，它会给自己创建的每个数据库加上标记（`PRAGMA application_id`，一个专用的值），只有当已有文件带着这个标记、就是本应用自己的 `storage/test.sqlite3`（无论路径怎么写）或是空文件时，才会删除或清空它。其他文件都会以退出状态 2 被拒绝，什么都不删除：`cybertrain test refuses to delete <path>: not a database cybertrain test created; delete it yourself or name another file`。

另外三种情况也会被拒绝：

- 名为 `development.sqlite3` 或 `production.sqlite3` 的文件（不区分大小写），或与 `storage/development.sqlite3`、`storage/production.sqlite3` 是同一个文件的，会以 `cybertrain test refuses to delete <path>: it is the development database`（或 `production`）被拒绝。
- 名称必须是文件路径：`:memory:` 和 `file:` URI 会被拒绝（`cybertrain test refuses CYBERTRAIN_TEST_DATABASE ":memory:": name the test database by its file path (not :memory: or a file: URI)`）。
- 在创建数据库期间变成符号链接的路径会以退出状态 2 被拒绝：`cybertrain test refuses <path>: it became a symlink while the test database was created (nothing was marked or migrated); remove it and run again`。

升级之后，你以前在 `CYBERTRAIN_TEST_DATABASE` 中指定的文件没有标记，会被拒绝一次：删除它（连同 `-wal` 和 `-shm`），`cybertrain test` 就会创建一个带标记的；默认的 `storage/test.sqlite3` 什么都不需要做。

每个测试之前的清空只涉及主数据库的表，从不涉及同名的 TEMP 表或附加数据库的表。已知限制：标记在 `cp` 测试数据库之后仍然存在，所以以测试数据库命名的副本（或测试连接的副本）会被清空；在创建文件和加标记之间被终止的运行会在你指定的路径上留下没有标记的文件，下次会被拒绝（请删除它）；`storage/test.sqlite3` 是目录时，程序删除它会抛出异常。

## 夹具

```yaml test/fixtures/users.yml
alice:
  email_address: alice@example.com
  admin: true
```

```yaml test/fixtures/articles.yml
one:
  title: First post
  body: A body long enough to pass the length check.
  author: alice
  created_at: 2026-11-01 09:00:00

two:
  id: 42
  title: Second post
  body: Another body long enough.
  author: alice
```

`test/fixtures/<table>.yml` 是 Rails 的格式：标签，下面是列。gen 运行时用[词典](i18n.md#dictionaries)所用的 YAML 子集读取这些文件，并带着 `文件:行` 拒绝以下内容：不是 `db/schema.rb` 中某张表的文件；既不是列也不是模型的 `belongs_to` 的键；ERB（任何地方出现 `<%`：没有 `eval`；相对于现在的时间请在 `setup` 中或用 `travel_to` 设置）；不符合列类型的值（不存在的日期、超出 64 位的整数、布尔值写成 `yes`）；两个标签使用同一个 id；以及一个指不到父表文件中任何行的 `belongs_to` 标签。和 Rails 一样，`DEFAULTS` 不是一行。

- 没有 `id:` 的行会得到 Rails 为其标签计算的 id（`ActiveRecord::FixtureSet.identify`），所以一个标签的 id 和在 Rails 应用中相同。`author: alice` 会把 `author_id` 设为 alice 的 id。
- 日期时间是 UTC。行中省略的 `created_at` 和 `updated_at` 取每个测试之前插入该行时时钟的时间。
- 模型 `encrypts` 的列（[加密列](models.md#encrypted-columns)）写成它的文本（`secret: secret-plain`）。该行用 `CYBERTRAIN_ENCRYPTION_KEY` 加密后存储，每次加载 fixture 都生成新的密文，所以记录读到的是文本，表中存的是 `1:...`。和启动一样，测试也需要这个密钥：没有它，加载会以 `Cybertrain::Encryptor::Error` 失败，并指出列和变量。
- `articles(:one)` 返回该行的 `Article.find`；未知的标签会抛出 `Cybertrain::Test::FixtureNotFound`。每次调用一个标签。
- 模块中模型的夹具与 Rails 一样放在目录中：`test/fixtures/account/imports.yml`，用 `account_imports(:one)` 读取。目录 `files`、`active_storage` 和 `action_text` 会被跳过。
- 夹具在 gen 运行时检查，但它的错误只会让测试运行停止：`spin run gen`（因此还有 `cybertrain db migrate`，脚手架的夹具会先于它出现）会继续，而 `cybertrain test` 输出 `test/fixtures/<table>.yml:<行>: ...` 并以 1 退出。
- 和 Rails 一样，指向某个父行的夹具会让这个父行无法删除：一旦 `comments.yml` 中有 `article: one`，脚手架的 “should destroy article” 就会因外键而失败。请声明 `has_many :comments, dependent: :destroy`，或让子夹具指向另一行（`article: two`），或删除一个没有被引用的行。
- 不提供：`fixtures :articles`（每个文件都会加载）、`articles(:one, :two)`、多态标签（`commentable: one (Article)`；请写出 `_id` 和 `_type` 列）、`has_and_belongs_to_many` 的标签（请在 `setup` 中把记录连接起来）、使用 `primary_key:` 的 `belongs_to` 的标签，以及锚点和别名。

### 事务性测试

```ruby test/test_helper.rb
class ActiveSupport::TestCase
  fixtures :all
  self.use_transactional_tests = true
end
```

打开 `use_transactional_tests` 后，夹具只加载一次，每个测试像在 Rails 中一样在一个事务中运行，测试结束后回滚，而不是在每个测试前清空数据库再重新加载。`cybertrain new` 会写下这一行；没有它时该设置是关闭的，所以已有的应用在加上这一行之前仍使用清空的数据库。在别的测试类中设置时，它是那个类自己的设置：在那里写 `self.use_transactional_tests = false`，该类的测试就使用清空的数据库。

- 集成测试的请求在测试的线程上、在测试的事务中运行，所以能看到夹具和测试写入的行。
- 被测代码打开的 `transaction`（或 `save` 自己的事务）表现为最外层事务：`Cybertrain::DB::Rollback` 只撤销它自己的写入，`after_commit` 在它结束时运行，在它之外 `DB.in_transaction?` 为 false。
- 结束测试事务的 COMMIT（手写的，或在 MySQL 上会提交的 `CREATE TABLE`）会把该测试的写入留在数据库中；下一个测试会清空数据库并重新加载夹具。
- 自己连接连接池的代码（`Cybertrain::DB.connect`，例如在进程内运行的命令）会关闭测试的事务，并且在此之前看不到测试写入的行：像在 Rails 中一样，在该测试类中设置 `self.use_transactional_tests = false`。下一个测试会清空数据库并重新加载夹具。
- 不提供：`uses_transaction`，以及按测试方法的设置。

## 集成测试

`ActionDispatch::IntegrationTest` 在进程内向已启动的应用发送请求，不使用套接字，每个测试都有一个新的 cookie 存储：

- `get`、`post`、`patch`、`put`、`delete`、`head`（路径、`params: {}`、`headers: {}`），写法与 Rails 相同。每个都返回 `Cybertrain::Response`（Rails 返回状态码），它也是 `response`（`response.body`、`response.status`、`response.header(name)`）。
- `params:` 接受嵌套的 Hash，按表单的方式发送（`article[title]=New`）；值可以是 String、Symbol、数字、`true` / `false`、nil、Date 或 Time（以列读回时的文本发送），所以脚手架测试可以原样发送记录的值。这些值组成的 Array 会像表单发送一组复选框那样发送（`room[user_ids][]=1&room[user_ids][]=2`，用 `list` 或 `permit` 中的 `user_ids: []` 读回）；Hash 组成的 Array 会被拒绝，与文件一起发送的多值列表也会被拒绝。
- 在 `post`、`patch` 或 `put` 的 `params:` 中放入 `fixture_file_upload("cover.png", "image/png")` 会以 multipart 发送请求；文件从 `test/fixtures/files/` 读取。
- 在 `post`、`patch`、`put` 或 `delete` 上加 `as: :json`，会把 `params:` 作为 JSON 请求体发送（`Content-Type` 和 `Accept` 为 `application/json`），应用像读取客户端的请求一样把它读入 `params`。与 Rails 不同，路径不会加上 `.json`。
- 给 `post`、`patch`、`put` 或 `delete` 的 `params:` 传 String 时，它本身就是请求体，原样发送（`post api_notes_path, params: "Deployed", headers: { "Content-Type" => "text/plain" }`）；没有 `Content-Type` 请求头时，`as: :json` 下标为 `application/json`，否则为 `application/x-www-form-urlencoded`。
- `response.parsed_body` 用 `JSON.parse` 读取 JSON 响应（`application/json` 或 `+json` 类型）（`response.parsed_body["title"]`），其他响应体则原样返回其文本。
- `headers:` 接受头的名称，或 Rails 的 `HTTP_ACCEPT` 形式。
- `config/routes.rb` 的路径辅助方法和在控制器中一样可用。`*_url` 辅助方法写出 `http://www.example.com/...`；这个主机上的 URL 按其路径请求，`assert_redirected_to` 可以比较任一种形式。其他主机上的 URL 会被拒绝。
- `cookies` 是测试的 cookie 存储，一个 `Cybertrain::Test::ClientCookies`：`cookies[:user]` 或 `cookies["user"]`（原始的、仍是百分号编码的值）、`[]=`、`key?`、`delete`、`keys`、`size`、`empty?` 和 `to_h`。`Max-Age` 或 `Expires` 在时钟上已过的 cookie 会消失，`travel_to` 越过它之后也是如此（`Max-Age` 优先于 `Expires`）；测试用 `[]=` 写入的 cookie 永不过期。无法读取的 `Max-Age`（`Max-Age=abc`）会被忽略，负数会让 cookie 过期。与 Rails 的不同，它没有 `each`、`length`、`include?`、`fetch` 或 `==`：移植过来的测试请改为读取 `cookies.to_h`。
- `follow_redirect!` 请求上一个响应的 `Location`（不带 `#fragment`）；如果上一个响应不是重定向，它会让测试失败：`follow_redirect!: the last response was 200, not a redirect (3xx with a Location)`。
- `assert_response(:success)`（或任何状态符号，或一个数字；`:error` 恰好表示 500，而 Rails 接受任何 5xx）、`assert_redirected_to(path)`、`assert_select`、`assert_turbo_stream`。
- 没有：`session`、`flash`、`assigns`、`request` 和 `host!`。请改为检查页面（`assert_select`、`response.body`）。

**防伪造保护**在测试中是关闭的，除非 `config/app.rb` 设置了 `csrf`，这和 Rails 的测试环境一样，所以 `post` 不需要令牌。测试这项检查本身的测试可以为部分请求打开它：

```ruby
test "a form without the token is refused" do
  with_forgery_protection do
    post articles_path, params: { article: { title: "x" } }
    assert_response :forbidden
  end
end
```

在块中，表单需要测试请求过的某个页面中的 `authenticity_token`；块结束时一切都会恢复，即使块中的断言失败也是如此，而测试自己设置的东西（上传根目录、时区、语言区域、日志级别）会保留。

**登录。** `cybertrain generate authentication` 会写出 `test/support/session_test_helper.rb`，它被包含进每个集成测试：`sign_in_as users(:one)`（夹具用户的密码是 `"password"`；`remember: true` 会勾选“保持登录”）、`sign_out`、`authenticity_token_in(response.body)`（页面中第一个表单的令牌，用于 `with_forgery_protection` 中的请求），以及 `open_session`，即有自己 Cookie 的第二个浏览器（`phone = open_session`，然后 `phone.sign_in_as users(:two)` 和 `phone.get ...`）。每个请求都来自 `127.0.0.1`；应当来自另一个客户端地址的请求，与 Rails 一样用 `headers: { "REMOTE_ADDR" => "203.0.113.7" }` 指明。这个地址只属于该请求（它不会作为请求头发送，下一个请求，包括跟随的重定向，又来自 `127.0.0.1`）。

## 系统测试

`ActionDispatch::SystemTestCase` 像 Rails 的系统测试一样，在真实的浏览器里操作应用程序。需要安装 Chrome 或 Chromium（或者把 `CYBERTRAIN_CHROME` 设为它的可执行文件）；测试程序自己说 Chrome DevTools Protocol，所以不需要 Selenium、chromedriver 或任何 gem。

```ruby
# test/application_system_test_case.rb
require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
```

```ruby
# test/system/articles_test.rb
require "application_system_test_case"

class ArticlesTest < ApplicationSystemTestCase
  test "creating an article" do
    visit articles_path
    click_on "New article"
    fill_in "Title", with: "Hello"
    click_on "Create Article"
    assert_text "Article was successfully created"
  end
end
```

`cybertrain test` 只在指名时才运行 `test/system/` 下的文件：`cybertrain test test/system`（即 Rails 的 `bin/rails test:system`），或指定单个文件。和其他测试一样，它们用 CRuby 运行，加上 `--compiled` 则编译后运行。应用程序由测试程序的一个线程在 `127.0.0.1` 上提供，所以页面能看到 fixtures 和测试创建的记录。即使开启了 `use_transactional_tests`，系统测试也从不在回滚的事务里运行，因为服务器线程看不到那些行。

- 页面：`visit`（路径，或应用的 `*_url`）、`current_path`、`current_url`、`go_back`、`go_forward`、`refresh`、`page`（测试本身，用于 `page.accept_confirm`）。
- 表单：`fill_in(locator, with:)`、`check`、`uncheck`、`choose`、`select(option_text, from: locator)`、`attach_file(locator, path)`。locator 是字段的 id、name、placeholder 或其标签文字。
- 点击：`click_on`（链接或按钮）、`click_link`、`click_button`，按文字、id、title 或 value 查找。打开页面的点击会等待页面加载完成。
- `within(css) { ... }` 把查找和断言限制在第一个匹配选择器的可见元素内。
- 查找：`find(css, text:)`、`first(css)`、`all(css)`（像 Capybara 3 一样等待至少一个匹配）、`find_field(locator, with:)`、`find_button` 和 `find_link` 返回 `Cybertrain::Test::Element`：`text`、`value`、`element[:attr]`、`tag_name`、`visible?`、`checked?`、`selected?`、`disabled?`、`click`、`set(value)`（复选框用 `true` / `false`）、option 的 `select_option`，以及在其内部的 `find` / `all`。页面离开后再使用元素会抛出 `ElementNotFound`。
- 谓词：像断言一样等待，返回 true 或 false：`has_selector?` / `has_css?`（`text:`、`count:`）、`has_text?` / `has_content?`、`has_field?(locator, with:)`、`has_button?`、`has_link?(locator, href:)`、`has_checked_field?`、`has_unchecked_field?`，以及对应的 `has_no_*?`。
- 断言：`assert_text` / `assert_no_text`、`assert_selector(css, text:, count:)` / `assert_no_selector`、`assert_current_path`（期望路径带查询时也比较查询）、`assert_title`、`assert_field` / `assert_no_field`（`with:`）、`assert_button` / `assert_no_button`、`assert_link` / `assert_no_link`（`href:`）、`assert_checked_field` 和 `assert_unchecked_field`。
- 对话框：`accept_confirm { ... }`、`accept_alert { ... }` 和 `dismiss_confirm { ... }` 返回对话框的消息。在这些块之外，对话框会被接受。
- `execute_script(js)` 和 `evaluate_script(js)`；后者以 String 返回值（Capybara 返回 JavaScript 值）。
- `take_screenshot` 保存到 `tmp/screenshots/<test>.png`。失败的测试保存 `tmp/screenshots/failures_<test>.png`，并在失败信息下写出路径。

查找和断言像 Capybara 一样最多等待两秒让页面匹配；在 `test/test_helper.rb` 中写 `Cybertrain::Test::System.wait_time = 5` 可以修改。没有匹配时抛出 `Cybertrain::Test::ElementNotFound`，有两个同样匹配的元素时抛出 `Cybertrain::Test::AmbiguousMatch`。`driven_by` 接受 `:selenium`、`:cuprite` 和 `:chrome`，都表示内置的 Chrome 驱动；`using: :chrome` 会显示窗口。没有的：Firefox 和 Safari；以元素为参数的 `within`（用 `within(element.selector)` 代替）；悬停、拖拽和 `send_keys`；`unselect`；生成的系统测试（`generate system_test`、scaffold）。

## 断言

`assert`、`assert_not`（`refute`）、`assert_equal`、`assert_not_equal`、`assert_nil`、`assert_not_nil`、`assert_includes`、`assert_not_includes`、`assert_empty`、`assert_not_empty`、`assert_match` / `assert_no_match`（Regexp，或作为子串的 String）、`assert_in_delta(expected, actual, delta = 0.001)`、`assert_nothing_raised { }` 和 `flunk`，与 Minitest 相同。`assert_equal` 以 Minitest 的文本失败（两行的 `Expected: 1` 和 `  Actual: 0`），新增的断言也是如此；`assert_includes`、`assert_nil` 和 `flunk` 保留各自较短的文本。`assert` 和 `refute` 的第二个参数是消息。块形式接受一个按位置传入的 lambda：

```ruby
assert_difference -> { Article.count }, 1 do
  post articles_path, params: { article: { title: "New", body: "A body long enough" } }
end
assert_no_difference(-> { Article.count }) { post articles_path, params: { article: { title: "" } } }
assert_changes(-> { article.reload.title }, from: "Old", to: "New") { article.update(title: "New") }

message = assert_raises(Cybertrain::RecordNotFound) { Article.find(999) }
assert_includes message, "999"
```

- `assert_raises` 接受一个类（和 Minitest 一样，子类也匹配）、作为 String 的类名的一部分（`assert_raises("RecordNotFound")`），或什么都不传（任何 StandardError），并返回异常的**消息**，而不是异常：在 Rails 写 `error = assert_raises(X) { }` 再用 `error.message` 的地方，请直接使用它返回的 String。
- 块断言返回 nil，而不是块的值。
- 不提供：`assert_predicate`（它需要计算出的 `send`：请写 `assert article.valid?`）、`assert_difference` 中的 String 表达式（需要 `eval`）、表达式的 Array 或 Hash，以及其他断言的消息参数。Minitest 的 `refute_*` 名字中只有 `refute`：请写 `assert_not_equal`、`assert_not_nil` 等 `assert_not_*` 形式；调用 `refute_equal` 会让测试程序的构建停止，因为没有任何地方定义它。

## 时间旅行

```ruby
test "a remembered session survives day 15" do
  sign_in_as users(:one), remember: true
  travel_to 15.days.from_now do
    get root_path
    assert_response :success
  end
end

test "the cache entry expires" do
  freeze_time
  Cybertrain::Cache.write("k", "v", expires_in: 5.minutes)
  travel 6.minutes
  assert_nil Cybertrain::Cache.read("k")
end
```

`travel_to(time)`、`travel(seconds)`、`freeze_time` 和 `travel_back` 是 Rails 的辅助方法：每一个都会冻结时钟并丢弃秒以下的部分；带块时，块结束时（即使抛出异常）会恢复之前的时间，不带块时，旅行一直持续到 `travel_back` 或测试结束。框架记录时间的一切都会跟随：`Time.current`、测试程序中的 `Time.now`、记录的时间戳、缓存的过期、限流、会话的寿命、作业的 `run_at`、令牌的过期、调度器。等待和超时（读取流、接收器）仍使用真实时间，所以冻结的时钟永远不会让它们卡住。在生产环境中 `Time.now` 是系统时钟：应当跟随时间旅行的代码请读取 `Time.current`，这也是 Rails 的建议。`Time.now` 像内置方法一样返回进程 `TZ` 中的本地时间，而 `Time.current` 是 UTC。`travel_to` 接受 Time，不接受 Date，也没有 `Time.zone.local`：请用 `Time.utc(...)` 写出这个瞬间。调度器在时间旅行前后保留它记住的东西（上一次恢复、下一次运行的时间）；在调度器或工作线程运行时进行时间旅行的测试不受支持。

时长是 Integer 秒数：`5.minutes` 是 `300`，`2.weeks.ago` 和 `3.days.from_now` 返回时钟上的 Time。没有 `1.month`（一个月没有以秒计的固定长度）：它在运行时会产生 `NoMethodError`。请使用 Time 上的日历方法：`Time.current.months_ago(1)`、`advance(months: 1)`、`beginning_of_day`、`end_of_month`、`yesterday`（[时间与时区](models.md#times-and-the-time-zone)）。`advance` 在日历部分之后把时、分、秒作为经过的时间加上，并且只接受 Integer；真实时钟保留微秒。

## 测试流和组件

```ruby test/components/comment_component_test.rb
require "test_helper"

class CommentComponentTest < ViewComponent::TestCase
  test "renders the comment" do
    render_inline(CommentComponent.new(comment: comments(:one)))
    assert_select "div.comment strong.comment-author", text: "Alice"
  end

  test "renders the form partial" do
    html = render_inline(partial: "articles/form", locals: { article: Article.new })
    assert_select "form[action=\"/articles\"] input[name=\"article[title]\"]"
    assert_includes html, "Save"
  end
end
```

`render_inline(component, content: "")` 和 `render_inline(partial:, locals: {})` 在任何请求之外渲染，返回 HTML（Rails 返回一个 Nokogiri 片段，并以块接收内容），并保留它供 `assert_select` 使用。需要请求的辅助方法会抛出 `Cybertrain::Views::OutsideRequest`。

`assert_select(selector, equality = nil, count:, minimum:, maximum:, text:)` 检查本测试中最后一次 `render_inline` 或最后一个响应（两者都没有时失败：“No response yet”），并返回匹配的元素：

- 选择器：标签、`.class`、`#id`、`[attr]`、`[attr="v"]`、匹配值的开头、结尾或任意部分的 `^=`、`$=`、`*=`、它们的组合（`a.btn[href="/x"]`）、后代和子代（`>`）组合符，以及列表（`h1, h2`）。伪类、`+` 和 `~`、其他属性运算符、反斜杠（`assert_select: CSS escapes (\) are not supported`）以及嵌套块形式会以 `assert_select: <feature> is not supported` 失败。
- `text:` 是与每个元素的文本比较的 String，或对该文本进行匹配的 Regexp。文本中连续的空白会合并为一个空格，两端会被去掉（Rails 只去掉两端）。第二个参数可以是 Rails 的位置参数形式：文本（String 或 Regexp）、数量（Integer）或 `true` / `false`；数量也可以是 `2..3` 这样的 Range；在这里给出数量的同时又给出 `count:`、`minimum:` 或 `maximum:` 会被拒绝，负的、反向的或缺少两端的 Range 也会被拒绝（`assert_select: a Range count needs both ends (got 2..)`）。
- HTML 按书写的样子读取，不会像浏览器（以及 Rails 的 `assert_select` 背后的 Nokogiri）那样修复：`table > tr` 能匹配不写 `<tbody>` 的表格，`p > div` 能匹配 `<p><div>`，而省略的结束标签（`<li>a<li>b`、`<p>a<p>b`）或自闭合的 `<div/>` 会让断言失败并给出位置。框架自身的模板都能读取。

广播是 `cybertrain_messages` 中的一行，所以流的断言直接读取这张表，不需要轮询器或套接字：

```ruby
test "a new comment is broadcast and answered with a Turbo Stream" do
  article = articles(:one)
  payloads = assert_broadcasts(article, 1) do
    post article_comments_path(article), params: { comment: { commenter: "Dave", body: "Hi" } },
                                         headers: { "Accept" => "text/vnd.turbo-stream.html" }
  end
  assert_includes payloads[0], 'target="comments"'
  assert_turbo_stream action: "append", target: "comments"
end
```

`assert_broadcasts(stream, count) { }` 统计块运行期间（不带块时从测试开始起）向某个流（名称或记录）广播的内容，并返回这些负载；`assert_no_broadcasts(stream)` 要求没有任何广播。`assert_turbo_stream(action:, target:, count: 1)` 读取最后一个响应（必须是 `text/vnd.turbo-stream.html`）或最后一次 `render_inline`。要像浏览器那样读取实时流，`Cybertrain::Test::Client` 的 `client.get_stream(path, events: n)` 会在内存中运行一个流式响应（[实时](realtime.md)）。写入器在那里抛出的异常会传到测试中；它不会像运行中的应用里由服务器报告那样被报告。

## 测试邮件

在 `cybertrain test` 中，除非 `config/app.rb` 设置了它，`Cybertrain.config.mail_delivery_method` 是 `:test`：`deliver_now`、`Mailer.deliver` 和 `deliver_later` 的作业会检查消息，并把它保存在 `Cybertrain::Mailer.deliveries` 中而不是建立连接，这个列表在每个测试之前清空。当应用没有设置发件人时，测试程序会使用发件人 `from@example.com`。

```ruby
test "a reset mails a link" do
  assert_emails 1 do
    post passwords_path, params: { email_address: users(:one).email_address }
  end
  mail = ActionMailer::Base.deliveries.last
  assert_equal "Reset your password", mail.subject
  assert_includes mail.text_part.body.to_s, "/passwords/"
end
```

`assert_emails(count) { }` 统计块发送的邮件；块中用 `deliver_later` 排队的邮件会先被发送，失败的邮件作业会让断言带着它的错误失败。`assert_no_emails { }` 要求一封都没有，`capture_emails { }` 返回这些邮件本身。没有邮件程序类的应用读取 `Cybertrain::Mailer.deliveries`，它是同一个列表。邮件的读取方法见[邮件程序类](external-services.md#mailer-classes)。

读取邮件程序类的邮件会运行它的动作，所以邮件程序的测试不发送任何东西，写在 `ActionMailer::TestCase` 中（`cybertrain generate mailer` 写出的就是这样）：

```ruby test/mailers/user_mailer_test.rb
require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  test "welcome" do
    mail = UserMailer.welcome(users(:one))
    assert_equal "Welcome to My Site", mail.subject
    assert_equal [users(:one).email_address], mail.to
    assert_match "Welcome", mail.body.encoded
  end

  test "the digest is queued" do
    assert_enqueued_emails 1 do
      UserMailer.with(user: users(:one)).digest.deliver_later
    end
    assert_enqueued_email_with UserMailer, :digest, params: { user: users(:one) }
  end
end
```

`assert_enqueued_emails(count) { }` 统计块用 `deliver_later` 入队的邮件，并且不投递其中任何一封；`assert_no_enqueued_emails { }` 要求一封都没有；`assert_enqueued_email_with(mailer, action, params:, args:, queue:)` 要求队列中有一封该动作的邮件，其参数正好是这些，省略时则要求没有参数。`deliver_enqueued_emails { }` 发送其块排入队列的邮件。`UserMailerTest` 中的 `read_fixture("welcome")` 返回 `test/fixtures/user_mailer/welcome` 的各行。测试 SMTP 路径本身的测试会设置 `Cybertrain.config.mail_delivery_method = :smtp`，并在 `teardown` 中改回 `:test`（这个设置在测试之间不会重置），见[测试出站调用](#testing-outbound-calls)。在测试环境之外，`:test` 会带着警告启动，并且不发送任何邮件。

## 测试作业

```ruby test/jobs/notify_comment_job_test.rb
require "test_helper"

class NotifyCommentJobTest < ActiveJob::TestCase
  test "a comment queues its notification, which runs" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    assert_enqueued_jobs 1, only: NotifyCommentJob
    assert_enqueued_with(job: NotifyCommentJob, args: [comment])
    assert_equal 1, perform_enqueued_jobs
    assert_no_enqueued_jobs
  end

  test "the jobs a block queues run at once" do
    perform_enqueued_jobs { ReminderJob.set(wait: 1.hour).perform_later(1) }
    assert_performed_with(job: ReminderJob, args: [1])
  end
end
```

这些断言就是 Rails 的 `ActiveJob::TestHelper` 中的断言，每个测试都有。带块时，每个断言针对该块的作业：

- `assert_enqueued_jobs(count, only:, except:, queue:)` 统计队列中的作业；`assert_no_enqueued_jobs` 要求一个都没有。`only:` 和 `except:` 接受一个类、一个名称，或由它们组成的 Array。
- `assert_enqueued_with(job:, args:, at:, queue:, priority:)` 要求队列中有一个与所给内容相符的作业。`args:` 是完整的参数列表。若在其位置传入 Hash，即 `args: { user_id: 7 }`，则按其中的键与关键字参数或最后一个参数比较。
- `perform_enqueued_jobs { }` 运行块，然后运行块中排队的每个作业以及它们再排队的作业，不管安排在什么时间，并返回运行了多少个。`retry_on` 的重试也会立刻运行。
- 不带块的 `perform_enqueued_jobs` 把当前队列中的每个作业运行一次。它们排入队列的作业以及重试会留在队列中。`only:`、`except:` 和 `queue:` 在其中选择，`at:` 取到该时间为止到期的作业。
- 两种形式下，错误没有被任何策略接住的作业都会让测试带着它的类和错误失败；应用丢弃的作业（`discard_on`）算作已运行。测试会在 10,000 个作业之后失败（一个不断把自己重新排队的作业）。
- `assert_performed_jobs`、`assert_no_performed_jobs` 和 `assert_performed_with` 针对已运行的作业；带块时，它们先运行块排入队列的作业。
- `clear_enqueued_jobs` 删除队列中的作业；`WelcomeJob.perform_now(args)` 直接运行一个作业，作业的策略都不处理的异常会传到测试。
- 计划任务用 `Cybertrain::Scheduler.run_due(Time.current.to_i)` （纪元秒数） 一次运行一轮。

## 测试出站调用

当被测代码发送 Webhook（[出站 HTTP](external-services.md#outbound-http)）或通过 SMTP 发送邮件（[发送邮件](external-services.md#sending-e-mail)）时，测试在进程内接收它：`Cybertrain::Test::HttpReceiver` 和 `Cybertrain::Test::SmtpReceiver` 在 `127.0.0.1` 上监听，记录收到的内容并用预设的回复应答。在测试中启动的接收器会在该测试之后被停止，即使测试失败也是如此。

```ruby test/integration/signup_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"

class SignupHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true   # 否则 HttpClient 会拒绝回环地址
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "a sign-up posts a webhook" do
    hook = Cybertrain::Test::HttpReceiver.new(status: 202, body: "queued")
    hook.start                                   # 绑定一个空闲端口并返回它
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # 应用的代码
    req = hook.received_request                  # 最多等待 5 秒；什么都没来则为 nil
    assert_equal "POST", req.http_method
    assert_equal "/hooks/signup", req.http_target
    assert_equal "application/json", req.http_header("Content-Type")
    assert_includes req.http_body, "ann@example.com"
  end

  test "a refused recipient is reported" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new(reject: { rcpt: "550 5.1.1 no such user" })
    port = smtp.start
    mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: port, tls: "none", from: "app@example.com")
    assert_raises("RejectedError") { mailer.deliver(to: "nobody@example.org", subject: "Hi", body: "Hello\n") }
    mail = smtp.received_message
    assert_equal ["EHLO localhost", "MAIL FROM:<app@example.com>", "RCPT TO:<nobody@example.org>"],
                 mail.transcript.first(3)
    assert_not mail.delivered?
  end
end
```

`HttpReceiver.new` 接受预设的 `status:`、`headers:`、`body:`、`chunked:` 和 `gzip:`（响应体以 gzip 编码发送，并带上 `Content-Encoding: gzip`；`respond_with` 可在请求之间修改它们）；请求以 `ReceivedRequest` 返回（`http_method`、`http_target`、`http_path`、名称为小写的 `http_headers`、`http_header(name)`、已解码 chunked 正文的 `http_body`）。`SmtpReceiver` 扮演 220、EHLO（除非 `eight_bit_mime: false` 否则带 8BITMIME，`auth: true` 时带 AUTH PLAIN）、MAIL、RCPT、DATA 和 QUIT；`reject:` 可以让 `:greeting`、`:ehlo`、`:mail`、`:rcpt`、`:data` 或 `:message` 中的任意一个以给定的回复失败。`ReceivedMessage` 有 `envelope_from`、`envelope_recipients`、`message_data`（已撤销点填充）、`message_header(name)`、`message_body` 和命令的 `transcript`；对 HTML 消息，`message_parts` 会把它解码为 `"subject"`、`"text"` 和 `"html"`。客户端在一个连接上发送多封邮件时，每封各有一个 `ReceivedMessage`（每个 MAIL 开始一个，被拒绝的投递也算），在连接结束时一起记录。两者都只接受一个连接，除非 `max:` 指定更多（`received_requests` / `received_messages` 返回全部）。每次等待都有上限：接收器在 `accept_window:`（10 秒）内没有连接就放弃，沉默的客户端在 `read_timeout:`（5 秒）后被断开，`stop`（调用两次也安全）结束它的线程并关闭端口，所以接收器永远不会抢走后面测试的连接。在测试之外（文件顶部）启动的接收器不会被自动停止。

`HttpReceiver.new(keep_alive: true)` 会应答同一连接上后续的请求，用于测试使用 [`keep_alive: true` 客户端](external-services.md#outbound-http)的代码。`max:` 计数的仍是连接，所以要指明等待多少个请求（`received_requests(2)`）；`http_connection`（第一个连接为 1）相同的两个请求共用了一个连接。保持的连接在 `read_timeout:` 内没有请求时结束，或在预设的 `headers:` 含有 `"Connection" => "close"` 的响应之后结束。接收器一次只服务一个连接：有别的客户端在等待时，它会关闭空闲的连接，除非那是 `max:` 中的最后一个。

要通过 TLS 接收，请在测试文件中 require `cybertrain/test/tls`，并把 `tls:` 传给 `start`：`"tls"` 用于 https URL（下文的 `WebSocketReceiver` 则为 `wss`）或基于 TLS 的 SMTP，`"starttls"` 用于会切换到 TLS、且在此之前不接受邮件的 `SmtpReceiver`：

```ruby test/integration/tls_hook_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"
require "cybertrain/test/smtp_receiver"
require "cybertrain/test/tls"

class TlsHookTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
    Cybertrain.config.mail_delivery_method = :test
  end

  test "the webhook goes over https" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls")
    SignupHook.post(hook.url("/hooks/signup"), "ann@example.com")   # https://127.0.0.1:<port>/hooks/signup
    assert_equal "/hooks/signup", hook.received_request.http_target
  end

  test "the mail is sent after STARTTLS" do
    Cybertrain.config.mail_delivery_method = :smtp
    smtp = Cybertrain::Test::SmtpReceiver.new
    port = smtp.start(tls: "starttls")
    mailer = Cybertrain::Mailer.new(host: "localhost", port: port, tls: "starttls", from: "app@example.com")
    mailer.deliver(to: "ann@example.org", subject: "Hi", body: "Hello\n")
    assert_equal ["EHLO localhost", "STARTTLS", "EHLO localhost"], smtp.received_message.transcript.first(3)
  end

  test "a certificate for another host is refused" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.start(tls: "tls", certificate: :wrong_name)
    assert_raises("TLSError") { Cybertrain::HttpClient.new.get(hook.url) }
  end
end
```

接收器出示框架自带的、面向 `localhost` 和 `127.0.0.1` 的证书，被测代码像验证其他证书一样验证它：应用中不需要放宽任何设置。为此，`start` 把测试 CA 写入一个临时文件，并让 `SSL_CERT_FILE` 指向它（该变量之前所指文件中的证书也放在前面），最后一个这样的接收器 `stop` 时会恢复该变量。在此期间，到真实主机的连接可能无法通过验证。`certificate: :wrong_name` 和 `certificate: :untrusted` 出示客户端必须拒绝的证书。https URL 仍然需要应用自己的 `require "cybertrain/net/tls"`；测试文件不会带来它。这些证书的私钥是公开的：绝不要在测试之外信任测试 CA。

接收器也可以故意表现异常，用来测试对方不应答时代码怎么做。`respond_with(mode:)` 接受 `:silent`（读取请求，什么都不写；连接一直保持打开，直到客户端放弃或测试结束，所以客户端的读取会超时）、`:close_after_request`（不应答就关闭连接）、`:close_mid_body`（发送头部和正文的前 `after_bytes:` 个字节，然后关闭连接；`after_bytes: 0` 在头部之后立即切断）和 `:delay`（预设的响应晚 `delay:` 秒发出）。在任何模式下，请求都会在扣下任何东西之前被记录，所以即使没有发出应答，`received_count` 也能说明它已到达：

```ruby test/integration/order_timeout_test.rb
require "test_helper"
require "cybertrain/test/http_receiver"

class OrderTimeoutTest < ActiveSupport::TestCase
  setup do
    Cybertrain.config.http_allow_private = true
  end

  teardown do
    Cybertrain.config.http_allow_private = false
  end

  test "an order the exchange never answers times out" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :silent)          # 读取请求，从不应答
    hook.start
    client = Cybertrain::HttpClient.new(timeout: 0.2)
    assert_raises("TimeoutError") { client.post(hook.url("/orders"), "{}") }
    assert_equal 1, hook.received_count       # 已到达；没有发出应答
  end

  test "a connection closed without an answer is a failure" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_after_request)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.post(hook.url("/orders"), "{}") }
  end

  test "a body cut halfway is a failure, not a short success" do
    hook = Cybertrain::Test::HttpReceiver.new
    hook.respond_with(mode: :close_mid_body, status: 200, body: "x" * 100, after_bytes: 10)
    hook.start
    assert_raises("BadResponseError") { Cybertrain::HttpClient.new.get(hook.url("/orders/7")) }
  end
end
```

订阅也用同样的方式测试，使用 `Cybertrain::Test::WebSocketReceiver`，它是 `127.0.0.1` 上按脚本运行的 WebSocket 服务器：每个连接执行一组 `Cybertrain::Test::WsStep`（`"accept"`、`"send_text"`、`"expect"`、`"silent"`、`"close"`、`"drop"`、`"echo_until_close"` 等），客户端发送的帧去掉掩码后从 `ws_received` 返回。

```ruby test/integration/trades_feed_test.rb
require "test_helper"
require "cybertrain/websocket"
require "cybertrain/test/websocket_receiver"

TICKS = Array.new(0) { "" }   # 常量：块看不到局部变量

# 块写在方法中，它们的参数在那里被使用。
def subscribe_trades(url)
  Cybertrain::WebSocket.subscribe("trades", url, allow_private: true)
    .on_open { |conn| conn.send_text("subscribe") }
    .on_message { |conn, text| TICKS << text }
end

class TradesFeedTest < ActiveSupport::TestCase
  test "a trade message is stored" do
    rx = Cybertrain::Test::WebSocketReceiver.new
    rx.ws_script([Cybertrain::Test::WsStep.new("accept"), Cybertrain::Test::WsStep.new("expect"),
                  Cybertrain::Test::WsStep.new("send_text", "tick"), Cybertrain::Test::WsStep.new("echo_until_close")])
    rx.start
    subscribe_trades(rx.url("/trades"))
    Cybertrain::WebSocket.start!               # 测试程序从不启动订阅
    # ... 最多轮询 TICKS 几秒 ...
    Cybertrain::WebSocket.stop!
    assert_equal ["tick"], TICKS
    assert_equal "subscribe", rx.ws_received[0].rec_data
  end
end
```

`Cybertrain::WebSocket.random_source = -> { 0.5 }` 让重试间隔变得精确。本仓库的 `test/websocket_integration.rb` 展示了一个完整的测试。

## 测试日志与错误报告

响应的 `X-Request-Id` 就是请求的 ID。要读取日志行，测试在它观察的工作期间把一个 `StringIO` 交给 `Cybertrain.logger`，之后在 `ensure` 中把日志器放回去，这在一个不接收块的专门辅助方法中完成（框架遵循 spikes/NOTES.md 规则 45 和 50，不把 `rescue` 和 `ensure` 写进会 yield 的方法；这两条规则的精简程序在固定的 Spinel 上的运行结果与 CRuby 相同）：

```ruby test/integration/logging_test.rb
require "test_helper"
require "stringio"

class LoggingTest < ActionDispatch::IntegrationTest
  test "a comment's job logs the request's id" do
    post article_comments_path(articles(:one)), params: { comment: { commenter: "Ann", body: "Hi" } }
    rid = response.header("X-Request-Id").to_s
    log = StringIO.new
    perform_jobs_logging_to(log)
    assert_includes log.string, "] [#{rid}] new comment "
  end

  private

  def perform_jobs_logging_to(io)
    saved = Cybertrain.logger
    Cybertrain.logger = Cybertrain::Logger.new(io)
    perform_enqueued_jobs
  ensure
    Cybertrain.logger = saved
  end
end
```

行首的时间每次运行都不同（要比较它，就用 `freeze_time` 冻结），所以比较它之后的部分：级别、标签和消息。应用的请求日志在测试中不输出（`log_level :none`），但失败作业的 `ERROR` 行即使这样也会写出；执行失败作业的测试要像上面那样捕获日志器，否则这一行会出现在测试的行之间。

错误报告送到 `Cybertrain::Test::TelemetryReceiver`，这是随 `cybertrain/telemetry` 那一行一起加载的、位于 `127.0.0.1` 上的收集器。`cybertrain test` 忽略导出的 DSN，所以测试自己赋一个 DSN，并在之后恢复。这个例子运行 examples/blog 的 `NotifyCommentJob`，它接收一条评论，评论已不存在时以 `ActiveJob::DeserializationError` 丢弃作业（[Retries and discards](background-and-operations.md#retries-and-discards)）；请先给教程中的作业加上那一行 `discard_on`，写在 `retry_on` 之上：

```ruby test/integration/error_reporting_test.rb
require "test_helper"

class ErrorReportingTest < ActionDispatch::IntegrationTest
  setup do
    @collector = Cybertrain::Test::TelemetryReceiver.new
    @collector.start
    @saved_dsn = Cybertrain.config.telemetry_dsn
    @saved_private = Cybertrain.config.http_allow_private
    Cybertrain.config.telemetry_dsn = @collector.dsn          # http://public@127.0.0.1:<port>/1
    Cybertrain.config.http_allow_private = true               # 否则 HttpClient 拒绝环回地址
  end

  teardown do
    Cybertrain.config.telemetry_dsn = @saved_dsn
    Cybertrain.config.http_allow_private = @saved_private
  end

  test "a job whose comment is gone is discarded and reported" do
    comment = comments(:one)
    NotifyCommentJob.perform_later(comment)
    comment.destroy
    perform_enqueued_jobs                                       # 丢弃不会让测试失败
    event = @collector.received_events(1)[0]                   # 最多等待 5 秒
    assert_equal "NotifyCommentJob", event.envelope_field("transaction")
    assert_equal "Cybertrain::Job::DeserializationError", event.envelope_field("exception.values.0.type")
  end
end
```

`TelemetryReceiver.new(status: 200, max: 50, accept_window: 10.0)` 像收集器那样应答每个信封（另一个 `status:`，比如 429，扮演拒绝的收集器）；`dsn(project = "1", prefix = "")` 是发往它的 DSN，`received_events(count, wait = 5.0)` 返回已到达的内容。每一个都是 `Cybertrain::Test::TelemetryEnvelope`：`envelope_path`、`envelope_auth`（认证头）、`envelope_content_type`、`envelope_body`（三行 JSON）、读取事件字段的 `envelope_field("a.b.0.c")`（不存在时为 `""`），以及读取信封头的 `envelope_header_field(name)`。`extra` 中含有点的键会被整体读取，因为在对象中会先取路径里构成键的最长部分：`envelope_field("extra.job.attempt")`。在测试中启动的接收器会在测试之后停止，和其他接收器一样。

在测试中添加的订阅者会在下一个测试之前被移除（`config/app.rb` 添加的会保留），每个测试之前，报告器会投递仍在队列中的内容并忘记去重的时间窗口，所以两个测试中的同一个失败都会被报告。对于读取订阅者收到内容的测试，`Cybertrain.error.drain_reports` 会等待（最多 2 秒）队列中的报告：

```ruby
# 在测试文件顶部：
REPORTS_SEEN = Array.new(0) { "" }
class SeenReports < Cybertrain::ErrorSubscriber
  def report(event)
    REPORTS_SEEN << event.error_class
    nil
  end
end

# 在测试中：
Cybertrain.error.subscribe(SeenReports.new)
get "/articles/999999"
Cybertrain.error.drain_reports
assert_equal 0, REPORTS_SEEN.size             # 404 不会被报告
```

## gen 在测试类中拒绝的写法

gen 把测试类改写成方法：`test "shows it" do` 变成 `def test_shows_it`（`[A-Za-z0-9_]` 之外的 ASCII 字符变成 `_`，其他字符变成 `_u<hex>_`（小写的码点，以 `_` 结尾），所以 `"ログ"` 是 `test__u30ed__u30b0_`，`"café x"` 是 `test_caf_ue9__x`；`-n` 接受方法名，也接受写出的名称），`setup do` 和 `teardown do` 块变成调用 `super` 的 `setup` 和 `teardown` 方法。凡是改写不能原样搬过去的内容，都会让这个文件被拒绝，绝不会悄悄生成错误的副本或丢掉测试：

- 不是纯字符串字面量的测试名（插值），或带有 gen 不读取的转义的测试名（`\u`、`\x`、`\c`、`\C`、`\M` 或八进制：请直接写出字符本身；`\n`、`\t` 和 `\"` 会被读取）；
- 同一个类中方法名重合的两个测试，包括 `def test_x`；
- 同一个类中同时有 `setup do` 和 `def setup`（`teardown` 同理），以及父类是应用基类的类中不调用 `super` 的 `def setup` 或 `def teardown`（基类的 `setup do` 块就不会运行）；
- 带参数的 `def test_x`，或写在 `private` 或 `protected` 之后的 `def test_x`（Minitest 只运行公开的测试方法）；
- `setup { }` 和 `setup :name`（请写 `setup do ... end`），以及 `test`、`setup` 或 `teardown` 上的块参数；
- 测试、setup 或 teardown 主体中的 `next`、`break` 或 `redo`，包括在主体的 `if`、`unless`、`case` 或 `begin` 之中（请用 `return`），以及 `return <value>`（每个都返回 nil）；
- 嵌套在另一个类或模块中的测试类、打开了两次的测试类，以及重新打开的 `ActiveSupport::TestCase` 中的 `setup do`（请写一个带 `setup do` 的应用基类并继承它）；
- gen 无法放进类体的 `test`、`setup` 或 `teardown` 行（在条件、循环、字符串或 heredoc 中）、不以 `end` 结尾的单行形式、后面还有代码的 `end`，以及混用制表符和空格的缩进；
- 参数不是字符串字面量的 `require_relative`。

被拒绝的文件不会让 `spin run gen` 停止，所以开发服务器、`cybertrain db migrate` 和 `cybertrain build` 照常工作：gen 写出一个只输出原因的 `gen/tests.rb`，`cybertrain test` 不编译，输出 `<path>:<line>: <reason>` 并以 1 退出。请修正它指出的那一行。`test "name" do` 也可以写成 `test"name"` 或中间用制表符。写在 `private` 之后的 `test "x" do` 不会被拒绝，但它在副本中会成为私有方法，运行时失败（Rails 会运行它）：请把测试写在 `private` 之上。其他已知限制：包含文本 `_u3042_` 的名称与把它换成 `"あ"` 的名称方法名相同（同一个类中 gen 会拒绝这一对）；模块中的 `def setup` 不检查 `super`；应用基类之下两层的类，即使那个基类没有定义 `setup`，也会被要求调用 `super`；测试文件被拒绝期间，`spin run gen -- --check` 不比较 `gen/test/` 中过时的副本（CI 会在 `cybertrain test` 处失败）。

`cybertrain test` 还会以同样的方式拒绝：`test/test_helper.rb` 或 `test/support/` 中的顶层 `test`、`setup` 或 `teardown`（它们永远不会运行）、顶层的 `def render_inline`（它会替换框架的那个）、`assert_select ... do` 和 `render_inline ... do`，以及[运行测试](#running-the-tests)中所说的重复的顶层辅助方法。类形式的文件只能通过 `cybertrain test` 运行：在 `spin test` 下，它的类体会抛出 “class-form tests run with `cybertrain test FILE`”。

## 顶层形式

测试文件也可以在顶层写 `test` 块；这样的文件既可以在 `cybertrain test` 中运行（像这里一样，使用程序的应用和夹具），也可以在 `cybertrain spin test` 下运行：

```ruby test/legacy.rb
require "test_helper"

setup do
  Cybertrain.config.http_allow_private = true
end

teardown do
  Cybertrain.config.http_allow_private = false
end

test "shows an article" do
  client = Cybertrain::Test::Client.new(Cybertrain::Test.app)
  res = client.get("/articles/#{articles(:one).id}")
  assert_response res, :success
  assert_includes res.body, articles(:one).title
end

Cybertrain::Test.run!
```

顶层的 `setup do` 和 `teardown do` 在其文件的每个测试前后运行。`cybertrain spin test` 把每个 `test/*.rb` 编译成单独的程序，并把输出与 `test/<name>.rb.expected` 比较；在那里既不清空表也没有夹具（它们需要 gen 的表清单），由 `Cybertrain::Test.run!` 运行该文件的测试。在 `cybertrain test` 中，文件的测试在清空和加载夹具之后与其他测试一起运行，`run!` 什么也不做。在 `spin test` 下没有东西会为这个文件启动应用，所以这样的文件要自己启动，并且不使用夹具；子系统的辅助方法也不会加载，在那里用到它们的文件要加上 `require "cybertrain/test_help/all"`。`Cybertrain::Test::Client` 带着 cookie 存储驱动应用，包括 CSRF（`client.get`、`client.post(path, fields, headers)`、`client.follow_redirect!`、`client.response`，以及两个参数的 `assert_response res, :ok` 和 `assert_redirected_to res, path`）。涉及 SQLite 的测试的快照来自编译后的二进制文件：在框架的检出中用 `script/regen-snapshot test/<name>.rb`，或者 `rm -f build/test/<name>; cybertrain spin test test/<name>.rb; ./build/test/<name> > test/<name>.rb.expected 2>&1`。

## 从另一个测试套件驱动服务器

在测试环境中启动的服务器（`CYBERTRAIN_ENV=test cybertrain server`，或带同样变量的已构建二进制文件的 `server`）可以由另一个进程中的测试套件驱动。为此，它与其他环境有两点不同。

**防伪造保护**是关闭的，除非 `config/app.rb` 设置了 `csrf`，这和 `cybertrain test` 以及 Rails 的测试环境一样，所以 spec 中不带令牌的 `post` 不会被拒绝。设置了 `c.csrf = true` 的应用在所有环境中都保留这项检查。

**时钟。** 驱动方套件中的 `travel_to` 只移动它自己进程的时钟，从不移动服务器的时钟。设置 `CYBERTRAIN_TEST_CLOCK=1`（或 `true`）后，带有 `X-Cybertrain-Test-Time` 的请求会在它指定的时刻运行：

```sh
CYBERTRAIN_ENV=test CYBERTRAIN_TEST_CLOCK=1 cybertrain server
curl -H 'X-Cybertrain-Test-Time: 1767225600' http://127.0.0.1:3000/
```

值是自纪元起的整秒数（UTC），1 到 12 个 ASCII 数字：`1767225600` 是 2026-01-01 00:00:00 UTC。请求就像在 `travel_to` 块中一样运行：`Time.current`、记录的时间戳、会话的有效期以及框架读取的其他所有时间都回答这个时刻，在请求运行期间保持冻结，请求结束时时钟恢复原状。没有这个头的请求，或者值是其他任何形式（空、符号、小数、空格、更多位数）的请求，按真实时间运行。在其他任何环境中，这个变量会使启动停止。

这是用于测试的机制，一次只处理一个请求：时钟属于整个进程，所以同时处理的两个请求会看到彼此的时间。驱动方套件像测试套件那样逐个发送请求，服务器保持默认的一个 worker。

## 升级

某个版本在应用测试方面的变化，按版本列在[升级](upgrading.md#notes-by-version)中。

## 持续集成

`cybertrain new` 会为应用写出 `.github/workflows/ci.yml`，其中有两个作业：

| 作业 | 何时运行 | 做什么 |
| --- | --- | --- |
| `test` | 每个拉取请求，以及每次推送到 `main` | `cybertrain check`，然后 `cybertrain test`：用 CRuby，不安装 Spinel |
| `compiled` | 每次推送到 `main`，以及带有标签 `ci:compiled` 的拉取请求 | `spin lock && git diff --exit-code spin.lock`、`SPIN_DEBUG=1 spin run gen -- --check`，然后 `cybertrain test --compiled` |

请把 `test` 设为拉取请求必须通过的检查（在仓库的分支保护规则或规则集中）。`compiled` 不能充当这个检查：没有标签时它会被跳过，而 GitHub 把跳过的作业算作通过。标签需要你在仓库中自己创建；给一个打开的拉取请求加上它，就会启动第二阶段。请给修改了类型或元编程的拉取请求，或者合并后想立即发布的拉取请求加上它；否则由 `main` 告诉你结果，或者在推送之前在自己的机器上运行 `cybertrain test --compiled`。`main` 上的 `compiled` 变红，说明有一个无法发布的修改：在合并其他任何东西之前先修好它。

如果应用的编译太久，无法每次都用发布版本的级别，可以对每个拉取请求用 `-O 0` 编译，尽早知道 Spinel 拒绝什么，把 `-O 2`（发布版本运行的代码）留给每晚的运行。在工作流中加入 `schedule`，删除作业 `compiled` 的 `if:` 一行（它排除了没有标签的拉取请求和定时运行），并把级别传给它的最后一个步骤：

```yaml .github/workflows/ci.yml (节选)
on:
  # push 和 pull_request 保持不变
  schedule:
    - cron: "0 18 * * *" # 每晚，在默认分支上

# 作业 `compiled` 的最后一个步骤
      - name: Tests (compiled)
        env:
          CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}
          LEVEL: ${{ github.event_name == 'schedule' && '2' || '0' }}
        run: ruby -I "$CYBERTRAIN_PATH" "$CYBERTRAIN_PATH/exe/cybertrain" test --compiled -O "$LEVEL"
```

推送到 `main` 时也用 `-O 0` 编译，因此发布之前要等每晚的运行变绿，或者在自己的机器上运行 `cybertrain test --compiled`。如果仍然是一个 C 编译器进程在处理整个程序，或者 runner 内存不足，就加上 `--jobs=2 --split-parts=16`：分成 16 个部分，每次编译两个。

`cybertrain check` 不需要 Spinel，也不写任何文件，它回答 `spin.lock` 是否就是 `spin lock` 会写出的内容，`gen/` 是否就是 gen 会写出的内容，以及代码中写到的局部模板、辅助方法、路由、动作和翻译是否存在。有错误时，它会指出每一处的文件和行，并以 1 退出（[检查应用](check.md)）。

两个作业都调用本仓库的 `setup-cybertrain` 动作（[.github/actions/setup-cybertrain](../../.github/actions/setup-cybertrain/action.yml)），并固定在 CLI 的发布标签上；该动作安装 SQLite、zlib 和 OpenSSL 的头文件以及 Ruby，从 `spin.lock` 中读取应用锁定的框架提交，并取得该提交的框架。像作业 `test` 那样以 `spinel: false` 调用时，它到此为止；否则它会运行该框架的 `cybertrain doctor` 和 `cybertrain setup`（`~/.cybertrain/spinel` 按 Spinel 版本和 runner 镜像缓存）。工具链的步骤变化时，变化的是这个动作，而不是每个应用的副本。提交是从 `spin.lock` 读取的：无论是默认的 git 依赖还是索引中的版本（`--version`），`spin.lock` 里都记有提交；用 `--path` 创建的应用把框架的检出作为 `framework-path` 传给动作。
