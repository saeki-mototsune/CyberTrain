---
description: "CyberTrain 的作业与运维：重试、every 与 cron 任务、作业页面、worker 与 feeds 进程、缓存、控制台、Rake 任务、备份和健康检查。"
source_sha256: 17e8ee2a791f6ad32941a8210de1d743074d12819e6f6cb96aed9bd44d9d3350
---
# 后台任务与运维

## 后台任务

需要在请求之外做事情的应用（在响应发出之后发送通知、每晚清理旧行、重试失败的调用），会把这些工作交给框架，由框架在提供服务的进程或单独的 worker 进程的后台线程上运行。作业是 `app/jobs/` 中的一个类，与 Rails 一样。作业和定时任务需要在 `bin/<app>.rb` 和 `bin/db.rb` 中写 `require "cybertrain/jobs"`，`cybertrain generate job` 会添加它（[子系统](how-it-works.md#subsystems)）：

```ruby
# app/jobs/welcome_job.rb
class WelcomeJob < ApplicationJob
  queue_as :mail
  retry_on Cybertrain::Mailer::TimeoutError, wait: 1.minute, attempts: 5
  discard_on ActiveJob::DeserializationError   # 用户已经不在了

  def perform(user)
    Cybertrain::Mailer.deliver(to: user.email, subject: "Welcome", body: "Hello!\n")
  end
end
```

```ruby
# 在某个动作中，保存用户之后
WelcomeJob.perform_later(@user)
WelcomeJob.set(wait: 10.minutes).perform_later(@user)   # 或者 wait_until: time
```

```ruby
# config/app.rb（或 bin/<app>.rb 在 Cybertrain::Main.run 之前 require 的某个文件）
Cybertrain::Scheduler.cron("0 4 * * *", "nightly digest", job: "DigestJob")
Cybertrain::Scheduler.every(300, "refresh rates") { Rates.refresh }
```

- **在哪里运行。** 作业在 `job_threads` 个作业线程上运行（3 个，`CYBERTRAIN_JOB_THREADS`）；定时任务在它们专属的一个调度器线程上运行，所以耗时的作业永远不会拖延定时任务。两者都在二进制文件提供服务（`./<app>`、`./<app> server`）或作为 worker 运行（`./<app> worker`，参见[进程角色](#process-roles)）时启动，时间是在启动过程连接好数据库并设置 `SPINEL_WORKERS` 之后；`migrate`、`db ...`、`jobs ...`、`console` 命令和[任务](#tasks)从不启动它们，`Cybertrain::Test::Client` 也不会。只有注册了某种作业时，作业线程才会启动：一个作业类、一个 `Job.handle` 块，或者框架自己的邮件作业，后者由 `require "cybertrain/mailer/later"`（因此也由 `require "cybertrain"`）注册（[发送电子邮件](external-services.md#sending-e-mail)）。一种都没有时，日志会写 `No job handler registered; job threads not started`，定时任务照常运行。
- **数据表。** 作业是 `cybertrain_jobs` 中的行，这张表由框架自己创建（`CREATE TABLE IF NOT EXISTS`，在首次使用时），并且不写入 `db/schema.rb`。在 `DB.transaction` 内部，这一行会与其他内容一起提交或回滚。每个作业线程在一个简短的事务中（SQLite 上是 `BEGIN IMMEDIATE`，MySQL 上是 `SELECT ... FOR UPDATE`）在到期的行中认领优先级数值最小、其中又最早的那一行，在事务之外运行它，然后寻找下一个；没有到期的行时，它等待 `job_poll_interval` 秒（1 秒），所以由请求入队的作业大约在一秒内开始。一行的状态是 `queued`、`running`、`done`、`failed`（它抛出了异常，并且不会再重试；它会保留下来供你查看）或 `discarded`（被 `discard_on` 终止）。

### 作业类

`spin run gen` 读取 `app/jobs/` 下的每个文件（包括嵌套目录：`Admin::ReportJob` 位于 `app/jobs/admin/report_job.rb`），并把`ActiveJob::Base` 之下的每个类的另一半写入 `gen/jobs.rb`：`perform_later`、`perform_now`、`set` 以及运行它的代码，然后注册这个类。`cybertrain generate job send_digest --retry Cybertrain::Mailer::TimeoutError:60:5` 会写出一个类文件和它的测试，没有 `app/jobs/application_job.rb` 时也会写出它。对作业来说，`ActiveJob::Base` 和 `Cybertrain::Job::Base` 是一样的。

- **参数**就是 `perform` 的参数，与 Rails 一样：位置参数、默认值、`*ids`、关键字参数和 `**options`。它们以 JSON 形式保存，读回时保持原样：记录（保存其类和 id，在 `perform` 之前重新查找）、String、数字、`true`、`false`、`nil`、Symbol、Time、Date、BigDecimal、Range，以及由它们组成的 Array 和 Hash，Hash 的键是 String 就仍是 String，是 Symbol 就仍是 Symbol。

  ```ruby
  class ReportJob < ApplicationJob
    def perform(account, *sections, format: :pdf, since: nil)
      # ...
    end
  end

  ReportJob.perform_later(account, "sales", "stock", since: 1.week.ago)
  ```

  其他任何值，以及尚未保存的记录，都会在入队时抛出 `ActiveJob::SerializationError`。Time 保留到微秒，读回时为 UTC。gen 要求每个参数都有名字：没有名字的 `*`、块、`(a, b)`，以及排在可选参数之后的必需参数都会被拒绝。
- **记录已不存在**时，会在 `perform` 之前抛出 `ActiveJob::DeserializationError`：用 `discard_on` 丢弃它，否则作业会像其他失败一样停留在 `failed`。数据库无法应答时抛出的是数据库自己的错误，而不像 Rails 那样是这一个，所以繁忙的数据库不会让作业被丢弃。
- **参数数目不对**时，`perform_later` 会当场抛出 `ArgumentError`，`perform` 不接受的关键字参数也一样；Rails 要到作业运行时才发现。默认值在作业运行时计算。
- **入队。** `perform_later(...)` 返回作业：`job.provider_job_id` 是该行的 id，`job.arguments` 是传给它的参数；被回调终止时返回 `false`。在它前面加上 `set(wait: 10.minutes, queue: :low, priority: 5)`，可以只为这一个作业指定时间（也可以用 `wait_until: time`）、队列和优先级。`ActiveJob.perform_all_later(jobs)` 在一个事务中把 `WelcomeJob.new(user)` 等作业入队，与 Rails 一样不运行它们的入队回调。该行的种类就是类名（`"WelcomeJob"`、`"Admin::ReportJob"`）。
- **`perform_now(...)`** 在调用它的线程上运行作业，包括它的回调和策略，并返回 `perform` 的返回值。它收到的就是传入的对象本身，不经过保存。由 `retry_on` 处理的错误会让作业入队等待下一次尝试，返回的就是这个错误；没有策略处理的错误会被抛出。
- **队列与优先级。** `queue_as :mail`（或一个块）指定队列名，没有时为 `"default"`；`queue_with_priority 5` 指定优先级，没有时为 0，数值最小的先运行。进程会取所有队列的作业，除非指定了队列：`./<app> worker mail default`，或 `CYBERTRAIN_JOB_QUEUES=mail,default`。写在前面的队列先清空，`mail*` 表示名字以它开头的所有队列，`*` 表示全部。没有进程取的队列会一直等待。
- **在 `perform` 中**还可以使用 `arguments`、`provider_job_id`、`queue_name`、`priority` 和 `executions`（这是第几次尝试，从 1 开始），`retry_job(wait: 30)` 会把作业再次入队。
- **回调。** `before_enqueue`、`around_enqueue`、`after_enqueue`、`before_perform`、`around_perform` 和 `after_perform` 接收方法名或一个块，可以带 `if:` 和 `unless:`。它们按 Rails 的顺序运行，`ApplicationJob` 的在前。在 before 回调中 `throw :abort` 会终止作业。
- **类的主体。** 每个作业类都要定义 `perform`（既没有定义也没有继承它的类会被生成器拒绝）。声明是作为文本读取的（[生成器读取什么](how-it-works.md#what-the-generator-reads)）。它们的值、lambda 和块可以是任意 Ruby（`wait: 5.minutes`）；异常类和选项要直接写出。`retry_on(*ERRORS)` 或 Rails 没有的选项会让 `spin run gen` 停下，并给出文件和行号。
- **concern。** `app/jobs/concerns` 中带有 `included do` 块的模块，会把它的声明交给每个包含它的作业。
- **哪些异常类。** `retry_on` 或 `discard_on` 指定的类必须是程序在作业之前定义的类：核心类（`ArgumentError`、`KeyError` 等）、框架的任何异常类，不论名字（`Cybertrain::RecordNotFound`、`Cybertrain::RecordInvalid`、`Cybertrain::DB::Error` 等，或用 [Rails 的名称](models.md#exceptions)写的同一个类，如 `ActiveRecord::RecordNotFound`；列表是 `Gen::JobScan::FRAMEWORK_ERRORS`，核心之外的类由生成器加上所需的 require），或者在 `app/models/`、`app/jobs/application_job.rb`、作业自己文件中该行之上，或在 `config/app.rb` 加载的文件中（见下文）定义的应用类。其他任何类，包括测试框架的类，都会让 `spin run gen` 停止，例如 `PATH:LINE: Cybertrain::Test::AssertionFailed is not a class this program defines (spikes/NOTES.md rule 89)`：如果放任它运行，这样的行会在作业第一次失败时变成 `NameError`。examples/blog 的 `NotifyCommentJob` 丢弃评论已被删除的作业，其他情况则重试：

  ```ruby
  class NotifyCommentJob < ApplicationJob
    retry_on StandardError, wait: 30, attempts: 3
    discard_on ActiveJob::DeserializationError

    def perform(comment)
      # ...
    end
  end
  ```

  在匹配某个错误的各行中，与 Rails 一样使用最后声明的那一行，所以较窄的类写在后面。丢弃会记录为 `job 12 (NotifyCommentJob) discarded: Cybertrain::Job::DeserializationError: Error while trying to deserialize arguments: Couldn't find Comment with id=7`。

  `lib/` 中的错误类（例如某个适配器的，放在 `app/` 之外，以便普通 Ruby 也能加载）只要 `config/app.rb` require 了它的文件，就可以同样写出。`bin/<app>.rb` 和测试程序会在加载作业的 `gen/app.rb` 之前加载 `config/app.rb`，因此生成器把 `config/app.rb` 以及它的 `require_relative "<字面量>"` 行（一个文件 require 下一个）所能到达的每个文件，都视为在所有作业之前加载：

  ```ruby
  # config/app.rb
  require_relative "../lib/counterparties"   # 它再 require counterparties/fetch_error

  # lib/counterparties/fetch_error.rb
  module Counterparties
    class FetchError < StandardError
    end
  end

  # app/jobs/pull_trades_job.rb
  class PullTradesJob < ApplicationJob
    retry_on Counterparties::FetchError, wait: 60, attempts: 3

    def perform(name)
      Counterparties.fetch(name)
    end
  end
  ```

  只在作业之后才加载的 `lib/`（或 `app/`）中的类，会让 `spin run gen` 停止，并给出定义它的文件和修正方法：`PATH:LINE: Counterparties::FetchError is defined in lib/counterparties/fetch_error.rb, which does not load before this job -- define it in app/models, app/jobs/application_job.rb or this file, or require_relative its file from config/app.rb`。
- **`ApplicationJob`。** `app/jobs/application_job.rb` 中的 `ApplicationJob < ActiveJob::Base` 本身不是一个作业：它的声明适用于每个继承它的作业。它的 `retry_on` 和 `discard_on` 行排在作业自己的行之后检查，作业自己的队列、优先级或 `limits_concurrency` 会取代它的。任何其他作业类都可以作为父类；有 `perform` 时，它本身也是一个作业。
- **`class Room::DestroyJob`** 可以写在模型或模块的名字之内。没有任何文件定义的命名空间（`class Bot::WebhookJob`）由 gen 创建，就像 Rails 根据文件夹创建一样。
- **简短形式 `Job.handle`。** 以 String 种类注册的块不需要类，也不需要生成器；它接收 String 类型的负载，并遵循下面的默认策略：

  ```ruby
  # config/app.rb
  Cybertrain::Job.handle("notify", concurrency: 1) { |payload| Notifier.post(payload) }

  # 任何地方，稍后
  Cybertrain::Job.enqueue("notify", JSON.generate({ "text" => "Deployed" }), run_at: Time.now + 60)
  ```

  作业类和 `Job.handle` 的种类共享同一个命名空间，所以 `Job.enqueue("WelcomeJob", json)` 也能把类的作业入队：`perform` 把这个 JSON 对象作为它唯一的 Hash 接收，没有位置参数的 `perform` 则作为关键字参数接收。`Job.enqueue` 会拒绝未注册的种类。

### 重试与丢弃

- **没有策略时**，抛出异常的作业与 Rails 一样不会再试：这一行变为 `failed`，并把 `Class: message`（最多 1000 个字符）写入 `last_error`。在 `config/app.rb` 中写 `c.job_max_attempts = 5`，会让这样的作业以及 `Job.handle` 块再试四次，依次在 1、5、15 和 60 分钟之后。作业代码抛出的 `NotImplementedError`（尚未编写的辅助方法）、`SystemStackError` 或其他 `ScriptError` 虽然都不是 `StandardError`，也会让作业失败；`StandardError` 之外的其他异常会被记录（`ERROR Job thread N: ...`）并被[报告](logs-and-errors.md#error-reporting)，作业线程继续运行，这一行保持 `running`，直到回收（见下文）接手。
- **`retry_on Klass, Other, wait: 1.minute, attempts: 5`。** `wait:` 是秒数（省略时为 3，即 Rails 的默认值）、`:polynomially_longer`（`executions ** 4 + 2` 秒：3、18、83、258……）或接收运行次数的 lambda；`jitter: 0.15` 会随机再加上最多这一比例的时间。`attempts:`（省略时为 5，也可以是 `:unlimited`）计算作业的每一次运行，包括第一次。`queue:` 和 `priority:` 用于下一次尝试。由另一个错误引起的错误（它的 `cause`），写其中任何一个类的行都能处理。
- **尝试次数用尽时**，这一行变为 `failed`，如果类有 `retries_exhausted(error)` 就调用它。带有块时（`retry_on Klass do |job, error| ... end`），改为调用这个块，这一行变为 `discarded`，因为与 Rails 一样，块就是对这个错误的处理。
- **`discard_on Klass`** 立即停止：这一行变为 `discarded`，错误写入 `last_error`，并且永不重试；有块时会以作业和错误调用它。日志写出 `ERROR [<Kind> <id>] [<request id>] job <id> (<Kind>) discarded: <Class>: <message>`（作业由请求加入队列时带请求 ID），这次丢弃会[报告](logs-and-errors.md#error-reporting)一次，`job.max_attempts` 等于 `job.attempt`。
- **`rescue_from Klass, with: :name`**（或一个块）自己处理错误：处理器返回后作业为 `done`，处理器中也可以调用 `retry_job`。
- **`after_discard { |job, error| ... }`** 在作业不会再被尝试时运行：`discard_on`、最后一次尝试，或没有策略的错误。
- **回收**（见下文）同样遵循类的设置：一个 `attempts: 20` 的类的行，如果其进程在第 5 次尝试时死掉，会被重新排队，而不会被标为失败。进程停止不算作业的失败，所以没有 `retry_on` 的作业也会重新排队，直到它的第五次运行。

### 按种类和按键限制并发

`limits_concurrency to: 1, key: ->(account) { account }` 让该类的作业在所有共享该数据库的进程中同时最多运行 `to:` 个（省略时为 1），按键分别计数。lambda 接收 `perform` 的参数，返回一个记录或一个值；写成文本的 `key: "imports"` 对每个作业都是同一个键，没有 `key:` 时按整个类计数（对于块，`Job.handle(kind, concurrency: n)` 起同样的作用）。`group: "account"` 相同的多个类的作业合在一起计数。与此同时，其他作业和其他键照常运行。

超过上限的作业会等待；带有 `on_conflict: :discard` 时则根本不入队：只要该键有 `to:` 个作业在排队或运行，`perform_later` 就返回 `false`。Solid Queue 的 `duration:` 可以写，但并不需要：上限统计的是 `running` 行，所以作业一结束，或其进程的心跳一过期，名额就会空出来。心跳过期后仍在运行的作业，会与被回收的行的下一次运行重叠（见下文）；绝不能重叠的工作需要自己的保护。

### 定时任务

`Scheduler.every(seconds, name) { ... }` 每隔 `seconds` 秒运行一个块；`Scheduler.cron(expr, name, ...)` 在一个五字段的 cron 表达式匹配的分钟运行：

```ruby
Cybertrain::Scheduler.cron("12 * * * *", "collect prices") { Prices.collect }
Cybertrain::Scheduler.cron("0 9 * * 1-5", "morning report", tz: "Asia/Tokyo",
                           job: "MorningReportJob", args: { "scope" => "all" })
Cybertrain::Scheduler.cron("*/5 * * * *", "poll feeds", catch_up: true) { Feeds.poll }
```

#### config/recurring.yml

Solid Queue 的周期性任务文件可以原样使用：

```yaml
production:
  nightly_digest:
    class: DigestJob
    args: [ 100, { format: "html" } ]
    queue: low
    schedule: every day at 4am Asia/Tokyo
  sweep_sessions:
    command: "Session.sweep"
    schedule: every hour at minute 12
```

`spin run gen` 把它编译成 `gen/recurring.rb`，由它注册程序运行所在环境的任务；不属于任何环境的任务，适用于每个没有自己任务的环境。`class:` 用 `args:`、`queue:` 和 `priority:` 把作业入队，`command:` 是在单独的作业中运行的 Ruby。`schedule:` 是 cron 表达式、`@daily` 之类的写法，或英语：`every 5 minutes`、`every weekday at 18:00`、`every monday at 9am America/New_York`。锚点和 `<<: *default` 也会处理。gen 读不了的内容会让它停下并给出行号：ERB、不是作业的类，以及无法用一个 cron 表达式表示的时间安排，例如 `every 90 minutes`（Rails 会每小时运行一次）。`SolidQueue::Job.clear_finished_in_batches` 删除完成已满一天的作业。

#### 调度器

- **表达式。** 分、时、日、月、星期，支持 `*`、`*/n`、`a-b`、`a,b`、`a-b/n` 以及名称 `jan`–`dec` 和 `sun`–`sat`（星期中的 `0` 和 `7` 都是星期日）；不接受 `@hourly` 之类的写法。无法解析或永远不会匹配的表达式，会在加载 `config/app.rb` 时抛出指明任务名的 `ArgumentError`，从而让启动停止。
- **名称。** 任务名不能为空或只有空格，不能含控制字符（它会写进单行日志和 `schedule:<name>` 标签），最多 255 个字符，且不能与其他任务重名；否则在加载 `config/app.rb` 时抛出 `ArgumentError`。
- **时区。** `tz:` 指定一个 IANA 时区（[时区](configuration.md#time-zones)）；没有它时，任务按 `scheduler_tz`（`CYBERTRAIN_SCHEDULER_TZ`，未设置时跟随应用的 `time_zone`）读取。夏令时跳过的墙上时间当天不会运行。在秋季切换时重复的那一小时里，时字段以 `*` 开头的表达式在两次出现时都会运行，固定小时的表达式只运行一次，与 Vixie cron 一样。
- **`job:`** 指定一个作业种类（String 形式的类名，或 `Job.handle` 的种类），`args:` 指定一个 Hash，`perform(args)` 收到的是键为 String 的 Hash，`perform(scope:)` 收到的是关键字参数：此时任务只负责把它入队，有实际工作的任务就应该这样做。未知的种类会让启动停止，并列出已注册的种类。
- **时间表**保存在数据库中（`cybertrain_schedules`，不写入 `db/schema.rb`）：每个任务上次运行和下次运行的时间。重启，或者另一个进程接过领导权，都会从它继续。一个 `every` 任务的时间如果在没有任何进程运行时过去了，会在启动时运行一次；在没有任何进程运行时错过的 `cron` 时段会被跳过（cron 的规则），除非任务写了 `catch_up: true`，这时它会在启动时运行一次。在进程都在运行、但没有领导者运行它的期间到期的时段（租约易手时），会在接手时运行一次。你改名或删除的任务会保留它的行，直到下次启动。一个还没有运行过的任务，如果它当前的计划比之前的版本保存的下次运行时间更早，就按当前的计划运行（在第一次运行之前从每周改为每小时的任务，会在一小时之内运行）。
- **任务如何运行。** 块在调度器线程上运行，一次一个任务；每次运行都包在一个 rescue 中，它会记录 `ERROR [schedule:name] Scheduled task "name" failed: ...` 并报告，然后循环继续。块不接收参数，块中的 `self` 也不是调度器：调度器调用它保存下来的块时，不会改变块的 `self`。读取 SQLite 查询第一行之后的行时会占用操作系统工作线程：在 `SPINEL_WORKERS=1`（默认值）时，一个产生这些行很慢的查询会让所有请求和所有其他线程停顿同样长的时间（写入和等待第一行则不会）。把有实际工作的任务交给作业（`job:`，或在块中 `Job.enqueue`），并把大量工作分批进行（每次运行一千行，每个条目一个作业）。`Cybertrain::Scheduler.last_tick` 是最后一次心跳的纪元秒数，可用于你自己的健康检查。

### 作业页面和 `jobs` 命令

```ruby
# config/routes.rb
Rails.application.routes.draw do
  jobs_page "/admin/jobs", before_action: :require_admin, skip_before_action: :require_authentication
end
```

`jobs_page` 挂载的页面列出每种状态的行数、排队的数量和下一个到期时间、`failed` 和 `discarded` 的行（种类、参数、错误、尝试次数、时间）以及 `running` 的行（由谁认领、心跳有多旧），每个列表 `jobs_page_per_page` 行（50，`CYBERTRAIN_JOBS_PAGE_PER_PAGE`）。失败的行可以重试（立即重新排队，尝试次数清零）、丢弃或删除，已丢弃的行可以重试或删除，还可以一次重试或丢弃所有失败的行；每个操作只触及 `failed` 和 `discarded` 的行，所以 worker 刚刚认领的行不会被动到。

- 生成的控制器继承 `ApplicationController`，所以应用的布局、辅助方法和 CSRF 保护都会生效，`before_action:` 指定它的一个方法：要拒绝访问，这个方法必须渲染或重定向。`cybertrain generate authentication` 用其关注点的 `require_admin`（除非管理员已登录，否则返回 404；[管理员用户](authentication.md#admin-users-and-the-jobs-page)）画出上面那一行。没有 `before_action:` 时，页面对每个访问者开放，`spin run gen` 会打印一条警告说明这一点。
- `skip_before_action:` 指定页面不运行的一个继承的 before 回调。指定 `:require_authentication` 时，只有 `require_admin` 回答访客，返回 404，而不是重定向到登录。没有 `before_action:` 时，或者它指向 `before_action:` 本身时，gen 会拒绝。
- 页面上的按钮是带 CSRF 令牌的表单。不要把页面的路径放进 `csrf_exempt_prefixes`：在豁免的前缀之下，这些表单会接受来自任何网站的提交。

在 shell 中，`./<app> jobs` 对配置的数据库做同样的事（它不启动任何线程）：

```sh
./blog jobs list               # 失败的行，最新的在前（最新的 1000 行）；或者：list queued|running|done|discarded
./blog jobs retry 42           # 或者：retry --all（所有失败的行）
./blog jobs discard 42
./blog jobs delete 42
./blog jobs prune --before 30  # 删除 30 天前的 failed 和 discarded 行（默认 7 天）
```

`done` 的行会一直保留，直到有东西删除它们：在任务中调用 `Job.prune_done(before_epoch)`（`Cybertrain::Scheduler.cron("0 3 * * *", "prune done jobs") { Cybertrain::Job.prune_done(Time.now.to_i - 7 * 86_400) }`）。`Job.state_count("failed")` 可用于你自己的健康页面。

### 多个 worker、至少一次、关闭

- **每个数据库可以有多个 worker。** 每个运行作业的进程每隔 `job_heartbeat_interval`（30 秒）为它正在运行的作业写入心跳。心跳早于 `job_heartbeat_stale` 的 `running` 行（来自崩溃了或在作业中途被停止的进程）会由下一个检查的进程重新排队，检查发生在它启动时，之后每分钟一次；但如果那次尝试已是最后一次（5、`job_max_attempts` 与该类最大的 `attempts:` 中最大的那个），这一行会被标为 `failed`，`last_error` 为 `process stopped (heartbeat stale)`，这样会让进程崩溃的作业不会被无休止地重试。定时任务每次只在一个进程中运行：各进程在数据库中共享一个租约（`cybertrain_leases`，每次心跳续约，`scheduler_lease_ttl` 为 30 秒），只有租约持有者运行到期的任务；持有者停止续约后，另一个进程会接手。任务运行期间，一个线程每隔 ttl 的三分之一续约一次，所以长任务不会让另一个进程在它旁边开始接下来的任务。持有者在任务中途死掉时，该任务会在下一个持有者的下一个时段再运行一次：请让任务可以安全重复。因此，两个 `worker` 进程，或一个服务器和一个 worker，可以共享同一个数据库（在 SQLite 上即同一个文件；在 MySQL 上可以是任意多台主机，见[兼容性契约](../compatibility.md#the-same-application-on-sqlite-and-on-mysql)）；`CYBERTRAIN_WORKER=0` 会在只应提供 HTTP 的 `server` 进程中关闭作业、定时任务和数据订阅。
- **至少一次。** 一个作业可能运行两次：被杀掉的进程，或停顿超过 `job_heartbeat_stale`（300 秒）的进程，在另一个进程收回这一行时可能仍在运行该作业。只有持有该行的认领所写入的结果才算数（较早认领迟到的结果会被丢弃），但作业的副作用已经发生了两次，所以请像使用任何作业队列一样，编写可以安全重复运行的作业（检查邮件是否已经发出，使用 upsert 而不是 insert）。出于同样的原因，定时任务在领导者更换前后也可能运行两次。
- **关闭。** 收到 `SIGTERM` 时，作业线程停止认领新作业，进程最多等待 `job_drain_timeout`（10 秒）让进行中的作业完成。届时仍在运行的作业的行保持 `running`；它的心跳已经停止，所以一旦过期，另一个进程会再次运行它。
- **测试。** `WelcomeJob.perform_now(args)` 运行一个作业，`Cybertrain::Scheduler.run_due(now)` 运行一次心跳，`Cybertrain::Job.work_one(now)` 运行一个排队的作业，时间是你选定的纪元时间，所以测试永远不必休眠；断言见[测试作业](testing.md#testing-jobs)。

### 升级作业

某个版本在作业和定时任务方面的变化，按版本列在[升级](upgrading.md#notes-by-version)中。

尚未实现：`ActiveJob::Continuable`、暂停队列，以及 `config/queue.yml`：用 `job_threads` 和 worker 的参数来指定多少线程取哪些队列。设计说明：`docs/design.md` D28、D51 至 D53、D290 和 D291。

## 进程角色

同一个二进制文件以三种角色运行。默认情况下 `./<app> server` 做所有事情，就像在 Puma 中运行 Solid Queue 的 `rails server` 那样；另外两种角色让部署可以把工作分散到多个进程或容器中，全部来自同一个镜像、使用同一个数据库：

| 命令 | 运行的内容 | 监听端口 |
| --- | --- | --- |
| `./<app> server [PORT]` | HTTP、[流端点](realtime.md#which-process-does-what)，以及在没有设置 `CYBERTRAIN_WORKER=0` 时的定时任务、作业线程和 WebSocket 数据订阅 | 是 |
| `./<app> worker` | 定时任务（借助租约，每次只在一个进程中）、作业线程、心跳和回收 | 否 |
| `./<app> feeds [NAME...]` | 全部或指定名称的 [WebSocket 数据订阅](external-services.md#consuming-websocket-feeds) | 否 |

- `worker` 和 `feeds` 会打印一条横幅（`=> worker: 3 job threads, 2 scheduled tasks`），一直运行到收到 `SIGTERM` 或 `SIGINT`（Ctrl-C），然后像服务器一样停止。它们总是执行自己的工作：为 Web 角色设置的 `CYBERTRAIN_WORKER=0` 不会关闭它们。
- 带名称的 `feeds` 只运行这些订阅（每个订阅一个容器），未知的名称会让启动停止，并列出已注册的名称。当数据订阅在自己的进程中运行时，请在服务器上设置 `CYBERTRAIN_WORKER=0`，否则每个进程都会接收每个订阅。
- `feeds` 进程会重启线程已死掉的数据订阅，而当某一个订阅不断死掉时（在 `feed_restart_window` 内重启了 `feed_restart_limit` 次），它会以状态 1 退出；所以请在重启策略之下运行它（Docker 的 `restart: unless-stopped`、systemd 的 `Restart=always`）；详情见[订阅 WebSocket 数据流](external-services.md#consuming-websocket-feeds)。`./<app> feeds status` 打印每个数据订阅最后报告的状态。
- 典型的拆分方式：代理之后是设置了 `CYBERTRAIN_WORKER=0` 的 `server`，一个或多个 `worker`，有订阅时再加上 `feeds`。`cybertrain new` 会在 `config/deploy.yml` 中写入 `web` 角色，`worker` 和 `feeds` 角色则是注释掉的；`cybertrain generate job` 和 `generate authentication` 会添加 `require "cybertrain/jobs"`，并取消 worker 角色的注释；systemd 单元见 [docs/deploy.en.md](../deploy.en.md) 第 9 部分 “Splitting the roles”。
- 说明有要求的升级，要在第一个新进程启动之前停止旧版本的所有进程（[升级：部署](upgrading.md#deploy)）。
- `Cybertrain::Main.worker?(ARGV)` 和 `Main.feeds?(ARGV)` 与 `Main.server?(ARGV)` 一样，告诉 `bin/<app>.rb` 它正在启动哪种角色。
- `worker` 需要 `bin/<app>.rb` 中的 `require "cybertrain/jobs"`，`feeds` 需要 `require "cybertrain/feeds"`（`cybertrain/websocket` 会加载它）；缺少时，二进制文件会指出缺少哪一行并以 1 退出。

## 缓存存储

`Cybertrain::Cache` 把答案在应用自己的数据库中保留一段时间，这样下一个请求就不必再去问那个很慢的 API。`require "cybertrain"` 会加载它；使用 `cybertrain/core` 的应用在 `bin/<app>.rb` 和 `bin/db.rb` 中，或在用到它的地方添加 `require "cybertrain/cache"`：

```ruby
require "cybertrain/cache"

text = Cybertrain::Cache.fetch("defillama/tvl", expires_in: 21_600, race_condition_ttl: 30) do
  client.get("https://api.llama.fi/tvl").body
end
data = Cybertrain::Cache.fetch_hash("prices/#{sym}", expires_in: 60) { { "usd" => price } }
count = Cybertrain::Cache.fetch_int("articles/count", expires_in: 60) { Article.count }
Cybertrain::Cache.write("import-lock", "1", expires_in: 300, unless_exist: true)   # 写入时为 true
```

- **值是 String。** `fetch(key, expires_in:, race_condition_ttl:) { String }` 返回仍然有效的值，或者运行块并保存它的返回值；`fetch_hash`、`fetch_array` 和 `fetch_int` 保存 JSON 或 Integer 文本，并在取出时解析，所以损坏的单元格会读作 `{}`、`[]` 或 `0`，直到它过期、块再次运行（单元格里保存的是文本，不是 `Marshal` 的转储，缓存返回的每种类型各有一个名字不同的方法）。其余的是 `read(key)`（String 或 nil）、`write(key, value, expires_in:, unless_exist:)`、`delete`、`exist?`、`increment(key, by: 1, expires_in:)`（一条语句；过期的计数器从 `by` 重新开始，`expires_in:` 只对新行、已过期的行或没有期限的行设定期限，所以一分钟的计数器统计的就是那一分钟）和 `clear`。
- **过期。** `expires_in:` 以秒计；默认值 `0` 永不过期（负值也一样）。`race_condition_ttl: n`：当某一行已过期时，第一个调用者把它延长 `n` 秒并计算新值，其他调用者在此期间继续读取旧值，与 Rails 一样；没有它时，过期键的每个调用者都会计算。抛出异常的块什么也不写入。
- **存储。** 这些行位于 `cybertrain_cache` 中，这张表由框架在首次使用时创建，并且不写入 `db/schema.rb`。内存中什么也不保留：每次读取都是一条 SELECT，由 SQLite 从它的页缓存中作答。每次写入都会获取数据库的写锁，写入自己行的请求要等待它：请缓存作业产生的结果，或者读取远多于变化的值，而不要在繁忙的请求路径中写入。
- **清理。** 加载了作业时，require 这个文件会注册定时任务 `"cybertrain cache prune"`，它每隔 `cache_prune_interval` 秒（300，`CYBERTRAIN_CACHE_PRUNE_INTERVAL`）删除过期的行，每条语句一千行。没有作业时，缓存自己清理：进程的第一次写入，以及每过 `cache_prune_interval` 后的第一次写入，最多删除一千个过期的行。这个间隔在 require 文件时读取：请设置该环境变量，或者在 require 之前运行的 `Cybertrain.configure` 块中设置 `c.cache_prune_interval`。`Cache.prune(now)` 是测试的入口。

尚未实现：单独的缓存数据库文件、大小上限、内存中的存储。设计说明：`docs/design.md` D54。

### 片段缓存

模板的 `cache` 辅助方法把一个块的 HTML 保存在这个缓存中，与 Rails 的片段缓存相同：

```erb
<% cache @article do %>
  <h1><%= @article.title %></h1>
  <% @article.comments.each do |comment| %>
    <% cache comment do %>
      <%= render "comments/comment", comment: comment %>
    <% end %>
  <% end %>
<% end %>
```

键是 `views/<模板>:<摘要>/<键>`：模板的名字、其源代码的摘要（这样编辑过的模板不会返回旧片段）以及键——记录取 `cache_key_with_version`（`articles/3-20261215090000123456`：表、id 和精确到微秒的 `updated_at`；新记录为 `articles/new`），Array 取各部分用 `/` 连接（`cache ["v2", @article]`），String 取其文本。键不变时返回保存的 HTML，块不运行；保存记录会改变 `updated_at`，从而改变键。评论的 `belongs_to :article, touch: true` 在评论变化时 touch 文章，于是外层片段围绕仍然有效的内层片段重新渲染（俄罗斯套娃缓存）。选项有 `expires_in:`（秒）和 `skip_digest: true`；`cache_if cond, key do` 和 `cache_unless` 只在条件允许时缓存。

`<%= render partial: "comments/comment", collection: @comments, cached: true %>` 把每个元素的 HTML 保存在局部模板的名称、摘要和元素的键之下，只渲染缺少的那些。键可以用 lambda 指定：`cached: ->(comment) { [params[:locale], comment] }`。`bin/<app>.rb` 中没有 `require "cybertrain/cache"` 时会抛出异常。

非 HTML 模板的键包含其格式，如 `views/posts/show.text:<digest>/<key>`，因此未经转义的文本绝不会用在页面上。Rails 则共用一个键。

与 Rails 相同，所有人得到的片段都是第一位访问者看到的样子。其中的链接保留那位访问者路径中的可选段：在 `scope "(:locale)", locale: /en|ja/` 之下，在 `/ja/articles` 保存的链接，从 `/en/articles` 看到时也指向 `/ja/articles/3`。请把块所依赖的内容放进键里：`<% cache [params[:locale], @article] do %>`。模板不能使用常量，因此 Rails 的 `cache [I18n.locale, @article]` 在这里会报错停止。

`perform_caching` 在开发和测试环境中关闭，其他环境开启（`CYBERTRAIN_PERFORM_CACHING=1` 可开启）；关闭时块每次都渲染。与 Rails 的不同：摘要只覆盖模板自身的源代码，不包括它渲染的局部模板（只改了局部模板时请改变键，`cache ["v2", @article]`）；片段与其他值一样存放在 `cybertrain_cache` 中（`docs/design.md` D153）。

## 控制台

`./<app> console` 是一个操作应用模型的提示符。Spinel 没有 `eval`，所以它不运行 Ruby：它求值的是模板中 `<%= %>` 所求值的表达式（[模板语言](template-language.md#expressions)，不含块），外加模型名称。在开发环境中，用 `cybertrain spin run <app> -- console` 运行它。

```console
$ ./blog console
WARNING: this console runs against the production database (CYBERTRAIN_ENV=production).
Writes are real: update, destroy, delete_all and sql change data at once.
Cybertrain console (production). Type help for commands, exit to quit.
>> Article.where(title: "Hello").count
1
>> a = Article.find(1)
#<Article id: 1, title: "Hello", body: "First post", created_at: 2026-11-05 10:00:00 UTC, updated_at: 2026-11-05 10:00:00 UTC>
>> a.update(title: "Hello again")
true
```

- 模型名称就是它的关系（`Article`），可以使用 `where`、`where_like`、`order`、`limit`、`offset`、`page`、`first`、`last`、`find`、`find_by`、`to_a`、`count`、`exists?`、`pluck_str` / `pluck_int` / `pluck_float`、`sum_int`、`count_by`、`delete_all`、`to_sql` 和 `create`。记录有它的属性和方法，以及 `update`、`save`、`destroy`、`reload`、`valid?`、`errors` 和 `attributes`。`help` 会把它们全部列出来。
- `x = expr` 把一个值留给后面的行使用，`_` 是上一个值。`sql "..."` 执行 SQL 并以表格形式打印各行，单元格中的控制字符会被转义（`\e`、`\n`），因此数据既不能向终端发送转义序列，也不会打乱表格（含有 NUL 字节的 TEXT 值在读取时会在 NUL 处被截断，与所有原始 SQL 读取一样；BLOB 保留每一个字节）；`tables` 列出所有表；`exit`、`quit` 或 Ctrl-D 退出。
- 无法解析的行会打印它的错误，抛出异常的行会打印 `Class: message`，然后提示符回来。二进制值打印为 `<N bytes>`。
- 写入是真实的，在生产环境中，控制台会先用一条横幅说明这一点；[`--sandbox`](#the-sandbox) 会在退出时回滚它们。

### 沙盒

加上 `--sandbox`（或 `-s`）后，与 Rails 的控制台一样，`./<app> console` 和 `cybertrain console` 在一个数据库事务中运行。这个事务从第一行到最后一行一直打开，并在你离开时回滚：无论是用 `exit`、Ctrl-D 或 Ctrl-C 离开，还是进程被杀死。

```console
$ ./blog console --sandbox
Cybertrain console (production, sandbox). Type help for commands, exit to quit.
Any modifications you make will be rolled back on exit.
>> Article.find(1).update(title: "Only a try")
true
>> sql "COMMIT"
Cybertrain::DB::Error: refused in the console's sandbox: it would end the transaction that is rolled back on exit (sql: COMMIT)
```

- 其中的 `transaction` 是一个保存点：`DB::Rollback` 只撤销它自己的写入，`after_commit` 回调在它结束时运行，与沙盒之外一样。抛出异常的行不会关闭沙盒。
- 会结束事务的操作会被拒绝：`COMMIT`、`ROLLBACK`、第二次 `DB.connect`、来自其他线程的查询。MySQL 遇到 DDL 和许多其他语句时会自行提交，所以在 MySQL 上，沙盒只运行查询、`INSERT`、`UPDATE`、`DELETE`、`REPLACE` 和保存点。如果数据库自己回滚了事务（死锁、磁盘已满）或连接丢失，则什么都没有提交，之后的每个查询都会抛出异常；请重新启动控制台。
- **受保护的只有应用的数据库连接。** 立即发送的邮件、HTTP 请求、文件（保存或清除附件）以及用 `perform_now` 运行的作业都是真实的。用 `perform_later` 入队的作业和用 `deliver_later` 发送的邮件会随事务一起消失，永远不会运行。从 Ruby 控制台启动的程序和你自己打开的连接（`DB::Connection.new`）会真实写入，使用不支持事务的引擎（MyISAM）的 MySQL 表也是如此。
- 它持有的锁直到你离开才释放。在 SQLite 上，第一次写入之后，其他进程的所有写入都会以 `database is locked` 失败，所以不要在运行中的服务器旁边让它一直开着。如果在沙盒的第一次读取和第一次写入之间有其他进程写入，沙盒的这次写入会以同样的消息失败：请离开并重新启动。在 MySQL 上，它修改过的行对其他写入保持锁定，它读过的表对 `ALTER TABLE` 保持锁定。

### 开发环境中的 Ruby 控制台

在应用目录中运行 `cybertrain console`，会像 `bin/rails console` 一样在应用之上打开 IRB。不做任何编译：Spinel 自带的 Ruby 解释器 Fluxpinel 从源代码加载 `bin/<app>.rb` 和框架，连接数据库并启动 IRB，因此可以运行任意 Ruby，带补全和历史记录。

```console
$ cybertrain console
Cybertrain console (development, Ruby on Fluxpinel). exit or Ctrl-D quits.
irb(main):001> Article.where(title: "Hello").count
=> 1
irb(main):002> Article.first.update(title: "Hello again")
=> true
```

- 第一次运行时，会从固定的 Spinel 版本把 Fluxpinel 构建到 `~/.cybertrain`（在 Spinel 本身之后几分钟）；`cybertrain setup --fluxpinel` 可以提前完成。`CYBERTRAIN_FLUXPINEL` 可以指定另一个 fluxpinel 二进制文件。
- 它需要应用的源代码，所以是开发工具；部署后的二进制文件的控制台仍是上面编译好的 `./<app> console`。
- 代码是解释执行的：以编译后的程序为准，解释器不支持的方法会抛出异常，而二进制文件不会。
- 与上面一样，写入是真实的，除非用 [`--sandbox`](#the-sandbox) 启动。

`./<app> dbconsole` 在配置的数据库（`CYBERTRAIN_DATABASE`）上打开 `sqlite3` shell，与 Rails 的 `dbconsole` 一样；它需要安装 `sqlite3` 命令，并原样传回其退出状态。在 MySQL 上，它改为打开 `mysql` 客户端（[配置中的“MySQL”](configuration.md#mysql)）。这两个命令都不会启动调度器、作业或数据订阅。

## Rake 任务（lib/tasks）

一次性的操作（把用户设为管理员、清理旧行、导入文件）是 `lib/tasks/` 中的任务，和 Rails 一样用 Rake 的 DSL 编写。`spin run gen` 把每个 `lib/tasks/**/*.rake` 编译进应用的二进制文件，二进制文件会运行任务而不是启动服务器：

```ruby lib/tasks/comments.rake
namespace :comments do
  desc "Delete the comments older than DAYS days (30)"
  task :prune, [:days] => :environment do |t, args|
    days = Cybertrain::Cast.int(args.fetch(:days, "30"))
    count = Comment.where("created_at < ?", Time.now - days * 86_400).delete_all
    puts "#{t.name}: deleted #{count} comments"
  end
end
```

```console
$ ./blog comments:prune 7
comments:prune: deleted 12 comments
$ ./blog -T
  ./blog comments:prune[days] Delete the comments older than DAYS days (30)
```

`cybertrain generate task comments prune archive` 会写出 `lib/tasks/comments.rake`（每个动作一个 `desc "TODO"` 和一个空任务）和 `test/tasks/comments_test.rb`（每个动作一个测试）。`cybertrain new` 会创建空的 `lib/tasks/`。

### 运行与参数

- **名称。** `namespace :comments` 中的任务名为 `comments:prune`；不在任何命名空间中的任务保持自己的名字。`./<app> -T` 和 `rake -T` 一样，按名称排序列出带 `desc` 的任务；`./<app> help` 也会在内置命令之后列出它们。
- **参数。** 任务名之后的词就是它的参数，按顺序交给声明的名字：`args[:days]` 是 String，命令行没有给出时为 nil；`args.fetch(:days, "30")` 提供默认值（`args.fetch(:days)` 在缺少时和 Hash#fetch 一样抛出 KeyError），`args.to_a` 返回声明的那些值，`args.extras` 返回多出来的词。Rake 的写法 `./<app> comments:prune[7]` 也可以。`t.name` 是完整名称，`t.comment` 是 `desc`。
- **前置任务。** `task :report => [:prune]` 或 `task :x, [:a] => [:prune]` 会先运行 `prune`；每次调用中每个任务只运行一次，名字和 Rake 一样先在外层命名空间中查找。前置任务和 Rake 一样，会得到与任务同名参数的值；循环依赖由 gen 拒绝。`=> :environment` 可以写，但什么也不做：应用总是已经加载。
- **退出状态。** 块正常返回时为 0；`exit(n)` 为 `n`；`abort("message")` 打印消息并返回 1；异常会打印 `comments:prune failed: MESSAGE` 并返回 1。
- **准备好的环境。** `Cybertrain::DB` 以大小为 1 的连接池连接，配置的日志级别、日志格式和时区生效，视图也已配置（可以用 `render_partial`）。服务器、调度器、作业线程和数据订阅都不会启动。

`spin run gen` 把每个 `.rake` 文件逐行改写为 `gen/tasks/<path>.rb`，所以错误的行号就是 `.rake` 文件的行号。文件中的 `def`、模块、常量和注释原样复制。它会拒绝下列内容，并给出文件和行号：名字与内置命令（`server`、`worker`、`feeds`、`migrate`、`db`、`jobs`、`console`、`dbconsole`、`licenses`、`help`）相同或是数字的顶层任务、定义了两次的任务、未知的前置任务、带插值或后面没有任务的 `desc`、`{ }` 块，以及参数超过两个的块。命名空间或任务的 `end` 是与其起始行缩进相同的第一个 `end`，所以请按通常的缩进书写文件。

### 测试任务

`Cybertrain::Tasks.invoke` 在测试进程中（测试框架已经连接了数据库）先运行前置任务再运行任务本身，并返回它的退出状态；`exit` 和 `abort` 结束的是任务，而不是测试程序：

```ruby test/tasks/comments_test.rb
require "test_helper"

class CommentsTasksTest < ActiveSupport::TestCase
  test "comments:prune" do
    assert_equal 0, Cybertrain::Tasks.invoke("comments:prune", ["7"])
  end
end
```

### 与 Rake 的区别

| Rake | CyberTrain |
| --- | --- |
| `args.email` | `args[:email]`：没有按参数生成的读取方法 |
| `=> :environment` 加载应用 | 接受但忽略：应用总是已经加载 |
| `rake user:admin[a@b.c]` | `./<app> user:admin a@b.c`，或 `./<app> user:admin[a@b.c]` |
| `rake -T` | `./<app> -T` |
| `.rake` 文件在 Rake 运行时加载 | 它被编译进二进制文件：任务之外的代码在每次启动时运行，所以只放 `def`、模块和常量 |
| 重新定义任务会追加动作 | 由 `spin run gen` 拒绝 |
| 在任务中调用 `Rake::Task["x"].invoke` | 前置任务，或 `Cybertrain::Tasks.invoke("x")` |

设计说明：`docs/design.md` D141。

## 运维：备份、VACUUM、健康检查

已部署应用的数据就是一个 SQLite 文件，所以二进制文件自带这类应用所需的三种运维工具。本节讲的是 SQLite：在 MySQL 上，`db backup` 和 `db vacuum` 以状态 2 退出（请使用 `mysqldump` 或服务商的快照），健康检查则在服务器上运行 `SELECT 1`（[配置中的“MySQL”](configuration.md#mysql)）。带有文件上传的应用还会把上传文件的字节保存在其上传根目录下（`upload_root`，默认为 `storage/uploads/`）：请把这个目录与数据库一起备份和恢复，否则恢复后的记录会指向不存在的文件（[添加封面图片](advanced-tutorial.md#attachments)）。对 [`BlobStore.purge_orphans`](advanced-tutorial.md#files-no-record-refers-to) 来说，在所恢复的备份之后上传的文件都没有记录引用：请在它再次运行之前把两者都恢复好。

**备份。** `./<app> db backup PATH` 在服务器继续运行的同时写出所配置数据库（`CYBERTRAIN_DATABASE`）的一致副本：SQLite 的 `VACUUM INTO`（3.27 或更新版本；二进制文件会检查）读取一个快照，而在 WAL 模式下，服务器的写入在此期间照常进行。副本先写入 `PATH` 旁边的一个临时目录（权限 0700），文件的权限设为 0600（文件中含有密码摘要和会话令牌），经过 fsync，然后才重命名为 `PATH`，所以失败或中断的复制永远不会在真实名称下留下不完整的文件（临时目录会被删除）。已存在的 `PATH` 会被拒绝，除非你传入 `--force`；数据库本身永远不能作为目标，`:memory:` 数据库也不能作为来源。

```sh
./blog db backup /srv/blog/backups/before-upgrade.sqlite3
./blog db backup /srv/blog/backups/ --keep 14    # blog-20261025T031500Z.sqlite3，保留最新的 14 个
```

以 `/` 结尾的目标（或已存在的目录）会得到带日期的名称，即 UTC 时间的 `<app>-<YYYYmmddTHHMMSSZ>.sqlite3`，放在一个目录中，该目录不存在时以权限 0700 创建；`--keep N` 随后删除恰好符合这种形式、超出 N 个的最旧文件，不会动那里的其他任何东西。恢复就是在服务器停止时用备份覆盖数据库文件（并删除它旁边的 `-wal` 和 `-shm` 文件）。

**VACUUM。** 删除行会在文件中留下空闲页。`./<app> db vacuum` 运行 `VACUUM`，然后运行 `PRAGMA wal_checkpoint(TRUNCATE)`，这样重建后的页面会写入数据库文件，文件被截断为新的大小，WAL 也被清空；它会打印前后在磁盘上占用的大小（数据库加 WAL）。`VACUUM` 会重写整个文件，并在此期间持有写锁，所以请在应用空闲时运行它。如果某个读取者让检查点无法完成，它会说明这一点，WAL 会在之后的某次检查点时缩小。

**在服务器之外运行备份。** 在 `Scheduler` 任务中执行大型 `VACUUM INTO`，会在整个复制期间占用连接池中的一个连接，以及其他所有定时任务共用的那个线程。请改为从 cron 或 systemd 定时器中，以单独进程的方式运行这条命令：

```sh
# 应用所属用户的 crontab：每晚 03:15，保留两周
15 3 * * * cd /srv/blog/current && ./blog db backup /srv/blog/backups/ --keep 14
```

想要自己进行备份的应用，可以从定时任务中以子进程方式运行它自己的二进制文件，而不是在自己的线程上执行 SQL：`system` 只在调度器的线程上等待子进程，在此期间请求照常得到处理（请使用带参数列表的 `system`，绝不要使用含有请求数据的字符串）。耗时超过 `health_worker_stale` 的复制会让健康检查在完成之前一直返回 `worker stale`。

```ruby
# config/app.rb，用于从自己的目录（dist/）启动并提供服务的二进制文件
Cybertrain::Scheduler.every(86_400, "nightly backup") do
  system("./blog", "db", "backup", "storage/backups/", "--keep", "14")
end
```

**健康检查。** 当健康检查启用时（默认启用；空的 `config.health_path` 会关闭它），提供服务的应用会在静态文件、会话、CSRF 和路由器之前响应 `GET /up`（以及 `HEAD`）：不涉及任何控制器，登录用的 `before_action` 也无法重定向它，并且它不设置 cookie。在 SQLite 上它运行 `SELECT count(*) FROM sqlite_master`，这必须从文件中读取 schema 页（单纯的 `SELECT 1` 从不访问文件），在 MySQL 上运行 `SELECT 1`，并以 `text/plain` 和 `Cache-Control: no-store` 作答：

| 状态码 | 响应体 | 何时 |
| --- | --- | --- |
| 200 | `ok` | 查询成功 |
| 503 | `database unavailable` | 查询抛出了 `Cybertrain::DB::Error`（文件缺失或不可读，连接池已关闭） |
| 503 | `worker stale` | 后台 `Scheduler` 在运行，而它的最后一次心跳早于 `health_worker_stale` 秒（300）之前：某个任务卡住了，或者运行时间过长 |
| 503 | `feed stale` | 本进程或其他进程中的某个 [WebSocket 数据订阅](external-services.md#consuming-websocket-feeds)已有 `health_feed_stale` 秒（180）没有报告状态，或者什么也没有收到（连 pong 也没有）；参见[数据订阅的健康状况](realtime.md#feed-health) |
| 503 | 检查返回的文本、`health check timed out` 或 `health check raised` | 应用自己的某个 `health_checks` 返回了文本、超过了 `health_check_timeout`，或抛出了异常；见[应用自己的健康检查](configuration.md#health-checks-of-your-own) |

每次轮询都像任何请求一样被记录（两行）。路径为 `config.health_path`（`CYBERTRAIN_HEALTH_PATH`，默认为 `/up`；空值会关闭检查，此时该路径会像以前一样交给 `public/` 和路由器处理）。负载均衡器、kamal-proxy 或部署脚本都可以轮询它；`public/up.html` 由 `cybertrain new` 写出，其 Kamal 配置仍然轮询它，但它只能说明进程能够响应 HTTP。

进程写入日志的内容以及错误如何报告，见[日志与错误报告](logs-and-errors.md)。
