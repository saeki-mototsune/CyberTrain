---
description: "Let AI agents and other programs call your app's existing actions as one of its users: agent: true on a route, a token per program, MCP, OpenAPI and an audit log."
---
# AI agents and other programs

An AI agent, a script or another service can call the actions your application
already has, as one of its users. You mark a route with `agent: true`, a user
issues a token, and the program sends it with each request, over plain HTTP or
as an MCP client. This page covers the setup, what a program can send and what
it gets back, connecting an AI agent, the tokens, and the log of what programs
did.

## Setting it up

You need an application with the sign-in that `cybertrain generate
authentication` writes ([Authentication](authentication.md)). If yours has none,
add it first:

```shell terminal — blog/
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.4
cybertrain generate authentication
```

The example is a blog with a scaffold
of articles, whose `Article` requires a title and a body of ten characters or
more.

Agent access is the spin package
[cybertrain-agent](https://github.com/saeki-mototsune/cybertrain-agent). Add it
to the application and run the generator it brings:

```shell terminal — blog/
cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.4
cybertrain generate agent_tokens
```

Then open a resource to programs:

```ruby config/routes.rb (excerpt)
  resources :articles, agent: true
```

```shell terminal — blog/
cybertrain db migrate
cybertrain server
```

Sign in, open `/account/agent_tokens` (the account page links to it), give the
token a name and enter your password. The page shows the token once. Copy it,
and create an article with it:

```console terminal — any directory
$ export TOKEN=ctat_...
$ curl -i http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d '{"article":{"title":"From a program","body":"Written with a token."}}'
HTTP/1.1 201 Created
Location: /articles/1
Content-Type: application/json; charset=utf-8

{"id":1,"title":"From a program","body":"Written with a token."}
```

The scaffold's `create` answered a redirect, as it does for a browser, and the
framework turned that into the 201. The controller has not changed. To give
the same to Claude Code or another agent, see [Connecting an AI
agent](#connecting-an-ai-agent).

### What the generator writes

- Two tables, `agent_tokens` and `agent_events`, with their models.
- The page at `/account/agent_tokens`, its three routes at the top of
  `config/routes.rb` and a link to it on the account page; the tasks
  `agent_token:issue`, `:list`, `:revoke` and `:prune`.
- In your `Authentication` concern, one line in `resume_session` and the
  method `resume_agent`. They make the token's owner `@current_user`.
- In your `app/models/user.rb`, a callback that ends a user's tokens with the
  password. Comments in the accounts and passwords controllers and in
  `lib/tasks/user.rake` say so too.
- `require "cybertrain/agent"` in `bin/<app>.rb` and `bin/db.rb`
  ([Subsystems](how-it-works.md#subsystems)). `require "cybertrain"` and
  `require "cybertrain/mysql"` do not load it, so the line is needed beside
  them too.
- `require "cybertrain/generator/agent"` in `bin/gen.rb`, with which `spin run
  gen` writes `gen/agent.rb` from the routes that have `agent:`.
- Tests.

Run it again and nothing changes. A file you edited is left alone and its diff
printed, unless you give `--force`. When the concern or the `User` model has
no place for its lines, the command prints them and exits with 1: add them by
hand, since without them programs are refused, or tokens outlive a password.
It writes nothing when a controller of yours defines `agent_request?` or
`agent_user_id`, which the framework's controllers have: rename yours first.

## What a program can call

Nothing, until a route says so. `agent:` is an option of `resources` and
`resource`:

```ruby config/routes.rb (excerpt)
  resources :articles, agent: true                                 # index, show, create, update
  resources :tags,     agent: [:index, :show]                      # these two
  resources :drafts,   agent: [:index, :show, :update, :destroy]   # a delete only when it is named
```

Each action opened this way is a *tool* with a name, which agents, the log and
the OpenAPI document use:

| Action | Request | Tool |
| --- | --- | --- |
| `index` | `GET /articles` | `articles_list` |
| `show` | `GET /articles/1` | `articles_get` |
| `create` | `POST /articles` | `articles_create` |
| `update` | `PATCH /articles/1` (or `PUT`) | `articles_update` |
| `destroy` | `DELETE /articles/1` | `articles_delete` |

A namespace, or the `as:` of a `scope`, goes in front: `admin_articles_list`.
A nested resource does not take over its parent's `agent:`. Give it its own;
its tools are named after itself (`comments_list`).

A request with a token gets a 404 from everything else in the application:

<!-- list: points -->
- an action that no `agent:` names. `agent: true` leaves `destroy` out;
- the forms, `new` and `edit`: naming one is an error;
- routes drawn with `get`, `post`, `member` or `collection`, which have no
  `agent:`;
- the tokens' own page, so that a program cannot issue itself a token;
- files in `public/`, the health check and the realtime endpoint.

### Who the program is

The program acts as the owner of the token. Every `before_action` runs as it
does for that user's browser, with the same `@current_user`:
`require_authentication`, `require_admin` and your own. Callbacks, validations
and `rate_limit` run too. There is no second set of rules to keep in step.

The browser's session plays no part. A cookie sent along with a token is
ignored, the action sees an empty session, and the cookies it sets are
dropped. That is also why there is no CSRF check. In a controller,
`agent_request?` tells the two kinds of request apart.

## What a program can send

A write takes a JSON body with `Content-Type: application/json`, in the shape
your form sends: `{"article": {"title": "..."}}`. `spin run gen` reads the
names from the action's `permit` or `expect`, and the types from the table:

```ruby app/controllers/articles_controller.rb (excerpt)
  def article_params
    params.expect(article: [:title, :body])
  end
```

Before the action runs, the arguments are checked. A value of the wrong type,
a name that is not permitted, and `null` are refused:

```console terminal — any directory
$ curl http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" -d '{"article":{"title":5,"author":"x"}}'
{"error":"title must be a string; author is not an argument of this tool","errors":{"title":["must be a string"],"author":["is not an argument of this tool"]}}
```

<!-- list: points -->
- To clear a column that may be NULL, send an empty string, as a form does.
- Nested records are a list (`"comments_attributes": [{"body": "..."}]`) for a
  `has_many`, an object for a `has_one`. An empty list changes nothing.
- A nested `_destroy`, or a list of ids that would delete the records it
  leaves out, is an argument only when the resource's `:destroy` is open as
  well.
- An attached file cannot be sent. It is left out of the arguments.
- A name that is left out does not reach the action. An action written for a
  full form may read that as empty (a list of member ids, a checkbox), so a
  program that updates one field can clear another.

Whether a value is present and long enough stays with the model, and so do its
messages.

### The arguments of a list

`index` takes what its own body reads as `params[:name]`, `params["name"]`,
`params.fetch(:name)` or `params.expect(:name)`, and `page` when it calls
`params.page_number`. All are optional strings in the query (`GET
/articles?page=2`). Any other name is a 422, so a misspelt filter is not
silently ignored.

Only those spellings are found. A filter read with `params.permit(:q)`, or in a
private method, is unknown to gen, and a program that sends it gets the 422:
read it as `params[:q]` in the action.

A `params[:name]` in `create` or `update` is not found this way. Put the name
in a `permit`, or the program cannot send it.

### What gen refuses

gen reads the `permit` in the action, or in a method the action calls. It
never guesses. When it cannot tell which names an action takes, it stops with
the file and the line:

```text
app/controllers/articles_controller.rb:58: permit is given a constant (FIELDS); gen reads literal names, key: :name, key: [] and key: [...]
```

Only the actions opened with `agent:` are read. These are the usual cases:

| gen finds | Write instead |
| --- | --- |
| `permit!` | the names: `permit(:title, :body)` |
| `permit(FIELDS)`, `permit(*FIELDS)` | the names, written out |
| `permit(:title, :body).except(:body)`, or `slice` and the like | a `permit` of what the action takes |
| a `permit` under an `if`, or after `&&` | one `permit` for everyone, and a `before_action` that refuses |
| two `permit`s in one action that differ | one list |
| a list of records that is not a `has_many`'s, `meta: [[:source]]` | `meta: [:source]`, for one object |
| a value read by hand, `params[:article][:title]` | the name in the `permit`, and the value from what it answers |
| `params` handed whole to another object, with no `permit` in sight | `params.expect(article: [...])`, and pass that |
| a permitted name that the path has too (`:id`) | leave it out of the `permit` |
| a `permit` in a `before_action`, or two methods away | in the action, or in a method it calls itself |

An action that cannot be written so stays closed: leave it out of `agent:`.

gen also stops at an `agent:` route when `bin/gen.rb` lacks the package's line,
and at that line when the application does not have the package. Nothing is
written then, and each message has the command that adds the package:

```text
config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, from the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.4)
bin/gen.rb: require "cybertrain/generator/agent" needs the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.4)
```

The second comes from `cybertrain gen` and `cybertrain check`. `spin run gen`
compiles `bin/gen.rb` first, and the compiler stops with `cannot load such file
-- cybertrain/generator/agent`.

## What a program gets back

An action written for a browser answers with redirects and pages. The
framework reads what happened, in the action and in its record, and answers
with a status and JSON:

| What happened | Answer |
| --- | --- |
| The action rendered JSON of its own | That JSON, with its status |
| `index` or `show` has no JSON | 200 and the page as HTML, without the layout |
| `create` saved the record | 201 with the `id` and the columns that were sent, and `Location` |
| `update` saved the record | 200 with the `id` and the columns that were sent |
| `create` or `update` finished without JSON, and its record is not in `@article` | 200 with a `message`: nothing confirms the save |
| A write has no format for a program (only `format.turbo_stream`), and its record does not show a save | 406 with an `error`: it may have saved its changes |
| `destroy` deleted the record | 204 |
| The arguments were refused, the record has errors, was not saved or is still there after `destroy`, or the action set `flash[:alert]` | 422 |
| A `before_action` redirected | 403, with the `flash[:alert]` as the message |
| A `before_action` answered 403 or 404 | The same status |
| No tool answers the request | 404 |
| A `rate_limit` was reached, also one that redirects, or a limit of the token | 429 with `Retry-After` |
| A `ctat_` token that is not valid | 401 with `WWW-Authenticate` |
| The body is not JSON | 400, or 415 for another `Content-Type` |
| The action raised | 500, reported like any other ([Error reporting](logs-and-errors.md#error-reporting)) |

A `destroy` that only marks the record as deleted is a 204 when it goes
through `save` or `update`. After `update_columns` or `update_all` the answer
is 422 `The record is still there`.

A request without a token is a browser's, as before: a public page answers
200, a page behind the sign-in 303 to `/session/new`, and a write 403 `Invalid
authenticity token`.

A failure says what went wrong in `error`. When it concerns single arguments,
`errors` has their messages:

```json
{"error":"Title can't be blank; Body is too short (minimum is 10 characters)","errors":{"title":["can't be blank"],"body":["is too short (minimum is 10 characters)"]}}
```

### Answer reads with JSON

An agent can read the HTML of a page, but a program wants fields. Add
`format.json` to `index` and `show`:

```ruby app/controllers/articles_controller.rb (excerpt)
  def index
    @articles = Article.all.to_a
    respond_to do |format|
      format.html
      format.json { render json: @articles.map(&:as_json) }
    end
  end
```

The framework does not pick the columns for you: a column someone may write is
not always one they may read. `as_json(only: [...])` picks them ([Formats and
respond_to](requests.md#formats-and-respond_to)).

### Refuse in a before_action

A redirect from the action's own body is how a success looks. An action that
refuses that way, with no message, is reported as done:

```ruby app/controllers/articles_controller.rb (excerpt)
  def update
    return redirect_to(articles_path) if @article.title == "Locked"   # a program gets 200
```

Refuse in a `before_action`. A redirect there is a 403:

```ruby app/controllers/articles_controller.rb (excerpt)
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

In the action itself, `flash[:alert]` before the redirect is enough: that is a
422 with its text.

The record is found by its name: `@article` in `ArticlesController`, or the
name the `permit` is under. When an action keeps its record elsewhere, its
errors cannot be read and nothing shows whether it saved. The answer is a 200
that says so, and the log has `unconfirmed`:

```json
{"message":"The action finished, but its record could not be read: nothing confirms that it was saved."}
```

Keep the record in `@article`, as the scaffold does.

## Connecting an AI agent

Claude Code, Cursor, Copilot in VS Code and other agents call tools over the
Model Context Protocol (MCP). An application with `agent:` routes answers it
at `/mcp`, in the same binary, with the [tools](#what-a-program-can-call)
those routes open. The agent needs the address and a token:

```console terminal — any directory
$ export BLOG_TOKEN=ctat_...
$ claude mcp add --transport http blog http://127.0.0.1:3000/mcp \
    --header "Authorization: Bearer $BLOG_TOKEN"
$ claude mcp list
Checking MCP server health…

blog: http://127.0.0.1:3000/mcp (HTTP) - √ Connected
```

Ask for something in plain words, such as "write an article about our new
office", and Claude Code calls `articles_create`. The shell puts the token
itself into that command, and Claude Code keeps it in its settings in your
home directory. The other clients below read it from the environment.

### Other clients

Cursor reads `~/.cursor/mcp.json`, or `.cursor/mcp.json` in a project:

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

Copilot in VS Code reads `~/.copilot/mcp-config.json`, or `.mcp.json` at the
root of a workspace. `.vscode/mcp.json` has another format and belongs to an
older kind of session.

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

Both editors see the variable only when it was set before they started. Never
commit a token itself.

A program of your own can use an official SDK. This is the TypeScript one, `npm
install @modelcontextprotocol/client@2.6.0`:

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

The package's own tests call an application with this SDK, and Claude Code has
been tried by hand. The formats for Cursor and VS Code come from their
documentation in December 2026.

### What the agent sees

<!-- list: points -->
- The arguments stand side by side, without the level a form has: `{"id": 1,
  "title": "..."}`.
- An answer in JSON comes as fields and as text, a list under its name:
  `{"articles": [...]}`. A page without JSON is its HTML, cut after 40,000
  characters, so [answer reads with JSON](#answer-reads-with-json).
- What is a 403, 404 or 422 for other programs is a result marked as an
  error, with a text the agent can act on.
- Each tool says whether it only reads and whether it destroys something. An
  update counts as destroying, since the old value is gone. Many clients ask
  before such a call.
- The list has every tool, also those a `before_action` refuses to the
  token's owner.

```text
The call was refused. Correct this and call again:
title: can't be blank
body: is too short (minimum is 10 characters)
```

The address takes `POST` only. It speaks the protocol's versions 2026-07-28,
2025-11-25 and 2025-06-18, with a JSON answer to each request and no event
stream.

### Clients that cannot connect

<!-- list: points -->
- **ChatGPT** signs in with OAuth or not at all, and takes no fixed token.
- **claude.ai, Claude Desktop and the mobile apps** add a server through
  OAuth. A fixed header is a beta for some organizations, and it is one token
  for all members, so the log would name the same user for everyone.
- **A web page** sends an `Origin`. It is accepted only while the
  host check is on (in development, and wherever
  [`CYBERTRAIN_HOSTS`](requests.md#content-security-policy-force_ssl-and-hosts)
  is set), and only for a host in that variable or for `localhost`,
  `127.0.0.1` and `[::1]`; otherwise the answer is a 403. There are no CORS
  headers either, so the page has to come from the application itself.
  The variable turns on the host check for the whole application: name every
  host it is reached under. Agents outside a browser send no `Origin` and need
  none of this.

## Tokens

A token is `ctat_` and 32 characters. The database keeps its SHA-256 digest,
so a lost token cannot be shown again: revoke it and issue another. Give each
program its own token, and it can be revoked alone.

```shell terminal — production host
./blog agent_token:issue ann@example.com "nightly report" 30   # 90 days without a number; the token is the last line
./blog agent_token:list ann@example.com
./blog agent_token:revoke 1
```

`list` prints a line per token, with the id that `revoke` takes:

```text
1 ctat_jTJ3... expires 2027-03-25, last used never: laptop
```

A user does the same at `/account/agent_tokens`, where a token works for 30,
90 or 365 days and issuing one asks for the current password. The tasks ask
for none: whoever can run them already has the database.

### When a token stops working

<!-- list: points -->
- Its days are over, or it was revoked.
- The user's password changed: on the account page, by a reset, with `./blog
  user EMAIL`, or by any other `save` of a new password. All of the user's
  tokens go. Only `update_columns` and `update_all`, which skip callbacks,
  leave them.
- The user was deleted.
- With `--confirmable`, the user has not confirmed the address.

A lockout ends no token, as it ends no session that is open: it only refuses
new sign-ins.

A request with a `ctat_` token that is not valid is a 401. It never falls back
to the browser's session or to a visitor. A bearer token of another kind goes
to the application as before, so `authenticate_with_http_token` keeps working
([HTTP token authentication](requests.md#parameterised-headers)).

## The log of calls

Every call of an action with a valid token leaves a row in `agent_events`,
whether it succeeded or was refused:

| Column | Holds |
| --- | --- |
| `agent_token_id`, `token_name`, `user_id` | whose call it was |
| `tool_name`, `tool_route`, `record_key` | `articles_update`, `PATCH /articles/:id` and the record's id |
| `argument_names` | the names that were sent, such as `id title`; never the values |
| `result`, `status` | `success`, `unconfirmed`, `invalid`, `refused`, `limited`, `redirected` or `error`, and the HTTP status |
| `request_id`, `ip_address` | to find the request in the [log](logs-and-errors.md#request-ids) |
| `created_at`, `finished_at` | when it started and ended |

`AgentEvent` is an ordinary model: `AgentEvent.where(user_id:
user.id).order(id: :desc)` lists what programs did for a user.

A write gets its row before the action runs. If the row cannot be written, the
write is refused with a 503. A row outlives its token and its user. Requests
with an invalid token, those past the limit of the token, those for
`/openapi.json` and an agent's request for the list of tools leave no row.

The table grows with every call, so prune it now and then:

```console terminal — production host
$ ./blog agent_token:prune 180
deleted 0 agent events older than 180 days
```

## The OpenAPI document

`GET /openapi.json` describes the tools as OpenAPI 3.1: each path, its
arguments with their types and the limits of your validations, and the
answers. Client generators read it, and so do agents.

```console terminal — any directory
$ curl -s http://127.0.0.1:3000/openapi.json -H "Authorization: Bearer $TOKEN"
```

The body of `articles_create` in it, for a title of at most 100 characters:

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

Rules that JSON Schema has no word for (`uniqueness`, a `format:` with a
Regexp, a rule with an `if:`) are written out in the `description`. When a
model has a `before_validation` callback, which may fill in what is missing,
no argument is `required`.

The document needs a valid token, because it lists the routes of an admin area
too. Without a token, a route or a file of your own at that path answers as
before; if there is none, the answer is 401. It shows every tool to every
token, also those whose `before_action` would refuse the owner.

## Settings

| Variable | Attribute | Default |
| --- | --- | --- |
| `CYBERTRAIN_AGENT_RATE_LIMIT` | `agent_rate_limit` | `60` requests a minute per token |
| `CYBERTRAIN_AGENT_FAILURE_LIMIT` | `agent_failure_limit` | `20` requests a minute with an invalid token per client address. After that a valid token from the address waits too |
| `CYBERTRAIN_OPENAPI_PATH` | `openapi_path` | `"/openapi.json"`; an empty value turns the document off |
| `CYBERTRAIN_AGENT_PATH` | `agent_path` | `"/mcp"`; an empty value turns the MCP server off. A route of your own at the path stops the boot |

`0` turns a limit off. The `rate_limit` of a controller counts as well, for
programs and browsers alike. Behind a proxy, set the [trusted
proxies](requests.md#rate-limiting-and-the-client-address), or all clients
count as one address.

A token is as good as the password of its user for everything `agent:` opens,
so serve the application over https.

### What it does not do

<!-- list: points -->
- There are no read-only tokens. A token can do what its owner can, within the
  tools.
- Actions of your own, such as `POST /articles/1/publish`, cannot be opened.
  An `update` of a column can take their place.
- There are no bulk operations and no uploads.
- An action that streams its answer is a 406.
- There is no OAuth: a service that connects only by OAuth cannot use these
  tokens ([Clients that cannot connect](#clients-that-cannot-connect)).
- The MCP server has tools only: no resources, prompts or notifications.
- Reads go to the primary database, also with
  [replicas](models.md#read-replicas).

## Troubleshooting

| You see | Look at |
| --- | --- |
| `config/routes.rb: agent: needs access tokens; run cybertrain generate agent_tokens` | The generator has not run, or `app/models/agent_token.rb` or `agent_event.rb` is gone |
| `config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, ...` | The package or its line is missing ([What gen refuses](#what-gen-refuses)) |
| 401 `The access token is not valid` | The token expired, was revoked or went with an old password: `./blog agent_token:list EMAIL`. Some proxies drop the `Authorization` header |
| 401 `An access token is required` at `/mcp` | The client sent no `Authorization` header. When its configuration names a variable, the variable was not set where the client started |
| 403 `This Origin may not use the MCP server` | The client runs in a web page whose host is not in `CYBERTRAIN_HOSTS` |
| `agent_path ("/mcp") is the path of the route ...` at boot | The application has a route there: move the MCP server with `CYBERTRAIN_AGENT_PATH` |
| A 303 to `/session/new`, or a 403 `Invalid authenticity token` on a write | No `Authorization` header arrived, so the request was a browser's |
| 403 `This action is not open to access tokens` | `resume_session` lacks the line `return resume_agent if agent_request?`: run `cybertrain generate agent_tokens` again |
| 403 `Not allowed` | A `before_action` redirected the token's owner. Set `flash[:alert]` there to say why |
| 404 for an action that exists | The action is not in `agent:`; `destroy` has to be named |
| 415 on a write | The request lacks `Content-Type: application/json` |
| 422 `The record was not saved` | The action answered a success, but its record shows that nothing was written |
| 422 `The record is still there` | `destroy` answered a success, but the row is still in the table: the delete was refused, or marked with `update_columns` |
| 200, and nothing changed | The action refused with a redirect of its own ([Refuse in a before_action](#refuse-in-a-before_action)) |
