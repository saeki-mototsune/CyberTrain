---
description: "把 CyberTrain 应用升级到新版本：每个版本都相同的分步流程及其命令，以及各版本的说明。"
source_sha256: e866709c1f1d9937c92bf7e6023c7eeb962390d9d1b7d565c8bc1e29b392c13f
---
# 升级

如何把应用迁移到更新的 CyberTrain 版本。每个版本的流程都相同：下面每一节是一个步骤，按顺序排列，附有命令以及正确结果的样子。某个版本在流程之外还要求的事情，见[各版本说明](#notes-by-version)。

## 开始之前

在应用目前所用的版本上，从一个可以退回的状态开始：

```shell 终端 — 应用目录
git status --short
cybertrain version
cybertrain test --compiled
```

<!-- list: points -->
- `git status --short` 什么也不打印：一切都已提交，这样后面每个步骤都会显示为各自的差异。
- `cybertrain version` 打印命令的版本。应用的版本是 `spin.lock` 中 `[lock.cybertrain]` 下的 `version`。两者相同，否则 `cybertrain test` 会停下。
- `cybertrain test --compiled` 通过（如果该版本的命令还没有这个选项，`cybertrain test` 本身就会编译）。现在失败的测试要先在旧版本上修好：之后你就分不清它和升级造成的失败了。
- 生产环境有今天的备份（[运维：备份、VACUUM、健康检查](background-and-operations.md#operations-backups-vacuum-health-check)）。某个版本可能会改变数据库中存储的内容。

在改动任何东西之前，先阅读目标版本的说明。跳过若干版本的应用，要按从旧到新的顺序阅读中间每个版本的说明。

## 安装新命令

gem 和框架从同一个标签发布，每个版本都针对一个 Spinel 版本编写，并用它编译应用（[Spinel 是如何安装的](install.md#how-spinel-is-installed)）。所以升级从新命令和它固定的 Spinel 开始：

```shell 终端 — 任意目录
gem install cybertrain -v X.Y.Z
cybertrain version
cybertrain doctor
cybertrain setup
```

`cybertrain version` 打印 `cybertrain X.Y.Z`。`cybertrain doctor` 的输出以版本及其固定的 Spinel 开头，`cybertrain X.Y.Z, pinned to Spinel SPINEL_TAG`；这台机器上已有该 Spinel 时，有一行 `spinel    ok`。已有时，`cybertrain setup` 会说 `nothing to install`，这个版本没有移动固定的 Spinel 时就是如此。没有时，`cybertrain setup` 把新的 Spinel 构建到 `~/.cybertrain/spinel/<release>/`，需要几分钟；旧的保留不动，`~/.cybertrain/bin` 中的链接改为指向新的。

运行 spin 的命令在第一次需要时会自己完成同样的安装，下一步的 `cybertrain spin lock` 也在其中。在这里运行 `cybertrain setup` 只决定等待发生在什么时候。

## 修改版本

安装新命令之后，`cybertrain update` 会替你完成这一步的修改：

```shell terminal — the app's directory
cybertrain update
```

它为每个改动的文件打印 `update` 和路径，然后运行 `cybertrain spin lock`，并像 `cybertrain test --compiled` 那样运行测试，因为代码正是在换到新版本时可能不再能编译：gen、用新框架和新 Spinel 编译、运行。加上 `--skip-test` 时只做修改，重新锁定和测试由你自己运行；在一次中途停下的运行之后再运行，会从重新锁定处继续。路径依赖，以及所在发布版本比命令更新的应用，会在改动任何文件之前被拒绝。指向分支的 git `ref` 会保留不变，只重新锁定：如果该分支不在新发布版本上，请先把它改成新标签。本节其余部分说明它做了什么，供手动操作时参考。

`cybertrain update VERSION`（`X.Y.Z` 或 `vX.Y.Z`）会把应用迁移到指定的发布版本，旧版本也可以，并把指向分支的 `ref` 固定为该版本的标签。指定的版本与命令不同时，重新锁定之后的测试由该版本自己的命令运行，即用 `ruby` 运行 spin 取得的框架包中的 `exe/cybertrain`：它会安装自己的 Spinel，并像它的 `cybertrain test` 的编译运行那样生成、编译并运行测试（适用于有该命令的 0.4.2 及以后的版本）。之后本命令会拒绝该应用，请用 `gem install cybertrain -v VERSION` 安装新版本的命令。RubyGems 会运行已安装的最新版本的命令，所以迁移到旧版本之后，请在每条命令前指定版本，如 `cybertrain _VERSION_ db migrate`，或者卸载较新的版本。

`cybertrain` 命令会拒绝框架版本与自己不同的应用（[把应用迁移到新版本](install.md#moving-an-app-to-a-new-release)）。所以应用要在两个文件中跟上命令：

1. `spin.toml`：`[dependencies]` 下的 `cybertrain` 一行指向新标签，`ref = "vX.Y.Z"`。
2. `spin.lock`，从零重新写出：

```shell 终端 — 应用目录
rm spin.lock
cybertrain spin lock
```

它打印 `locked 4 package(s)`，`git diff spin.lock` 显示 `[lock.cybertrain]` 下新的 `version` 和新的 `ref`（标签对应的提交），框架依赖的 HTTP 层（[HTTP 服务器](how-it-works.md#the-http-server)）、MySQL 驱动和错误报告的发送器换了版本时，还在 `[lock.spinel-http]`、`[lock.spinel-mysql]` 和 `[lock.spinel-telemetry]` 下显示它们。不执行 `rm` 的话，`spin lock` 会保留已锁定的提交，差异为空。有其他依赖的应用，或者依赖 spin 索引中某个版本的应用，按[把应用迁移到新版本](install.md#moving-an-app-to-a-new-release)所述重新锁定。

`cybertrain new` 写出的文件中还有两个写明了版本。应用里有它们时一并修改：

<!-- list: points -->
- `Dockerfile`：`gem install cybertrain -v X.Y.Z`。镜像用这个命令构建，版本与锁定的不一致时，其中的 `cybertrain build` 会停下。
- `.github/workflows/ci.yml`：`setup-cybertrain@` 后面的标签（[持续集成](testing.md#continuous-integration)）。`cybertrain update` 还会把还不是两个阶段的旧文件改成两个阶段（[各版本说明](#notes-by-version)）。

当某个版本把框架的一部分移到软件包中时，`cybertrain update` 还会为用到它的应用添加这个软件包及其 require 行；要添加的行见该版本的说明。

在命令与 `spin.lock` 一致之前，`server`、`build`、`db`、`test` 和 `generate` 会在运行 spin 或写出文件之前停下，退出状态为 1，并显示“`error: this application's framework is cybertrain A.B.C (spin.lock), but this cybertrain command is X.Y.Z.`”。`cybertrain spin ...` 从不做这项检查。

## 重新生成并阅读差异

`gen/` 中的生成代码是提交到仓库的，新框架的生成器可能把它写得不一样（[构建时代码生成](how-it-works.md#build-time-code-generation)）：

```shell 终端 — 应用目录
SPIN_DEBUG=1 cybertrain spin run gen
git status --short gen/
git diff gen/
```

生成器对它改动的每个文件打印 `wrote`，对其余文件打印 `identical`。请阅读差异：这就是该版本在应用所编译的代码中改变的部分；版本说明中写着“在 `spin run gen` 之后”的条目，由这一步完成。差异为空，说明该版本在这里没有任何改变。

生成器拒绝应用代码中的某些内容时，会停下并给出说明原因的消息。要改什么写在该版本的说明里；改好后再次运行命令。

## 再次运行生成器

生成器写进 `app/`、`config/` 和 `test/` 的代码属于应用，`spin run gen` 不会碰它。能把这类代码更新到最新的生成器，要在应用中再运行一次。目前这样的生成器是 `generate authentication`，适用于用了它的应用。这个生成器来自软件包 cybertrain-authentication；还没有该软件包的应用请先添加：

```shell 终端 — 应用目录
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
```

然后运行生成器：

```shell 终端 — 应用目录
cybertrain generate authentication > authentication.upgrade 2>&1
patch -p1 < authentication.upgrade
```

传入生成应用时用过的选项（`--invite-only`、`--confirmable`）。生成器写出缺少的文件和一个补充所缺列的迁移；对于每个它会写成不同内容的已有文件，它不做改动，而是打印一行 `manual` 和一段差异。`patch -p1` 应用这些差异；你编辑过的文件的差异要手工应用，`manual` 行指出已被替换的文件要删除（[再次运行生成器](authentication.md#running-the-generator-again)）。

再运行一次而不再打印 `manual` 行时，这一步就完成了。这时删除 `authentication.upgrade`。其他生成器（`scaffold`、`attachment`、`job`、`helper`、`component`）只写新代码；某个版本对它们以前写出的代码有什么改变，列在该版本的说明里。

## 迁移数据库

```shell 终端 — 应用目录
cybertrain db migrate
cybertrain db status
```

`db migrate` 对生成器添加的每个迁移打印 `== <version> <Name>: migrating` 并应用它，然后重新写出 `db/schema.rb` 和 `gen/` 中的模型；之后 `db status` 的每一行都显示 `up`。框架自己的表（`cybertrain_jobs`）不需要迁移：第一个接触它的进程会补上缺少的列。

改变已有数据存储方式的版本，会在说明中指定一个 `db` 命令。在这里对开发数据库运行它，部署时再对生产数据库运行一次（[部署](#deploy)）。这样的命令运行两次也是安全的。

## 应用版本说明

逐个主题过一遍[各版本说明](#notes-by-version)中该版本的那一节。每一条都写明什么变了、该怎么做。应用没有用到的内容，对应的条目不需要处理。

大多数条目会在下一步以编译错误或失败的测试的形式被发现。发现不了的，是那些关于已存储的数据、cookie、日志以及应用代码之外其他东西的条目：读取日志的脚本、代理、监控。这些要靠阅读来确认。

## 运行测试

```shell 终端 — 应用目录
cybertrain test --compiled
cybertrain build
```

`cybertrain test --compiled` 针对新框架编译测试并通过。修复失败的测试时，`cybertrain test` 用 CRuby 在几秒内运行它们；但它不会显示哪些代码不再能编译。`cybertrain build` 编译生产环境运行的二进制文件 `dist/<app>`，其中嵌入了视图和 `public/`。新版本要求的设置如果缺失，这个二进制文件会在启动时停下，并给出指明该设置的消息，所以部署之前要按生产环境的方式启动它一次（[生产预演](../deploy.en.md#2-6-a-production-rehearsal)）。

然后提交各步骤改动的所有内容：`spin.toml`、`spin.lock`、`gen/`、`db/`、生成器的文件以及你自己的修改。

## 部署

按以下顺序：

1. 在每台构建应用的机器上安装新命令（在[部署教程](../deploy.en.md#upgrading-the-framework)中是服务器；使用 Kamal 时是 `Dockerfile`），并在那里运行 `cybertrain setup`。命令与 `spin.lock` 不一致时，部署的构建会停下。
2. 把说明中指出的设置和密钥加入环境（[配置与环境变量](configuration.md#configuration-and-environment-variables)）。
3. 做一次备份。
4. 说明有要求时，在第一个新进程启动之前停止所有旧进程（`server`、`worker`、`feeds`）（[进程角色](background-and-operations.md#process-roles)）。
5. 照常部署：构建，`./<app> migrate`，然后是说明指定的 `db` 命令，最后是新进程。

要退回时，切换到上一次的构建并重启（[回滚](../deploy.en.md#rolling-back)）。这样做不会回滚迁移，改写过已存储数据的 `db` 命令也不会被撤销。除非该版本的说明写明旧版本能读取改写后的数据，否则在运行这样的命令之后退回，就意味着恢复第 3 步的备份。

## 一个版本需要哪些步骤

每个版本都要执行所有步骤；版本不需要某个步骤时，大多数步骤会立刻结束。是否需要，由每个步骤自己说明：

| 步骤 | 无事可做的情形 |
| --- | --- |
| 安装新命令 | 命令：没有。它的 Spinel：`cybertrain setup` 说 `nothing to install` 时 |
| 修改版本 | 没有：每个版本都会改 |
| 重新生成 | `git status --short gen/` 什么也不打印 |
| 再次运行生成器 | 运行后既没有 `manual` 行也没有 `create` 行 |
| 迁移 | `cybertrain db status` 没有 `down` 行 |
| 应用说明 | 下面没有该版本的一节 |
| 测试、部署 | 没有 |

次版本（`X.Y` 到 `X.Y+1`）可能包含兼容性变更，这时下面会有它的一节（[兼容性契约](../compatibility.md#changing-a-contract)）。补丁版本（`X.Y.Z` 到 `X.Y.Z+1`）不含兼容性变更，也没有说明，下面有对应一节的补丁版本除外。

## 各版本说明

这一节之后的各节，按从新到旧的顺序，记录每个版本在流程之外要求的事情。每一节以它前后两个版本命名，内部按主题划分。版本说明只写在这里：各主题的指南描述框架现在的样子，上面的流程不提任何具体版本。

## 从 0.6 到 0.7

### 从 0.6.1：Turbo Streams

**Turbo Streams 现在是软件包 cybertrain-hotwire**（[添加软件包](realtime.md#adding-the-package)）：包括广播（`Cybertrain::Stream`）、流端点及其 WebSocket 服务器、`turbo_stream_from`、`signed_stream_name`、`stream_source_path`、`turbo_stream` 构建器，以及 `assert_broadcasts`、`assert_no_broadcasts` 和 `assert_turbo_stream`。`require "cybertrain"` 和 `require "cybertrain/mysql"` 不再加载它们。`require "cybertrain/streams"` 这一行与以前相同，只有带多个参数的 `turbo_stream_from` 调用有变化（见下面第一点）。

`cybertrain update` 会迁移用到它们的应用，并打印它添加了什么，以及在哪里找到第一处使用。手动迁移时，在运行 `cybertrain spin lock` 之前把软件包加入 `spin.toml`：

```toml spin.toml（节选）
[dependencies]
cybertrain-hotwire = { git = "https://github.com/saeki-mototsune/cybertrain-hotwire", ref = "v0.2.1" }
```

如果 `bin/<app>.rb` 和 `bin/db.rb` 中有 `require "cybertrain"` 或 `require "cybertrain/mysql"`，还要在它下面加上这一行：

```ruby bin/<app>.rb（节选）
require "cybertrain/streams"
```

<!-- list: points -->
- `turbo_stream_from`、`signed_stream_name` 和 `stream_source_path` 的多个参数是同一个流的名称的各个部分，与 Rails 一样。在 0.6.1 中，每个参数各是一个流。请把 `turbo_stream_from @article, "news"` 写成 `turbo_stream_from streams: [@article, "news"]`。旧的写法不会有任何提示：它的页面会打开流 `"articles:12:news"`，收不到更新。请搜索带逗号的 `turbo_stream_from`。
- `turbo_stream` 的 `template:` 渲染的视图，与局部模板一样，只能看到它的 `locals:` 和实例变量（[模板](#from-061-templates)），不再能看到渲染它的模板的局部变量：请把它用到的内容放进 `locals:`。软件包为 `v0.2.0` 的应用必须随此版本升级到 `v0.2.1`；否则，在模板中给 `template:` 加上 `locals:` 会抛出 `undefined helper`。
- 对于视图辅助方法和测试断言，gen 会指出缺少的行和软件包；对于 Ruby 代码则不会：只调用 `Cybertrain::Stream.broadcast*` 的应用没有这一行也能构建，编译器只给出警告 `uninitialized constant Cybertrain::Stream`，执行到该调用时才抛出 `NameError`。手动迁移时，请搜索 `Stream.broadcast`。
- 用 `cybertrain spin test` 运行、并且用到广播断言的文件，要加上 `require "cybertrain/test_help/streams"`：`cybertrain/test_help/all` 不再包含它们。
- `turbo_frame_tag`、`dom_id`、`format.turbo_stream`、`render turbo_stream:`、`stream_*` 设置，以及动作自己的 Server-Sent Events（`stream`、`Cybertrain::SSE`）不需要软件包。基于 `cybertrain/core` 的应用如果只是为了 `Cybertrain::SSE` 才写了流的那一行，可以改为 require `cybertrain/http/sse`。

### 从 0.6.1：AI 代理与其他程序

**供 AI 代理和其他程序使用的访问功能是 0.7.0 新增的，它是软件包 cybertrain-agent**（[设置](agents.md#setting-it-up)）。基于 0.6.1 或更早版本的应用无需任何改动。

跟随框架 `main` 分支并在那里用到这项功能的应用，现在需要这个软件包。`require "cybertrain"` 和 `require "cybertrain/mysql"` 不再加载 `cybertrain/agent`，`cybertrain generate agent_tokens` 改由软件包提供，而在 `bin/gen.rb` 有软件包的那一行之前，`spin run gen` 会拒绝带 `agent:` 的路由。令牌和应用中的文件都保持不变。

`cybertrain update` 会迁移这样的应用，并打印它添加了什么，以及在哪里找到第一处使用。手动迁移时，在运行 `cybertrain spin lock` 之前把软件包加入 `spin.toml`：

```toml spin.toml（节选）
[dependencies]
cybertrain-agent = { git = "https://github.com/saeki-mototsune/cybertrain-agent", ref = "v0.1.5" }
```

然后把它的那一行加入 `bin/gen.rb`，放在 `require "cybertrain/generator"` 下面：

```ruby bin/gen.rb（节选）
require "cybertrain/generator/agent"
```

如果 `bin/<app>.rb` 和 `bin/db.rb` 中有 `require "cybertrain"` 或 `require "cybertrain/mysql"`，还要在它下面加上这一行：

```ruby bin/<app>.rb（节选）
require "cybertrain/agent"
```

已有此软件包旧版本的应用必须升级到 `v0.1.5`：在 `spin.toml` 中写 `ref = "v0.1.5"`，然后运行 `cybertrain spin lock`。0.1.1 会让 gen 停在 `params.expect(:id)`，而 scaffold 现在写的正是它。

要放弃这项功能，请从路由中去掉所有 `agent:` 并运行 `spin run gen`，它会删除 `gen/agent.rb`，即使 `bin/gen.rb` 中已没有那一行。令牌的模型引用了 `Cybertrain::Agent`，所以只要应用中还有这些模型，就请保留软件包和它的行；`bin/gen.rb` 中的那一行要先于软件包去掉。

### 从 0.6.1：接收邮件

**接收邮件的功能现在是软件包 cybertrain-mailbox**（[接收电子邮件](external-services.md#receiving-e-mail)）：包括 `Cybertrain::Mailbox`、`Cybertrain::InboundMail`、relay ingress、辅助方法 `receive_inbound_email_from_mail` 和 `receive_inbound_email_from_source`，以及 `cybertrain generate action_mailbox` 和 `generate mailbox`。你的 mailbox 及其测试、数据表和其中的邮件、ingress 的路径和密码都保持不变。只发送邮件的应用无需任何改动。

`cybertrain update` 会迁移接收邮件的应用，并打印它添加了什么，以及在哪里找到第一处使用。算作使用的有：`app/mailboxes` 中的 Ruby 文件，对 `cybertrain/mailbox` 或 `cybertrain/inbound_mail` 的 `require`，以及 `Cybertrain::InboundMail::TooLarge` 或 `Cybertrain::Mailbox::RoutingError` 这两个名称（例如写在作业的 `retry_on` 中）。手动迁移时，在运行 `cybertrain spin lock` 之前把软件包加入 `spin.toml`：

```toml spin.toml（节选）
[dependencies]
cybertrain-mailbox = { git = "https://github.com/saeki-mototsune/cybertrain-mailbox", ref = "v0.1.0" }
```

并把它的那一行加入 `bin/gen.rb`，放在 `require "cybertrain/generator"` 下面：

```ruby bin/gen.rb（节选）
require "cybertrain/generator/mailbox"
```

<!-- list: points -->
- `bin/<app>.rb` 和 `bin/db.rb` 不需要新的行：和以前一样，由 `gen/app.rb` require `cybertrain/mailbox`。
- 在 `bin/gen.rb` 有这一行之前，`spin run gen` 遇到 `app/mailboxes` 中的 Ruby 文件，或作业的 `retry_on` 或 `discard_on` 中的错误名称时会停止，打印添加软件包的命令，并且什么都不写。只有 `require` 时不会停止，但构建需要该软件包。
- 在 `gen/app.rb` 中，`app/mailboxes` 的行现在排在 `app/controllers` 的行之后，而不是之前。`gen/mailboxes.rb` 与以前相同。控制器可以在方法中引用 mailbox，但不能再在类体中引用。
- 要停止接收邮件，请删除 `app/mailboxes` 及其测试和上述其他使用，然后运行 `spin run gen`，它会删除 `gen/mailboxes.rb`，即使 `bin/gen.rb` 中已没有那一行。`bin/gen.rb` 中的那一行要先于软件包去掉。数据表和原始邮件会留在数据库中，直到你把它们删除。

### 从 0.6.1：认证

**`cybertrain generate authentication` 现在是软件包 cybertrain-authentication**（[生成](authentication.md#generating-it)）。已有认证的应用无需为这次迁移做任何改动：生成的代码属于应用自己，它所调用的内容仍在框架中。因此 `cybertrain update` 不会为它添加任何东西。

运行生成器之前，无论是第一次运行，还是再次运行（使用 `--force`、使用 `--confirmable`，或从 0.4 升级），都要先添加软件包：

```shell 终端 — 应用目录
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.6
```

`spin.toml` 中该软件包为旧版本的应用，必须随此版本升级到 `v0.1.6`：在其中写 `ref = "v0.1.6"`，然后运行 `cybertrain spin lock`。gen 会拒绝 0.1.0 生成的 `resume_session`（[会话值保持类型](#from-061-params-session-cookies-and-the-request)）。

旧生成器写出的代码保持不变，而在此版本中，它可能把上传的文件当作密码：这时密码是文件名和大小组成的文本，别人猜得到。只有设置密码的本人才能发送这样的文件。请用以前的选项再次运行 `cybertrain generate authentication`，并把它为 concern `Authentication` 和控制器打印的差异一起应用。

<!-- list: points -->
- 选项不变。没有软件包时，命令打印上面那一行，以状态 1 退出，并且什么都不写。
- `spin install` 构建的命令不再能生成认证，因为它无法运行软件包的生成器。请使用 `gem install cybertrain` 安装的 `cybertrain`。

### 从 0.6.1：测试

- **`cybertrain test` 用 CRuby 运行，不编译任何东西。** 以前那种由 Spinel 编译的运行现在是 `cybertrain test --compiled`：参数、输出、退出状态和二进制文件的复用都不变。两者都以一行说明测试是怎样运行的结尾。在 CRuby 下通过，并不说明应用能够编译（[CRuby 运行发现不了的问题](testing.md#what-the-cruby-run-does-not-find)）。
- **修改每个依赖 `cybertrain test` 进行编译的脚本**：部署脚本、pre-push 钩子、GitHub 之外的 CI、Rake 任务。在那里改写为 `cybertrain test --compiled`。不用 `cybertrain update` 而手动迁移到 0.7.0 的应用会保留旧的 `.github/workflows/ci.yml`，其中的 `cybertrain test` 从此会在**不编译任何东西的情况下**通过：请加上 `--compiled`，或运行 `cybertrain update`。
- `cybertrain update` 把 `.github/workflows/ci.yml` 改成两个阶段：每个拉取请求上不需要 Spinel，用 CRuby 运行测试；每次推送到 `main`，以及在带有标签 `ci:compiled` 的拉取请求上，编译后运行（[持续集成](testing.md#continuous-integration)）。与 `cybertrain new` 写出的内容一致的文件会被替换。在你编辑过的文件中，它给 `cybertrain test` 那一行加上 `--compiled`，使其继续测试原来测试的内容，并输出改成两个阶段的差异：用 `patch -p1` 应用，或从中复制。找不到这样一行的文件保持不变，并给出警告。
- 改成两个阶段后，请把作业 `test` 设为仓库的必需检查，并创建标签 `ci:compiled`。
- 新增 `cybertrain check`：不需要 Spinel，说明 `spin.lock` 和 `gen/` 是否最新，以及代码中写到的局部模板、辅助方法、路由、动作和翻译是否存在（[检查应用](check.md)）。
- `cybertrain build` 和 `cybertrain test` 会先运行它的规则，有错误时以退出状态 1 停下。迁移之后请运行一次 `cybertrain check`，并修复它找出的问题：每个错误都是一执行就会失败的代码行，或缺失的文本。部署来不及等待修复时，可用 `--skip-check` 跳过这些规则。
- 这些规则需要 Prism，Ruby 3.3 自带。使用 Ruby 3.2 时，请在开发环境和 CI 中运行 `gem install prism`：没有它，`cybertrain check` 以 2 退出，`cybertrain build` 和 `cybertrain test` 输出 `rules not checked:` 后继续。
- 新增 `cybertrain gen`：不需要 Spinel 就能重新写出 `gen/`，改动路由或模型之后 `cybertrain check` 会要求运行它。
- CRuby 无法运行测试时，例如 Ruby 无法加载 `fiddle` 时（`cybertrain doctor` 会说明如何安装），`cybertrain test` 输出 `preview unavailable: <reason>` 并以 2 退出。`--compiled` 不需要 `fiddle`。
- 系统测试现在采用应用自己的 `max_body_bytes` 和 `body_limits` 设置；此前无论 `max_body_bytes` 设为多少，测试用的服务器都接受最大 10 MiB 的请求体。发送内容超过设置的系统测试会像生产环境一样得到 413：请调高设置，或减少发送的内容。

### 从 0.6.1：控制器

控制器现在接受 Rails 的写法：`def new`、`around_action`、lambda、`if:` 和 `unless:`、`only: :show`、`ActionController::Base`（[回调](requests.md#callbacks)）。为 0.6 写的代码大多无需改动。但有些行现在的含义变成了 Rails 中的含义，所以请查找以下各项：

<!-- list: points -->
- **多个 `after_action` 从最后声明的开始执行。** 在顺序重要的地方，把这些行倒过来。
- **再次声明的回调会替换前面那一行**，不论那一行在本类还是父类，连同它的选项和位置；以前两者都会执行。要用于两组动作，请写一行并列出两组，或给方法取两个名称。
- **`only:` 和 `except:` 中的 String 现在与 Symbol 一样是动作的名称**；以前它不匹配任何动作。因此有两种写法会让动作失去保护：`skip_before_action :auth, only: %w[edit]` 以前仍对 `edit` 执行 `auth`，现在不再执行；`before_action :auth, except: %w[show]` 以前对 `show` 执行，现在不再执行。反过来，`before_action :auth, only: %w[show]` 以前从不执行，现在会执行。请在回调和 skip 的行中查找 `%w[` 和引号。
- **在 skip 下方再次声明的回调会执行。** 写了 `skip_before_action :auth` 之后，在它下方或子类中的 `before_action :auth, only: :edit` 以前不起作用。
- **只有最后一行 `layout` 有效**；以前是第一个适用的有效。请用一行 `layout :choose_layout` 代替多行。`layout nil` 是父类的布局，gen 会拒绝类方法中的 `layout`。
- **skip 上的 `only: []` 什么也不跳过**；以前它会跳过所有动作。`allow_unauthenticated_access` 和 `skip_forgery_protection` 也是如此。gen 会拒绝把自己的默认值 `only: []` 原样传下去的类方法：请写 `only: nil, except: nil`。0.4 的生成器写出的 `def self.allow_unauthenticated_access(only: [], except: [])` 只要保持生成时的样子，默认仍然开放所有动作，gen 会打印警告，提醒您修改它。gen 看不出 `*actions` 是空的：在那里请不要写 `only:`。
- **找不到回调的 skip 会被拒绝。** 如果没有任何地方声明过该回调：删除该行，或加上 `raise: false`。如果写在声明上方：移到下方。如果该回调已经对所有动作跳过，又跳过了一次：删除第二个。常见的例子是父类已经写了 `allow_unauthenticated_access`，而控制器又写了一次。
- **没有任何 `rescue_from` 接住的错误有自己的状态码**：`RecordNotFound` 以 404 返回 `public/404.html`，`RecordInvalid` 和 `RecordNotSaved` 返回 422，`StaleObjectError` 返回 409，都不再是 500，也都不作为错误上报。生成的 `rescue_from Cybertrain::RecordNotFound` 可以保留，也可以删除。
- **CSRF 检查是控制器的第一个回调。** 应用中只要有 `skip_forgery_protection`，`prepend_before_action` 就会在检查之前运行，令牌错误的请求也不例外。不应如此的回调请用 `before_action` 声明。此时，令牌错误的直接上传会返回 403。无论 `protect_from_forgery` 写在哪里，检查都保持这个位置，除非该行带有 `if:` 或 `unless:`：这时它在该行所在的位置运行，在 Rails 中则始终如此。
- **块以控制器自身的身份运行。** 只写名称来调用类方法的块需要改为 `self.class.per_page`。`{ |c| c.do_thing }` 的行为与以前相同。
- **只有一个参数的 `rescue_from` 块得到的是错误**，而不是控制器。`{ |c, e| ... }` 的行为与以前相同。`with:` 指定的方法如果有参数，也会得到错误。
- concern 的 `class_methods` 中声明回调的方法以前不起作用，现在会在调用它的控制器中声明这些回调。请确认这是你想要的。
- gen 现在会拒绝以前略过的写法：`before_action(*NAMES)`、`before_action(&:check)`、`send(:before_action, ...)`、既不是 Symbol 也不是 lambda 的 `if:`、既没有块也没有方法名的 `etag`、concern 中写在 `included do` 之外的声明，以及没有相应方法的 `layout :name` 和 `allow_browser block: :name`。请逐个写出名称，或写成方法。
- `def new_action` 仍然有效。不要在一个类中同时定义它和 `def new`，也不要自己定义 `verify_authenticity_token`、`handle_unverified_request`、`protect_against_forgery?` 或 `verified_request?`：没有代码会调用它们，所以 gen 会拒绝。
- `ActionController` 和 `Rails` 现在是框架的模块。如果你自己的类或模块用了其中的名称，请改名。

### 从 0.6.1：路由

`config/routes.rb` 接受 Rails 中的写法（[路由](requests.md#routing)），0.6 的写法仍然有效，包括 `do |articles|`。第一行 `Cybertrain::Routes.draw do` 也是如此；`cybertrain new` 现在写 Rails 的 `Rails.application.routes.draw do`，cybertrain-authentication 和 cybertrain-agent 的生成器从 `v0.1.4` 起接受这一行。有几种写法现在画出的路由与以前不同。迁移后请运行 `cybertrain gen`，并阅读每一条以 `note:` 开头的行，其中写有以前的路径或辅助方法。请查找以下几点：

<!-- list: points -->
- **约束会越过它能匹配的 "/" 或 "."。** 带有 `constraints: { id: /[^.]+/ }` 的 `/posts/:id` 会先于写在下面的路由取走 `/posts/1/edit`；`/.+/` 会取走扩展名。只要一个段且不含扩展名时，请写 `/[^\/.]+/`。
- **约束的对象要写在调用中。** `constraints(Level.new(low: 3))` 会连同参数一起到达服务器，以前参数会丢失。gen 拒绝 `constraints(LEVEL)` 和 `constraints(level)`：请把 `Level.new` 写在那里。
- **这样的对象要求构建应用的地方有 `ruby`。** 调用中带有参数时（`constraints(Level.new(low: 3))`），`cybertrain build` 用 Ruby 运行 gen，没有 Ruby 就会停止；lambda 以及带参数的 `redirect`、`direct` 块也是如此。请在进行构建的机器或 Docker 阶段的 PATH 中放入 `ruby` 3.2 或更高版本；新应用的 Dockerfile 已经包含它。不带参数的 `Level.new` 不需要，构建好的二进制文件也不需要。
- **`resources` 块中的 `constraints(id: ...)` 对嵌套路由的 `:post_id` 也有效。** 内层的约束取代外层同名的约束，以前两者都有效。`jobs_page` 受它周围的约束限制。
- **`member` 或 `collection` 块中的 `resources`** 位于 `/posts/:id/parts` 或 `/posts/parts`，辅助方法是 `parts_path`；以前是 `/posts/:post_id/parts` 和 `post_parts_path`。要保持原样，请把这一行移到块外。
- **`delete :destroy, on: :collection` 是 `DELETE /posts`**，七个动作中任何一个用 Symbol 写时都是如此；以前是 `/posts/destroy`。用 String 则保持原来的路径：`delete "destroy", on: :collection`。
- **`resources` 块中的 `root` 是 `/posts`**，即 `posts_root_path`；以前是 `/posts/:post_id` 和 `post_root_path`。
- **`format: true` 要求有扩展名。** 如果没有扩展名的路径也要响应，请去掉这个选项。
- **`get` 等动词的选项写错时，gen 不再停止。** 它与 Rails 一样成为动作的参数，gen 会给出提示。
- **没有斜杠的 `redirect("new")` 会转到 `/new`**，无论当前在哪个页面。
- **`with_options do |o|` 的选项只对在 `o` 上的调用有效。**
- **`member`、`collection`、`new` 和 `on:` 互相嵌套会被拒绝。** 请并列书写。
- **辅助方法保留请求路径中的可选段**（在 `scope "(:locale)"` 之下是 `/ja`），因此含有链接的 `cache` 块需要把它放进键里：`<% cache [params[:locale], @article] do %>`（[片段缓存](background-and-operations.md#fragment-caching)）。
- 命名空间中 `get "/"` 的辅助方法给出 `/admin`，以前是 `/admin/`。其他辅助方法的名称都不变；Rails 的名称不同时，两个都可以使用。

### 从 0.6.1：动作的响应

`render`、`redirect_to`、`head`、`fresh_when`、`send_file` 和 URL 辅助方法现在接受与 Rails 中相同的写法（[响应](requests.md#answering)）。迁移之后请运行 `cybertrain check`：凡是从代码行能看出的，它会找出以下各项中的跨主机重定向、第二次响应，以及会放行所有人的防护。其余的请自己查找。

<!-- list: points -->
- **重定向到其他主机会抛出** `ActionController::Redirecting::UnsafeRedirectError`，既不是路径也不是 URL 的文本也是如此。本来就要离开网站的重定向（例如去支付页面）请加上 `allow_other_host: true`。
- **使用 cybertrain-oauth 的应用也需要这个选项**，否则每次登录都会抛出异常。这一行是生成器写进你的应用的，所以请手动添加：在 `app/controllers/oauth_controller.rb` 中，给带有 `authorize_url_for` 的 `redirect_to` 在 `status: :see_other` 旁边加上 `allow_other_host: true`。
- **第二次响应会抛出 `AbstractController::DoubleRenderError`**；以前它会取代第一次。请在第一次之后写 `return`。如果 `rescue_from` 处理器要替已经渲染过的动作响应，请在它自己的 `render` 之前写 `self.response_body = nil`。
- **做出响应的方法返回 true**：`render`、`redirect_to`、`head` 等以前返回 nil。如果 `require_admin` 以 `redirect_to` 结尾，那么对于被它拒绝的访问者，`return unless require_admin` 现在会继续执行。请让该方法以 `false` 结尾，或者先写 `require_admin`，再写 `return if performed?`。`cybertrain check` 会发出警告（`answer-is-true`）。
- **没有 `respond_to` 时，`render :name` 和 `render partial:` 也遵循请求的格式。** 如果 `show.html.erb` 旁边有 `show.json.erb`，对 JSON 请求，`render :show` 会用后者响应；以前是页面。写 `formats: :html` 则仍是页面。
- **`render json:` 中的时间写作 `2026-01-02T03:04:05.000Z`**；以前在 Hash 中是 `2026-01-02 03:04:05 UTC`。请告知使用你的 API 的人。
- **模型自己的 `as_json` 会在更多地方使用**：框架的 `to_json`（`user.to_json`）和 `include:` 中的记录都会用它；以前两者都读取列。如果 API 依赖你的 `as_json` 省去的列，那里不再有这一列。
- **没有设置 `Cybertrain.url_root` 时，动作和页面中的 `*_url` 以请求的主机开头**；以前以 `http://localhost:3000` 开头。这个主机是客户端发送的，所以在生产环境中请设置 `Cybertrain.url_root` 或 `CYBERTRAIN_HOSTS`。在集成测试中，这个主机是 `www.example.com`。
- **`redirect_back` 比较主机时不看端口。** 同一主机其他端口上的 `Referer` 现在也会被跟随。
- **对 `/x.md` 的请求，格式是 `:md`**；以前是未知格式。
- **`format.json { render plain: text }` 以 `application/json` 发送**，其他格式同理；以前是 `text/plain`。在 `format.xml` 和 `format.svg` 中，把客户端写的内容交给 `render xml:` 或 `render body:` 之前请先转义。
- **`host:`、`protocol:`、`port:`、`only_path:` 和 `params:` 现在是 URL 辅助方法的选项**；以前它们被写进查询字符串。需要这种名称的参数时，请写 `params: { host: "x" }`。`subdomain:`、`domain:`、`tld_length:`、`trailing_slash:` 和 `script_name:` 会抛出异常。
- **String 键是查询参数**：`posts_path("format" => "json")` 是 `/posts?format=json`；以前是 `/posts.json`。`direct` 和 `resolve` 的块以及你自己的解析器得到的是 Symbol 键。
- **在 `render` 之前设置的状态码和内容类型会保留**；以前 `render` 会写入 200 和它自己的类型。`head :no_content` 不发送 `Content-Type`。
- **`response.headers` 是一个对象，不是 Hash。** 它可以像 Hash 一样读写，且不区分大小写。需要 Hash 的地方请调用 `to_h`。
- **记录的 ETag 会改变一次**，因此客户端会把每个页面重新加载一次。现在 `updated_at` 精确到微秒。
- **没有 `type:` 的 `send_data` 从文件名得出类型**；以前是 `application/octet-stream`。`expires_in` 之后的 `fresh_when public: true` 现在是 public，以前是 private。
- gen 会拒绝没有代码调用的 `def default_url_options`、`response.content_type = :json`（请写 `self.content_type = :json`）、Rails 没有注册的 `format.`，以及 `response.stream`。它也不允许把 `polymorphic_path`、`polymorphic_url` 及其 `edit_`、`new_` 形式用作你自己的辅助方法名称。

### 从 0.6.1：params、会话、cookie 与请求

`params`、`request`、`session`、`flash` 和 `cookies` 现在返回与 Rails 中相同的内容（[请求说了什么](requests.md#what-the-request-says)、[Cookie 与会话](requests.md#cookies-and-the-session)）。迁移之后请运行 `cybertrain gen` 和 `cybertrain check`：对于确定是按旧行为写的代码行，gen 会停下；对于可能是的，check 会给出警告。然后查找以下各项。

<!-- list: points -->
- **`params.expect(:id)` 返回值本身**，而不是带有该名称的 Hash。原来写 `params.expect(:id)["id"]` 的地方，请写 `params.expect(:id)`。原来写 `params.expect(tags: [])["tags"]` 的地方，请写 `params.expect(tags: [])`。
- **这个值既不能作查询条件，也不能作属性。** `User.find_by(params.expect(:name))` 以前查找的是该名字；现在它会把客户端发送的文本当作 SQL 执行，所以 gen 会拒绝这一行，`where`、`delete_by`、`update_all`、`create` 等也一样。请写 `User.find_by(name: params.expect(:name))`。经由局部变量或方法的同类写法（`name = params.expect(:name)`，之后 `User.find_by(name)`）由 `cybertrain check` 找出。
- **会话的值保持自己的类型。** `session[:user_id] = user.id` 以前读出来是 `"5"`，现在是 `5`：对它调用 `.empty?` 会抛出异常，`== "5"` 为 false，而 `.to_i` 和 `User.find_by(id: session[:user_id])` 对两者都有效。在 `cybertrain generate authentication` 写出的 concern `Authentication` 中，`resume_session` 需要 `.to_s`：

  ```ruby
  id = session[:session_id].to_s
  return nil if id.empty? || id.size > 18
  ```

  遇到旧的写法，gen 会停下并说明。如果应用把 `session` 交给另一个对象、用计算出来的键保存，或调用 `session.update`，gen 无法判断，也不会提示：这时请自己写上 `.to_s`。
- **把会话的值与文本比较的防护，现在会放行所有人。** 在 `session[:locked] = true` 之后，`head :forbidden if session[:locked] == "true"` 不再拦住任何人，`["true", "1"].include?(session[:locked])` 和 `case session[:locked]` 的 `when "true"` 也一样：值是 `true`，不是 String。gen 不会在这些行停下；`cybertrain check` 会发出警告（`session-value-text`）。请写 `session[:locked].to_s == "true"`，它也能正确读取旧的会话。
- **0.6 的会话仍然能打开，其中保存的是 String。** 所以 0.6 的 `session[:admin] = false` 是 String `"false"`，会被当作真。请用 `== true` 比较，或更换 `secret_key_base`，后者会让所有人退出登录。回退到 0.6 之后，每个值又会读作 String。
- **`session[:x] = nil` 读出来是 nil**，而不是 `""`。需要 String 的地方请写 `session[:x].to_s`。
- **`request.format` 是对象**，不是 Symbol。`request.format == :json` 和 `respond_to` 与以前一样有效。在 `when :json` 之前请写 `case request.format.to_sym`；在测试中比较它，或在列表或 Hash 中查找它时，请加上 `.to_sym`。`"#{request.format}"` 现在是 MIME 类型 `"application/json"`。对未注册的扩展名，以前格式是 `:unknown`，现在 `to_sym` 是 nil。
- **带 `_` 的名称不是请求头**：与 Rails 一样，`request.headers["x_token"]` 为 nil。请写 `request.headers["X-Token"]`。
- **cookie 的 `expires:` 遇到不是时间的内容（例如 String）会抛出异常**；以前得到的是随浏览器关闭而结束的 cookie。小于 1,500,000,000 的 Integer 是从现在算起的时长，所以 `expires: 1.hour` 可以使用。
- **`flash.now[:notice]` 会取代同一请求中用 `flash[:notice] =` 设置的消息**；以前下一个页面还会显示那条消息。
- **未允许的参数会抛出异常。** `Article.new(params[:article])` 和 `update(params.nested(:article))` 抛出 `ActiveModel::ForbiddenAttributesError`，对这样的参数调用 `to_h` 抛出 `ActionController::UnfilteredParameters`。请允许这些名称，或写 `to_unsafe_h`。
- **请求为 `user=x` 时，`params.require(:user).permit(:name)` 是 500**，与 Rails 一样；以前是 400。想要 400 请写 `params.expect(user: [:name])`。对 `require` 和 `expect` 来说，只含空白的值视为不存在。
- **请求中的列表不是 SQL**：`where(params[:ids])` 会抛出异常。请写明列名，`where(id: params[:ids])`。`params[:ids]` 是 Array，但它的 `class` 不是，所以请用 `is_a?(Array)` 代替 `.class == Array`。
- **`params[:x]` 可能是列表、一层或文件**，不论名称是什么；以前这三种都是 nil。对 `?id[]=1`，`Article.find(params[:id])` 返回 Array；对 `password[]=x`，`params[:password].to_s` 是 `["x"]`，不再是 `""`。`params.expect(:id)` 在这种情况下返回 400。允许什么都不发送的地方，请写 `params.permit(:password)[:password].to_s`：`permit` 会去掉列表和层。表单中的文件以前只能由 `params.upload(:avatar)` 得到，现在 `params[:avatar]` 也是它。
- `params[:controller]` 和 `params[:action]` 现在已被设置，所以看不到请求中同名的参数。因此在动作里 `params.empty?` 总是 false：请查询您要的那个名称，如 `params[:q].nil?`。
- `notice`、`alert` 和 `reset_session` 现在是每个控制器的方法。如果你自己的方法或动作用了其中的名称，它会取代框架的方法：两者都要用时请改名。在模板中，你自己的辅助方法或局部变量优先。

### 从 0.6.1：环境

- **开发和测试以外的环境采用生产环境的默认值。** 设置 `CYBERTRAIN_ENV=staging` 时，0.6.1 从磁盘读取视图，会话 cookie 不带 `Secure`，并自动生成密钥。现在这样的进程与生产环境一样，需要用 `cybertrain build` 构建的二进制文件和 `CYBERTRAIN_SECRET_KEY_BASE`。如果预发布环境通过明文 http 提供服务，请为它设置 `c.session_secure = false`。
- 空的 `CYBERTRAIN_ENV` 视为未设置。
- `Cybertrain.env` 可以回答 `production?`、`local?` 等提问，`config/environments/*.rb` 存放单个环境的设置（[环境](configuration.md#environments)）。在添加这样的文件之前，一切不变。要使用它们，请在 `config/app.rb` 的 `configure` 块之后加上 `require_relative "../gen/environments"`，并为要运行的**每个**环境写一个文件，包括开发和测试：只要有一个文件，没有对应文件的环境就会让程序停止。

### 从 0.6.1：模型与数据库

现在每个 `belongs_to` 都有写方法 `comment.article = article`（[声明关联](associations.md#declaring-associations)）。在 0.6.1 中只有多态 `belongs_to` 才有。运行 `spin run gen` 之后需要检查：

1. 以关联名传给 `new`、`create`、`update` 或 `assign_attributes` 的记录（`Comment.new(article: article)`）以前被忽略，现在会设置外键。nil 清空外键，其他任何值，包括 id 和请求中的文本，都会抛出 `ArgumentError`：请用 `article_id:` 给出。请在 app/、lib/ 和 test/ 中搜索属性里的关联名，去掉不应改变外键的那些。
2. 您在模型文件中自己写的 `def article=` 仍然取代生成的写方法，而上述四个方法现在也会调用它，值为 nil 时也一样。请在 app/models 中搜索 `def <association>=`，确认每一个都能接受记录和 nil。
3. 写在 concern 中的 `def article=` 现在会被生成的写方法遮盖。请把它移到模型文件中。
4. 外键为字符串列的必需 `belongs_to` 现在会以 “can't be blank” 拒绝外键 `"0"`，与整数列中的 0 一样：`"0"` 不是任何已保存记录的 id。请为该行填入父记录的 id，或把关联声明为 `optional: true`。

`includes`、`preload` 和 `with_attached_*` 现在在 `first`、`last`、`find`、`find_by`、`find_by!` 和 `find_each` 中也会预加载（[用 `includes` 预加载](associations.md#preloading-with-includes)）。0.6.1 只在 `to_a` 和 `each` 中预加载，关联在读取时才查询。无需任何改动。如果这样取得的记录很少读取其关联，请去掉 `includes`：它的查询现在每次都会执行。

`new`、`create`、`update` 和 `assign_attributes` 遇到模型没有写方法的名称时，现在会抛出 `Cybertrain::UnknownAttributeError`；0.6.1 会丢弃该名称，值也就丢失了。`cybertrain check` 能找出它读得到的名称。放行的名称比模型拥有的还多的 `params.permit`，它不一定都能发现：请运行测试，把该名称从 `permit` 中去掉，或者给模型加上 `attr_accessor`。模型文件中自己写的写方法（`def handle=(text)`）现在会按其名称被调用，而 0.6.1 会忽略它。

模型中自己写的名为 `update!`、`destroy!`、`generate_token_for` 或 `find_by_token_for` 的方法，现在会取代框架的同名方法。

`record.dup` 现在与 Rails 一样，是带有原记录各个值的新记录：它没有 id、错误、`created_at` 和 `updated_at`，`save` 会插入一行。在 0.6.1 中，已保存记录的副本仍是同一条记录，保存它会覆盖原来的行。请在 app/、lib/ 和 test/ 中搜索对记录调用的 `.dup`；本意是修改该行的地方，请使用记录本身。附件、富文本以及等待保存的嵌套记录留在原记录上，`attr_readonly` 的属性可以在副本上设置。`has_secure_token` 的令牌会随其他值一起复制：如果该列是唯一的，请在保存前将其设为 nil。

`accepts_nested_attributes_for` 的子记录现在只随父记录验证一次，原来在保存时还会再验证一次：子记录的 `before_validation` 只运行一次，对父记录调用 `save(validate: false)` 会保存其规则所拒绝的子记录。在子记录的规则和回调中，父记录是正在保存的那条记录，而不是数据库中的行。

查询方法现在的行为与 Rails 相同（[条件与查找](models.md#conditions-and-finders)）。有些在 0.6.1 中能用的调用，结果会有所不同。请在 app/、lib/ 和 test/ 中逐项查找：

1. **两次 `order`。** 第二次的排序原来会替换第一次的，现在加在它后面。如果 scope `recent` 中带有排序，`Article.recent.order(:title)` 现在先按 scope 的排序：请写 `reorder(:title)`。`order(nil)` 和 `order("")` 不再去掉排序：请写 `reorder(nil)`。`order_sql` 也改为追加：要替换请写 `reorder(Arel.sql("..."))`。
2. **两次 `select`。** 第二次的列会加到第一次的列表中。要替换列表，请写 `unscope(:select).select(:title)`。
3. **在 relation 上使用 `find_or_create_by` 和 `find_or_initialize_by`。** 新记录一开始就带有 relation 的相等条件：`Article.where(draft: true).find_or_create_by(title: "Hi")` 现在会创建草稿。如果不要草稿，请在模型上调用，或在没有该条件的 relation 上调用。这个调用不再收窄 relation 本身；其间由另一个进程插入的行也会被找到，所以包在外面的 `Cybertrain::DB::UniqueViolation` 的 `rescue` 可以去掉。
4. **在带 `limit` 或 `offset` 的 relation 上使用 `find_each`。** 它原来忽略这两者，现在从 offset 开始，到 limit 为止。需要遍历所有行时请去掉它们。relation 带有排序时，因为它按 id 遍历，会在日志中写入警告：请用 `reorder(nil)` 去掉排序；如果顺序重要，请用 `to_a` 加载记录。
5. **`with_lock`** 返回块的值，而原来返回 nil。请检查以它结尾且返回值被使用的方法。
6. **Date 与 datetime 列。** 传给查找方法或写入方法的 Date 是 UTC 的零点。原来的条件比较的是日期文本，它不等于任何存储的日期时间，而 `update` 会拒绝 Date。要表示 `Time.zone` 中的一天，请传入它的零点 `time.beginning_of_day`。传给 date 列的 Time 取其日期。
7. **通过直接的 writer 赋入的、不是日期的文本**（`event.held_on = params[:held_on]`）会使记录无效，与 `update` 一样；原来它被存为 NULL。请处理 `save` 返回的 false，或写 `event.held_on = Cybertrain::Cast.date_or_nil(params[:held_on])` 以保持 NULL。
8. **传给 `?` 的 Array**（`where("id IN (?)", ids)`）是值的列表，而原来会抛出异常。为每个值写一个 `?` 的代码仍然可用。误传给 `where("title = ?", value)` 的 Array 不一定再被拒绝：请检查那些 `rescue` 或测试依赖 `ArgumentError` 的调用。
9. **scope 不能再使用的名字。** 如果 scope、`enum` 的标签或模型 concern 的 `class_methods` 中的方法与某个新的查询方法同名，`spin run gen` 会停下：`reorder`、`reverse_order`、`in_order_of`、`rewhere`、`invert_where`、`excluding`、`without`、`unscope`、`unscoped`、`merge`、`eager_load`、`references`、`take`、`second`、`third`、`sole`、`find_sole_by`、`create_or_find_by`、`first_or_create`、`destroy_by`、`delete_by`、`touch_all`、`in_batches`、`find_in_batches`、`insert`、`update`、`destroy`、`map`、`each_with_index`。scope 也不能与计算方法（`group`、`having`、`sum`、`minimum`、`maximum`、`calculate`）同名，也不能与[列表](models.md#the-records-as-a-list)的方法（如 `filter`、`index`、`sample` 或 `records`）同名。请重命名该 scope 或方法及其调用处；对 enum 请加上 `prefix:` 或 `suffix:`。
10. **`or` 之后的 `build` 和 `create`** 只带有两边共同的条件。在 `article.comments` 上，文章的键优先于链中的 `where(article_id: ...)`。
11. **MySQL：`lock.first`、`lock.find` 和 `lock.find_by`** 现在会锁住该行；原来只有 `to_a` 加锁。请检查以不同顺序加锁的事务。
12. **Array 中的 nil。** `where(year: [2001, nil])` 现在也匹配没有年份的行；`where.not(year: [2001, nil])` 原来什么都不匹配，现在匹配年份为其他值的行。请特别检查以 `delete_all`、`destroy_all` 或 `update_all` 结尾的调用；不想包含 nil 时写 `years.compact`。
13. **`?` 的值不够**时会抛出 `ArgumentError`。原来缺少的值被绑定为 NULL，条件不匹配任何行。
14. **给 SQLite 命名参数传值的 Array**（`where_sql("year = :y", [2001])`）也会抛出异常。请写 `where("year = :y", y: 2001)`。
15. **被连接表的 Hash**（`where(comments: { approved: true })`）按该表的列类型转换其中的值。其中的 json 列或加密列会抛出 `ArgumentError`，空的 Hash 不匹配任何行。
16. **`find("1abc")`** 与 Rails 一样会找到 id 为 1 的记录；原来会抛出 `Cybertrain::RecordNotFound`。如果整段文本必须是数字，请先行检查。
17. **`select` 未加载的 date 或 datetime 列**，赋值后（`event.held_on = day`）即视为已写入：`save` 现在会保存它，原来则保持该列不变。
18. **在 STI 子类上批量写入。** `Admin.insert_all(rows)` 和 `Admin.upsert_all(rows)` 现在会为没有写 `type` 的行写入 `Admin`，`insert` 和 `upsert` 也是如此。原来 `insert_all` 让它保持 nil，所以 `Admin.all` 找不到该行。发生冲突时 `upsert_all` 也会写入 `type`，除非 `update_only:` 没有列出它：属于其他类的现有行会变成 `Admin`，而原来它的 `type` 保持不变。带 `conflict:` 的 `upsert` 只更改 `update:` 中写明的内容。要写入没有 `type` 的行，请在表的模型上调用（`User.insert_all`）。
19. **批量写入中的 `normalizes`。** `insert_all`、`upsert_all`、`insert` 和 `upsert` 现在与 `save` 一样保存规范化后的值，原来则原样保存。以前由它们写入的行可能含有 `where` 找不到的值：请用 `User.normalize_value_for` 重新写入。
20. **被回滚的更新。** 回滚之后，该事务保存过的所有变更都重新待保存，没有回调的模型也是如此，下一次 `save` 会写入它们，与 Rails 一样。以前记录会把这些变更当作已保存，于是它们在没有错误的情况下丢失。若要让记录回到行中的值，请调用 `reload`。
21. **迁移。** 在 MySQL 上，外键会得到 `ActiveRecord::Migration` 用 `name:` 给出的名称，有名称的外键在 `db/schema.rb` 中也会写出名称：下一次导出会加上它们。唯一的 `up` 来自 `extend` 或 `define_singleton_method` 的迁移会被 gen 拒绝；以前它什么也没做就被记录为已运行。

### 从 0.6.1：relation 与计算

**串联方法返回一个新的 relation**，与 Rails 一样，被调用的那个保持原样（[串联得到新的 relation](models.md#a-chain-answers-a-new-relation)）。0.6.1 改变的是被调用的那个。所以，返回值没有被使用的调用，以前会收窄 relation，现在什么也不做：

```ruby
articles = Article.recent
articles.where(draft: false) unless signed_in?   # 现在会显示草稿
```

请最先查找这样的行，因为它们往往用来不让人看到不该看的行。`cybertrain check` 以 `relation-result-unused` 报告它们，并给出应写的那一行 `articles = articles.where(...)`。返回值可能被使用的地方，它不出声。它也不检查 `test/` 和迁移，以及单独对类的查询（`Article.where(...)`）。所以，接收 relation 并收窄它的方法，以及调用它们的行，请自己阅读：

```ruby
def visible(scope)
  scope.where(draft: false)   # 警告：check 不知道 scope 是什么
  scope                       # 草稿也还在
end

visible(articles)             # 不会被报告
```

方法必须返回收窄后的 relation，这里就是把 `scope.where(draft: false)` 作为最后一行，调用处也必须使用这个返回值：`articles = visible(articles)`。对这样的参数，`where`、`rewhere`、`excluding` 和 `where_sql` 会得到警告，链中有其他方法时也一样；只有 `order`、`limit` 等时则不会有任何提示。

串联之前的 `dup` 不再需要，留着也可以。`page` 和 `keyset_page` 仍然收窄被调用的 relation 自身。

`pluck(:id)`、`sum(:views)`、`maximum(:views)`、`group(:state).count` 和 `having` 现在与 Rails 的行为相同（[聚合](models.md#aggregates)）。`pluck_int`、`sum_int`、`count_by` 等带类型的读取方法仍然保留。以下各点 `cybertrain check` 不会报告，请搜索这些名字，并运行测试。

<!-- list: points -->
- **`pluck` 和 `pick` 会解密加密列。** 以前返回的是存储的密文。请确认明文不会进入日志或导出文件；密文由 `pluck_str` 返回。
- **`pluck` 和 `pick` 中 json 列的单元格是值**：Hash、Array 或 nil，不再是文本。请去掉 `JSON.parse`。
- **对 `has_many` 或 `has_one` 用了 `includes` 之后，`pluck` 和 `average` 会抛出** `ArgumentError`，在 `with_attached_*` 之后也一样。请用 `preload` 代替 `includes`；如果它写在 scope 里，请在调用之前加 `unscope(:includes)`。
- **`distinct.average(:views)` 会抛出异常。** 以前它是不同值的平均：要这个结果请写 `average_sql("DISTINCT views")`；要所有行的平均，请去掉 `distinct`。
- **`select` 一列之后的 `count` 不计入该列为 NULL 的行**，带 `distinct` 时数的是不同的值。以前它数所有的行：要这个结果请写 `count(:all)`。`select` 多列之后的 `distinct.count` 会抛出异常：请写 `count(:all)`。
- **relation 的 `==` 比较记录**：与另一个 relation 或 Array 比较记录及其顺序，并加载它们。以前只有同一个对象才为 true：要那样比较请写 `equal?`。
- **b 连接了 a 没有连接的表时，`a.or(b)` 会抛出异常**，与 Rails 一样。以前会在没有该连接的情况下，把 b 的条件用于 a 的行。请在两边都写上连接。
- **Hash 或 Array 中的记录或 relation 在 `to_json` 和 `JSON.generate` 时会抛出异常**：`{ article: @article }.to_json`。请写会将其写出的 `render json: { article: @article }`，或写 `{ article: @article.as_json }.to_json`，有不该显示的列（包括只有模型自己的 `to_json` 才省略的列）时加上 `only:` 或 `except:`（[格式与 `respond_to`](requests.md#formats-and-respond_to)）。
- **同一行的两条记录视为相同**：作为 Hash 的键，以及对 `uniq`、`-`、`&` 和 `|`，都与 `==` 一致了。要把每个副本分开计算，请写 `uniq(&:object_id)` 或 `{}.compare_by_identity`。
- **模板中 Hash 的 `select` 和 `reject` 保留原来的键**；以前每个键都变成 String。查找时（`counts[article.id]`），先按键的原样、再按其文本查找。
- **`select(:state).distinct` 为每种 state 给出一条记录**，与 Rails 一样，`size` 数的就是它们。以前连 id 也一起读取，所以每一行都是一条记录。这些记录现在没有 id：要以前的结果请写 `select(:id, :state)`。
- **`in_batches` 和 `in_batches.each` 按连接找到的次数计算一行**，与 Rails 一样，所以带连接的 relation 的分批位置会改变。要以前的分批，请加上 `distinct`。
- **对文本列或日期列求 `average` 会抛出异常**，与 `sum` 一样。以前返回 0.0，或年份的平均值。

### 从 0.6.1：关联

关联现在接受 Rails 的选项，支持作用域、`has_and_belongs_to_many` 和 `inverse_of:`，`save` 会把父记录与子记录一起写入（[关联与继承](associations.md)）。已有的声明保持不变，但有些调用现在的行为与 Rails 相同。下面几项关系到哪些行被保留、哪些行被删除，请先检查它们：

1. **`article.comments.delete_all` 会保留行**，在 `has_many` 声明时没有写 `dependent:` 或写了 `:nullify` 的情况下把它们的键设为 NULL。以前它会删除这些行。请在关联上写 `dependent: :delete_all`，或写 `Comment.where(article: article).delete_all`。如果该列不允许 NULL，这个调用会抛出异常，`cybertrain check` 会以 `association-keeps-rows` 报告它。仅来自外键的 `has_many` 仍然删除行。
2. **through 上的 `post.tags.delete_all` 和 `destroy_all`** 删除的是 tagging。以前它们删除标签。如果要删除的是标签，请写 `Tag.where(id: post.tag_ids).delete_all`。
3. **带 `dependent:` 的 `has_one` 只作用于它读取的那一条记录**，无论是销毁、删除还是置为 NULL。以前它作用于带有该键的所有行。如果可能有多行，请声明带有该 `dependent:` 的 `has_many`，并从 `has_one` 上去掉它；否则这些行会留下，而数据库中有外键时 `destroy` 会抛出异常。
4. **`dependent:` 在关联所在的那一行运行**，与 `before_destroy` 回调按顺序排在一起。以前它在所有回调之后运行。写在这一行之后、统计或复制子记录的回调会发现它们已经不在了：请把它移到 `has_many` 之前，或写 `prepend: true`。`delegated_type` 的 `dependent: :destroy` 在该行自己的 DELETE 之后运行。
5. **嵌套表单可以移动子记录**：`comments_attributes` 中带有 `id` 和 `article_id` 的条目会把评论移到那篇文章，而以前这个键会被忽略。请从该条目的 `permit` 列表中去掉 `article_id`。

下面几项改变读取的结果：

<!-- list: points -->
- **through 会重复一条记录**：每有一个中间行指向它就出现一次，在记录、`size`、`count`、id 和 `includes` 中都是如此。以前每条只返回一次。如果两个中间行可能指向同一条记录，请写 `post.tags.distinct`，或 `has_many :tags, -> { distinct }, through: :taggings`。
- **没有排序的 through 按数据库找到中间行的顺序返回**，而不是按 id，`includes` 加载的也是如此。在顺序或 `limit` 重要的地方请写 `order(:id)`。
- **through 上的 SQL 文本要写明表名。** 两个表都有该列时，`post.tags.where("created_at > ?", day)` 会抛出 “ambiguous column name”：请写 `tags.created_at`，在 Tag 的作用域中也一样。`cybertrain check` 会以 `query-ambiguous-column` 报告它。Hash 条件和 `order(:created_at)` 无需改动。
- **中间表已经连接。** `post.tags.joins(:taggings)` 和 `Post.joins(:tags, :taggings)` 会抛出 “already in the query”，与 through 一起使用的 `left_joins`、`eager_load` 和 `where.missing` 也是如此：请去掉 `:taggings`。条件中可以使用它的表名。`joins(taggings: :tag)` 与 `joins(:tags)` 一起使用也会抛出异常：两者只留一个。
- **`Tag.where(...).or(post.tags)` 会抛出异常**：`post.tags` 有连接，而第一个 relation 没有。请写 `Tag.where(...).or(Tag.where(id: post.tag_ids))`。反过来，`post.tags.or(...)` 只返回该帖子的标签。
- **构建出来的子记录会在列表中。** 在 `article.comments.build` 之后，`article.comments` 会把新评论列在已保存的评论之后，`size` 会计入它，`article.save` 会保存它；它无效时 `save` 返回 false（“Comments is invalid”）。`article.comments` 上的 `find_or_initialize_by` 和 `first_or_initialize` 新建的评论也是如此。页面上的空表单请使用 `Comment.new(article: article)`。
- **列表的 JSON 包含其中未保存的子记录**，Rails 给出 `null` 的地方这里是 `"id": 0`：例如 `create` 失败之后的 `render json: article.comments`。只要已保存的，请写 `article.comments.select(&:persisted?)`。
- `fields_for :comments` 会列出已保存的评论和新的评论，而不只是被赋值的那些。

下面几项改变保存的内容：

<!-- list: points -->
- **未保存的父记录会与子记录一起保存**：`Comment.new(article: Article.new)` 的键是 nil 而不是 0，`save` 会写入两者。父记录无效时它返回 false。
- **你指定的 id 会被保留**：`Comment.create(id: 77)` 和 `new(id: 5).save` 会存储它，以前则会丢弃。请从由其他记录复制来的属性中去掉 `id`。
- 在 `tag_ids=` 中，**没有对应行的 id 会抛出** `Cybertrain::RecordNotFound`，以前则会写入一个不指向任何记录的中间行。`"0"` 和不是数字的文本也是如此，以前它们会被丢弃。此时什么也不写入。单独一个 id，如 `tag_ids: "3"`，视为只有一项的列表；以前它会清空关联。
- **返回 false 的 `update(title: "", tag_ids: [...])` 不改变任何 tagging。** 以前 id 会在校验之前写入。
- **你自己定义的 `tag_ids=` 或 `comments_attributes=`，以及列的写方法，会被** `new`、`create` 和 `update` **调用**，以前它们会绕过这些方法。请在 app/models 中搜索 `def ..=`，确认它仍然做该做的事。
- **在只读的 through 上调用 `create`、`<<` 和 `delete` 会抛出异常**，发生在保存任何内容之前。
- 回调阻止嵌套子记录时，`save!` 抛出 `Cybertrain::RecordInvalid`；以前抛出 `RecordNotSaved`。
- 使用 `update_only: true` 时，`_destroy` 为真且没有 id 的条目会销毁当前子记录。
- **子记录持有其父记录**：修改 `comment.article` 的回调改的就是你手中的那个对象。如果那个对象是用不含计数列的 `select` 加载的，创建评论会抛出 `Cybertrain::MissingAttributeError`：请把该列加入 `select`。
- 为 NULL 的计数器从 0 开始计数，计数会使父记录的 `lock_version` 前进，随父记录一起删除的子记录不再使它减少。
- **已销毁的记录不是新记录**：`new_record?` 返回 false，`destroyed?` 返回 true，`save` 返回 false，以前则会重新插入该行。要保留一份副本，请保存 `record.dup`。对这样的记录使用 `<<` 会抛出 `FrozenError`。
- **在已回滚的事务中创建的记录重新成为新记录**，没有回调的模型也是如此。以前它会保留 id，下一次 `save` 不更新任何行。在其中被销毁的记录重新成为已保存的记录，`save` 会更新它的行。
- 在已回滚的 `transaction(requires_new: true)` 中保存的记录重新成为新记录，并运行 `after_rollback`；以前它会在外层事务提交时运行 `after_commit`。
- **嵌套表单替换 `has_one` 的子记录时，按 `dependent:` 处理。** 以前会把键设为 NULL，键不允许 NULL 时则删除。没有 `dependent:` 时，如果键不允许 NULL，或子记录的 `belongs_to` 为必需，保存现在会抛出 `Cybertrain::RecordNotSaved`：请写上 `dependent: :destroy`，或在 `belongs_to` 上写 `optional: true`。
- `tag_ids=` 中一个 id 给出几次，就写入几个中间行；以前会去掉重复的 id。

gen 现在会拒绝名为 `append`、`push`、`concat`、`clear` 或 `replace` 的作用域：请改名。只加载 `gen/models` 而不加载 `app/models` 的测试没有 `dependent:`：请 require 模型的文件。在 SQL 日志中，through 中间表的连接带有写着两个名称的注释（`/*Post#tags:taggings*/`）。

### 从 0.6.1：模型的声明

模型现在接受 Rails 的写法：`class Article < ApplicationRecord`，按名字、用块、带条件的回调，占多行的 scope 和枚举，`validates_presence_of`，`alias_attribute`（[模型文件](models.md#the-models-file)、[回调](models.md#callbacks)）。为 0.6 写的代码继续有效，包括 `class Article` 和 `before_save { |article| ... }`，什么都不必重写。`cybertrain generate` 现在写出 `< ApplicationRecord`。没有 `app/models/application_record.rb` 的应用不必添加它：gen 会生成这个类。

请运行 `spin run gen`：0.6 的 `gen/` 文件不能与本版本一起工作。然后查找以下各项，因为有些行现在的含义变成了 Rails 中的含义。

回调与保存：

<!-- list: points -->
- **在保存、校验、touch、destroy 或提交上有回调的模型，在事务中保存。** `after_save` 或 `after_create` 中的异常会撤销写入，以前写入会保留。在 SQLite 上，回调运行期间一直持有写锁，所以请把其中的 HTTP 调用或其他慢操作移到任务中。
- **concern 的回调在其 `include` 行的位置运行**；以前在模型自己的回调之后运行。在顺序重要的地方，请移动 `include`。模型及其子类都包含该 concern 时，它们只运行一次。
- **`dependent: :destroy` 的子记录停止自己的 `destroy` 时，`destroy` 返回 false**，`destroy!` 抛出异常。以前父记录会被删除。
- 回调停止保存时，`save!` 抛出 `Cybertrain::RecordNotSaved`，并且不再调用模型覆盖的 `save`。
- **在带参数的回调块中，没有接收者的名字属于类。** 记录和类都没有的名字会被 gen 拒绝；用到记录的名字时，块会成为记录的方法。记录的请写 `article.title`，类的请写 `Article.title`。
- 回调指明的名字不是模型的方法时，gen 会拒绝。

scope 与枚举：

<!-- list: points -->
- **主体中有不止一个查询，或在会运行多次的块中有查询的 scope，不再先收窄 relation。** `scope :mine, -> { where(a: 1).or(where(b: 2)) }` 给出满足任意一个条件的行；以前给出的是满足第一个条件、并且满足两者之一的行。
- **在查询之后返回 nil 的 scope**（`find_by(...)`、`where(...).first`）给出 scope 之前的 relation。
- 标签是常量、而该常量设置了两次、在分支中设置或（无论通过哪个名字）就地修改的枚举，会让 gen 停下。请只设置一次。
- relation 现在有列表的方法，其中包括 `join` 和 `cycle`，所以 scope 以及会生成 scope 的 enum 标签都不能用它们的[名字](models.md#the-records-as-a-list)。
- `validates!` 现在是模型的方法，所以 scope 不能用这个名字。

校验：

<!-- list: points -->
- **带 `minimum:`、`is:`、`in:` 或 `within:` 的 `length:` 拒绝 nil**，与 `allow_nil: false` 或 `allow_blank: false` 并列的 `maximum:` 也是如此。值可以缺失的地方，请加 `allow_nil: true`。
- **规则读取与其同名的内容**：不只是列，还有关联、附件、方法和 `attr_accessor`。`validates :author, presence: true` 以前总是失败，现在有 author 就会通过；`attr_accessor` 上的 `length:` 以前从不失败，现在会拒绝。如果模型文件重新定义了某列的读取方法，规则读取的就是它（`numericality` 除外）。没有任何东西对应的名称会让 gen 停止。
- **false 是空白值**，空的 Array、空的 Hash 和 Unicode 的空白字符也是。boolean 上的 `presence: true` 会拒绝 false：请写 `inclusion: { in: [true, false] }`。`absence: true` 接受 false，`allow_blank: true` 跳过它。带 `presence: true` 的 NOT NULL json 列拒绝 `{}`。供[代理](agents.md)使用的工具也会要求这样的 boolean 参数。
- **`numericality` 检查赋入时的值。** `"abc"`、`"12abc"` 和 true 会被拒绝，以前保存的是 0、12 和 1；带 `only_integer: true` 时，`3.7` 和 `"1e2"` 也会被拒绝。`" 3 "` 和 `"1_000"` 是数字，但与 Rails 一样，对 `only_integer:` 来说不是整数。有这种规则的列在 `post.views = "3"` 之后立刻读出数字，被拒绝的值在表单中按输入的原样显示，把 0 改为 `"x"` 算作更改，decimal 按 scale 舍入后再比较：scale 为 2 时 `"0.001"` 不大于 0。
- **`format: { with: }` 把 nil 当作 `""`**，所以接受空文本的模式也接受 nil。不应接受的地方请加 `presence: true`。
- `errors.add(:title, :blank)` 加入字典中的消息；以前加入的是 Symbol。
- `valid?([:a, :b])` 抛出 `ArgumentError`。请一次询问一个上下文。

属性与 concern：

<!-- list: points -->
- **`normalizes` 作用于更多查询**：`where.not`、Array 的每个值、Range 的两端，以及 `update_all`。为此自行规范化值的代码可以去掉。
- `reload` 让不是列的 `attribute` 回到默认值。
- **对可以为 NULL 的 integer、float 或 decimal 列，只有空白字符的文本是 nil**，与 `""` 相同。以前是 0。
- **在 `concerns/` 之外、并把 `extend ActiveSupport::Concern` 写在嵌套类下方的模块，现在是 concern**，它声明的内容会生效。以前 gen 会忽略它，也会忽略在另一个模块中、位于类、常量或方法下方的 concern。
- **写在类的文件中或与另一个 concern 并列的 concern，如果有 `included` 或 `class_methods` 块，gen 会停止**；以前这些块会丢失。请把该模块移到它自己的文件。
- **concern 的 `included` 块中关于属性的声明现在会作用到模型**：`normalizes`、`attribute`、`store_accessor`、`has_secure_token`、附件、`has_rich_text`、`accepts_nested_attributes_for` 和 `self.locking_column =`。以前 gen 会不加提示地忽略它们，所以请查找那些原本没有效果的行。
- **模型的类方法优先于 concern 中同名的类方法**，与 Ruby 相同。以前 concern 的会取代它。
- `Cybertrain::Model` 的 `add_model_callback`、`transactional_model?` 和 `counter_cached?` 已移除。它们是内部方法。

名字与表：

<!-- list: points -->
- 模型可以放在模块中，也可以读取其他名字的表（[模块中的模型与表名](models.md#models-in-modules-and-table-names)）。
- **gen 会读取 `test/fixtures` 各目录中的夹具**，以前会跳过它们；其中对应不到任何表的文件会被拒绝。
- 主键可以是 UUID 或其他字符串，也可以有另一个名字（[不是整数 `id` 的主键](models.md#keys-that-are-not-an-integer-id)）。
- **有这种主键的表以前在 `db/schema.rb` 中写作 `id: false`，没有模型。** `cybertrain db schema` 和下一次迁移会写出它的主键，gen 随后生成它的模型。引用 `id` 不是整数的表时，需要 `type: :uuid` 或 `type: :string`。

SQL：

<!-- list: points -->
- `default_scope`、`arel_table`、`find_by_sql`、`connection` 和 `association(:name)` 现在与 Rails 中一样可用（[自己编写的 SQL](models.md#sql-of-your-own)）。
- **`count_by_sql` 执行一条完整的语句并返回其中的数字**，与 Rails 相同。它以前接受用于分组的表达式，现在那样写会得到数据库错误：请把 `Article.count_by_sql("LENGTH(title)")` 写成 `Article.group(Arel.sql("LENGTH(title)")).count`，它的键是数据库的值，不再是文本。
- **`to_sql` 把值写进文本**，以前每个值是一个 `?`。把它和自己的绑定值一起传给 `execute` 的代码，现在只传它本身。

### 从 0.6.1：作业的参数

作业的 `perform` 现在接收它自己的参数，包括记录，与 Rails 一样（[作业类](background-and-operations.md#job-classes)）。接收一个 Hash 的 `perform(args)` 仍然可用。请检查以下几点：

<!-- list: points -->
- **Hash 保留它的 Symbol 键。** `perform_later(user_id: 1)` 传给 `perform(args)` 的 Hash，键是 `:user_id`；以前是 `"user_id"`。请读取 `args[:user_id]`，更好的写法是 `def perform(user_id:)`。String 键仍是 String。
- **不带参数的 `perform_later`** 对 `perform(args)` 会抛出 `ArgumentError`，以前它得到 `{}`。请写成 `def perform` 或 `def perform(args = {})`。
- **`perform_later` 返回作业**，而不是该行的 id：id 是 `job.provider_job_id`。
- **`perform_now` 返回 `perform` 的返回值**，而不是 `nil`，并把传入的对象本身交给它。
- **`cybertrain_jobs` 的 `payload` 列**保存 Active Job 的 JSON（`{"job_class":"ReportJob","arguments":[...]}`）。之前的版本入队的行仍会运行：它们的 Hash 以 String 为键，就是那一个参数。`Job.handle` 的种类没有变化。
- 在作业类中，`arguments`、`provider_job_id`、`executions` 以及类方法 `arguments_of` 现在是框架的名字。
- 如果 `perform` 有没有名字的 `*`、块或 `(a, b)`，gen 会拒绝这个作业。

### 从 0.6.1：校验及其错误

<!-- list: points -->
- **每个校验都按其所在行的顺序运行**，与 Rails 相同。以前先运行 `validates` 规则，然后才是 `validate` 方法、`validates_with`、自己的校验器和 `validates_associated`。错误也按新的顺序排列，所以 `full_messages.first` 可能是另一条。
- **`errors.each` 给块一个错误**，而不是属性和消息。`cybertrain check` 会把旧写法报告为错误（`errors-each-pair`），模板中也是如此：

```ruby
# 0.6.1
record.errors.each { |attribute, message| puts "#{attribute} #{message}" }

# 0.7
record.errors.each { |error| puts "#{error.attribute} #{error.message}" }
```

<!-- list: points -->
- `errors.first`、`map` 和 `select` 给出的也是错误。`errors.to_a` 与 `full_messages` 一样，是完整的消息。
- `errors.add` 返回该错误，而不是 nil。

### 从 0.6.1 起：作业的重试、队列和周期性任务

队列、优先级、回调、`rescue_from`、带块的 `retry_on` 以及 `config/recurring.yml` 可以在[作业类](background-and-operations.md#job-classes)中使用了，策略也遵循 Rails 的规则。`cybertrain check` 能找出下面的前三项：

<!-- list: points -->
- **`perform_at` 和 `perform_in` 已移除。** 请写 `ReportJob.set(wait_until: time).perform_later(...)` 和 `ReportJob.set(wait: 1.hour).perform_later(...)`。
- **使用匹配错误的最后一条策略**，而不是第一条。把 `retry_on StandardError` 写在较窄的行之上：写在下面时，它会处理那些行的错误。
- **`limits_concurrency` 的键是一个值或 lambda**，不再是参数的名字。`key: "user_id"` 现在是该类所有作业共用的一个键。请写 `key: ->(args) { args[:user_id] }`。升级时已在队列中的作业保留原来的键。
- **没有 `retry_on` 的作业不会再试**：它在第一次出错时就变为 `failed`，`Job.handle` 块的作业也一样。在 `config/app.rb` 中写 `c.job_max_attempts = 5`，它们就会像以前一样尝试五次。进程死掉的作业仍会再次运行。
- **`perform_now` 遵循策略**：由 `retry_on` 处理的错误会让作业入队，并返回这个错误；由 `discard_on` 处理的错误也会返回。请检查 `perform_now` 外面的 `rescue`，以及期待该错误的测试。
- **`retry_on` 的 `attempts:` 计算作业的每一次运行**，无论它以哪个错误结束。
- **没有上限时入队的行**，即在类声明上限之前入队的行，不计入任何上限。
- **`job_kind` 是实例方法**，即 `WelcomeJob.new.job_kind`；种类就是类名。
- **`cybertrain_jobs` 多了两列**，`queue` 和 `priority`，框架会在首次使用时自己添加。
- **gen 拒绝 Rails 没有的选项**，也拒绝 `config/recurring.yml` 中无法准确表示的时间安排。如果你为 Solid Queue 保留了这个文件，而它的任务也写在 `config/app.rb` 中，请去掉其中一份，否则它们会运行两次。

### 从 0.6.1：异常、表单对象与迁移

`ActiveRecord::RecordNotFound` 等 Rails 的[异常](models.md#exceptions)名称、使用 `include ActiveModel::Model` 的[表单对象](models.md#form-objects)，以及 [Rails 的迁移](models.md#rails-migrations)现在都可以使用。CyberTrain 自己的名称和 `Cybertrain::Migration::Base` 仍然保留，没有什么必须重写。请查找以下各项：

异常：

<!-- list: points -->
- **自己定义了 CyberTrain 现在已有的名称时，gen 会拒绝**，例如 `app/`、`config/`、`lib/` 或 `test/` 中，写在 `module ActiveRecord` 里的 `RecordNotFound = Cybertrain::RecordNotFound`。请删除它。
- **gen 会拒绝在这里不会被抛出的异常的 Rails 名称**，例如 `app/`、`config/`、`lib/tasks/` 和 `db/migrate/` 中的 `ActiveRecord::QueryCanceled`。消息会说明应该 rescue 什么。以前只有 Spinel 给出警告。
- **一些数据库错误有了自己的类**：`NotNullViolation`、`CheckViolation`、`ValueTooLong`、`ValueOutOfRange`、`StatementTimeout`（"database is locked"）和 `NotConnected`，都在 `Cybertrain::DB::` 之下。它们仍然是 `Cybertrain::DB::Error`，所以 `rescue`、`rescue_from` 和 `retry_on` 都能接住；`rescue_from(Cybertrain::DB::Error, exact: true)` 则不能。日志、失败的作业和错误报告中出现的是新名称：查找 `Cybertrain::DB::Error:` 的告警或搜索需要修改。
- **`Cybertrain::DB::ConnectionLost` 也包括被拒绝的登录、不存在的数据库、错误的 URL 和无法打开的 SQLite 文件**，所以针对它的 `retry_on` 也会重试这些情况。
- **`MissingAttributeError` 和 `UnknownAttributeError` 是 `NoMethodError`**，与 Rails 相同。写在它们上方的 `rescue NoMethodError` 现在会先接住它们：请把它们写在前面。
- **保存父记录尚未保存的记录**时，如果有 `autosave: false` 且外键不接受 NULL，会抛出 `Cybertrain::DB::NotNullViolation`（500），不再是 `RecordNotSaved`。
- 给 `find` 传入不是数字的文本：`RecordNotFound` 的 `id` 是 nil，不是 0。
- `Cybertrain::UnknownAttributeError.new` 接受记录和属性，`DeleteRestrictionError.new` 接受关联的名称。
- `errors.add(:title, message: "...")` 和 `errors.add(:title, :blank, message: "...")` 会使用该消息。以前前者显示整个 Hash，后者忽略消息。给不是方法的名称加上含有 `%{value}` 的消息，会抛出 `NoMethodError`。
- 赋给整数属性的 NaN 和 Infinity 变为 nil。

表单对象：

<!-- list: points -->
- **`app/forms` 或 `app/models` 中带有 `include ActiveModel::Model` 的类现在是表单对象**，而且 `app/forms` 中只要有一个，该文件夹的所有文件都会被加载和编译。其中如果有 Spinel 无法编译的文件，构建就会停止。
- 应用会加载的其他文件夹中的这种类，gen 会拒绝；没有被任何地方加载的文件中的，gen 会给出警告。请把它移到 `app/forms`。
- 自己定义了 `ActiveModel::Model` 的应用保留自己的定义：gen 在那里不生成表单对象。

迁移：

<!-- list: points -->
- 迁移按版本的数值排序，与 Rails 相同：`4` 排在 `20240101000000` 之前。以前按文本排序。
- 在 SQLite 上，同一列的两个键指向同一张表时，`Cybertrain::Migration::Base` 会拒绝 `remove_foreign_key`。请把该操作写在 `ActiveRecord::Migration[8.0]` 中。
- 名称不以数字开头的 Rails 迁移文件不会运行。gen 会对此给出警告。

### 从 0.6.1：Active Support 的方法

`present?`、`blank?`、`presence`、`in?`、`index_by`、`compact_blank`、`try(:name)` 等方法现在可用于任何值（[Active Support 的方法](migrating-from-rails.md#active-supports-methods)）。

<!-- list: points -->
- 只含 Unicode 空白（例如全角空格）的文本与 Rails 一样视为空：适用于模板中的 `blank?` 和 `present?`，以及 `params.require`、`params.expect` 和 `compact_blank`。以前它算作文本。
- `params` 的 `compact_blank` 与 Rails 一样会去掉 JSON 正文中的 `false`。`require` 和 `expect` 仍然接受它。
- 如果应用在 `lib/` 中给 `Object`、`String` 或 `Hash` 加了同名方法，应答的仍是应用自己的方法，对框架也是如此。除非有意不同，请删除它。
- 运行 `cybertrain spin run gen` 并提交 `gen/try.rb`：应用一旦调用 `try(:name)`，gen 就会写出这个文件。
- `delegate`、`class_attribute`、`mattr_accessor` 等可以在 `app/` 下的类和 concern 中使用。gen 把它们的方法写进 `gen/lifted/` 下的文件副本，请一并提交。
- 被 `truncate_bytes` 截断的文本与 Rails 一样以 "…" 结尾（占其中 3 个字节），由多个码点组成的表情符号不会被切开。若要像以前那样不加标记，请写 `omission: ""`；`cybertrain check` 会指出这些调用（`truncate-bytes-omission`）。
- `date + 1.week` 与 Rails 一样是一周后的 Date。以前 Date 把 Integer 当作天数，而 `1.week` 是 604,800。因此 86,400 的倍数现在按秒数处理；要加这么大的天数，请用 `date.next_day(n)`。

### 从 0.6.1：视图

- 控制器中的 `render "bits/part"` 与 Rails 一样指 `app/views/bits/part.html.erb`。0.6.1 在控制器自己的目录下查找它：那种情况请写 `render "articles/bits/part"`。
- 在 `config/app.rb` 中设置 `c.csrf = false` 时，表单和 `csrf_meta_tags` 不再写出令牌。
- 邮件或广播中的 `*_url` 辅助方法以 `Cybertrain.url_root` 开头，不再抛出 `Cybertrain::Views::OutsideRequest`。在那里使用之前，请在 `config/app.rb` 中设置它。
- `stylesheet_link_tag` 和 `javascript_include_tag` 把以前忽略的选项写成属性。
- 模板中的 `t("x_html", default: text)` 与 Rails 一样转义 `default:`；`render html:` 不仅转义 String，也转义列表或其他对象的文本。对于自己编写的 HTML，请写 `default: raw("<b>None</b>")` 和 `render html: Cybertrain::Html.safe(text)`。富文本仍照原样发送。

### 从 0.6.1：模板

模板现在接受几乎全部的 Ruby 语法，含义也与 Rails 8.1 相同（[模板语言](template-language.md)）。有些以前能用的模板，行为会改变。`cybertrain check` 会报告前三行，其中第三行限于由模板自身写出 Hash 的情况：

| 模板中 | 0.6.1 | 现在，与 Rails 相同 |
| --- | --- | --- |
| `title`，而只设置了 `@title` | `@title` 的值 | 错误 `undefined helper 'title' (did you mean @title?)`：请写 `@title` |
| 局部模板中的 `title`，它是渲染该局部模板的页面的局部变量 | 页面的值 | 同样的错误：请传入，`render "form", title: title` |
| `h[:size]` 和 `h["size"]` | 一个键 `"size"` | 两个键：Hash 中没有的那个为 `nil` |
| 组件模板中的 `title` | `@title` 的值 | 错误：请写 `@title`，或在组件中加上 `attr_reader :title` |
| 组件中与内置辅助方法同名（`tag`、`t`）的公开方法或 `attr_reader` | 在其模板中无法调用到 | gen 会停止：请换一个名称 |
| 布局中的 `title`，它是页面赋值的局部变量 | 页面的值 | 错误：请给 `@title` 赋值，或使用 `content_for` |
| `items.size -1` | 元素个数减 1 | 错误，因为 Ruby 读作 `size(-1)`：请写 `items.size - 1` |
| 与文本相邻的标签上的 `-%>` 和 `<%-` | 去掉换行和空白 | 不改变任何东西；`<%= x -%>` 和以前一样去掉换行 |
| `group_by` | 键是 String | 键是块的值：`groups[:draft]`、`groups[true]` |

<!-- list: points -->
- 第三行不会报错：缺少的键什么都不输出。请查找键为 String、而模板用 Symbol 或数字读取的 Hash：json 列（`post.meta["size"]`）、解析后的 JSON，以及 `count_by`（`counts[article.id.to_s]`）。`group(:article_id).count` 的键是数字，所以 `counts[article.id]` 保持不变。`params` 和 `flash` 仍然两种方式都能读取。
- 由 Ruby 代码以 Symbol 键创建的 Hash（`{ size: 1 }`）现在可以用 `h[:size]` 读取。以前得到的是 `nil`，所以请去掉为此所做的变通。
- 键为文本的 Hash 不能设置辅助方法的行为：含有键 `"partial"` 的 `render(**hash)` 是错误。请把选项写成关键字。
- 循环中的键也是所写的键：在 `{ draft: 1 }.each do |key, n|` 之后，`when "draft"` 不再匹配 `:draft`。
- 对于空行有意义的页面，例如纯文本邮件或 `<pre>`，请比较它们的 HTML。
- 如果你有名为 `loop` 或 `local_assigns` 的辅助方法，gen 会拒绝：这两个名称现在属于框架。
- 对空集合调用 `render` 现在返回 `nil`，不再是空文本：`render(@posts) || "None yet"` 会输出后备文本。

### 从 0.6.1：视图辅助方法

内置的辅助方法接受 Rails 8.1 的参数，并写出相同的 HTML（[链接与按钮](template-language.md#links-and-buttons)）。把 HTML 当作文本比较的测试需要改成新的文本。

| 模板中 | 0.6.1 | 现在（与 Rails 相同） |
| --- | --- | --- |
| `link_to`、`button_to`、`form_with` 的未知选项 | 被忽略 | 成为属性：请去掉 HTML 中不需要的。`form_with` 的未知选项在 Rails 中会被丢弃 |
| `truncate`、`h`、`strip_tags` 的未知选项 | 被忽略 | 指出该选项的错误：请改正或删除 |
| `button_to "x", @post` | 发送 POST | 对已保存的记录发送 PATCH：要保留 POST，请写 `method: :post` |
| `link_to "x", @post, method: :delete` | 错误 | 带 `data-method="delete"` 的 GET 链接，需要 JavaScript：请使用 `button_to` |
| `button_to "x", @post, data_confirm: "Sure?"` | 被忽略 | 按钮上的 `data-confirm="Sure?"` |
| `t("title", scope: "posts")` | 填入 `%{scope}` | `posts.title` 的文本：请给该值换一个名称 |
| `t("title") do ... end` | 块被忽略 | 错误，与 Rails 不同：请在模板中写出文本周围的内容 |
| 未保存记录的地址 | `/posts/0` | `/posts` |
| `data: { ids: [1, 2] }` | `data-ids="1 2"` | `data-ids="[1,2]"`，即 JSON：用 `JSON.parse` 读取，或写 `ids.join(" ")` |
| `tag.button "x", disabled: true` | `disabled` | `disabled="disabled"` |
| `tag.p "x", title: false` | 没有该属性 | `title="false"`：不需要时请传 nil |
| `time_tag(t)` | `Fri, 02 Jan 2026 03:04:05 +0000` | `January 02, 2026 03:04`：要用旧文本请写 `format: :default` |
| `truncate` | 纯文本 | 已转义的 HTML，文本模板中也是：在那里请写 `escape: false` |
| `simple_format text, wrapper_tag: "div"` | 接受该选项 | 错误：请写 `simple_format text, {}, wrapper_tag: "div"` |
| `pluralize(1.5, "person")` | `1.5 person` | `1.5 people` |
| `content_for?(:x)` | 空白文本也为 true | 空白文本为 false |
| `render partial: "x", post: @post` | `post` 被忽略 | 错误：请写 `locals: { post: @post }` 或 `render "x", post: @post` |
| `integrity: true` | `integrity="integrity"` | 错误，与 Rails 不同：请写出哈希值 |

<!-- list: points -->
- 你自己的辅助方法若与新的内置方法同名，gen 会拒绝；请改名。新的名称有 `j`、`u`、`html_escape`、`url_encode`、`escape_javascript`、`capture`、`concat`、`provide`、`token_list`、`phone_to`、`sms_to`、`button_tag`、`form_for`、`form_tag`、`csrf_meta_tag`、`distance_of_time_in_words_to_now`、媒体标签（`video_tag`、`favicon_link_tag`）、各个 `*_field_tag` 以及 `path_to_*` / `url_to_*`。
- `javascript_tag` 用 CDATA 注释包住其文本。JSON 请用 `tag.script raw(json), type: "application/json"` 来写。
- `safe_join` 会展开列表中的列表。`strip_links` 会转义 `&`、`<` 和 `>`。`mail_to` 对地址做百分号编码。`excerpt` 不再在空的一侧写 `separator:`。`distance_of_time_in_words` 会计算闰日。
- 以 HTML 安全文本给出的属性保留其实体，`tag.path` 会自行闭合：`<path d="M0 0" />`。
- `csrf_meta_tags` 不接受参数。应用中与资源辅助方法同名的路由优先于该辅助方法。
- `render` 中现在可以使用 `layout:`、`object:`、`formats:`、`cached:` 和块。`cached:` 需要 `require "cybertrain/cache"`。在集合的局部模板中，`<as>_iteration` 也在 `local_assigns` 里，分隔模板会收到 `locals:`。

### 从 0.6.1：表单

表单及其构建器也写出 Rails 的 HTML（[表单](template-language.md#forms)）。每个表单都带有 `accept-charset="UTF-8"`，部分属性的顺序也变了。

| 模板中 | 0.6.1 | 现在（与 Rails 相同） |
| --- | --- | --- |
| 有错误的字段 | 字段带有类 `field_with_errors` | 字段和标签各在一个 `<div class="field_with_errors">` 中：CSS 中请写 `.field_with_errors input` |
| 提交到其他站点的表单 | 会发送会话的 CSRF 令牌 | 不发送，与 Rails 不同：该站点所需的令牌用 `authenticity_token: "text"` 给出 |
| 没有 `model:` 和 `url:` 的 `form_with` | 错误 | 提交到所在页面 |
| `form_with model: nil, url: "/x"` | 没有记录的表单 | 错误：请去掉 `model:` |
| `f.submit` | 没有 `data-disable-with` | 带有按钮文字的 `data-disable-with`：`data: { disable_with: false }` 可去掉 |
| 有 `scope: :post` 而没有记录时的 `f.submit` | `Save changes` | `Save Post` |
| `f.check_box :done` | `"t"` 和 `"true"` 也会勾选 | true 和勾选值 `"1"` 会勾选：其他值请传 `checked:` |
| `f.text_field :title, data_foo: 1` | `data-foo="1"` | `data_foo="1"`：请写 `data: { foo: 1 }`；`data_confirm:` 也一样 |
| `select_tag "a", o, prompt: true` | `Please select` | `true`：请写出文本 |
| `options_for_select([["A", ["1", "2"]]])` | 一个 `optgroup` | 一个 option：请使用 `grouped_options_for_select` |
| `f.fields_for :x, foo: 1` | `foo:` 被忽略 | 错误：请删除 |

<!-- list: points -->
- 如果外层 `<div>` 破坏了布局，可用 `.field_with_errors { display: contents; }` 去掉它的盒子。
- `id:`、`name:`、`value:` 和 `for:` 会取代构建器写出的值。以前两者都会写出。
- 文件字段会使其表单成为 multipart，没有 `multipart: true` 也不再抛出异常。
- 只有名称的表单（如 `scope: :post`）在 `@post` 存在时显示它的值。
- `required: true` 的 `select` 会得到一个空的 option，与 `include_blank: false` 同用则抛出异常。`include_blank: ""` 没有标签。
- 空值的 `f.color_field` 写出 `#000000`。`f.radio_button :x, ""` 在 nil 时不选中。新记录的 id 是空值，以前是 `0`。
- 日期选择在每个 `<select>` 之后有一个换行；带 `include_blank:` 或 `prompt:` 时，nil 不选中任何项。
- `f.rich_text_area class: "x"` 会取代 `trix-content`：请写 `class: "trix-content x"`。其 input 的 id 以记录的 id 结尾。
- `helpers.label` 和 `helpers.placeholder` 下的文本按字段完整的嵌套名称查找。id 中每个非 ASCII 字符对应一个 `_`。
- `local: false` 写出 `data-remote="true"`。没有块时 `form_with` 写出开始标签。

### 从 0.6.1：邮件

- **在开发环境中，没有 SMTP 主机时邮件会写入日志**，而不再抛出 `no SMTP host`（[把邮件写入日志](external-services.md#mail-in-the-log-in-development)）。要保留这个错误，请设置 `CYBERTRAIN_MAIL_DELIVERY_METHOD=smtp`。其他环境不变。
- **`Mailer::RejectedError` 的消息不再包含收件人地址和服务器的应答。** 现在是 `smtp.example.com:465: RCPT TO rejected with 550`，而 0.6.1 写的是 `smtp.example.com:465: RCPT TO <ann@example.com> rejected: 550 5.1.1 ...`。请搜索拆分该消息或在其中查找应答的代码和测试，改为读取 `smtp_step`、`smtp_reply` 和 `smtp_recipient`（[发送电子邮件](external-services.md#sending-e-mail)）。
- `deliver_later` 的作业留在 `last_error`、日志和错误报告中的也是这条消息：它们不再说明服务器拒绝的原因，只有步骤和代码。如果需要服务器的文本，请在自己的作业类中用 `deliver` 发送，rescue 该错误并保存 `smtp_reply`；其中常常引用地址。
- `TimeoutError`、`ConnectError` 和 `ProtocolError` 的消息给出步骤时同样不带地址，步骤 `AUTH (authentication)` 现在写作 `AUTH`。

### 从 0.6.1：邮件程序类

邮件程序的写法与 Rails 相同：`class ApplicationMailer < ActionMailer::Base`、自己的邮件头、回调、`rescue_from`、`helper_method`、带 lambda 的 `default`、带块的 `mail`、concern（[邮件头、默认值与回调](external-services.md#headers-defaults-and-callbacks)）。`Cybertrain::Mailer::Base` 仍是同一个类。

<!-- list: points -->
- `mail(subject: "")` 以空主题发送。在 0.6.1 中它等同于没有 `subject:`。要使用词典中的主题，请省略该选项。
- `mail(from: nil)` 是不使用该类 `default from:` 的邮件，从 `CYBERTRAIN_SMTP_FROM` 发送。
- 邮件程序的动作不能使用新方法的名称：`headers`、`message`、`render`、`process`、`default_i18n_subject`，或回调的名称。gen 会指出所在的行。
- **邮件在作业中渲染。** `UserMailer.welcome(user).deliver_later` 保存参数，动作在作业中运行。请查找读取只有请求才有的内容（例如 `Current.user`）的动作，并把它作为参数传入。参数必须是作业所接受的：记录、String、数字，以及由它们组成的 Array 和 Hash，而不能是您自己的对象。上一个版本排入队列的邮件仍按原样发送。
- **动作在邮件被读取或发送时运行**，因此单独的 `UserMailer.welcome(user)` 不再抛出任何异常：`rescue` 应放在 `deliver_now` 周围。已读取的邮件在 `deliver_later` 时抛出异常。
- **抛出异常的邮件作业为 `failed`**，而不是 `discarded`，当问题出在 SMTP 设置或邮件本身时就是如此。请查看 `./<app> jobs list failed`。
- `deliver_later` 接受 `wait_until:`、`queue:` 和 `priority:`。`deliver_now` 返回邮件；以前是 `nil`。

### 从 0.6.1：作业和邮件的测试

这些辅助方法接受 Rails 的参数（[测试作业](testing.md#testing-jobs)、[测试邮件](testing.md#testing-mail)）。0.6.1 的写法会抛出 `ArgumentError`：

| 0.6.1 | 现在 |
| --- | --- |
| `assert_enqueued_jobs 1, "WelcomeJob"` | `assert_enqueued_jobs 1, only: WelcomeJob` |
| `assert_no_enqueued_jobs "WelcomeJob"` | `assert_no_enqueued_jobs only: WelcomeJob` |
| `assert_enqueued_jobs 1, "cybertrain mail"`（`cybertrain generate authentication` 写出的测试） | `assert_enqueued_jobs 1, only: "cybertrain mail"` |
| `assert_enqueued_with "WelcomeJob", { "user_id" => 1 }` | `assert_enqueued_with job: WelcomeJob, args: [user]` |
| `perform_enqueued_jobs(time)` | `perform_enqueued_jobs(at: time)` |
| `assert_enqueued_email_with UserMailer, :welcome, to: address` | `assert_enqueued_email_with UserMailer, :welcome, args: [user]` |

不带块的 `perform_enqueued_jobs` 把队列中的每个作业运行一次，包括安排在以后的作业，并在作业失败时让测试失败。要测试会失败的作业，请调用 `Cybertrain::Job.work_due(Time.current.to_i)`，它像 worker 一样运行已到期的作业。

### 从 0.6.1：部署

- **`cybertrain build` 把 `public/` 的文件放进二进制文件**，并优先于磁盘上的文件提供它们。`dist/public/` 照旧写出，提供它的 Web 服务器无需改动。
- 如果部署在构建之后覆盖 `dist/public/` 中的文件（`robots.txt`、`404.html`），并由应用来提供它，这样做不再有效：请在构建之前把文件放进 `public/`，或者用 `cybertrain build --no-embed-public` 构建，它和以前一样不把这些文件放进二进制文件。以构建时不存在的名称添加的文件会从磁盘提供，Kamal 的 `asset_path` 也照旧有效。
- `public/` 中指向目录的符号链接不会被嵌入。构建会输出 `skipped public/<name>: a symlink to a directory`；这时请把 `dist/public/` 放在二进制文件旁边。
- `cybertrain build` 会拒绝它不认识的参数；以前则忽略它们。
- 新增 `cybertrain build --static`：构建不需要任何共享库的二进制文件（[静态二进制文件](how-it-works.md#static-binaries)）。同时新增 `cybertrain build --target=OS-ARCH`，为其他系统（x86_64 或 arm64 上的 Linux 和 macOS）构建这样的文件（[为其他系统构建](how-it-works.md#building-for-another-system)）。普通构建链接的库与以前相同。
- 新增 `cybertrain build --desktop`：把应用构建成用户在自己电脑上启动的单个文件。首次启动时创建数据库，每次启动都会打开浏览器（[在用户自己的电脑上运行的应用](how-it-works.md#an-application-for-its-users-own-computer)）。
- 新增 `./<app> licenses`，打印二进制文件所含软件的许可证。如果您自己定义了名为 `licenses` 的顶层任务，`spin run gen` 现在会拒绝它：请改名，或把它放进命名空间。

## 从 0.6.0 到 0.6.1

### 从 0.6.0：模型与数据库

`date`、`datetime` 或 `json` 列无法读取的值，现在会以 “is invalid” 拒绝保存（[格式错误的值与空值](models.md#malformed-and-empty-values)）。0.6.0 对格式错误的日期或时间存入 NULL，对格式错误的 JSON 存入 `{}`，覆盖该行原来的值。空值（nil、`""`）的含义不变。需要检查的地方：

1. 发送其他格式（`05/10/2026`）的表单和 API 客户端、赋给 date 列的 Time、赋给 datetime 列的 Date：`save` 现在返回 false，`save!` 和 `create!` 抛出 `Cybertrain::MalformedInput`，它是一种 `RecordInvalid`。你的测试会发现它们。要让某个属性保持 0.6.0 的结果，先转换该值（另外两种类型用 `Cast.time_or_nil` 和 `Cast.hash_or_nil`，作用相同）：

   ```ruby
   event.update(held_on: Cybertrain::Cast.date_or_nil(params[:held_on]))   # nil for text that is no date
   ```
2. 对 NOT NULL 日期赋入不是日期的文本并期望 “can't be blank” 的测试：消息现在是 “is invalid”。空值时不变。
3. 没有 precision 的 decimal 列以 “is not a number” 拒绝 Infinity 和 NaN。

datetime 列现在能读取没有秒的文本（`2026-10-05T09:00`，整分钟时浏览器发送的形式）以及只有日期的文本；0.6.0 对两者都存入 NULL。

无法读取的已存单元格仍像以前那样读取，现在每列会在日志中记录一行 `WARN`。要在 SQLite 上找出全部，对每个 date 和 json 列各运行一条查询：

```sql
SELECT id, held_on FROM events
WHERE held_on IS NOT NULL AND held_on <> '' AND date(held_on) IS NOT held_on;
SELECT id, meta FROM events WHERE meta <> '' AND NOT json_valid(meta);
```

关闭部分更新时（`Cybertrain::Model.partial_updates = false`），`save` 也不再替换这样的单元格；在不是对象的 json 文本上写入 `store_accessor` 的键会被拒绝，而 0.6.0 会替换该文本。

### 从 0.6.0：gen 拒绝的声明

`spin run gen` 现在遇到读不懂的声明会停下，并给出文件和行号；0.6.0 默默跳过了其中许多声明，于是回调、scope 或关联在 `gen/` 中缺失。消息会说明应该怎么写，接受的写法见[生成器读取什么](how-it-works.md#what-the-generator-reads)。应用中最可能出现的有：

- 用 String、常量或 `%i[...]` 写的名称（`helper_method "page"`）；
- `;` 之后的第二个声明，或 `each` 块里的声明；
- 对 concern 写的 `include(Gate)` 或 `include Gate if ...`，以及 concern 中的 `included { ... }` 和 `module ClassMethods`；
- 同一个文件中带有声明的第二个控制器、组件或模型，以及放在 `app/models` 下级目录中带有声明的模型；
- 位于缩进与开始行不一致的 `end` 之后的声明。

0.6.0 丢掉的声明，改写成 gen 能读取的形式后就会生效：请查看 `gen/` 的差异。有两处读取方式的变化没有消息：String、注释或 heredoc 里的 `@x = 1` 不再是视图变量，而 `@a, (@b, @c) = ...` 中的每个变量现在都是。

### 从 0.6.0：错误报告

在 0.5.1 中，错误报告的发送器改为 spinel-telemetry，当时弃用的名字（[从 0.5.0：错误报告](#from-050-error-reports)）现在已被移除。当时就改掉它们的应用无需做任何事。查找还剩下的：

```shell 终端 — 应用目录
git grep -in sentry
```

| 0.6.0 | 0.6.1 |
| --- | --- |
| `CYBERTRAIN_SENTRY_DSN` | `CYBERTRAIN_TELEMETRY_DSN` |
| `c.sentry_dsn`, `Cybertrain.config.sentry_dsn = ...` | `c.telemetry_dsn`, `Cybertrain.config.telemetry_dsn = ...` |
| `bin/<app>.rb` 中的 `require "cybertrain/error_reporter/sentry"` | `require "cybertrain/telemetry"` |
| `Cybertrain::ErrorReporter::SentrySender` | `Cybertrain::ErrorReporter::TelemetrySender` |
| `require "cybertrain/sentry_dsn"`, `Cybertrain::SentryDsn` | `require "spinel-telemetry/dsn"`, `SpinelTelemetry::Dsn` |
| `require "cybertrain/test/sentry_receiver"`, `Cybertrain::Test::SentryReceiver`, `Cybertrain::Test::SentryEnvelope` | `require "cybertrain/test/telemetry_receiver"`, `Cybertrain::Test::TelemetryReceiver`, `Cybertrain::Test::TelemetryEnvelope` |
| 信封的 `sentry_field`, `sentry_header_field`, `sentry_path`, `sentry_auth`, `sentry_content_type`, `sentry_body` | `envelope_field`, `envelope_header_field`, `envelope_path`, `envelope_auth`, `envelope_content_type`, `envelope_body` |

- 最需要留意的是环境变量，因为没有任何东西会拒绝旧变量：只设置了 `CYBERTRAIN_SENTRY_DSN` 时，应用照常启动，但不发送任何错误报告。请在生产环境读取它的每个地方改名：部署的机密（`config/deploy.yml` 的 `env: secret:` 和 `.kamal/secrets`）、主机自身的环境，以及 `.env`。`git grep` 看不到后两处。
- 在 0.6.1 中，当旧变量已设置而 `telemetry_dsn` 为空时，除 test 环境外，启动时会在日志中写一条警告：`CYBERTRAIN_SENTRY_DSN is set but no longer read, so no error report is sent: rename it to CYBERTRAIN_TELEMETRY_DSN`。日志不会写出变量的值。这条警告只保留一个次版本。
- 在 Ruby 的名字中，只有已移除的 `require` 会使构建停止。方法和常量可以通过编译，使用它们的那一行在执行时抛出 `NoMethodError` 或 `NameError`：对 `config/app.rb` 中的 `c.sentry_dsn = ...` 来说，就是应用启动时。请直接搜索它们，不要等到出错。

### 从 0.6.0：测试

测试程序现在只 require `bin/<app>.rb` 所 require 的子系统，而 0.6.0 的测试程序 require 全部子系统。在基于 `cybertrain/core` 的应用中，如果测试执行到应用没有写那一行的子系统，现在会以 `NameError` 失败，使用其测试辅助方法的测试则会被 gen 拒绝：应用确实用到它时，请把那一行加到 `bin/<app>.rb` 和 `bin/db.rb`。基于 `cybertrain` 的应用以及 `test/test_helper.rb` 都无需改动（[运行测试](testing.md#running-the-tests)）。用 `cybertrain spin test` 运行、并用到作业、邮件、广播或遥测辅助方法的文件，要加上 `require "cybertrain/test_help/all"`。

当 `bin/<app>.rb` 缺少 `require "cybertrain/rate_limit"` 时，gen 还会拒绝控制器中的 `rate_limit` 行：编译后的应用在那里什么也没有限制。请把这一行加到 `bin/<app>.rb` 和 `bin/db.rb`。

### 从 0.6.0：收集端日志中的 SQL 语句

只涉及设置了 `c.telemetry_logs` 的应用。模型执行的语句，其日志记录原来是 `Database query`，现在与 Rails 的 SDK 一样，末尾带上语句的名称：`Database query: Article Load`。名称也在属性 `statement_name` 中。你自己执行的 SQL、`insert_all`、`upsert_all` 和 `upsert` 仍是 `Database query`。如果已保存的搜索或告警比较的是整段正文，请改为匹配开头的 `Database query`（[日志、追踪与性能剖析](logs-and-errors.md#logs-traces-and-profiles)）。

## 从 0.5 到 0.6

### 从 0.5：模型与数据库

整秒的 datetime 在存储时和在查询中绑定时都不带小数，即 `2026-12-09 10:00:00`，与 Rails 的写法一致。0.5 写的是 `2026-12-09 10:00:00.000000`；其他时刻和以前一样保留六位小数（[日期时间与 `db normalize`](models.md#datetimes-and-db-normalize)）。SQLite 比较的是存储文本，所以在 0.5 中，整秒的 Time 不等于 Rails 为该时刻写下的行，并且排在它之后：在 Rails 也写入的数据库或从 Rails 接管的数据库上，`where(at: time)` 和 `find_by` 找不到该行，`where.not` 保留了它，`where_between` 的下界把它排除在外，而 `exclude_end: true` 把它包含了进来。这一点只靠升级就修好了。还剩三件事要做：

1. 重写 0.5 存下的整秒：运行一次 `db normalize`，先在开发数据库上，部署时再在生产数据库上，在 `migrate` 和新进程之间、所有旧进程都已停止时运行（[部署](#deploy)；[部署升级](../deploy.en.md#upgrading-the-framework)）。

   ```console
   $ cybertrain db normalize
   normalized articles.created_at: 0 rows (0 unreadable left alone)
   normalized articles.published_at: 3 rows (0 unreadable left alone)
   done
   ```

   在那之前，这些行就是整秒的 Time 在同样的比较中漏掉的行。它们是保存时没有小数的时间：表单的日期时间字段、fixture、由日期变成的时间。来自时钟的时间戳（`created_at`、`updated_at`）几乎总是带有小数，那样的单元格保持原样。该命令不改动 Rails 写下的任何内容，运行两次也安全。对于它跳过的表（`WITHOUT ROWID`，或有名为 `_rowid_` 的列），用 SQL 做同样的事，每个 datetime 列一条语句（模式正是 0.5 的格式，其他文本不会被改动）：

   ```sql
   UPDATE articles SET published_at = substr(published_at, 1, 19)
   WHERE published_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9].000000';
   ```

   0.5 能读取重写后的单元格，所以退回 0.5 不需要恢复备份；不过它自己的比较会漏掉这些行，就像它漏掉 Rails 的行一样。
2. 在你自己的代码中查找旧文本：用 `.000000` 拼写整秒的 SQL 字符串或测试（`grep -rn '\.000000' app lib test`）。`Cybertrain::Cast.sql_datetime(time)` 现在给出不带它的文本；在 SQLite 上，对 datetime 列的 `pluck_str` 以及 `execute` 也是如此。在 MySQL 上，这两者仍然给出服务器的文本，带有 `.000000`，这样的测试保持原样。`spin run gen` 也以同样方式重写 `gen/test/data.rb` 中 fixture 的行。
3. 在 MySQL 上无事可做：该列是 `DATETIME`，无论给出的是哪种文本，服务器都按时间比较。

json 列现在在其读取方法第一次被调用时才解析，不再在加载行时解析（[JSON 列](models.md#json-columns)），因此 `app/models` 中读取 json 列 ivar（`@meta`）的代码在那之前看到的是一个占位值：请改用读取方法（`meta`）读取（对每个 json 列执行 `grep -rn '@meta' app/models`）。未读取该列就保存的记录会把存储的文本原样写回，而 0.5 会经 `JSON.generate` 重新写入（不是 JSON 对象的文本写成 `{}`）。

新增了 `select(:a, :b)`（[条件与查找](models.md#conditions-and-finders)）：名为 `select` 的作用域现在会被 `spin run gen` 拒绝，请改名。每个列的读取方法现在都是一个检查该列是否已读取的方法，因此记录的读取方法多一次比较；对读取了全部列的记录，其他一切不变。

已持久化记录的 `save` 现在只写入变更过的列，什么都没变时什么都不写（[变更追踪](models.md#dirty-tracking)），而 0.5 每次保存都写入所有列并更新 `updated_at`。为了更新 `updated_at` 而保存未变更记录的代码，请改为调用 `touch`。就地修改的 String（`title << "!"`）不被视为变更，因此不再被保存：请赋新值。若要保留 0.5 的行为，请在 `config/app.rb` 中设置 `Cybertrain::Model.partial_updates = false`。

### 从 0.5：测试

以 `CYBERTRAIN_ENV=test` 启动的服务器（`cybertrain server`，或已构建二进制文件的 `server`）不再要求 CSRF 令牌，除非 `config/app.rb` 设置了 `csrf`，这与 `cybertrain test` 原有的做法一致（[从另一个测试套件驱动服务器](testing.md#driving-the-server-from-another-test-suite)）。你自己的测试如果在测试环境中启动 `Application` 并期望这项检查，就设置 `c.csrf = true`。`cybertrain test` 没有变化。

### 从 0.5：任务

`Cybertrain::Main.command` 已被移除：运维命令现在是 `lib/tasks/*.rake` 中用 Rake 的 DSL 编写的任务（[任务](background-and-operations.md#tasks)）。留在 `bin/<app>.rb` 中的调用是未定义的方法，构建会因此失败。请把每个块移到 `.rake` 文件中。名称之后的词成为声明的参数，块的值也不再是退出状态：要以 0 以外的状态结束，请调用 `exit(n)`。

```ruby bin/<app>.rb (0.5)
Cybertrain::Main.command("prune", "delete old comments") do |argv|
  days = argv.empty? ? 30 : Cybertrain::Cast.int(argv[0])
  Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
  0
end
```

```ruby lib/tasks/prune.rake
desc "Delete old comments"
task :prune, [:days] do |t, args|
  days = Cybertrain::Cast.int(args.fetch(:days, "30"))
  Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
end
```

任务的运行方式不变，仍是 `./<app> prune 7`。如果应用还没有 `lib/tasks/`，先创建它，然后运行 `spin run gen`，它会写出 `gen/tasks/prune.rb`。

### 从 0.5：认证

用户命令现在是 `lib/tasks/user.rake` 中的三个任务（[用户命令](authentication.md#the-user-command)），其中两个的写法变了：

| 0.5 | 0.6 |
| --- | --- |
| `./<app> user EMAIL [PASSWORD]` | 不变 |
| `./<app> user admin EMAIL` | `./<app> user:admin EMAIL` |
| `./<app> user unadmin EMAIL` | `./<app> user:unadmin EMAIL` |

请更新调用旧的两种写法的脚本和运维手册。然后再次运行 `cybertrain generate authentication`（[再次运行生成器](#run-the-generators-again)）：它会创建 `lib/tasks/user.rake`，并打印一行 `IMPORTANT:`，要求删除 `app/commands/user_command.rb` 以及 `bin/<app>.rb` 中引入它的 `require_relative` 行，因为它们调用 `Main.command`，并会第二次定义 `UserCommand`。删除它们（把你对旧文件做过的修改搬到新文件中），然后运行 `spin run gen`。加上 `--force` 时，生成器还会重写你从未编辑过的其他文件。

### 从 0.5：邮件

邮件发送器现在通过 Spinel 自带的 `Net::SMTP`（随编译器一起提供的 `net` 包）进行 SMTP 对话，而不再使用自己的客户端（[发送电子邮件](external-services.md#sending-e-mail)）。设置、方法和错误类都不变。有三处不同：

- `require "cybertrain/mailer"` 会链接系统的 libssl，`starttls` 和 `tls` 模式不再需要 `require "cybertrain/net/tls"`。只为邮件而 require 它的程序可以删掉这一行；保留也无妨。
- 服务器在其对 `STARTTLS` 的应答之后以明文发送的字节，会让投递以 `Mailer::TLSError` 结束（握手会因此失败），而 0.5 抛出的是 `Mailer::ProtocolError`。`rescue Mailer::Error` 看不到变化。
- 只以旧的 `AUTH=PLAIN` 形式列出 PLAIN、而不在 `AUTH` 行中列出的服务器，会以 `Mailer::ProtocolError`（`does not offer AUTH PLAIN`）被拒绝。

### 从 0.5：请求

`application/json` 请求体现在会填入 `params`，与 Rails 的 JSON 参数解析器相同（[查询字符串与请求体](requests.md#query-strings-and-bodies)）。在 0.5 中这留给动作，由动作读取 `request.body`。无法解析的请求体不再只由动作来回答：读取 `params` 会抛出 `Cybertrain::QueryInvalid`（`QueryMalformed`），有 `rescue_from` 时由它回答，否则是纯文本的 400。自己解析 `request.body` 并以自己的错误回答损坏请求体的 API，在不读取 `params` 的动作中照旧回答；在读取 `params` 的动作中（包括路由的 `:id`），请加上 `rescue_from Cybertrain::QueryInvalid` 以保持这个回答。`rescue_from StandardError` 也会接住它，就像它接住任何子类一样。

`Vary: Accept` 现在和 Rails 一样在渲染响应时加上，而不再在 `after_action` 之后加上（[格式与 `respond_to`](requests.md#formats-and-respond_to)）。`after_action` 可以用 `response.drop_header("Vary")` 去掉它。用 `head` 或 `redirect_to` 应答的响应，以及由什么都不渲染的 `rescue_from` 处理器应答的响应，不再带有它。期望在那里看到它的测试需要修改。

## 从 0.5.0 到 0.5.1

### 从 0.5.0：错误报告

错误报告的发送器现在是 [spinel-telemetry](https://github.com/saeki-mototsune/spinel-telemetry) 库，它的名字也改称 telemetry。这是在补丁版本中加入的；0.5.0 的名字当时仍然可用，已在 0.6.1 中移除（[从 0.6.0：错误报告](#from-060-error-reports)）；请在升级时改掉它们：

| 0.5.0 | 0.5.1 |
| --- | --- |
| `CYBERTRAIN_SENTRY_DSN` | `CYBERTRAIN_TELEMETRY_DSN`（在 0.6.1 之前，新变量未设置时读取旧变量） |
| `c.sentry_dsn`, `Cybertrain.config.sentry_dsn = ...` | `c.telemetry_dsn`, `Cybertrain.config.telemetry_dsn = ...` |
| `bin/<app>.rb` 中的 `require "cybertrain/error_reporter/sentry"` | `require "cybertrain/telemetry"` |
| `Cybertrain::ErrorReporter::SentrySender` | `Cybertrain::ErrorReporter::TelemetrySender` |
| `Cybertrain::SentryDsn` | `SpinelTelemetry::Dsn` |
| `require "cybertrain/test/sentry_receiver"`, `Cybertrain::Test::SentryReceiver` | `require "cybertrain/test/telemetry_receiver"`, `Cybertrain::Test::TelemetryReceiver` |
| 信封的 `sentry_field`, `sentry_header_field`, `sentry_path`, `sentry_auth`, `sentry_content_type`, `sentry_body` | `envelope_field`, `envelope_header_field`, `envelope_path`, `envelope_auth`, `envelope_content_type`, `envelope_body` |

- 在部署的机密（按 `cybertrain new` 现在的写法，即 `config/deploy.yml` 的 `env: secret:` 和 `.kamal/secrets`）和 `.env.example` 中重命名这个变量。在 0.6.1 之前，旧变量会继续发送。
- 即使沿用旧名字也会变化的：启动拒绝和日志行写成 `telemetry_dsn must look like ...`、`CYBERTRAIN_TELEMETRY_DSN is set, but this program does not link the telemetry sender: add require "cybertrain/telemetry" ...` 和 `error report not sent: the collector answered <status>`，发送器的 `sender_name` 是 `"telemetry"`。匹配旧文本的告警或测试要改为匹配新文本。
- 每个应用的 `spin.lock` 都会多出一个 `[lock.spinel-telemetry]` 表，由[修改版本](#change-the-version)中的重新锁定写入。
- 发送的内容不变：同样的信封，发往同样的端点，带同样的头。

## 从 0.4 到 0.5

### 从 0.4：请求

为 0.4 编写的应用需要注意的变化：

- 每个会话都会结束一次：加密的 cookie 不读取旧的签名 cookie，所以用户需要重新登录。调用 `Session.load` 或 `Session.dump` 的代码要传入派生的密钥 `Crypto.derive_key(secret, SessionStore::SESSION_KEY_LABEL)`；传入原始密钥会抛出 `Encryptor::Error`。
- 每个应用都链接 OpenSSL（[安装](install.md#requirements)）；0.4.0 或 0.4.1 中由 `cybertrain new` 写出的 Dockerfile 需要在构建阶段加入 `libssl-dev`，在运行阶段加入 `libssl3t64`。
- 在接受格式的路由中，动态段不再捕获 `.`：含点号的 id 需要在其路由上写 `format: false`。
- 手写的 `url_resolver` lambda 接受三个参数 `->(name, args, options)`；传入 `Gen::Routes.url_resolver` 的应用只需运行 `spin run gen`。
- `params.permit` 返回 `Hash{String => Object}`：把值当作 String 使用之前，先对它调用 `Cast.str` 或 `.to_s`。
- `rate_limit` 在缓存中计数：`store: :memory` 保留原来的按进程计数，同一控制器中的两个限制需要各自的 `name:`，返回 nil 或 `""` 的 `by:` 方法会抛出异常，什么都不渲染的 `with:` 方法之后仍返回 429。
- `rescue_from` 与 `rescue` 子句一样也会捕获其类的子类，并且无论声明顺序如何，都由最近的类的处理器生效。`rescue_from StandardError` 现在也会处理 `Cybertrain::DB::Error`、应用自己的异常和 `Params::ParameterMissing`（没有自己的处理器时它以 400 响应）。只针对该类本身的处理器加上 `exact: true`（`rescue_from StandardError, with: :oops, exact: true`）。
- 数字辅助方法对不是数字的值，以及超出 0 到 100 的精度，会抛出异常（nil 在模板中仍渲染为 `""`）。
- 控制器或模型中的 `include A, B` 与 Ruby 一样先包含 B；`include` 一个不是 concern 的模块会留给 Ruby。
- 所有 ETag 变化一次（现在包含请求的格式和构建摘要），由 `Accept` 决定的响应会发送 `Vary: Accept`，html 回退适用于任何列出 `text/html` 或 `*/*` 的 `Accept`。可能回退到 html 的请求（`application/json, text/html`）有自己的 ETag，与只请求该格式的请求不同；`Accept` 中的 `text/html;q=0` 不会得到 html 回退（只有 html 的动作响应 406），旁边有 `*/*` 时也一样；`If-None-Match: *` 对只用 `last_modified:` 验证的响应也会得到 304。
- `permit` 和 `expect` 对不是 Array 的过滤器抛出 `ArgumentError`；`layout` 指向不存在的布局会抛出 `MissingTemplate`（默认的 `application` 布局仍是可选的）；jar cookie 超过 4096 字节会抛出 `Session::CookieOverflow`。
- `public/style.css` 继续可用；把它移到 `app/assets/stylesheets/` 是可选的（[资源](assets.md#moving-publicstylecss)）。
- 验证消息来自捆绑的词典（[国际化](i18n.md#models-and-validation-messages)），英语文本相同，只有三处不同：`:base` 上的消息不再以 "Base" 开头，以 `_id` 结尾的属性名不带 "id"（"Article can't be blank"，而不是 "Article id can't be blank"），长度上限为 1 时显示 "1 character"。比较这些消息的测试会改变。
- 不带 `format:` 或带格式名的 `time_tag` 通过 `I18n.l` 格式化（在英语页面中与以前的英语文本相同）。
- gen 写出 `gen/locales.rb`（没有 `config/locales/` 时为空）并加载 `app/mailers/**/*.rb`；`cybertrain new` 写出 `config/locales/en.yml`，较早的应用也可以添加它。
- `allow_unauthenticated_access` 现在是框架的方法；0.4 的生成器写进 `ApplicationController` 的那个仍然有效并优先。再次运行 `cybertrain generate authentication` 会加入密码重置、锁定、保持登录、账户页面和管理员用户，并为 0.4 写的文件打印差异（[从 0.4：认证](#from-04-authentication)）。
- HTTP 层成为一个独立的库 spinel-http，框架依赖它（[HTTP 服务器](how-it-works.md#the-http-server)）。spin 也为应用锁定它，所以上面重新锁定之后，`spin.lock` 里还有一个 `[lock.spinel-http]` 表：请提交它。之前的版本写的锁文件没有这个表；spin 仍会通过框架找到 spinel-http，应用可以构建，但它没有被锁定，`cybertrain new` 写的 CI 步骤 `spin.lock is current` 会失败，直到运行 `cybertrain spin lock` 并提交锁文件。`Cybertrain::Server`、`Request` 等这一层的名字和 `require "cybertrain/http/..."` 路径保持不变；类的 `name`（日志行里打印的那样）变成 `SpinelHttp::Server`。上传文件的 `inspect`（`#<SpinelHttp::UploadedFile ...>`）和错误事件的 `error_class`（Sentry 的 `exception.type`）也一样：在这些地方匹配 `"Cybertrain::QueryMalformed"` 的测试或告警，现在看到的是 `"SpinelHttp::QueryMalformed"`（`assert_raises` 的字符串形式仍接受 `Cybertrain::` 的名字）。重新打开层的类来添加方法的代码仍可以写 `Cybertrain::Request`，但通过这个名字添加的常量在编译后的程序中从类外读取时会引发 `NameError`：请改为重新打开 `SpinelHttp::Request`（真正的名字）来添加。
- MySQL 驱动也成为一个独立的库 spinel-mysql，框架依赖它。和 spinel-http 一样，上面的重新锁定会在 `spin.lock` 里加一个 `[lock.spinel-mysql]` 表：请提交它，否则 CI 步骤 `spin.lock is current` 会失败。使用 SQLite 的应用也会得到这个表（spin 锁定框架的所有依赖），但从不编译这个驱动；使用 MySQL 的应用不需要改别的。数据库返回的错误仍是消息相同的 `Cybertrain::DB::Error`（或它的子类）。

### 从 0.4：模型与数据库

下面每一项都是为 CyberTrain 0.4 编写的应用一次就能改完的修改：

1. `has_many` 读取方法返回 relation，而不是 Array：在仅 Array 才有的方法（`map`、`select`、`[]`、`+`）前加 `.to_a`。模板不变。
2. 日期时间以 Rails 的格式存储：升级后运行一次 `db normalize`（[日期时间与 `db normalize`](models.md#datetimes-and-db-normalize)）；在那之前，混有两种格式的列按格式排序。
3. `as_json` 和 `to_json` 把时间写成 `2026-10-05T09:00:00.000Z`（以前是 `2026-10-05T09:00:00Z`）：测试中的 JSON 快照会变化。
4. `t.date` 属性是 `Date`，不是 String：`strftime` 仍然可用，拼接需要 `to_s`。NOT NULL 的日期列现在会校验存在性。
5. 没有 `optional: true` 的已声明 `belongs_to` 会校验其外键；未声明的不变。
6. Integer 端点的 `where(x: a..b)` 是范围条件（以前是与 Range 文本的相等比较，永远不会匹配）；Time 和 Date 边界使用 `where_between`。
7. `Cybertrain::Cast.iso8601` 是显示格式：用它拼 SQL 文本的代码改用 `Cast.sql_datetime`，`Cast.binds` 以存储格式绑定 Time。
8. `validates` 行上的 `allow_blank: true` 也让该行的 `presence` 放过空白值，与 Rails 相同（以前只作用于 `length`）。
9. 与每个模型现在都有的方法同名的列（`update_columns`、`destroy_dependents` 等）会生成为 `<column>_column`（[列名](models.md#column-names)）。
10. `belongs_to` 读取方法会记住读到的父记录，直到外键改变（以前每次调用都会重新读取）：要看到其他进程所做的修改，请调用 `reload`。

### 从 0.4：认证

在 0.4 生成的应用中再次运行 `cybertrain generate authentication`（[再次运行生成器](#run-the-generators-again)）。

[test/fixtures/auth_04_app.upgrade.diff](https://github.com/saeki-mototsune/cybertrain-authentication/blob/v0.1.6/test/fixtures/auth_04_app.upgrade.diff) 是针对 0.4 生成的开放注册应用的完整输出。

<!-- list: points -->
- `ApplicationController` 中 0.4 的代码块变为 `include Authentication`。`--force` 只有在它与 0.4 所写完全相同时才会替换它。
- 使用 `--confirmable` 时，sessions 和 registrations 控制器的差异带有一行 `IMPORTANT:`：在应用它们之前，未确认的账户不会被告知为何无法登录，注册也不会收到链接邮件。在 0.4 的应用中关注点是新文件，连同确认检查一起写出，所以即使这些差异从未应用，它仍然不会为未确认的账户开始会话（并记录 `WARN [<request id>] no session started: user <id> has not confirmed its address`）。
- 升级时每个会话都会结束一次（cookie 现在是加密的）。

### 从 0.4：配置

有一个默认值在 0.4 之后发生了变化（[配置与环境变量](configuration.md#configuration-and-environment-variables)）：

- `job_poll_interval` 在 0.4.0 和 0.4.1 中是 5 秒，从 0.4.2 起是 1 秒，所以这只适用于从 0.4.0 或 0.4.1 迁移的应用：作业在自己的线程上运行，空闲的线程每秒查找一次工作。

### 从 0.4：作业

- `cybertrain_jobs` 新增 `concurrency_key` 列和 `discarded` 状态；第一个接触这张表的进程会添加该列。列举状态的代码（基于 `Job.state_count` 的仪表板）要加上 `discarded`。`Job.prune_done` 仍然只清理 `done` 的行。
- `every` 任务在重启之后从时间表继续，而不是从头开始：进程停止期间过去的间隔会在启动时运行一次。
- 运行作业的应用要在第一个新进程启动之前停止所有旧进程（[部署](#deploy)的第 4 步）。0.4 不为正在运行的作业写心跳，所以新进程会把这个作业当作被遗弃的，重新排队，并与旧进程同时再运行一次。
- 给已有的种类加上键（`limits_concurrency ... key:`）依赖这次停止。第一个新进程会为之前入队的 `queued` 行设置键（对负载中没有该字段的行，它会记录其 id），旧进程留下的 `running` 行会在被回收时获得它的键。
- `jobs` 现在是一个内置命令：名为 `jobs` 的应用命令必须改名。

### 从 0.4：日志与错误报告

- 每一行日志的形状都变了：行首方括号中的级别（`[INFO]`）换成了时间、级别和标签，`2026-11-14T09:30:00.132Z INFO [<request id>] Completed 200 in 3ms`。读取日志的东西（脚本中对 `[ERROR]` 的 grep、告警）也要随之修改；查找整行的测试改为分别查找级别和消息（`" ERROR "` 和消息；[从 0.4：测试](#from-04-tests)）。
- 应用返回的每个响应都带 `X-Request-Id`（服务器对无法读取的请求返回的 400 和 413 除外）。设置了它的代理，只有在受信任时才会采用它的值。
- `cybertrain_jobs` 增加 `request_id` 列；第一个访问该表的进程会添加它。
- 文本日志行不再延续到后面的行：消息或标签中的换行和回车写成 `\n` 和 `\r`。从多行读取多行消息的东西改为读取转义。
- 名为 `handle` 的模型列现在读作 `handle_column`：有 `users.handle` 列的应用把 `user.handle` 的调用改为 `user.handle_column`（查询仍用 SQL 名称）。不是文本的 `request_id` 或 `release` 列会被 gen 拒绝（[列名](models.md#column-names)）。
- 除非 `config/app.rb` 设置了它们，`cybertrain test` 忽略导出的 `CYBERTRAIN_LOG_FORMAT` 和 `CYBERTRAIN_SENTRY_DSN`（测试读取文本行，不发送任何东西）。`generate authentication` 写的密码测试会在其 `with_config` 中关闭 JSON 行；以前生成的、测试以 `log_format :json` 运行的应用，请重新运行生成器或照搬这一修改。
- `require "cybertrain"` 现在通过 Sentry 发送器链接 `HttpClient` 和 TLS 层。
- 约束失败会抛出 `Cybertrain::DB::UniqueViolation` 或 `Cybertrain::DB::ForeignKeyViolation`，它们是 `Cybertrain::DB::Error` 的子类：针对 `DB::Error` 的 `rescue`、`rescue_from`、`retry_on` 和 `discard_on` 仍然能捕获它们，但失败作业的 `last_error`、其日志行和错误报告的类型现在显示子类的名称（`Cybertrain::DB::UniqueViolation: UNIQUE constraint failed: ...`）。匹配文本 `Cybertrain::DB::Error:` 的告警、仪表板或测试不再匹配约束失败：请改为匹配 `Cybertrain::DB::` 或子类的名称。

### 从 0.4：测试

- 添加 `test/test_helper.rb`（[编写测试](testing.md#writing-a-test)），并把支持文件在加载时做的事（`AppTest.boot`、`BlogTest.boot`、迁移数据库）移出来：测试程序会在第一个测试之前在新数据库上启动，第二次启动只会浪费时间。
- 把 CI 步骤从 `spin test` 改为 `cybertrain test`。
- 定义了同一个顶层辅助方法或常量的两个文件（像 0.4 的生成器写的那样，各有一个 `new_client`）会一起被拒绝：把辅助方法移到 `test/support/`，或给其中一个改名。
- 每个测试之前所有表都会被清空，所以后面的测试不能再依赖前面的测试创建的行：把这样的数据移到夹具或 `setup` 中。
- 时钟的注入点已移除：`Cybertrain::Cache.clock=`、`Cache.system_clock`、`RateLimit.current_time=`、`SessionStore#fixed_now=`、`Application.status_now=` 和 `Background.supervisor_clock=`。请使用 `travel_to`、`travel` 或 `freeze_time`，它们的块形式不需要你自己写 `ensure` 就会恢复时间。
- 测试中的邮件保存在 `Cybertrain::Mailer.deliveries` 中；在 `Test::SmtpReceiver` 上读取邮件的测试要先设置 `Cybertrain.config.mail_delivery_method = :smtp`。
- 0.4 的 `generate helper` 写出的辅助方法测试定义了顶层的 `render_inline(source)`，它与框架的冲突：在那个文件中把它（包括调用处）改名为 `render_helper_template`。
- `assert_equal` 以 Minitest 的两行文本失败；通过的测试快照不变。
- 再次运行 `cybertrain generate authentication` 会写出类形式的测试，并指出它们替代的每个旧文件（`test/authentication.rb`、`test/support/app_test.rb` 等）；`--force` 会删除它们。
- 以前查找整行日志（以方括号中的级别开头）的测试，改为分别查找级别和消息（`" ERROR "` 和 `"password reset mail not sent: "`）：现在一行以时间开头，可能带有请求的 ID（[日志](logs-and-errors.md#logs)）。
- 导出的 `CYBERTRAIN_LOG_FORMAT` 或 `CYBERTRAIN_SENTRY_DSN` 不再影响测试；要用它们测试，请在 `config/app.rb` 中设置，或在测试中给 DSN 赋值。
