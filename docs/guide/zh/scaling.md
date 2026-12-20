---
description: "以多个进程运行 CyberTrain 应用：server、worker 和 feeds 角色，一个端口上的多个进程，MySQL 上的多台服务器。"
source_sha256: 9045c4fdb835a6752245129085328adbed2dc32ffa2a3bc927f41b63c8b49a98
---
# 多个进程与服务器

第一次部署用一个进程就够了。本页汇总应用以多个进程运行时会有哪些变化：进程可以承担的角色、在一台服务器上增加进程，以及多台服务器共享一个 MySQL 数据库。

## 先从一个进程开始

`./<app> server` 默认承担一切：HTTP、流端点，以及（除非设置了 `CYBERTRAIN_WORKER=0`）作业线程、计划任务和 WebSocket 数据订阅。第一次部署不需要更多，SQLite 和 MySQL 都一样。当一个 CPU 核心不再够用，或者作业和数据订阅不应与 Web 进程共用时，再增加进程。

## 进程角色

同一个二进制文件以三种角色运行，使用同一个镜像和同一个数据库：

| 命令 | 运行的内容 |
| --- | --- |
| `./<app> server [PORT]` | HTTP 和流端点；除非 `CYBERTRAIN_WORKER=0`，也运行作业、计划任务和数据订阅 |
| `./<app> worker` | 作业线程和计划任务 |
| `./<app> feeds [NAME...]` | WebSocket 数据订阅，全部或指定名称的那些 |

典型的拆分是：代理后面是设置了 `CYBERTRAIN_WORKER=0` 的 `server` 进程，一个或多个 `worker`，如果应用订阅了数据源，再加上 `feeds`。`cybertrain new` 会把这些角色写进供 Kamal 使用的 `config/deploy.yml`，其中 `worker` 角色在 `cybertrain generate job` 或 `generate authentication` 加入作业子系统之前保持注释状态。详情见[进程角色](background-and-operations.md#process-roles)。

## 在一台服务器上增加进程

<!-- list: points -->
- **一个端口。** 设置 `CYBERTRAIN_REUSE_PORT=1` 后，每个进程都以 `SO_REUSEPORT` 监听，由 Linux 内核在它们之间分配连接（macOS 可以绑定但不会分配）。Spinel 没有 `fork`，所以每个进程由 systemd 或容器运行时启动。在 `examples/blog` 的文章页面上，一个进程约为每秒 9,100 个请求，两个约 16,000，四个约 27,600。
- **一个 SQLite 文件。** 这台服务器上的进程共享它。SQLite 只有一个写入者，所以读取随进程数增长，写入则不会。
- **作业、任务和数据订阅只运行一次。** 每个作业只由一个进程领取，计划任务和每个数据订阅每次只在一个进程中运行，即持有 `cybertrain_leases` 中租约的那个进程；其他进程等待，在它停止时接手（[多个 worker、至少一次、停止](background-and-operations.md#several-workers-at-least-once-shutting-down)）。
- **速率限制是共享的。** `rate_limit` 在数据库中计数，所以所有进程一起计数；只有用 `store: :memory` 声明的限制按进程计数。
- **`SPINEL_WORKERS` 保持为 1。** 请改为增加进程。

systemd 单元见 [docs/deploy.en.md 的 “Running several processes”](../deploy.en.md#running-several-processes)，Kamal 角色见 [docs/deploy-kamal.md](../deploy-kamal.md)。

## MySQL 上的多台服务器

为 MySQL 构建的应用（`cybertrain new --database=mysql`）可以在共享一个数据库的任意数量的主机上运行，并保持它在单个进程中的那些保证：

<!-- list: points -->
- **作业。** 每个作业只由一个进程领取（`FOR UPDATE SKIP LOCKED`），某一类作业的 `concurrency:` 上限对所有进程一起生效。作业仍然至少运行一次，所以请把它写成可以安全地再次运行。
- **流。** 每个进程的订阅者都会按 id 顺序、每条一次地收到流消息，在事务中进行的广播也一样（[广播如何到达页面](realtime.md#how-a-broadcast-reaches-a-page)）。
- **计划任务和数据订阅。** 计划任务每次只在一个进程中运行，每个 WebSocket 数据订阅也只由一个进程运行；它停止时由另一个进程接手。
- **时间。** 框架的时间（作业的 `run_at`、心跳、租约、缓存的过期时间）取自数据库服务器的时钟，每个进程每分钟测量一次与它的偏差，所以某台主机的时钟不准也不会让这些时间偏移。

在 SQLite 上，数据库是一台主机上的一个文件：保持一台服务器，并像上面那样在它上面增加进程。

## 需要规划的事项

<!-- list: checklist -->
- 连接数：每个进程最多打开 `pool_size`（4）个连接，所以请让进程数乘以 4 保持在 MySQL 服务器的 `max_connections`（默认 151）以下。
- 文件：写入 `storage/` 的内容会留在接收它的服务器上。有多台服务器时，请把附加文件放在 [S3 兼容存储](attachments.md#s3-compatible-storage)中。
- 第一个用户：`--invite-only` 的设置令牌只存在于打印它的那个进程的内存中，所以请在增加服务器之前创建第一个用户（或运行 `./<app> user EMAIL`）。
- 时钟：仍请开启 NTP；进程的时钟与数据库服务器的时钟偏差超过 5 秒时，会记录一条警告。
- 进行广播的事务：请保持简短。事务保持打开超过 10 秒的广播不再阻挡其他进程的流，它会晚到、不按 id 顺序，并附带一条警告。
- 一个主库：不支持多主集群。只读副本可用于模型读取
  （[只读副本](models.md#read-replicas)）。

MySQL 本身的设置（包括 `DATABASE_URL` 和 TLS）见[配置中的“MySQL”](configuration.md#mysql)。

## 运行更多副本

<!-- list: points -->
- **Kamal。** 在 `config/deploy.yml` 的某个角色下列出更多主机；每个角色都运行同一个镜像（[docs/deploy-kamal.md](../deploy-kamal.md)）。
- **AWS Fargate 和 Cloud Run。** 规划好上面各点之后，提高服务的期望任务数或最大实例数（[docs/deploy-cloud.md](../deploy-cloud.md)）。
- **systemd。** [docs/deploy.en.md](../deploy.en.md) 的 Part 9 讲解如何在一台服务器上增加进程并拆分角色。
- **与 Rails 并列。** 使用 cybertrain-rails 时，每台 Rails 主机都在旁边运行自己的 CyberTrain 服务器；在 MySQL 上，它们作为一个应用共享作业、流、计划任务和数据订阅（[部署两者](migrating-from-rails.md#deploy-both)）。
