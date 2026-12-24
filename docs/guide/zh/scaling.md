---
description: "以多个进程运行 CyberTrain 应用：server、worker 和 feeds 角色，一个端口上的多个进程，MySQL 上的多台服务器。"
source_sha256: f1bd47c7fdcb841bc53d959529fd48448abe28546d701c00b84dd0421932605f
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
- **一个端口。** 设置 `CYBERTRAIN_REUSE_PORT=1` 后，每个进程都以 `SO_REUSEPORT` 监听，由 Linux 内核在它们之间分配连接（macOS 可以绑定但不会分配）。二进制文件不会自己启动其他进程：每个进程由 systemd 或容器运行时启动。在 `examples/blog` 的文章页面上，一个进程约为每秒 9,100 个请求，两个约 16,000，四个约 27,600。
- **一个 SQLite 文件。** 这台服务器上的进程共享它。SQLite 只有一个写入者，所以读取随进程数增长，写入则不会。
- **作业、任务和数据订阅只运行一次。** 每个作业只由一个进程领取，计划任务和每个数据订阅每次只在一个进程中运行，即持有 `cybertrain_leases` 中租约的那个进程；其他进程等待，在它停止时接手（[多个 worker、至少一次、停止](background-and-operations.md#several-workers-at-least-once-shutting-down)）。
- **速率限制是共享的。** `rate_limit` 在数据库中计数，所以所有进程一起计数；只有用 `store: :memory` 声明的限制按进程计数。
- **`SPINEL_WORKERS` 保持为 1。** 请改为增加进程。

systemd 单元见 [docs/deploy.en.md 的 “Running several processes”](../deploy.en.md#running-several-processes)，Kamal 角色见 [docs/deploy-kamal.md](../deploy-kamal.md)。

## 每个客户一个进程

提供给许多客户的应用可以让客户彼此隔离：同一个二进制文件，每个客户一个进程，各有自己的数据库、密钥、端口和系统用户。这些进程大部分时间无事可做。因此由 systemd 持有端口，在请求到来时启动进程；一段时间无人使用后，进程自行结束（`CYBERTRAIN_IDLE_EXIT`）。

在数据库几乎为空的 `examples/blog` 上，发给已停止进程的第一个请求约 40 ms 得到响应。同时运行一百个进程时，每个约占 8 MB 内存，结束后不占内存。

下面的文件用于 `blog`，它由 `cybertrain build --static` 构建，并复制到 `/opt/blog/blog`：

```ini
# /etc/systemd/system/blog@.socket
[Unit]
Description=the port of blog for %i

[Install]
WantedBy=sockets.target
```

```ini
# /etc/systemd/system/blog@.service
[Unit]
Description=blog for %i
Requires=blog@%i.socket
After=network.target
StartLimitIntervalSec=0

[Service]
User=blog-%i
StateDirectory=blog/%i
StateDirectoryMode=0700
WorkingDirectory=/var/lib/blog/%i
EnvironmentFile=/etc/blog/%i.env
Environment=CYBERTRAIN_IDLE_EXIT=300
Environment=CYBERTRAIN_TRUSTED_PROXY=1
ExecStartPre=/opt/blog/blog migrate
ExecStart=/opt/blog/blog
Restart=on-failure
RestartSec=2
TimeoutStartSec=infinity
TimeoutStopSec=15
NoNewPrivileges=true
ProtectSystem=strict
PrivateTmp=true
```

新客户需要一个系统用户、一个密钥和一个端口：

```sh
customer=acme
port=4001
sudo useradd --system --shell /usr/sbin/nologin "blog-$customer"
sudo install -d -m 700 /etc/blog
echo "CYBERTRAIN_SECRET_KEY_BASE=$(openssl rand -hex 64)" | sudo install -m 600 /dev/stdin "/etc/blog/$customer.env"
sudo mkdir -p "/etc/systemd/system/blog@$customer.socket.d"
printf '[Socket]\nListenStream=127.0.0.1:%s\n' "$port" | sudo tee "/etc/systemd/system/blog@$customer.socket.d/port.conf" > /dev/null
sudo systemctl daemon-reload
sudo systemctl enable --now "blog@$customer.socket"
```

代理把每个客户的主机名转发到该端口，在 Caddy 中是 `acme.example.com { reverse_proxy 127.0.0.1:4001 }`。单元信任代理传来的地址和协议（`CYBERTRAIN_TRUSTED_PROXY`）；该客户的其他设置，例如邮件链接使用的地址，写在 `/etc/blog/acme.env` 中。第一次启动会创建 `/var/lib/blog/acme`；针对某个客户的命令以该客户的用户身份在那里运行：

```sh
sudo systemctl start blog@acme
sudo systemd-run --pty --uid=blog-acme -p WorkingDirectory=/var/lib/blog/acme \
  -p EnvironmentFile=/etc/blog/acme.env /opt/blog/blog user ann@example.com
```

<!-- list: points -->
- **怎样算在使用。** 有打开的连接就算，所以正在接收流的页面会让进程保持运行。代理在请求之后仍保持连接，服务器会在 15 秒后关闭它；时间从那时算起。每分钟查询一次的健康检查或监控会让所有进程一直运行。
- **作业。** 有排队或正在运行的作业时，进程不会结束，下周才到期的作业也一样，因为到时没有什么会启动它。失败后等待下次重试的作业也算在内。
- **定时任务**在进程停止期间不运行。过期的 `every` 任务在下次启动时运行，`cron` 任务只有带 `catch_up: true` 时才会补上。如果没有访客时也必须运行，请加上下面的定时器（`sudo systemctl enable --now blog@acme.timer`）。
- **WebSocket 数据订阅**永不结束，所以运行它们的进程也不会结束。
- **更新。** 替换二进制文件，并如下所示重启正在运行的进程。期间到来的请求会等待，让进程保持运行的作业会在新进程中继续。已停止的客户，其数据库在进程下次启动时迁移；请先备份数据库。
- **服务器重启之后**只有端口是打开的：排队的作业和数据订阅要等到有请求，或等到定时器触发；定时器在开机后也会触发。
- **启动失败**时，每 2 秒重试一次，直到成功，访客放弃之后也是如此；原因见 `journalctl -u blog@acme`。用 `sudo systemctl stop blog@acme.socket blog@acme.service` 停止重试。

```ini
# /etc/systemd/system/blog@.timer
[Unit]
Description=start blog for %i once a day and after a boot

[Timer]
OnBootSec=1min
OnCalendar=*-*-* 04:05:00 UTC
RandomizedDelaySec=10min
Persistent=true

[Install]
WantedBy=timers.target
```

```sh
sudo install -m 755 blog /opt/blog/blog
sudo systemctl try-restart 'blog@*.service'
```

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
