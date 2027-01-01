---
description: "让 AI 代理和其他程序以某个用户的身份调用应用已有的动作：路由上的 agent: true、每个程序一个令牌、MCP、OpenAPI 文档和审计日志。"
source_sha256: dd3402402ba778e4e40a58d647199401437b73bbfc453adfbc7993b4120b9730
---
# AI 代理与其他程序

AI 代理、脚本或其他服务可以作为应用的一个用户，调用应用已有的动作。你给路由加上 `agent: true`，用户签发一个令牌，程序在每次请求中带上它，可以用普通的 HTTP，也可以作为 MCP 客户端。本页介绍如何设置、程序能发送什么和会收到什么、如何连接 AI 代理、令牌，以及程序所做事情的记录。

## 设置

你需要一个带有登录功能的应用，登录由 `cybertrain generate authentication` 写出（[认证](authentication.md)）。如果还没有，请先添加：

```shell 终端 — blog/
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.5
cybertrain generate authentication
```

示例是一个带文章脚手架的博客，它的 `Article` 要求有标题和至少十个字符的正文。

代理访问功能是 spin 软件包 [cybertrain-agent](https://github.com/saeki-mototsune/cybertrain-agent)。把它加入应用，并运行它自带的生成器：

```shell 终端 — blog/
cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5
cybertrain generate agent_tokens
```

然后向程序开放一个资源：

```ruby config/routes.rb （节选）
  resources :articles, agent: true
```

```shell 终端 — blog/
cybertrain db migrate
cybertrain server
```

登录并打开 `/account/agent_tokens`（账户页面上有它的链接），给令牌起个名字，输入你的密码。页面只显示令牌一次。把它复制下来，用它创建一篇文章：

```console 终端 — 任意目录
$ export TOKEN=ctat_...
$ curl -i http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d '{"article":{"title":"From a program","body":"Written with a token."}}'
HTTP/1.1 201 Created
Location: /articles/1
Content-Type: application/json; charset=utf-8

{"id":1,"title":"From a program","body":"Written with a token."}
```

脚手架的 `create` 像回应浏览器那样回应了一个重定向，框架把它变成了 201。控制器没有任何改动。要让 Claude Code 或其他代理做同样的事，请看[连接 AI 代理](#connecting-an-ai-agent)。

### 生成器写出的内容

- 两个表 `agent_tokens` 和 `agent_events`，以及它们的模型。
- 页面 `/account/agent_tokens`、它在 `config/routes.rb` 顶部的三条路由，以及账户页面上的链接；还有任务 `agent_token:issue`、`:list`、`:revoke` 和 `:prune`。
- 在你的 `Authentication` 关注点中，`resume_session` 里的一行和方法 `resume_agent`。它们把令牌的主人设为 `@current_user`。
- 在你的 `app/models/user.rb` 中，一个回调，密码一变，就结束该用户的令牌。账户和密码控制器以及 `lib/tasks/user.rake` 的注释也会说明这一点。
- `bin/<app>.rb` 和 `bin/db.rb` 中的 `require "cybertrain/agent"`（[子系统](how-it-works.md#subsystems)）。`require "cybertrain"` 和 `require "cybertrain/mysql"` 不加载它，所以有了它们也仍然需要这一行。
- `bin/gen.rb` 中的 `require "cybertrain/generator/agent"`。有了它，`spin run gen` 才会根据带 `agent:` 的路由写出 `gen/agent.rb`。
- 测试。

再次运行不会改变任何东西。你编辑过的文件保持原样，只打印差异，除非加上 `--force`。如果关注点或 `User` 模型里没有放这些行的位置，命令会打印出它们并以 1 退出：请手动加上，否则程序会被拒绝，或者改了密码令牌仍然有效。如果你的某个控制器定义了 `agent_request?` 或 `agent_user_id`，它什么也不写：框架的控制器已有这两个名字，请先给你的改名。

## 程序能调用什么

在路由声明之前，什么都不能。`agent:` 是 `resources` 和 `resource` 的选项：

```ruby config/routes.rb （节选）
  resources :articles, agent: true                                 # index, show, create, update
  resources :tags,     agent: [:index, :show]                      # 这两个
  resources :drafts,   agent: [:index, :show, :update, :destroy]   # 只有指明时才能删除
```

这样开放的每个动作都是一个有名字的*工具*，代理、日志和 OpenAPI 文档使用这个名字：

| 动作 | 请求 | 工具 |
| --- | --- | --- |
| `index` | `GET /articles` | `articles_list` |
| `show` | `GET /articles/1` | `articles_get` |
| `create` | `POST /articles` | `articles_create` |
| `update` | `PATCH /articles/1`（或 `PUT`） | `articles_update` |
| `destroy` | `DELETE /articles/1` | `articles_delete` |

命名空间，或 `scope` 的 `as:`，放在前面：`admin_articles_list`。嵌套资源不继承父资源的 `agent:`。请为它单独写上；它的工具以它自己命名（`comments_list`）。

带令牌的请求访问应用的其他一切都得到 404：

<!-- list: points -->
- 没有被 `agent:` 指明的动作。`agent: true` 不包括 `destroy`；
- 表单 `new` 和 `edit`：指明它们是错误；
- 用 `get`、`post`、`member` 或 `collection` 画的路由，它们没有 `agent:`；
- 令牌自己的页面，因此程序不能给自己签发令牌；
- `public/` 中的文件、健康检查和实时端点。

### 程序是谁

程序以令牌主人的身份行事。每个 `before_action` 都像面对该用户的浏览器那样运行，`@current_user` 也相同：`require_authentication`、`require_admin` 和你自己写的。回调、验证和 `rate_limit` 也照常运行。没有第二套规则需要保持一致。

浏览器的会话不起作用。随令牌一起发来的 cookie 会被忽略，动作看到的是空会话，它设置的 cookie 会被丢弃。这也是没有 CSRF 检查的原因。在控制器中，`agent_request?` 可以区分这两种请求。

## 程序能发送什么

写操作接受带 `Content-Type: application/json` 的 JSON 主体，形状与表单发送的相同：`{"article": {"title": "..."}}`。`spin run gen` 从动作的 `permit` 或 `expect` 读取名字，从表读取类型：

```ruby app/controllers/articles_controller.rb （节选）
  def article_params
    params.expect(article: [:title, :body])
  end
```

动作运行之前会检查参数。类型不对的值、未被允许的名字和 `null` 都会被拒绝：

```console 终端 — 任意目录
$ curl http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" -d '{"article":{"title":5,"author":"x"}}'
{"error":"title must be a string; author is not an argument of this tool","errors":{"title":["must be a string"],"author":["is not an argument of this tool"]}}
```

<!-- list: points -->
- 要清空一个可为 NULL 的列，请像表单那样发送空字符串。
- 嵌套记录对 `has_many` 是列表（`"comments_attributes": [{"body": "..."}]`），对 `has_one` 是对象。空列表不改变任何东西。
- 嵌套的 `_destroy`，或者会删除未列出记录的 id 列表，只有当该资源的 `:destroy` 也开放时才是参数。
- 不能发送附件。它不在参数之中。
- 没有发送的名字不会到达动作。为完整表单写的动作可能把它当作空（成员 id 列表、复选框），因此只更新一个字段的程序可能清空另一个。

值是否存在、是否够长，仍由模型判断，消息也是模型的。

### 列表的参数

`index` 接受它自己的方法体以 `params[:name]`、`params["name"]`、`params.fetch(:name)` 或 `params.expect(:name)` 读取的内容，调用 `params.page_number` 时还有 `page`。它们都是查询串中可选的字符串（`GET /articles?page=2`）。其他名字得到 422，因此拼错的过滤条件不会被悄悄忽略。

只有这些写法会被找到。用 `params.permit(:q)` 或在 private 方法中读取的过滤条件，gen 并不知道，发送它的程序会得到 422：请在动作中写成 `params[:q]`。

`create` 或 `update` 中的 `params[:name]` 不会这样被找到。请把这个名字写进 `permit`，否则程序无法发送它。

### gen 拒绝什么

gen 读取动作中的 `permit`，或动作所调用的方法中的 `permit`。它从不猜测。如果看不出动作接受哪些名字，它会停下来并指出文件和行号：

```text
app/controllers/articles_controller.rb:58: permit is given a constant (FIELDS); gen reads literal names, key: :name, key: [] and key: [...]
```

只读取用 `agent:` 开放的动作。常见的情况如下：

| gen 发现 | 请改写成 |
| --- | --- |
| `permit!` | 名字：`permit(:title, :body)` |
| `permit(FIELDS)`、`permit(*FIELDS)` | 逐个写出名字 |
| `permit(:title, :body).except(:body)`，或 `slice` 之类 | 只含动作所接受内容的 `permit` |
| 在 `if` 之下或 `&&` 之后的 `permit` | 对所有人相同的一个 `permit`，加上负责拒绝的 `before_action` |
| 同一动作中两个不同的 `permit` | 一个列表 |
| 不属于 `has_many` 的记录列表，`meta: [[:source]]` | 单个对象写 `meta: [:source]` |
| 手工读取的值，`params[:article][:title]` | 把名字写进 `permit`，再从它返回的内容中取值 |
| 整个 `params` 交给另一个对象，而看不到 `permit` | `params.expect(article: [...])`，再传递它 |
| 允许了路径中也有的名字（`:id`） | 从 `permit` 中去掉 |
| `before_action` 中的 `permit`，或隔了两层方法 | 写在动作中，或动作直接调用的方法中 |

无法这样写的动作就保持关闭：不要写进 `agent:`。

有带 `agent:` 的路由而 `bin/gen.rb` 缺少软件包的那一行时，以及有那一行而应用没有软件包时，gen 也会停下。这时它什么也不写，两条消息都给出添加软件包的命令：

```text
config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, from the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5)
bin/gen.rb: require "cybertrain/generator/agent" needs the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5)
```

第二条由 `cybertrain gen` 和 `cybertrain check` 给出。`spin run gen` 会先编译 `bin/gen.rb`，于是编译器以 `cannot load such file -- cybertrain/generator/agent` 停下。

## 程序会收到什么

为浏览器写的动作用重定向和页面回应。框架读取动作及其记录中发生了什么，再用状态码和 JSON 回应：

| 发生了什么 | 回应 |
| --- | --- |
| 动作自己渲染了 JSON | 该 JSON 及其状态码 |
| `index` 或 `show` 没有 JSON | 200 和不带布局的 HTML 页面 |
| `create` 保存了记录 | 201，附 `id` 和发送过的列，以及 `Location` |
| `update` 保存了记录 | 200，附 `id` 和发送过的列 |
| `create` 或 `update` 没有给出 JSON 就结束，而记录不在 `@article` 中 | 200 和 `message`：没有什么能证实已保存 |
| 写操作没有适合程序的格式（只有 `format.turbo_stream`），记录也看不出是否已保存 | 406 和 `error`：更改可能已经保存 |
| `destroy` 删除了记录 | 204 |
| 参数被拒绝、记录有错误、没有保存或在 `destroy` 之后仍然存在，或动作设置了 `flash[:alert]` | 422 |
| 某个 `before_action` 重定向了 | 403，消息是 `flash[:alert]` |
| 某个 `before_action` 回应了 403 或 404 | 相同的状态码 |
| 没有工具回应该请求 | 404 |
| 达到了 `rate_limit`（重定向的也算）或令牌的上限 | 429 和 `Retry-After` |
| `ctat_` 令牌无效 | 401 和 `WWW-Authenticate` |
| 主体不是 JSON | 400；`Content-Type` 不对则为 415 |
| 动作抛出了异常 | 500，像其他异常一样上报（[错误上报](logs-and-errors.md#error-reporting)） |

只把记录标记为已删除的 `destroy`，经由 `save` 或 `update` 时是 204；用 `update_columns` 或 `update_all` 时是 422 `The record is still there`。

没有令牌的请求照旧算作浏览器的请求：公开页面回应 200，需要登录的页面回应到 `/session/new` 的 303，写操作回应 403 `Invalid authenticity token`。

失败的回应在 `error` 中说明出了什么问题。涉及单个参数时，`errors` 中有各自的消息：

```json
{"error":"Title can't be blank; Body is too short (minimum is 10 characters)","errors":{"title":["can't be blank"],"body":["is too short (minimum is 10 characters)"]}}
```

### 用 JSON 回应读取

代理能读页面的 HTML，但程序需要字段。给 `index` 和 `show` 加上 `format.json`：

```ruby app/controllers/articles_controller.rb （节选）
  def index
    @articles = Article.all.to_a
    respond_to do |format|
      format.html
      format.json { render json: @articles.map(&:as_json) }
    end
  end
```

框架不会替你挑选列：可以写的列不一定可以读。用 `as_json(only: [...])` 挑选（[格式与 respond_to](requests.md#formats-and-respond_to)）。

### 在 before_action 中拒绝

动作自身方法体中的重定向，正是成功的样子。这样拒绝又不给消息的动作，会被报告为已完成：

```ruby app/controllers/articles_controller.rb （节选）
  def update
    return redirect_to(articles_path) if @article.title == "Locked"   # 程序得到 200
```

请在 `before_action` 中拒绝。那里的重定向是 403：

```ruby app/controllers/articles_controller.rb （节选）
  before_action :require_editor, only: [:update]

  private

  def require_editor
    return if @current_user.admin?

    flash[:alert] = "Only an admin edits articles."
    redirect_to articles_path, status: :see_other
  end
```

```json
{"error":"Only an admin edits articles."}
```

在动作本身中，重定向之前设置 `flash[:alert]` 就够了：结果是带该文本的 422。

记录是按名字找到的：`ArticlesController` 中的 `@article`，或 `permit` 所用的键名。如果动作把记录放在别处，它的错误就读不到，也看不出是否已保存。回应是说明这一点的 200，日志中记为 `unconfirmed`：

```json
{"message":"The action finished, but its record could not be read: nothing confirms that it was saved."}
```

请像脚手架那样把记录放在 `@article` 中。

## 连接 AI 代理

Claude Code、Cursor、VS Code 中的 Copilot 等代理通过 Model Context Protocol（MCP）调用工具。带有 `agent:` 路由的应用用同一个二进制文件在 `/mcp` 上应答，提供这些路由开放的[工具](#what-a-program-can-call)。代理需要的是地址和一个令牌：

```console 终端 — 任意目录
$ export BLOG_TOKEN=ctat_...
$ claude mcp add --transport http blog http://127.0.0.1:3000/mcp \
    --header "Authorization: Bearer $BLOG_TOKEN"
$ claude mcp list
Checking MCP server health…

blog: http://127.0.0.1:3000/mcp (HTTP) - √ Connected
```

然后用日常语言提出要求，例如“写一篇介绍新办公室的文章”，Claude Code 就会调用 `articles_create`。shell 会把令牌本身放进这条命令，Claude Code 把它保存在你主目录下的设置中。下面的其他客户端则从环境变量读取令牌。

### 其他客户端

Cursor 读取 `~/.cursor/mcp.json`，或项目中的 `.cursor/mcp.json`：

```json ~/.cursor/mcp.json
{
  "mcpServers": {
    "blog": {
      "url": "http://127.0.0.1:3000/mcp",
      "headers": { "Authorization": "Bearer ${env:BLOG_TOKEN}" }
    }
  }
}
```

VS Code 中的 Copilot 读取 `~/.copilot/mcp-config.json`，或工作区根目录的 `.mcp.json`。`.vscode/mcp.json` 的格式不同，属于较旧的一类会话。

```json ~/.copilot/mcp-config.json
{
  "mcpServers": {
    "blog": {
      "type": "http",
      "url": "http://127.0.0.1:3000/mcp",
      "headers": { "Authorization": "Bearer ${BLOG_TOKEN}" },
      "tools": ["*"]
    }
  }
}
```

这两个编辑器都只能看到在它们启动之前设置的变量。绝不要提交令牌本身。

你自己的程序可以使用官方 SDK。下面是 TypeScript 版，用 `npm install @modelcontextprotocol/client@2.6.0` 安装：

```js agent.mjs
import { Client, StreamableHTTPClientTransport } from "@modelcontextprotocol/client";

const headers = { Authorization: `Bearer ${process.env.BLOG_TOKEN}` };
const url = new URL("http://127.0.0.1:3000/mcp");
const client = new Client({ name: "reporter", version: "1.0.0" }, { versionNegotiation: { mode: "auto" } });
await client.connect(new StreamableHTTPClientTransport(url, { requestInit: { headers } }));

const made = await client.callTool({
  name: "articles_create",
  arguments: { title: "From an agent", body: "Written over MCP." },
});
console.log(made.isError, made.structuredContent);
await client.close();
```

软件包自己的测试用这个 SDK 调用应用，Claude Code 则经过手动连接验证。Cursor 和 VS Code 的格式来自它们 2026 年 12 月的文档。

### 代理看到什么

<!-- list: points -->
- 参数并列给出，没有表单中的那一层：`{"id": 1, "title": "..."}`。
- JSON 回应同时以字段和文本的形式送达，列表放在它的名字之下：`{"articles": [...]}`。没有 JSON 的页面就是它的 HTML，超过 40,000 个字符会被截断，所以请[用 JSON 回应读取](#answer-reads-with-json)。
- 对其他程序来说是 403、404 或 422 的情况，在这里是标记为错误的结果，并附有代理能据以行动的文字。
- 每个工具都说明自己是否只读、是否会破坏内容。更新算作破坏，因为旧值不复存在。许多客户端会在这类调用之前先询问。
- 列表中有全部工具，包括 `before_action` 会拒绝令牌主人的那些。

```text
The call was refused. Correct this and call again:
title: can't be blank
body: is too short (minimum is 10 characters)
```

这个地址只接受 `POST`。它支持协议的 2026-07-28、2025-11-25 和 2025-06-18 版本，对每个请求回应一份 JSON，没有事件流。

### 无法连接的客户端

<!-- list: points -->
- **ChatGPT** 要么用 OAuth 登录，要么不登录，不接受固定令牌。
- **claude.ai、Claude Desktop 和移动应用**通过 OAuth 添加服务器。固定请求头是面向部分组织的测试功能，而且全体成员共用一个令牌，因此无论谁使用，记录中都是同一个用户。
- **网页**会发送 `Origin`。只有在主机检查开启时（开发环境，以及设置了 [`CYBERTRAIN_HOSTS`](requests.md#content-security-policy-force_ssl-and-hosts) 的环境），并且主机在该变量中，或者是 `localhost`、`127.0.0.1`、`[::1]`，它才会被接受，否则回应是 403。这里也没有 CORS 头，所以页面必须来自应用本身。这个变量会为整个应用打开主机检查：请写上访问它所用的每个主机名。浏览器之外的代理不发送 `Origin`，不需要这些设置。

## 令牌

令牌是 `ctat_` 加 32 个字符。数据库只保存它的 SHA-256 摘要，因此丢失的令牌无法再次显示：请撤销它并另签发一个。给每个程序各自的令牌，就能单独撤销。

```shell 终端 — 生产主机
./blog agent_token:issue ann@example.com "nightly report" 30   # 不写天数则为 90 天；令牌在最后一行
./blog agent_token:list ann@example.com
./blog agent_token:revoke 1
```

`list` 每个令牌打印一行，开头是 `revoke` 所用的 id：

```text
1 ctat_jTJ3... expires 2027-03-25, last used never: laptop
```

用户可以在 `/account/agent_tokens` 做同样的事，那里令牌的有效期是 30、90 或 365 天，签发时需要当前密码。任务不要求密码：能运行它们的人本来就能访问数据库。

### 令牌何时失效

<!-- list: points -->
- 期限已过，或已被撤销。
- 用户的密码变了：在账户页面、通过重置、用 `./blog user EMAIL`，或以任何其他方式 `save` 了新密码。该用户的所有令牌都会消失。只有跳过回调的 `update_columns` 和 `update_all` 会留下它们。
- 用户被删除了。
- 使用 `--confirmable` 时，用户还没有确认地址。

锁定不会结束令牌，正如它不会结束已打开的会话：它只拒绝新的登录。

带无效 `ctat_` 令牌的请求得到 401。它绝不会退回到浏览器会话或访客身份。其他种类的 Bearer 令牌照旧到达应用，因此 `authenticate_with_http_token` 继续可用（[HTTP 令牌认证](requests.md#parameterised-headers)）。

## 调用记录

每次用有效令牌调用动作，无论成功还是被拒绝，都在 `agent_events` 中留下一行：

| 列 | 内容 |
| --- | --- |
| `agent_token_id`、`token_name`、`user_id` | 是谁的调用 |
| `tool_name`、`tool_route`、`record_key` | `articles_update`、`PATCH /articles/:id` 和记录的 id |
| `argument_names` | 发送的名字，例如 `id title`；绝不保存值 |
| `result`、`status` | `success`、`unconfirmed`、`invalid`、`refused`、`limited`、`redirected` 或 `error`，以及 HTTP 状态码 |
| `request_id`、`ip_address` | 用来在[日志](logs-and-errors.md#request-ids)中找到该请求 |
| `created_at`、`finished_at` | 开始和结束的时间 |

`AgentEvent` 是普通的模型：`AgentEvent.where(user_id: user.id).order(id: :desc)` 列出程序以某个用户身份做过的事。

写操作的行在动作运行之前写入。如果这一行写不进去，写操作会以 503 被拒绝。行在令牌和用户消失之后仍然保留。令牌无效的请求、超出令牌上限的请求、对 `/openapi.json` 的请求，以及代理索取工具列表的请求，都不留下行。

表随每次调用增长，所以请不时清理：

```console 终端 — 生产主机
$ ./blog agent_token:prune 180
deleted 0 agent events older than 180 days
```

## OpenAPI 文档

`GET /openapi.json` 以 OpenAPI 3.1 描述这些工具：每个路径、它的参数及类型和验证的限制，以及回应。客户端生成器能读它，代理也能。

```console 终端 — 任意目录
$ curl -s http://127.0.0.1:3000/openapi.json -H "Authorization: Bearer $TOKEN"
```

其中 `articles_create` 的主体，标题最多 100 个字符时：

```json
{
  "type": "object",
  "properties": {
    "article": {
      "type": "object",
      "properties": {
        "title": { "type": "string", "minLength": 1, "maxLength": 100 },
        "body": { "type": "string", "minLength": 10 }
      },
      "required": ["title", "body"],
      "additionalProperties": false
    }
  },
  "required": ["article"],
  "additionalProperties": false
}
```

JSON Schema 无法表达的规则（`uniqueness`、带正则表达式的 `format:`、带 `if:` 的规则）用文字写在 `description` 中。如果模型有 `before_validation` 回调，它可能会补上缺少的内容，因此没有参数是 `required`。

文档需要有效的令牌，因为它也列出了管理区域的路由。没有令牌时，该路径上你自己的路由或文件照旧回应；如果没有，回应是 401。它向每个令牌显示所有工具，包括其 `before_action` 会拒绝令牌主人的那些。

## 设置项

| 变量 | 属性 | 默认值 |
| --- | --- | --- |
| `CYBERTRAIN_AGENT_RATE_LIMIT` | `agent_rate_limit` | 每个令牌每分钟 `60` 个请求 |
| `CYBERTRAIN_AGENT_FAILURE_LIMIT` | `agent_failure_limit` | 每个客户端地址每分钟 `20` 个带无效令牌的请求。超过之后，该地址的有效令牌也要等待 |
| `CYBERTRAIN_OPENAPI_PATH` | `openapi_path` | `"/openapi.json"`；空值关闭该文档 |
| `CYBERTRAIN_AGENT_PATH` | `agent_path` | `"/mcp"`；空值关闭 MCP 服务器。如果你自己的路由占用了该路径，启动会中止 |

`0` 关闭限制。控制器的 `rate_limit` 同样计数，对程序和浏览器都一样。在代理服务器之后，请设置[受信任的代理](requests.md#rate-limiting-and-the-client-address)，否则所有客户端都算作一个地址。

对 `agent:` 开放的一切来说，令牌等同于其用户的密码，所以请通过 https 提供应用。

### 它不做什么

<!-- list: points -->
- 没有只读令牌。在工具范围内，令牌能做其主人能做的一切。
- 你自己的动作，例如 `POST /articles/1/publish`，无法开放。可以用对某列的 `update` 代替。
- 没有批量操作，也没有上传。
- 以流方式回应的动作得到 406。
- 没有 OAuth：只能通过 OAuth 连接的服务无法使用这些令牌（[无法连接的客户端](#clients-that-cannot-connect)）。
- MCP 服务器只有工具：没有资源、提示词或通知。
- 即使有[副本](models.md#read-replicas)，读取也走主数据库。

## 故障排查

| 你看到 | 检查 |
| --- | --- |
| `config/routes.rb: agent: needs access tokens; run cybertrain generate agent_tokens` | 没有运行生成器，或者 `app/models/agent_token.rb` 或 `agent_event.rb` 不见了 |
| `config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, ...` | 缺少软件包或它的那一行（[gen 拒绝什么](#what-gen-refuses)） |
| 401 `The access token is not valid` | 令牌已过期、被撤销，或随旧密码一起消失：`./blog agent_token:list EMAIL`。有些代理服务器会去掉 `Authorization` 头 |
| 在 `/mcp` 得到 401 `An access token is required` | 客户端没有发送 `Authorization` 头。如果它的配置引用了一个变量，那么启动客户端的环境中没有设置该变量 |
| 403 `This Origin may not use the MCP server` | 客户端运行在网页中，而该网页的主机不在 `CYBERTRAIN_HOSTS` 中 |
| 启动时出现 `agent_path ("/mcp") is the path of the route ...` | 应用在该路径上有路由：用 `CYBERTRAIN_AGENT_PATH` 移动 MCP 服务器 |
| 到 `/session/new` 的 303，或写操作得到 403 `Invalid authenticity token` | 没有收到 `Authorization` 头，所以请求被当作浏览器的 |
| 403 `This action is not open to access tokens` | `resume_session` 缺少 `return resume_agent if agent_request?` 这一行：再次运行 `cybertrain generate agent_tokens` |
| 403 `Not allowed` | 某个 `before_action` 把令牌的主人重定向了。请在那里设置 `flash[:alert]` 说明原因 |
| 存在的动作却是 404 | 该动作不在 `agent:` 中；`destroy` 必须指明 |
| 写操作得到 415 | 请求缺少 `Content-Type: application/json` |
| 422 `The record was not saved` | 动作回应了成功，但它的记录表明什么也没有写入 |
| 422 `The record is still there` | `destroy` 回应了成功，但该行仍在表中：删除被拒绝了，或只是用 `update_columns` 做了标记 |
| 200，却什么也没变 | 动作用自己的重定向拒绝了（[在 before_action 中拒绝](#refuse-in-a-before_action)） |
