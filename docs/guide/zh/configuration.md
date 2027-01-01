---
description: "配置 CyberTrain 应用：config/app.rb、优先读取的环境变量、时区以及 MySQL 设置。"
source_sha256: e7540404765f9913f117e0c03b0dff59cb8c8f79ceffefad20b64ff0e9e16bd0
---
# 配置

## 配置与环境变量

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.port = 3000
  c.workers = 1
end
```

`Cybertrain::Config` 先读取环境变量；`config/app.rb` 中的设置会覆盖它们：

| 变量 | 属性 | 默认值 |
| --- | --- | --- |
| `CYBERTRAIN_ENV` | `env` | `"development"`；在 `cybertrain build` 构建的二进制文件中为 `"production"`（还有 `"test"`，或自定的名称，如 `"staging"`：见[环境](#environments)）。请设置变量，而不是 `c.env`：`database_path`、`session_secure` 和 `mail_delivery_method` 的默认值在 `config/app.rb` 运行之前就由它推出 |
| `PORT` | `port` | `3000` |
| `CYBERTRAIN_DATABASE` | `database_path` | `storage/#{env}.sqlite3` |
| `DATABASE_URL` | `database_url` | `""`。仅限 MySQL：用 `cybertrain/mysql` 构建的应用程序所连接的数据库，`mysql://USER:PASSWORD@HOST:3306/NAME`（参见 [MySQL](#mysql)）；为空或格式错误时启动失败 |
| `CYBERTRAIN_SECRET_KEY_BASE` | `secret_key_base` | 除开发和测试环境外都必需；开发和测试环境会自动生成一个，写入 `tmp/secret_key` |
| `CYBERTRAIN_ENCRYPTION_KEY` | `encryption_key` | `""`；64 个十六进制字符（`cybertrain secret --hex`），模型用 `encrypts` 加密的列的密钥。格式不对，或模型声明了 `encrypts` 而它为空时，启动失败（见[加密列](models.md#encrypted-columns)） |
| `CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS` | `encryption_keys_previous` | `[]`；以逗号分隔的旧密钥，只用于解密，因此重新保存记录即可轮换密钥；格式错误的条目会让启动停止 |
| `SPINEL_WORKERS` | `workers` | `1`；开发服务器忽略此值，总是只用一个 worker（[原因](template-language.md#file-resolution-enginerb)） |
| `CYBERTRAIN_HOST` | `host` | `"127.0.0.1"`；`0.0.0.0` 在所有网络接口上监听（容器） |
| `CYBERTRAIN_ALLOWED_HOSTS` | `allowed_hosts` | 开发环境接受 `localhost`、`127.0.0.1`、`[::1]`；以逗号分隔的精确主机名会扩展这个列表（不带协议、端口或通配符）。其他主机会在静态文件、会话、路由或诊断之前得到 403。这与监听地址无关；生产和测试环境只有在 `CYBERTRAIN_HOSTS` 在那里开启检查后才应用这个列表 |
| `CYBERTRAIN_HOSTS` | `hosts_from_env`（追加到 `allowed_hosts`） | `[]`；逗号分隔的精确主机名（IPv6 地址放在方括号中；不带协议、路径、端口或通配符，否则启动失败），在所有环境中追加在回环名称之后。设置后，生产和测试环境也会检查主机：其他 `Host` 得到 403 `Blocked host` 并记入日志。对健康检查路径的 GET 或 HEAD 请求无论 Host 为何都会通过（参见[主机](requests.md#content-security-policy-force_ssl-and-hosts)） |
| `CYBERTRAIN_FORCE_SSL` | `force_ssl` | `false`；`1` 或 `true` 把 http 重定向到 https（GET 和 HEAD 用 301，其余用 307；在代理之后依据 `X-Forwarded-Proto`），发送 `Strict-Transport-Security: max-age=63072000; includeSubDomains`，并把所有 cookie 写成 `Secure`；健康检查路径从不重定向。`1`、`true`、`0`、`false` 或空以外的值会让启动停止。在代理之后，还要设置 `CYBERTRAIN_TRUSTED_PROXY` 或 `CYBERTRAIN_TRUSTED_PROXIES`，否则应用生成的 URL 仍是 http |
| `CYBERTRAIN_FILES_ORIGIN` | `files_origin` | `""`；提供上传文件的源，即本应用的第二个主机名（`https://files.example-usercontent.com`）：磁盘上的附件和 `redirect_to_blob` 重定向到那里五分钟内有效的签名 URL，该主机名不回答其他任何请求（[文件专用的源](attachments.md#files-on-an-origin-of-their-own)）。不是 `http(s)://host[:port]` 的值、应用自己的主机，以及开启 `force_ssl` 时的 `http`，都会使启动失败 |
| `CYBERTRAIN_SESSION_SAME_SITE` | `session_same_site` | `"Lax"`；也可以是 `Strict` 或 `None`（`None` 总会加上 `Secure`）；其他任何值都会让服务器在启动时停止 |
| `CYBERTRAIN_SESSION_PARTITIONED` | `session_partitioned` | `false`；`1` 或 `true` 会加上 `Partitioned`（以及 `Secure`） |
| `CYBERTRAIN_TRUSTED_PROXY` | `trusted_proxy` | `false`；`1` 或 `true` 会让来自环回地址的连接的 `request.client_ip`（`rate_limit` 所计数的对象）取 `X-Forwarded-For` 中的最后一个地址，用于同一主机上的反向代理（参见[限流](requests.md#rate-limiting-and-the-client-address)）；是 `CYBERTRAIN_TRUSTED_PROXIES=127.0.0.0/8,::1` 的简写 |
| `CYBERTRAIN_TRUSTED_PROXIES` | `trusted_proxies` | `[]`；以逗号分隔的 IPv4/IPv6 地址或 CIDR（`172.16.0.0/12,10.0.0.0/8`），来自这些地址的连接的 `request.client_ip` 取自 `X-Forwarded-For` 中的最后一个地址，用于通过网络访问的代理，例如运行在自己容器中的 kamal-proxy；无效的条目会让服务器在启动时停止 |
| `CYBERTRAIN_MAX_PAGE` | `max_page` | `10000`：`params.page_number` 给出、`Relation#page` 接受的最大页码（参见[分页](models.md#pagination)）；不是最多 18 位的数字或小于 1 的值按默认值处理 |
| `CYBERTRAIN_FILTER_PARAMETERS` | `filter_parameters` | `["password", "password_confirmation", "token", "secret", "secret_key_base", "session_key", "api_key", "authorization", "^code$"]`；以逗号分隔的名称会替换这个列表。名称中包含其中任一项的参数（按 ASCII 不区分大小写：`password` 也匹配 `user[password]`），其值在请求日志和开发时的错误页面上会写成 `[FILTERED]`；在 `config/app.rb` 中设为 `[]` 可关闭此功能 |
| `CYBERTRAIN_LOG_LEVEL` | `log_level` | `:info`：写出的最低级别，`debug`、`info`、`warn`、`error`、`fatal` 或 `none`（不区分大小写；`none` 关闭请求日志，但仍写错误行）；其他值会让启动停止（见[日志](logs-and-errors.md#logs)）。除非 `config/app.rb` 设置了它，`cybertrain test` 使用 `:none` |
| `CYBERTRAIN_LOG_FORMAT` | `log_format` | `:text`；`json` 为日志收集器每行写一个 JSON 对象；其他值会让启动停止。除非 `config/app.rb` 设置了它，`cybertrain test` 不论变量是什么都保持文本行 |
| `CYBERTRAIN_TELEMETRY_DSN` | `telemetry_dsn` | `""`：什么都不发送。设为接受 envelope 协议的收集器（GlitchTip，或与 Sentry 兼容的服务）的 DSN，就把每个错误报告发到那里（见[错误报告](logs-and-errors.md#error-reporting)）；它需要 `bin/<app>.rb` 中有 `require "cybertrain/telemetry"`（或 `require "cybertrain"`），否则拒绝启动。无法解析的 DSN 会让启动停止，指出出错的部分，但从不显示密钥。除非 `config/app.rb` 赋了值，`cybertrain test` 会把它清空 |
| `CYBERTRAIN_ERROR_SAMPLE_RATE` | `error_sample_rate` | `1.0`：发送到收集器的错误报告的比例，0.0 到 1.0，写成数字加可选的 `.数字`；订阅者收到每一个报告；其他值会让启动停止 |
| `CYBERTRAIN_TELEMETRY_LOGS` | `telemetry_logs` | `false`。`1` 或 `true`：有 DSN 时，每一行日志、每个请求的摘要和每条 SQL 语句也作为日志记录发送到收集器（见[日志、追踪与性能剖析](logs-and-errors.md#logs-traces-and-profiles)） |
| `CYBERTRAIN_TRACES_SAMPLE_RATE` | `traces_sample_rate` | `0.0`：作为带 SQL span 的事务发送到收集器的请求比例，写法与 `CYBERTRAIN_ERROR_SAMPLE_RATE` 相同；其他值会让启动停止 |
| `CYBERTRAIN_PROFILES_SAMPLE_RATE` | `profiles_sample_rate` | `0.0`：被追踪的请求中同时发送性能剖析的比例；写法和检查与其他比例相同 |
| `CYBERTRAIN_RELEASE` | `release` | `""`：随每个错误报告发送的版本或提交 |
| `CYBERTRAIN_WORKER` | `worker` | `true`；`0` 或 `false` 会让 `server` 进程不运行定时任务、作业和 WebSocket 数据订阅（参见[进程角色](background-and-operations.md#process-roles)）；`./<app> worker` 和 `feeds` 会忽略它 |
| `CYBERTRAIN_JOB_THREADS` | `job_threads` | `3`：一个进程同时运行的作业数（参见[后台任务](background-and-operations.md#background-work)）；至少为 1 |
| `CYBERTRAIN_JOB_QUEUES` | `job_queues` | 空：所有队列的作业。写上以逗号分隔的名字，进程就只取这些队列，并按这个顺序清空；`mail*` 表示名字以它开头的所有队列（见[作业类](background-and-operations.md#job-classes)）。`./<app> worker mail default` 的意思相同 |
| `CYBERTRAIN_TIME_ZONE` | `time_zone` | `"UTC"`：应用的时区，`Asia/Tokyo` 这样的 IANA 名称，用于 `Time.zone`、日和月的边界、`Date.current`、`l` 和 `time_tag`（见[时区](#time-zones)）；系统 zoneinfo 中没有的时区会让启动停止 |
| `CYBERTRAIN_SCHEDULER_TZ` | `scheduler_tz` | 未设置时为 `time_zone`：没有 `tz:` 的 `Scheduler.cron` 任务按此时区读取，一个 IANA 名称（见[时区](#time-zones)）；系统 zoneinfo 中没有的时区会让启动停止 |
| `CYBERTRAIN_JOBS_PAGE_PER_PAGE` | `jobs_page_per_page` | `50`：[作业页面](background-and-operations.md#the-jobs-page-and-the-jobs-command)每个列表的行数；至少为 1 |
| `CYBERTRAIN_PERFORM_CACHING` | `perform_caching` | 开发和测试环境为 `false`，其他环境为 `true`；`1` 或 `true` 开启。模板的 `cache` 辅助方法是否保存[片段](background-and-operations.md#fragment-caching)；关闭时块每次都渲染 |
| `CYBERTRAIN_CACHE_PRUNE_INTERVAL` | `cache_prune_interval` | `300`：两次清理过期[缓存](background-and-operations.md#the-cache-store)行之间的秒数；至少为 1。有 `cybertrain/jobs` 时只读取一次，即注册定时清理任务的时候：那是在 require 这两者时，早于 `config/app.rb` 的运行，所以请设置变量；没有作业时每次写缓存都会读取，所以 `c.cache_prune_interval` 也有效 |
| `CYBERTRAIN_FEED_STATUS_INTERVAL` | `feed_status_interval` | `10`：两次写入每个 WebSocket 数据订阅状态行之间的秒数（参见[数据订阅的健康状况](realtime.md#feed-health)）；至少为 1 |
| `CYBERTRAIN_FEED_RESTART_LIMIT` | `feed_restart_limit` | `10`：在时间窗口内一个数据订阅线程的重启次数，超过之后它再死掉时 `feeds` 进程会以状态 1 退出（参见[订阅 WebSocket 数据流](external-services.md#consuming-websocket-feeds)）；至少为 1 |
| `CYBERTRAIN_FEED_RESTART_WINDOW` | `feed_restart_window` | `600`：这个时间窗口，以秒计；至少为 1 |
| `CYBERTRAIN_STREAM_PATH` | `stream_path` | `"/cybertrain/stream"`：实时端点（参见[实时](realtime.md#limits-and-settings)）；空值会关闭流；它必须以 `/` 开头，并且不同于 `health_path` |
| `CYBERTRAIN_REUSE_PORT` | `reuse_port` | `false`；`1` 或 `true` 会以 `SO_REUSEPORT` 绑定，让多个进程监听同一端口，在 Linux 上由内核在它们之间分配连接（开发环境中会被忽略；参见 [Running several processes](../deploy.en.md#running-several-processes)）。除一个进程外，其余都设置 `CYBERTRAIN_WORKER=0` |
| `CYBERTRAIN_IDLE_EXIT` | `idle_exit` | `0`（从不）；无人使用的 `server` 进程在多少秒后结束，用于由 systemd 在请求到来时启动的进程（开发环境中会被忽略；参见[每个客户一个进程](scaling.md#one-process-per-customer)） |
| `CYBERTRAIN_HEALTH_PATH` | `health_path` | `"/up"`；内置健康检查的路径（参见[运维](background-and-operations.md#operations-backups-vacuum-health-check)）；空值会关闭它；不以 `/` 开头的值会让服务器在启动时停止。`health_worker_stale`（300 秒）在 `config/app.rb` 中设置 |
| `CYBERTRAIN_HEALTH_FEEDS` | `health_feeds` | `true`：对于停止报告状态或陷入沉默的 WebSocket 数据订阅，健康检查也返回 `503 feed stale`（参见[数据订阅的健康状况](realtime.md#feed-health)）；`0` 或 `false` 关闭这一部分 |
| `CYBERTRAIN_HEALTH_FEED_STALE` | `health_feed_stale` | `180`：数据订阅沉默，或其进程不再写入状态，多少秒之后返回 `503 feed stale`；至少为 1，且在 `health_feeds` 开启时必须大于 `feed_status_interval`（否则启动时拒绝） |
| `CYBERTRAIN_HTTP_ALLOW_PRIVATE` | `http_allow_private` | `false`；`1` 或 `true` 允许 `Cybertrain::HttpClient` 连接环回地址、私有地址和其他非公网地址（参见[出站 HTTP](external-services.md#outbound-http)） |
| `CYBERTRAIN_SMTP_HOST` | `smtp_host` | `""`；`Cybertrain::Mailer` 用来发送邮件的 SMTP 服务器（参见[发送电子邮件](external-services.md#sending-e-mail)） |
| `CYBERTRAIN_SMTP_PORT` | `smtp_port` | `0`：使用所选模式的端口，`starttls` 为 587，`tls` 为 465，`none` 为 25；1 到 65535 以外的任何值都视为 0 |
| `CYBERTRAIN_SMTP_USER` | `smtp_user` | `""`：不使用 AUTH；设置后，邮件程序使用 AUTH PLAIN 进行身份验证 |
| `CYBERTRAIN_SMTP_PASSWORD` | `smtp_password` | `""`；属于机密，从不写入日志，也从不出现在启动横幅或错误消息中 |
| `CYBERTRAIN_SMTP_FROM` | `smtp_from` | `""`：未给出 `from:` 时 `Mailer.deliver` 使用的发件人 |
| `CYBERTRAIN_SMTP_TLS` | `smtp_tls` | `"starttls"`；也可以是 `tls`（隐式 TLS）或 `none`（明文，凭据只发往环回地址）；两种 TLS 模式只需 `cybertrain/mailer` 即可使用（[发送电子邮件](external-services.md#sending-e-mail)） |
| `CYBERTRAIN_MAIL_DELIVERY_METHOD` | `mail_delivery_method` | 测试环境中为 `:test`，其他环境中为 `:smtp`，但开发环境在没有 SMTP 主机时会像 `:log` 那样把邮件写入日志：`:test` 把每封邮件保存在 `Cybertrain::Mailer.deliveries` 中而不发送（[测试邮件](testing.md#testing-mail)）；在测试环境之外它会带着警告启动，什么也不发送；`:log` 把每封邮件连同文本正文写入日志（[把邮件写入日志](external-services.md#mail-in-the-log-in-development)），在开发和测试环境之外会让启动停止；其他值会让启动停止；`cybertrain test` 无论变量怎么写，除非 `config/app.rb` 设置了它，都使用 `:test` |
| `CYBERTRAIN_TEST_DATABASE` | — | `""`：`cybertrain test` 删除、迁移并在其上运行测试的文件，代替 `storage/test.sqlite3`；必须是文件路径（不能是 `:memory:` 或 `file:` URI）。已有的文件只有在由 `cybertrain test` 创建（它会给数据库加标记）、就是本应用自己的 `storage/test.sqlite3` 或是空文件时才会被删除；其他文件以及开发或生产数据库会以退出状态 2 被拒绝，什么都不删除（[运行测试](testing.md#running-the-tests)） |
| `CYBERTRAIN_TEST_CLOCK` | `test_clock` | `false`；`1` 或 `true` 会让带有 `X-Cybertrain-Test-Time: <自纪元起的秒数>` 的请求在该时刻运行，用于由另一个测试套件驱动的服务器（[从另一个测试套件驱动服务器](testing.md#driving-the-server-from-another-test-suite)）；仅限测试环境：在其他环境中会使启动停止 |
| `CYBERTRAIN_I18N_DEFAULT_LOCALE` | `i18n_default_locale` | `:en`：每个请求开始时的语言区域，`ja` 或 `pt-BR` 这样的名字（见 [语言区域](#locales)）；其他值会使启动停止 |
| `CYBERTRAIN_AUTH_LOCKOUT_ATTEMPTS` | `auth_lockout_attempts` | `10`：账户被锁定前允许的错误密码次数；`0` 关闭锁定（见 [认证设置](#authentication-settings)） |
| `CYBERTRAIN_AUTH_LOCKOUT_PERIOD` | `auth_lockout_period` | `3600`：锁定持续的秒数；至少为 1 |
| `CYBERTRAIN_AUTH_REMEMBER_FOR` | `auth_remember_for` | `2592000`（30 天）：“保持登录”的登录持续的秒数；至少为 1 |
| `CYBERTRAIN_AUTH_IDLE_TIMEOUT` | `auth_idle_timeout` | `604800`（7 天）：没有请求多少秒后登录结束；`0` 关闭 |
| `CYBERTRAIN_AGENT_RATE_LIMIT` | `agent_rate_limit` | `60`：每个访问令牌每分钟的请求数；`0` 关闭限制。这一项和接下来的三项需要软件包 cybertrain-agent 中的 `cybertrain/agent`（[AI 代理与其他程序](agents.md#settings)） |
| `CYBERTRAIN_AGENT_FAILURE_LIMIT` | `agent_failure_limit` | `20`：每个客户端地址每分钟带无效访问令牌的请求数，超过之后来自该地址的所有带令牌的请求都回应 429；`0` 关闭限制 |
| `CYBERTRAIN_OPENAPI_PATH` | `openapi_path` | `"/openapi.json"`：OpenAPI 文档的位置；空值关闭它。它必须以 `/` 开头，并且不能是框架或工具的其他路径 |
| `CYBERTRAIN_AGENT_PATH` | `agent_path` | `"/mcp"`：AI 代理访问 MCP 服务器的位置（[连接 AI 代理](agents.md#connecting-an-ai-agent)）；空值关闭它。它必须以 `/` 开头，并且不能是框架或路由的其他路径 |

`cybertrain test` 会为其中一些设置给测试用上自己的值，除非 `config/app.rb` 对它们赋了值。除了已经写明这一点的四行之外：无论变量是什么，`force_ssl` 都是关闭的，`CYBERTRAIN_HOSTS` 和 `files_origin` 都被清空；`csrf` 关闭，`upload_root` 为 `tmp/test_uploads`，而 `smtp_from` 在没有设置 `CYBERTRAIN_SMTP_FROM` 时为 `"from@example.com"`（[运行测试](testing.md#running-the-tests)）。

只有在应用显示于另一个网站的框架内时，才使用 `None`（配合 `CYBERTRAIN_SESSION_PARTITIONED=1`）；浏览器必须通过 HTTPS 访问应用。

其他属性没有对应的变量，由 `config/app.rb` 设置：

| 属性 | 默认值 | 含义 |
| --- | --- | --- |
| `views_root` | `"app/views"` | 开发和测试环境中读取模板的位置；构建出的二进制文件使用嵌入其中的模板 |
| `public_root` | `"public"` | 静态文件的目录，也是查找错误页面 `public/<status>.html` 的位置。`cybertrain build` 嵌入的文件只对应 `"public"`：换成其他目录时从磁盘读取 |
| `layout` | `"layouts/application"` | 每个页面渲染时所用的布局；文件不存在时忽略 |
| `secret_key_path` | `"tmp/secret_key"` | 开发和测试环境保存所生成密钥的位置 |
| `log_tags` | `[:request_id]` | 每行日志带的请求标签：`:remote_ip` 加上客户端地址，`[]` 不显示任何标签，其他值会让启动停止（[请求 ID](logs-and-errors.md#request-ids)） |
| `session_cookie_name` | `"_cybertrain_session"` | 会话 cookie 的名称 |
| `session_max_age` | `1209600`（两周） | 会话 cookie 的 `Max-Age`，单位为秒；会话每次变化时重新计时，设置 `session_refresh_interval` 后，使用期间也会重新计时 |
| `session_absolute_max_age` | `1209600`（两周） | 无论使用多么频繁，一个会话最长存活的秒数：更旧的 cookie 会被加载为空会话。`0` 关闭此限制 |
| `session_refresh_interval` | `0`（关闭） | 只被读取的会话每隔多少秒重新发送一次 cookie，使 `session_max_age` 从最后一次访问算起（见下文）。必须小于 `session_max_age`，否则启动失败 |
| `session_secure` | 开发和测试环境中为 `false`，其他环境中为 `true` | 把会话 cookie 标记为 `Secure`；`SameSite=None` 和 `Partitioned` 无论如何都会加上 `Secure` |
| `pool_size` | `4` | 连接池中的 SQLite 连接数 |
| `static_files` | `true` | 是否提供 `public/`；由反向代理提供时请关闭 |
| `csrf` | `true`；在测试环境中为 `false`，除非 `config/app.rb` 设置了它 | 非 GET 请求是否必须带有 CSRF 令牌（没有则为 403） |
| `csrf_exempt_prefixes` | `[]` | 路径前缀，其下的非 GET 请求跳过 CSRF 检查（见下文） |
| `max_body_bytes` | `10485760`（10 MiB） | 发送时长度超过此值的请求体，会在读取之前以 413 响应；需要上传大文件时请调高它。gzip 请求体解压后的大小由 `request.decoded_body(limit)` 另行限制 |
| `body_limits` | `{}` | 为某些路径单独设置的请求体上限，可低于或高于 `max_body_bytes`（见下文） |
| `body_timeout` | `120` | 从请求头结束算起，整个请求体允许传输的秒数；超过后即使客户端仍在一点点发送（slowloris），也以 408 响应并关闭连接。需要通过慢速网络上传大文件时请调高它 |
| `max_connections` | `1024` | 同时打开的连接数（包括流式连接）；超出的连接以 503 响应并关闭。每个连接占用一个文件描述符，因此请让它明显低于进程的上限（`ulimit -n`），为监听套接字、日志、数据库及其他打开的文件留出余量：达到上限后，服务器连接都无法接受，也就无法回 503 |
| `http2` | `true` | 服务器是否也在同一端口上以明文 TCP 讲 HTTP/2，面向以 HTTP/2 连接前言开头的客户端（以 h2c 连接上游的代理、`curl --http2-prior-knowledge`）；浏览器经 HTTP/1.1 或代理到达。设为 `false` 时对前言以 400 响应 |
| `max_streams` | `100` | 一个 HTTP/2 连接上同时打开的流数；超出的流被拒绝，由客户端重试。每个流可缓存最多 `max_body_bytes`（或其路径在 `body_limits` 中的值）的请求体：若对单个客户端而言内存过多，请调低 |
| `max_render_depth` | `12` | 同时打开的渲染层数，即页面及其局部模板：页面是第 1 层，所以局部模板可以嵌套 11 层（布局在页面之后渲染，不算嵌套）。更深则是模板错误；它必须至少为 1，否则启动失败 |
| `max_upload_bytes` | `5242880`（5 MiB） | 单个上传文件的最大大小；不得超过 `max_body_bytes`；若 `body_limits` 中的最大值更高，则不得超过该值 |
| `max_multipart_parts` | `128` | 一个 multipart 请求体中部分的最大数量，包括文本字段；最多 4096 |
| `upload_root` | `"storage/uploads"` | `Cybertrain::BlobStore` 写入的位置；在第一次上传时创建，而不是在启动时 |
| `before_start` | `[]` | 在服务器、worker 或数据订阅启动之前以角色为参数调用的 lambda；见[启动前运行的代码](#code-that-runs-before-the-start) |

**按路径设置请求体上限：** `body_limits` 为某些路径单独设置上限：给公开的 webhook 一个较小的上限，给唯一接收大文件的路由一个较大的上限。

```ruby
c.body_limits = { "/webhooks/" => 8_192, "/uploads/" => 52_428_800 }
```

每个条目对其路径及其下的所有路径生效（对 `/webhooks` 和 `/webhooks/stripe` 生效，对 `/webhooksy` 不生效）；末尾有没有 `/` 都一样，多个条目匹配时取最长的一个，其他路径仍使用 `max_body_bytes`。超过上限的请求体会根据 `Content-Length` 在读取之前以 413 响应；HTTP/2 的请求可以不带该头，此时已到达的数据一旦超过上限也会以 413 响应。路径按路由器读取的方式比较，因此 `/%77ebhooks/stripe` 和 `//webhooks/stripe` 的上限与 `/webhooks/stripe` 相同。条目要写成普通文本：含有 `:name`、`*name`、`%` 或 `?`，开头缺少 `/`，或只有 `/`，都会使启动失败；同一路径写了两个条目（`/webhooks` 和 `/webhooks/`）也一样。

编码的斜杠（`%2F`）和扩展名都有两种读法，这时采用较低的上限。因此 `/webhooks/stripe.json` 仍受 `/webhooks/stripe` 的小上限约束，而 `/uploads.json` 得不到 `/uploads/` 的大上限：如果客户端会向它发送请求体，请添加条目 `"/uploads.json"`。路径含有编码的斜杠时，其上层的所有条目都会计入，而不只是最长的一个，因此设在小上限路径之内的大上限在这里不起作用。其他条目都不要写扩展名，因为 `"/feed.json"` 只限制这一种写法，而到达同一动作的 `/feed` 仍使用 `max_body_bytes`。

这个设置是一份路径列表，而不是控制器里的一行声明，因为服务器在知道动作之前就要读取请求体：路由在此之后才进行，而把 POST 变成 PATCH 或 DELETE 的 `_method` 字段就在请求体里。`max_upload_bytes` 在所有路径上仍然限制每个文件的大小，所以要接收更大的文件时也请调高它；请求体上限较低的路径仍以该上限为准。

**从最后一次访问算起的会话期限：** 默认情况下，`session_max_age` 从会话最后一次变化算起，因此只浏览页面的访问者会在登录后经过这段时间就被退出。要让登录在最后一次访问后保持 30 天、最长 90 天：

```ruby
c.session_max_age = 30.days
c.session_absolute_max_age = 90.days
c.session_refresh_interval = 1.day
```

如果请求的 cookie 写入至今已达到 `session_refresh_interval`，响应会再次发送该 cookie，并重新开始计算 `Max-Age`，但绝不超过 `session_absolute_max_age`；两者默认都是两周，所以后者也要调大。空会话不会得到 cookie；共享缓存可以存储的响应，即 `Cache-Control` 中既没有 `private` 也没有 `no-store` 的响应（`public: true`，或自行设置的 `no-cache`），也不带它；等到下一个响应带有两者之一或没有 `Cache-Control` 的请求时再发送。自带期限的会话（`session.stamp_lifetime!`，生成的认证代码在每次登录时都会调用）不会因此延长。重新发送的 cookie 保存的是该请求读到的会话，因此可能覆盖同一浏览器的另一个请求在同一时刻所做的更改，包括退出登录：如果退出必须生效，请在数据库中也结束这次登录。

**免除 CSRF 的前缀：** `csrf_exempt_prefixes` 用于由程序携带自己的凭据调用的端点，例如 `"/api/"`。每个前缀都必须以 `/` 开头和结尾，且不能只是 `/`，否则启动失败。前缀与发送时的路径进行匹配，所以百分号编码的写法仍会被检查。任何其他路由都不得匹配该前缀下的路径，并且被豁免的控制器不得依赖会话进行身份验证，因为那里仍然会加载会话。

**`skip_forgery_protection`：** 也可以像 Rails 一样在控制器中关闭检查：在类体中写 `skip_forgery_protection`，或加上 `only:`、`except:`、`if:` 或 `unless:`，子类会继承它。这项检查是控制器的第一个回调 `verify_authenticity_token`，所以 `skip_before_action :verify_authenticity_token` 的作用相同。令牌未通过时返回 403；`protect_from_forgery with: :null_session` 则改为以空会话运行动作，`with: :reset_session` 会清空访问者的会话。无论 `protect_from_forgery` 写在哪一行，检查都在其他回调之前运行（Rails 需要 `prepend: true` 才会如此）。带有 `if:` 或 `unless:` 时，检查与 Rails 一样在该行所在的位置运行；此时如果 `:null_session` 或 `:reset_session` 位于其他回调之下，gen 会拒绝，请加上 `prepend: true`。`ActionController::API` 之下的控制器没有这项检查，但有会话，所以用会话让人登录的控制器要声明 `protect_from_forgery`；其他 API 调用方请用它们自己的凭据验证（`authenticate_or_request_with_http_token`）。

**作业与流**：除了上面的变量，`config/app.rb` 还设置 `scheduler_interval`（1 秒，调度器的心跳间隔）、`job_poll_interval`（1 秒，空闲的作业线程等待的时间）、`job_max_attempts`（1，没有 `retry_on` 的作业尝试几次）、`job_heartbeat_interval`（30 秒）、`job_heartbeat_stale`（300 秒，必须大于心跳间隔）、`job_drain_timeout`（10 秒，`SIGTERM` 等待运行中作业的时间）和 `scheduler_lease_ttl`（30 秒，至少是 `scheduler_interval` 的两倍），以及流的设置 `stream_poll_ms`、`stream_retention`、`stream_ping_interval`、`stream_max_connections`、`stream_max_message` 和 `stream_max_backlog`（[限制与设置](realtime.md#limits-and-settings)）。超出范围的值会让启动停止，并给出指明该值的消息。

**安全响应头**：服务器写出的每个响应（动作、静态文件中间件、错误页面和开发时的诊断页面、服务器自己的 400/411/413/500，以及 HEAD）都带有 `X-Content-Type-Options: nosniff`、`X-Frame-Options: SAMEORIGIN` 和 `Permissions-Policy: camera=(), microphone=(), geolocation=()`，除非响应已经设置了同名的响应头（不区分大小写）：`Response#to_http` 在响应自己的响应头之后添加它们，并且只在缺失时添加，所以在动作中写 `response.set_header("X-Frame-Options", "DENY")` 会恰好发送一次你设置的值。`c.permissions_policy` 替换第三个响应头的值（`"camera=(), microphone=(), geolocation=(self)"`），`""` 则不发送，值中含有 CR 或 LF 会让启动停止。刻意没有在全应用范围内关闭前两个响应头的 `Config` 开关；可嵌入的小部件在自己的响应上覆盖该响应头（在当前的浏览器中，`Content-Security-Policy: frame-ancestors ...` 响应头优先于 `X-Frame-Options`）。由于 `nosniff`，浏览器会按字面理解 `Content-Type`：静态文件中间件认识 `public/` 中常见的扩展名（html、css、js/mjs、包括 webp 和 avif 在内的图片、字体、wasm、pdf、音频和视频、json、csv、xml），其他任何文件都以 `application/octet-stream` 提供，即作为下载；如果应用需要内联显示其他类型，请把扩展名加入 `Cybertrain::Static::EXTENSIONS`。自己提供 `public/` 的反向代理会绕过这些响应头（参见 [docs/deploy.en.md](../deploy.en.md)）。`Cybertrain::Test::Client` 在进程内调用应用，从不序列化响应，所以看不到这些默认响应头；请在 `response.to_http` 上断言它们。

**Content Security Policy**：与 Rails 一样默认关闭；`cybertrain new` 会在 `config/app.rb` 中以注释形式写出下面的块。`c.content_security_policy do |p| ... end` 声明策略（每个指令一个方法，`p.script_src :self, "https://cdn.jsdelivr.net"`；第二次调用会补充同一个策略），`c.content_security_policy_nonce_directives`（`[]`）列出接收请求 nonce 的指令（不是指令的名称会让启动停止），`c.content_security_policy_report_only`（`false`）把响应头作为 `Content-Security-Policy-Report-Only` 发送。控制器用 `content_security_policy do |p|` 声明自己的副本；参见[Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts)。

**过滤的参数**：请求日志中的 `Started GET "/login?..."` 行和开发时的错误页面（其中的请求行，以及它转储的 params 和 JSON 请求体）会把 `config.filter_parameters` 中所列名称的每个参数的值显示为 `[FILTERED]`，与 Rails 的 `filter_parameters` 一样，所以 URL 中的 `?token=` 或提交到失败表单的密码不会出现在框架的请求日志或开发时的错误页面上。只替换值：查询字符串的其余部分按发送时的原样记录（控制字符会被转义）。该列表按子串、不区分大小写地匹配；`^` 和 `$` 把名称固定在开头和结尾，所以默认的 `^code$`（OAuth 提供方送回的代码）会过滤 `code`，而不过滤 `postal_code`；可以在 `config/app.rb` 中扩展它（`c.filter_parameters = c.filter_parameters + ["otp", "ssn"]`），或用 `CYBERTRAIN_FILTER_PARAMETERS` 替换它。动作自己写入日志的值不会被过滤；在那里请调用 `Cybertrain::ParameterFilter.filter?(name)` 或 `ParameterFilter.filter_query(text)`。

**过滤的路径**：路径本身中的秘密（`/results/<token>` 中分享链接的令牌）没有可供过滤的参数名，所以要列出它前面的前缀：设置 `c.filter_path_prefixes = ["/results/"]` 之后，凡是框架写出请求路径的地方（请求日志的 `Started` 行、`Blocked host` 行、错误报告中的请求，以及开发时的错误页面），`/results/` 之后的整个路径段都写成 `[FILTERED]`。前缀与发送时的路径从第一个字节开始比较，必须以 `/` 开头和结尾，且不能只是 `/`，否则启动失败。该列表默认为空；框架自己的签名令牌（密码重置链接中的）不需要它，会按其形状被遮盖。前面的反向代理有它自己的日志：在那里也要遮盖路径。

**错误页面的响应头**：无论在生产环境还是开发环境，回应异常的页面都从一个新的响应开始：动作设置的响应头和 Cookie 都会被丢弃，包括 `Location` 和 `Set-Cookie`，并且始终带着 `Cache-Control: no-store` 发送。`config.error_page_headers` 列出动作或回调设置过时要保留的响应头。默认值是 `["Referrer-Policy"]`，所以地址中带有令牌的页面在失败时仍保留它的 `no-referrer`；可以在 `config/app.rb` 中扩展该列表（`c.error_page_headers = c.error_page_headers + ["X-Robots-Tag"]`）。属于失败响应本身的名称（`Location`、`Set-Cookie`、`Content-Type` 等）或 `Cache-Control` 会让启动停止。动作自己返回的错误（`head :not_found`、`render ..., status: 422`）保留其全部响应头。

**部署**：`cybertrain build` 生成 `dist/`：嵌入了视图和 `public/` 文件的二进制文件 `dist/NAME`、`dist/public/`（这些文件的副本，供自己提供它们的反向代理使用；用 `cybertrain build --no-embed-public` 构建时，二进制文件不包含这些文件，而是提供这份副本），以及 `dist/storage/`（默认存放 SQLite 文件）和 `dist/tmp/`。在设置了 `CYBERTRAIN_SECRET_KEY_BASE` 的情况下从 `dist/` 运行它；除非 `CYBERTRAIN_ENV` 另有指定，它运行在生产环境中，`./NAME
migrate` 会执行编译进其中的迁移。二进制文件只支持纯 HTTP/1.1，以及基于先验知识的明文 h2c 形式的 HTTP/2（见上文 `http2`）；请在前面放置 nginx/Caddy 来提供 TLS 和面向浏览器的 HTTP/2（会话 cookie 在生产环境中为 `Secure`，所以要通过 HTTPS 提供服务）。在生产环境中，异常会以 500 响应，而简单的错误响应（路由器的纯文本 404、`head :not_found`、`render plain:`）在 `public/<status>.html` 文件存在时会被它替换；动作以 HTML 或 JSON 渲染的错误则原样通过。`SIGTERM` 会停止接受新连接，让已在处理中的请求完成（HTTP/1.1 请求以 `Connection: close` 响应，HTTP/2 请求在发送 GOAWAY 之后响应；空闲的 keep-alive 连接会立即关闭），并在它们完成后、或在服务器的 `drain_timeout`（10 秒）之后退出。监视和重新构建循环在生产环境中从不运行。[docs/deploy.en.md](../deploy.en.md)（日文版：[docs/deploy.md](../deploy.md)）从头到尾演示了整个过程：`cybertrain new`、Ubuntu 服务器、systemd、带 HTTPS 的 Caddy、重新部署、回滚和备份。

**Kamal**：`cybertrain new` 还会写出 [Kamal 2](https://kamal-deploy.org) 所需的内容：一个 `Dockerfile`，它在 Ubuntu 构建阶段运行 `cybertrain setup` 和 `cybertrain build`，并把 `dist/` 复制到同一发行版的精简阶段中（启动时执行迁移，然后在 `0.0.0.0:3000` 上提供服务，并设置了 `SPINEL_GC_FULL_INTERVAL=8`，这是 Spinel 垃圾回收器的一个变量，[docs/deploy.en.md](../deploy.en.md) 对它作了说明，并在 systemd 的部署中同样设置了它）；一个 `.dockerignore`；`config/deploy.yml`（前面是带 Let's Encrypt 的 kamal-proxy，健康检查使用 `public/up.html`，SQLite 文件放在挂载于 `/app/storage` 的卷上）；以及 `.kamal/secrets`（从环境中读取 `KAMAL_REGISTRY_PASSWORD` 和 `CYBERTRAIN_SECRET_KEY_BASE`）。填写标有 `CHANGE ME` 的值，提交，然后运行 `kamal setup`；[docs/deploy-kamal.md](../deploy-kamal.md) 中有详细说明（部署教程的第 8 部分）。[examples/blog](../../examples/blog#deploying-with-kamal) 也带有同样的设置，基于本检出中的框架构建。

### 环境

`CYBERTRAIN_ENV` 相当于 `RAILS_ENV`。在 `config/app.rb` 之后会运行当前环境的文件（生产环境是 `config/environments/production.rb`），其中的设置优先。`cybertrain new` 会为开发、测试和生产环境各写一个文件。多一个文件，就多一个环境：

```ruby config/environments/staging.rb
require_relative "production"

Cybertrain.configure do |c|
  c.log_level = :debug
end
```

`Cybertrain.env`（也可以写 `Rails.env`）是一个可以提问的字符串：

```ruby
Cybertrain.env                # => "staging"
Cybertrain.env.staging?       # => true
Cybertrain.env.production?    # => false
Cybertrain.env.local?         # => false: 开发或测试时为 true
```

`staging?` 由 gen 根据文件名写出（字母、数字和 `_`；带 `-` 的名称可以作为环境，但没有对应的提问方法）。没有文件时，请比较名称：`Cybertrain.env == "staging"`。

- 开发和测试是本地环境。其他环境都采用生产环境的默认值：由 `cybertrain build` 嵌入的视图、`public/` 中的错误页面、带 `Secure` 的会话 cookie 和片段缓存；没有 `CYBERTRAIN_SECRET_KEY_BASE` 就不会启动。除非用 `CYBERTRAIN_DATABASE` 指定，数据库是 `storage/staging.sqlite3`。
- 所有文件都编译进二进制文件，启动时由该变量选出一个：同一个二进制文件可用于预发布和生产环境。
- 只要有环境文件，没有对应文件的环境就会让程序停止，与 Rails 相同：`CYBERTRAIN_ENV is "stagin", but config/environments/stagin.rb does not exist`。

读取这些文件的是 `gen/environments.rb`，由 `config/app.rb` 在 `configure` 块之后 require。0.7 之前创建的应用需要自己加上这一行；缺少它时 `spin run gen` 会停止：

```ruby config/app.rb (excerpt)
Cybertrain.configure do |c|
  # ...
end

require_relative "../gen/environments"
```

### 应用设置

应用自己的设置（公开的基础 URL、功能开关、时间间隔、SMTP 主机）在同一个 `Config` 上声明，带有类型、环境变量和默认值：

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.setting_string :base_url, env: "MYAPP_BASE_URL", default: ""
  c.setting_string :smtp_password, env: "MYAPP_SMTP_PASSWORD", default: "", secret: true
  c.setting_bool :worker, env: "MYAPP_WORKER", default: true
  c.setting_int :prune_interval, env: "MYAPP_PRUNE_INTERVAL", default: 3600, min: 1, max: 9_999_999
end

Cybertrain.config.string_setting(:base_url)
Cybertrain.config.bool_setting(:worker)
Cybertrain.config.int_setting(:prune_interval)
```

每个值只在启动时运行 `config/app.rb` 时读取一次。变量为空或未设置时取默认值。布尔值接受 `1`/`true` 或 `0`/`false`；整数接受 `min..max`（两者都可选）范围内的十进制数字（可带前导 `-`）。其他任何值都会退回默认值，并记录一行 `WARN` 加以说明（这时 `config/app.rb` 仍在运行，所以不论 `log_format` 是什么，都是文本行）。读取未声明的名称，或以其他类型声明的名称，会抛出 `ArgumentError`，重复声明同一名称也是如此。测试中可以用 `set_string_setting`、`set_int_setting` 和 `set_bool_setting` 修改值。`./NAME help` 会列出每个已声明的设置及其变量和默认值，启动横幅会打印当前值（`=> Settings: base_url="" worker=true ...`）；`secret: true` 的设置在 `./NAME help` 中列为“string, secret”，不显示值；启动横幅中它的值显示为 `[FILTERED]`。没有 `Cybertrain.config.base_url` 这样的访问器：设置是通过对配置对象的调用来声明的，而 Spinel 能编译类体中的 `define_method`，却拒绝从实例方法中调用的 `define_method`，所以读取方法是接收名称的带类型方法。

### 语言区域

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.i18n_default_locale = :en               # 或 CYBERTRAIN_I18N_DEFAULT_LOCALE
  c.i18n_available_locales = [:en, :ja]
  c.i18n_raise_on_missing = true if c.test?
end
```

`i18n_available_locales`（`[]`，只有默认语言区域）列出 `I18n.locale=` 和 `I18n.locale_available?` 接受的语言区域；启动时会拒绝不是语言区域名的条目，以及不在非空列表中的默认值。`i18n_raise_on_missing`（`false`）让缺失的翻译抛出 `I18n::MissingTranslationData`，而不是返回一个标记（开发和测试）或可读形式的键（生产）。词典和每个请求的语言区域见 [国际化](i18n.md)。

### 认证设置

`cybertrain generate authentication` 写出的代码读取五个设置（其中四个的变量见上表）：`auth_failure_min_time`（0.5 秒，测试中为 0），即失败的登录所需的最短时间，在 `config/app.rb` 中设置（`c.auth_failure_min_time = 1.0`），使其高于数据库中最慢的密码摘要；用于 [锁定](authentication.md#lockout) 的 `auth_lockout_attempts`（10）和 `auth_lockout_period`（3600 秒），用于“保持登录”的 `auth_remember_for`（30 天），以及用于未被使用的登录的 `auth_idle_timeout`（7 天）（[保持登录](authentication.md#remember-me-and-session-limits)）；不勾选的登录持续 `session_absolute_max_age`（两周）。超出范围的值会使启动停止。生成器还声明应用设置 `base_url`，取自 `<APP>_BASE_URL`，邮件中的链接以它开头；在提供应用的每个地方都用 https 设置它（[邮件中的链接](authentication.md#links-in-mails)）。

### 应用自己的健康检查

内置的[健康检查](background-and-operations.md#operations-backups-vacuum-health-check)（`GET /up`）只看数据库、调度器和 WebSocket 数据订阅。要让它也报告只有应用才知道的事情（它需要的缓存服务器、它读取的上游），把检查加到 `health_checks`：

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.health_checks << -> { MyApp::Health.redis_problem }
  # c.health_check_timeout = 0.5
end
```

检查是一个不带参数、返回 String 的 lambda：健康时返回 `""`，否则返回 `/up` 以状态 503 回答的正文。像上面那样写明调用的接收者。这些检查在内置检查之后按添加顺序运行（数据库不应答时先报告它，检查不会被调用），第一个非空的返回值就是正文。每个检查在自己的线程上运行，最多等待 `health_check_timeout` 秒（0.5；必须大于 0，否则启动停止）：超时后 `/up` 回答 `503 health check timed out`，抛出 `StandardError` 的检查回答 `503 health check raised`。异常的消息既不发送也不记录，一次轮询仍是通常的两行日志；检查返回的文本按原样发送，所以不要包含密码或令牌。阻塞整个 OS worker 的检查（逐行产生结果很慢的 SQLite 查询、FFI 调用）无法中途打断：请给它内部的调用设超时。进程内同时运行的检查最多 8 个；当它们都还在运行时，`/up` 不再启动新的检查，直接回答 `503 health check timed out`。不添加检查时，`/up` 的行为与以前完全相同。

### 启动前运行的代码

应用在提供服务之前必须借助数据库完成的工作（让数据行与 `config/app.rb` 的声明一致、加载数据订阅从内存读取的查找表），写在 `before_start` 里，因为读取 `config/app.rb` 时数据库还没有连接：

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.before_start << ->(role) { MyApp::Boot.prepare(role) }
end
```

调用每个 lambda 时会传入进程启动的角色：`"server"`、`"worker"` 或 `"feeds"`；返回值不会被使用。像上面那样写明调用的接收者。它们在配置检查完毕、数据库连接之后，在监听器、作业、调度器和数据订阅启动之前，按添加顺序各调用一次。抛出 `StandardError` 的 lambda 会使启动停止：后面的 lambda 不再调用，数据库断开连接，进程打印带有异常类名和消息的 `error: before_start raised ArgumentError: ...`，并以状态 1 退出。

- **每个启动的进程都会调用它们。** 多个服务器，或者一个服务器和一个 worker，可能同时调用；在 `cybertrain server` 下，每次修改后的重启也会再次调用。所以这些工作必须可以安全地重复：用 upsert，而不是 insert。
- **最后一个 lambda 返回之前不会响应任何请求。** 耗时的工作请交给[作业](background-and-operations.md)。在 `cybertrain server` 下，30 秒内没有就绪的进程会被停止。
- **命令不会调用它们**：`migrate`、`db`、`console`、`dbconsole`、`jobs`、`feeds status` 和 `lib/tasks` 中的任务都不会，`cybertrain test` 运行的程序也不会。没有注册任何订阅时，`./NAME feeds` 同样不会调用：它没有可运行的内容，说明这一点后就退出。

## MySQL

应用程序只为一种数据库构建：默认的 SQLite，或 MySQL 8.0（`docs/design.md` 的 D96；CI 在 8.0.46 上测试，尚未测试更新的版本）。选择哪一种，由 `bin/<app>.rb` 和 `bin/db.rb` 所 require 的 `cybertrain` 入口在构建应用程序时决定（gen 读取的是 `bin/<app>.rb` 中的那个；请让两者保持一致）；运行时没有任何东西会切换它：

```ruby bin/<app>.rb (excerpt)
require "cybertrain/mysql"   # 框架的所有子系统；"cybertrain/core/mysql" 只有核心
```

`cybertrain new NAME --database=mysql` 会写入这一行，在 `config/app.rb` 和 `.env.example` 中说明 `DATABASE_URL`（`.env.example` 中有两行被注释的配置：开发用的数据库，以及 `cybertrain test` 需要的 `_test` 数据库，两者都带有面向本地服务器的 `?ssl_mode=disabled`），在 `config/deploy.yml` 和 `.kamal/secrets` 中把它作为密钥传入，并写一个针对 MySQL 服务运行测试的 CI 工作流。它打印的后续步骤会 export 开发用的 `DATABASE_URL`，并在 `cybertrain db migrate` 之前运行 `cybertrain db create`。`--database` 给出两次，以及它没有的选项（`-d mysql`、`--databse=mysql`），会在写入任何东西之前被拒绝。模型、迁移和测试在两者上相同；[模型与数据库](models.md#mysql)列出了 MySQL 回答不同的地方。

为 SQLite 创建的应用程序，改掉两个文件中的这一行（数据留在 SQLite 文件中），然后：

- 如果有认证，用生成时的标志（`--invite-only`、`--confirmable`）加上 `--force` 再运行一次 `cybertrain generate authentication`；如果应用没有它的软件包，请先添加（[生成](authentication.md#generating-it)）。它会重写 MySQL 形式不同的文件：`lib/tasks/user.rake` 和 `test/integration/first_run_test.rb`（它们连接 `database_url` 而不是 `database_path`）、`app/models/user.rb`（锁定的 UPDATE，按 MySQL 的赋值顺序；使用 `--confirmable` 时，确认的重复按其类 `Cybertrain::DB::UniqueViolation` 来 rescue）、`test/controllers/accounts_controller_test.rb`（其表的 DDL 和被拒绝删除的错误类）、使用 `--invite-only` 时的 `app/controllers/setup_controller.rb`（对第一个用户的检查是一次加锁读取：[模型与数据库](models.md#mysql)），以及使用 `--confirmable` 时的 `test/controllers/confirmations_controller_test.rb`（其制造竞争的触发器）。之后改过的文件请阅读差异。
- 在 `Dockerfile`、`config/deploy.yml`、`.kamal/secrets` 和 `.github/workflows/ci.yml` 中做 `new --database=mysql` 所做的修改：把 `DATABASE_URL` 作为密钥传入、在 CI 中加入 MySQL 服务、让 worker 角色保持注释（见下文）。

数据库是 `DATABASE_URL` 指定的那个（`database_url`，在 `config/app.rb` 运行之前读取）：

```shell
export DATABASE_URL='mysql://app:PASSWORD@db.internal:3306/shop_production'
```

- `USER`、`PASSWORD` 和数据库名会做百分号解码（`%40` 是 `@`）。`?` 之后的参数是 `ssl_mode`、`connect_timeout`（默认 5 秒）、`read_timeout` 和 `write_timeout`（各 30 秒，指等待服务器一次的时间，而不是整个查询）；其他名称会使启动失败。任何消息、日志行或 `inspect` 都不会显示密码：连接池的日志行和 `inspect` 用去掉密码的 URL 来指明数据库。
- 一条直到结束才发送任何东西的语句（大表上的 `ALTER TABLE` 或 `CREATE INDEX`、一次大的排序）会为它的整个运行只等待一次，所以此时 `read_timeout` 就是整条语句的上限。超过之后，连接以 `Cybertrain::DB::ConnectionLost` 关闭，但服务器不会被告知停止，而是把语句执行完。因此，除非 `DATABASE_URL` 指定了 `read_timeout`，`db migrate`、`rollback`、`status` 和 schema 导出最多等待一天（`read_timeout=86400`，允许的最大值）：MySQL 的 DDL 不会回滚，这样被切断的迁移会保留其更改而不记录版本，下一次 `db migrate` 就会失败（`Duplicate key name`）。
- 打开连接时（启动时，以及连接丢失后连接池重新打开时）会先用系统的解析器查询主机名，打开连接的线程要等它回答：这段时间计入 `connect_timeout`，但慢的解析器不会被中途打断。其他线程在此期间照常运行。以 IP 地址给出的主机不做查询。
- 在连接池中闲置时被服务器结束的连接（重启、`wait_timeout`、故障切换）会被签出后的第一条语句发现并重新打开；如果该语句在事务之外，并且连接在其回答的第一个字节之前就结束了，它会被再发送一次。执行了语句之后才丢失会话的服务器看起来也是一样，网络路径上有人故意切断的连接也一样，`ssl_mode=verify` 下也是如此（TLS 隐藏的是字节，而不是连接的结束），所以这第一条语句可能会执行两次：不能执行两次的语句（没有唯一键的 `INSERT`、`UPDATE ... SET n = n + 1`）请放在 `DB.transaction` 中，它从不会被再次发送。超时之后，无论是语句的超时还是事务中出错后那次 ping 的超时，连接都会被关闭且不再使用（迟到的回答会被当作下一条语句的回答读取），随连接一起丢失的事务按已回滚处理。
- 把密码放在环境变量或部署的密钥（`.kamal/secrets`）中，绝不要写进 `config/app.rb` 或仓库：二进制文件不包含密码。
- 默认的 `ssl_mode=verify` 通过 TLS 连接，并检查服务器的证书和主机名。`ssl_mode=disabled` 不使用 TLS 连接，且只用于 URL 中写明的 `localhost`、回环地址、私有地址（10/8、172.16/12、192.168/16）或唯一本地 IPv6 地址；其他主机会被拒绝。没有只加密而不检查证书的模式。
- 没有 TLS 时，MySQL 8.0 默认的 `caching_sha2_password` 无法检查服务器尚未缓存的密码，连接会被拒绝并给出说明（`caching_sha2_password full authentication needs TLS (ssl_mode=verify)`，后面写着常见的原因：该账户在服务器启动之后、或在其密码更改或权限刷新之后的第一次登录）。请使用 TLS，在每次服务器重启后通过 TLS（或用 `mysql` 客户端）登录一次，或让开发用的用户使用 `mysql_native_password`（限 MySQL 8.0：8.4 默认关闭该插件，9.0 已将其移除）。
- 证书根据系统的 CA 存储检查，若设置了 `SSL_CERT_FILE`（证书包）或 `SSL_CERT_DIR` 则根据它们检查，框架的所有 TLS 连接都是如此。托管服务器的 CA 放在那里。`new --database=mysql` 写出的 `Dockerfile` 为此在运行阶段安装 `ca-certificates`（不安装 `libsqlite3-0`，MySQL 的二进制文件不链接它）；证书由私有 CA 签发的服务器，需要把该 CA 的文件放进镜像，并用 `SSL_CERT_FILE` 指定。对于 Amazon RDS 或 Aurora MySQL，下载全局证书包并指定它（`SSL_CERT_FILE` 会在进程的所有 TLS 连接中取代系统的证书包文件，包括 HTTP 客户端和邮件，所以当应用程序还调用其他服务时，请把两者合并）：

```shell
curl -fsSLo /etc/ssl/certs/rds-global-bundle.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
cat /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/rds-global-bundle.pem > /etc/ssl/certs/app-ca.pem
export SSL_CERT_FILE=/etc/ssl/certs/app-ca.pem
export DATABASE_URL='mysql://app:PASSWORD@shop.abc123.ap-northeast-1.rds.amazonaws.com:3306/shop_production'
```

`db` 命令使用同一个数据库：`db create` 和 `db drop` 创建和删除它（`utf8mb4`，排序规则 `utf8mb4_0900_bin`）；`migrate`、`rollback`、`status`、`schema` 和 `schema:dump` 与 SQLite 上一样工作；`dbconsole` 通过 TCP、以相同的 TLS 模式和 CA 打开 `mysql` 客户端，密码放在客户端的环境中，并使用应用程序的会话设置（`utf8mb4`、`time_zone '+00:00'`、严格的 `sql_mode`，通过 `--init-command` 传入），所以在那里输入的 `NOW()` 与应用程序读到的一样是 UTC；这只在 Oracle 的 `mysql` 客户端上检查过。`db backup`、`vacuum` 和 `normalize` 是 SQLite 的命令，以状态 2 退出：请使用 `mysqldump` 或服务商的快照。

`cybertrain test` 在测试之前清空 `DATABASE_URL` 指定的数据库并重新迁移，因此它会拒绝名称不以 `_test` 结尾的数据库、`test` 以外的环境，以及有表却没有标记表 `cybertrain_test_marker` 的数据库（它在空数据库中创建该标记表）。它从不创建或删除数据库：请先创建一次 `NAME_test`（用那个 URL 执行 `db create`，或在服务商的控制台中），并在运行测试时 export 它的 URL。在测试之间，表会被清空并重新插入 fixture；在 MySQL 上，清空会在插入 fixture 之前提交（重置 id 是 DDL），所以加载失败的 fixture 会让表保持为空。使用 `generate authentication --confirmable` 时，测试数据库的用户需要 `TRIGGER` 权限：确认的测试会创建一个触发器。

框架的表（作业、流、缓存、租约、调度器的时刻表、feed 的状态）不在 `db/schema.rb` 中，`db migrate` 也不创建它们：与 SQLite 一样，每张表在其功能第一次使用时创建。在 MySQL 上，事务中的 CREATE TABLE 会把事务提交到一半，所以在 `DB.transaction` 中的第一次使用（在从未有过该表的数据库上，于事务中调用 `Job.enqueue` 或 `broadcast_*`）会改为抛出 `Cybertrain::DB::Error`，并且什么都不提交。运行作业的进程在启动时创建 `cybertrain_jobs`；对于其他表（或该进程首次启动之前就入队的作业），请在第一次 `migrate` 之后、在事务之外创建一次，例如用一个以 `./<app> install_tables` 运行的[任务](background-and-operations.md#tasks)：

```ruby lib/tasks/install_tables.rake
desc "Create the framework's tables"
task :install_tables do
  Cybertrain::Job.install!
  Cybertrain::Stream.install!   # 使用 cybertrain/streams 时
  Cybertrain::Cache.install!
end
```

`Cache` 的键（因而 `rate_limit` 的键）和作业的并发键可以与 SQLite 上一样长。由 MySQL 适配器较早的构建创建的表仍限制为 255 个字符（超过时为错误 1406），其他方面照旧工作；解除该限制的语句见 `docs/compatibility.md`。

> [!NOTE]
> 多个进程和服务器。在 MySQL 上，无论在一台主机还是多台主机上，任意数量的进程都可以共享数据库：作业、流、租约和计划任务在所有进程之间都成立，并以数据库服务器的时钟为准。具体保证了什么，以及需要规划的事项（连接数、上传的文件、第一个用户、时钟），见[多个进程与服务器](scaling.md#several-servers-on-mysql)。

## 时区

Spinel 不带时区数据库，而通过设置 `ENV["TZ"]` 来转换时间会改变进程中每个线程的时区。`Cybertrain::TimeZone` 则读取系统的时区文件：`/usr/share/zoneinfo/<name>`，设置了 `TZDIR` 时为 `$TZDIR/<name>`（在精简的容器镜像中请安装 `tzdata` 包）。它解析 TZif 第 1 到第 4 版（RFC 9636，它取代了 RFC 8536），包括“精简”文件在最后一次转换之后所依赖的 POSIX TZ 规则，并在进程的整个生命期内缓存每个时区（写时复制，所以多个工作线程查找时无需加锁）。

一切都以 Integer 类型的纪元秒数表示。*本地纪元*是把挂钟读数当作 UTC 来计数的值，所以挂钟时间的运算就是简单的加法，`TimeZone.civil_to_epoch` / `TimeZone.epoch_to_civil` 则在它与 `[year, month, day, hour, minute, second]` 之间转换：

```ruby
tokyo = Cybertrain::TimeZone.find("Asia/Tokyo")
tokyo.found?                         # 名称未知时为 false：此时该时区按 UTC 处理
tokyo.utc_offset_at(Time.now.to_i)   # => 32400
tokyo.abbreviation_at(Time.now.to_i) # => "JST"

# 东京的下一个 09:00：
now = Time.now.to_i
today = Cybertrain::TimeZone.epoch_to_civil(tokyo.utc_to_local(now))
run = tokyo.local_to_utc(Cybertrain::TimeZone.civil_to_epoch(today[0], today[1], today[2], 9, 0, 0))
run = tokyo.local_to_utc(Cybertrain::TimeZone.civil_to_epoch(today[0], today[1], today[2] + 1, 9, 0, 0)) if run <= now
```

在夏令时转换时，`local_to_utc` 的结果是确定的：被向前跳变跳过的挂钟时间（美国开始夏令时那天的 02:30）按跳变之前的偏移量解读，所以它落在跳变之后（03:30 EDT）；被向后跳变重复的挂钟时间则得到较早的那个时刻。`find` 只接受由 `A-Za-z0-9_+-./` 组成、不含空段、`.` 段或 `..` 段的相对名称，所以从用户资料中取得的时区名无法访问时区目录之外的文件；未知或格式错误的时区不会被缓存，`"UTC"` 不需要文件。

### 应用的时区

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.time_zone = "Asia/Tokyo"   # 或 CYBERTRAIN_TIME_ZONE；默认 "UTC"
end
```

`c.time_zone` 接受 IANA 名称（不读取 Rails 自己的名称，比如 “Tokyo”），系统中没有的时区会让启动停止。值仍然是 UTC 瞬间：列、`Time.current` 和日历方法返回 UTC 的 `Time`，`time.hour` 是 UTC 的小时。时区决定日历（`beginning_of_day` 等以及 `Date.current`；[时间与时区](models.md#times-and-the-time-zone)）和显示：`l(time)` 和 `time_tag(time)` 在该时区显示 Time，包括 `%z` 和 `%Z`，`time_tag` 的 `datetime` 是带时区偏移的 ISO 8601（`2026-11-12T05:00:00+09:00`）。`l(time, zone: "America/New_York")` 和 `time_tag(time, zone: "...")` 在另一个时区显示一个值；`time.beginning_of_day(zone: "...")` 等方法按另一个时区计算边界，适用于每条记录有自己时区的情况（[每条记录各自的时区](models.md#a-zone-for-each-record)）。偏移为 0 的 Time，也就是框架给出的所有 Time，在该时区显示；自己带着另一个偏移的 Time（`time.getlocal("+05:30")`）保持它的偏移，除非给出 `zone:`；Date 原样显示。没有 `tz:` 的 cron 任务也跟随这个时区，除非设置了 `scheduler_tz`。任务（`lib/tasks`）、`./<app> jobs` 和 `./<app> console` 也会在运行前设置时区，并像启动时一样拒绝未知的时区：输出 `error: time_zone "Mars/Base" is not a known time zone`，在打开数据库之前以退出状态 1 结束。在 `cybertrain test` 中，每个测试都从配置的时区开始。（`l` 的格式见[日期和时间](i18n.md#dates-and-times)。）

## 升级

某个版本改变的设置和默认值，按版本列在[升级](upgrading.md#notes-by-version)中。
