---
description: "AI エージェントなどのプログラムが、アプリの既存のアクションをユーザーとして呼べるようにします。ルートの agent: true、プログラムごとのトークン、MCP、OpenAPI、監査ログ。"
source_sha256: 596d01f04dc2dafc12f4c6f2702dc71bd016ee78ae1e2c5910dc6c5e5c4fabf8
---
# AI エージェントとほかのプログラム

AI エージェント、スクリプト、ほかのサービスは、アプリケーションがすでに持つアクションを、そのユーザーの一人として呼び出せます。ルートに `agent: true` を付け、ユーザーがトークンを発行し、プログラムはそれをリクエストごとに、普通の HTTP で、または MCP クライアントとして送ります。このページでは、準備のしかた、プログラムが送れるものと受け取るもの、AI エージェントのつなぎ方、トークン、プログラムが行ったことの記録を説明します。

## 準備する

`cybertrain generate authentication` が書き出すサインイン（[認証](authentication.md)）のあるアプリケーションが必要です。まだなければ、先に追加します：

```shell ターミナル — blog/
cybertrain spin add cybertrain-authentication --git https://github.com/saeki-mototsune/cybertrain-authentication --ref v0.1.2
cybertrain generate authentication
```

例は記事のスキャフォールドを持つブログで、`Article` にはタイトルと 10 文字以上の本文が必須です。

エージェントのアクセスは spin のパッケージ [cybertrain-agent](https://github.com/saeki-mototsune/cybertrain-agent) です。アプリケーションに追加して、付属のジェネレーターを実行します：

```shell ターミナル — blog/
cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.2
cybertrain generate agent_tokens
```

次に、リソースをプログラムに開きます：

```ruby config/routes.rb （抜粋）
  resources :articles, agent: true
```

```shell ターミナル — blog/
cybertrain db migrate
cybertrain server
```

サインインして `/account/agent_tokens` を開き（アカウントページからリンクがあります）、トークンに名前を付けてパスワードを入力します。トークンが表示されるのは一度だけです。コピーして、それで記事を作ります：

```console ターミナル — 任意のディレクトリ
$ export TOKEN=ctat_...
$ curl -i http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d '{"article":{"title":"From a program","body":"Written with a token."}}'
HTTP/1.1 201 Created
Location: /articles/1
Content-Type: application/json; charset=utf-8

{"id":1,"title":"From a program","body":"Written with a token."}
```

スキャフォールドの `create` は、ブラウザーに対するときと同じくリダイレクトで答えました。それをフレームワークが 201 に変えています。コントローラーは変わっていません。同じことを Claude Code などのエージェントにさせるには、[AI エージェントをつなぐ](#connecting-an-ai-agent)を見てください。

### ジェネレーターが書き出すもの

- `agent_tokens` と `agent_events` の 2 つのテーブルと、そのモデル。
- `/account/agent_tokens` のページ、`config/routes.rb` の先頭に入るその 3 つのルート、アカウントページからのリンク。それと、タスク `agent_token:issue`、`:list`、`:revoke`、`:prune`。
- あなたの `Authentication` コンサーンに、`resume_session` の 1 行とメソッド `resume_agent`。トークンの持ち主を `@current_user` にします。
- あなたの `app/models/user.rb` に、コールバック。パスワードが変わると、そのユーザーのトークンを終わらせます。アカウントとパスワードのコントローラー、`lib/tasks/user.rake` のコメントにも、そのことが書かれます。
- `bin/<app>.rb` と `bin/db.rb` の `require "cybertrain/agent"`（[サブシステム](how-it-works.md#subsystems)）。`require "cybertrain"` と `require "cybertrain/mysql"` はこれを読み込まないので、それらがあってもこの行は必要です。
- `bin/gen.rb` の `require "cybertrain/generator/agent"`。これがあると、`spin run gen` は `agent:` の付いたルートから `gen/agent.rb` を書き出します。
- テスト。

もう一度実行しても何も変わりません。編集したファイルはそのまま残り、差分が表示されます。`--force` を付けると上書きします。コンサーンや `User` モデルに行を入れる場所がないときは、その行を表示して 1 で終了します。手で書き足してください。なければ、プログラムが拒否されるか、パスワードを変えてもトークンが残ります。あなたのコントローラーが `agent_request?` か `agent_user_id` を定義しているときは、何も書き出しません。フレームワークのコントローラーが持つ名前なので、先に自分のほうの名前を変えてください。

## プログラムが呼び出せるもの

ルートで指定するまで、何も呼び出せません。`agent:` は `resources` と `resource` のオプションです：

```ruby config/routes.rb （抜粋）
  resources :articles, agent: true                                 # index, show, create, update
  resources :tags,     agent: [:index, :show]                      # この 2 つ
  resources :drafts,   agent: [:index, :show, :update, :destroy]   # 削除は指定したときだけ
```

こうして開いたアクションは、それぞれ名前を持つ*ツール*になります。名前はエージェント、記録、OpenAPI 文書で使われます：

| アクション | リクエスト | ツール |
| --- | --- | --- |
| `index` | `GET /articles` | `articles_list` |
| `show` | `GET /articles/1` | `articles_get` |
| `create` | `POST /articles` | `articles_create` |
| `update` | `PATCH /articles/1`（または `PUT`） | `articles_update` |
| `destroy` | `DELETE /articles/1` | `articles_delete` |

名前空間や `scope` の `as:` は前に付きます：`admin_articles_list`。ネストしたリソースは、親の `agent:` を引き継ぎません。自分の `agent:` を付けてください。ツールの名前はそのリソースのものになります（`comments_list`）。

トークン付きのリクエストは、アプリケーションのほかの部分からはすべて 404 を受け取ります：

<!-- list: points -->
- `agent:` で指定していないアクション。`agent: true` に `destroy` は含まれません；
- フォームの `new` と `edit`。指定するとエラーです；
- `get`、`post`、`member`、`collection` で書いたルート。`agent:` はありません；
- トークンのページ。プログラムが自分でトークンを発行することはできません；
- `public/` のファイル、ヘルスチェック、リアルタイムのエンドポイント。

### プログラムは誰として動くか

プログラムはトークンの持ち主として動きます。`before_action` は、そのユーザーのブラウザーに対するときと同じように、同じ `@current_user` ですべて実行されます：`require_authentication`、`require_admin`、そして自作のものもです。コールバック、バリデーション、`rate_limit` も働きます。そろえておくべき別の規則はありません。

ブラウザーのセッションは関係しません。トークンと一緒に送られた cookie は無視され、アクションから見えるセッションは空で、アクションが設定した cookie は捨てられます。CSRF のチェックがないのもこのためです。コントローラーでは、`agent_request?` で 2 種類のリクエストを見分けられます。

## プログラムが送れるもの

書き込みは `Content-Type: application/json` の JSON の本文で、フォームが送るものと同じ形です：`{"article": {"title": "..."}}`。`spin run gen` は、名前をアクションの `permit` か `expect` から、型をテーブルから読み取ります：

```ruby app/controllers/articles_controller.rb （抜粋）
  def article_params
    params.expect(article: [:title, :body])
  end
```

引数はアクションが動く前に確かめられます。型の違う値、許可されていない名前、`null` は拒否されます：

```console ターミナル — 任意のディレクトリ
$ curl http://127.0.0.1:3000/articles -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" -d '{"article":{"title":5,"author":"x"}}'
{"error":"title must be a string; author is not an argument of this tool","errors":{"title":["must be a string"],"author":["is not an argument of this tool"]}}
```

<!-- list: points -->
- NULL になれるカラムを空にするには、フォームと同じく空文字列を送ります。
- ネストしたレコードは、`has_many` ではリスト（`"comments_attributes": [{"body": "..."}]`）、`has_one` ではオブジェクトです。空のリストは何も変えません。
- ネストした `_destroy` と、含まれないレコードを削除する id のリストは、そのリソースの `:destroy` も開いているときだけ引数になります。
- 添付ファイルは送れません。引数にも含まれません。
- 送らなかった名前は、アクションに届きません。フォーム全体を前提に書いたアクションは、それを空と読むことがあります（メンバーの id のリスト、チェックボックス）。1 つのフィールドを更新するプログラムが、ほかのフィールドを空にしてしまう場合があります。

値があるか、長さが足りるかは、これまでどおりモデルが決め、メッセージもモデルのものです。

### 一覧の引数

`index` が受け取るのは、その本体が `params[:name]`、`params["name"]`、`params.fetch(:name)`、`params.expect(:name)` のどれかで読むものと、`params.page_number` を呼ぶ場合の `page` です。どれもクエリの省略可能な文字列です（`GET /articles?page=2`）。ほかの名前は 422 になるので、つづりを間違えた絞り込みが黙って無視されることはありません。

見つかるのはこれらの書き方だけです。`params.permit(:q)` や、private メソッドの中で読む絞り込みは gen に分からず、それを送るプログラムは 422 を受け取ります。アクションの中で `params[:q]` と読んでください。

`create` と `update` の中の `params[:name]` は、こうしては見つかりません。その名前を `permit` に入れてください。入れなければ、プログラムは送れません。

### gen が拒否するもの

gen は、アクションか、アクションが呼ぶメソッドの中の `permit` を読みます。推測はしません。アクションがどの名前を受け取るか分からないときは、ファイルと行を示して止まります：

```text
app/controllers/articles_controller.rb:58: permit is given a constant (FIELDS); gen reads literal names, key: :name, key: [] and key: [...]
```

読まれるのは `agent:` で開いたアクションだけです。よくあるものは次のとおりです：

| gen が見つけたもの | 代わりに書くもの |
| --- | --- |
| `permit!` | 名前：`permit(:title, :body)` |
| `permit(FIELDS)`、`permit(*FIELDS)` | 名前をそのまま並べる |
| `permit(:title, :body).except(:body)`、`slice` など | アクションが受け取るものだけの `permit` |
| `if` の中や `&&` の後の `permit` | 全員に同じ `permit` を 1 つと、拒否する `before_action` |
| 1 つのアクションにある、内容の違う 2 つの `permit` | 1 つのリスト |
| `has_many` のものではないレコードのリスト、`meta: [[:source]]` | オブジェクト 1 つなら `meta: [:source]` |
| 手で読んだ値、`params[:article][:title]` | その名前を `permit` に入れ、値は `permit` が返すものから読む |
| `permit` が見当たらないまま、ほかのオブジェクトに丸ごと渡される `params` | `params.expect(article: [...])` と書き、それを渡す |
| パスにもある名前（`:id`）の許可 | `permit` から外す |
| `before_action` の中や、2 段先のメソッドの `permit` | アクションの中か、アクションが直接呼ぶメソッドの中 |

このように書けないアクションは閉じたままにします：`agent:` に入れないでください。

`agent:` の付いたルートがあるのに `bin/gen.rb` にパッケージの行がないときと、その行があるのにアプリケーションにパッケージがないときも、gen は止まります。このときは何も書き出しません。どちらのメッセージにも、パッケージを追加するコマンドが入っています：

```text
config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, from the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.2)
bin/gen.rb: require "cybertrain/generator/agent" needs the package cybertrain-agent (cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.2)
```

2 つ目を表示するのは `cybertrain gen` と `cybertrain check` です。`spin run gen` は先に `bin/gen.rb` をコンパイルするので、コンパイラーが `cannot load such file -- cybertrain/generator/agent` で止まります。

## プログラムが受け取るもの

ブラウザー向けに書いたアクションは、リダイレクトとページで答えます。フレームワークはアクションとそのレコードに起きたことを読み取り、ステータスと JSON で答えます：

| 起きたこと | 応答 |
| --- | --- |
| アクションが自分で JSON を返した | その JSON とステータス |
| `index` か `show` に JSON がない | 200 と、レイアウトを除いた HTML のページ |
| `create` がレコードを保存した | 201 と、`id` と送られたカラム、`Location` |
| `update` がレコードを保存した | 200 と、`id` と送られたカラム |
| `create` か `update` が JSON なしで終わり、レコードが `@article` にない | 200 と `message`：保存を確かめるものがない |
| 書き込みにプログラム向けの形式がなく（`format.turbo_stream` だけ）、レコードからも保存が分からない | 406 と `error`：変更は保存されたかもしれない |
| `destroy` がレコードを削除した | 204 |
| 引数が拒否された、レコードにエラーがある、保存されなかった、`destroy` の後も残っている、またはアクションが `flash[:alert]` を設定した | 422 |
| `before_action` がリダイレクトした | 403。メッセージは `flash[:alert]` |
| `before_action` が 403 か 404 を返した | 同じステータス |
| リクエストに答えるツールがない | 404 |
| `rate_limit`（リダイレクトするものも）か、トークンの上限に達した | 429 と `Retry-After` |
| `ctat_` トークンが無効 | 401 と `WWW-Authenticate` |
| 本文が JSON でない | 400。`Content-Type` が違えば 415 |
| アクションが例外を起こした | 500。ほかの例外と同じく報告されます（[エラー報告](logs-and-errors.md#error-reporting)） |

レコードに削除済みの印を付けるだけの `destroy` は、`save` か `update` を通せば 204 になります。`update_columns` や `update_all` では 422 `The record is still there` です。

トークンのないリクエストは、これまでどおりブラウザーのものとして扱われます。公開のページは 200、サインインの必要なページは `/session/new` への 303、書き込みは 403 `Invalid authenticity token` です。

失敗の応答は、何が悪かったかを `error` で伝えます。個々の引数についてのものなら、`errors` にそのメッセージがあります：

```json
{"error":"Title can't be blank; Body is too short (minimum is 10 characters)","errors":{"title":["can't be blank"],"body":["is too short (minimum is 10 characters)"]}}
```

### 読み取りには JSON で答える

エージェントはページの HTML も読めますが、プログラムにはフィールドが必要です。`index` と `show` に `format.json` を加えてください：

```ruby app/controllers/articles_controller.rb （抜粋）
  def index
    @articles = Article.all.to_a
    respond_to do |format|
      format.html
      format.json { render json: @articles.map(&:as_json) }
    end
  end
```

フレームワークがカラムを選ぶことはありません。書いてよいカラムが、いつも読んでよいカラムとは限らないからです。選ぶには `as_json(only: [...])` を使います（[フォーマットと respond_to](requests.md#formats-and-respond_to)）。

### 拒否は before_action で

アクションの本体からのリダイレクトは、成功したときの形です。メッセージもなくこの形で拒否するアクションは、成功したものとして報告されます：

```ruby app/controllers/articles_controller.rb （抜粋）
  def update
    return redirect_to(articles_path) if @article.title == "Locked"   # プログラムには 200
```

`before_action` で拒否してください。そこでのリダイレクトは 403 になります：

```ruby app/controllers/articles_controller.rb （抜粋）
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

アクションの中では、リダイレクトの前に `flash[:alert]` を設定すれば足ります。そのテキストの付いた 422 になります。

レコードは名前で探します：`ArticlesController` なら `@article`、または `permit` のキーの名前です。アクションがレコードをほかの名前で持つと、そのエラーは読み取れず、保存されたかどうかも分かりません。応答はそれを伝える 200 になり、記録には `unconfirmed` と残ります：

```json
{"message":"The action finished, but its record could not be read: nothing confirms that it was saved."}
```

スキャフォールドと同じく、レコードは `@article` に入れてください。

## AI エージェントをつなぐ

Claude Code、Cursor、VS Code の Copilot などのエージェントは、Model Context Protocol（MCP）でツールを呼び出します。`agent:` の付いたルートがあるアプリケーションは、同じバイナリのまま `/mcp` でこれに応え、そのルートが開いた[ツール](#what-a-program-can-call)を提供します。エージェントに渡すのは、アドレスとトークンです：

```console ターミナル — 任意のディレクトリ
$ export BLOG_TOKEN=ctat_...
$ claude mcp add --transport http blog http://127.0.0.1:3000/mcp \
    --header "Authorization: Bearer $BLOG_TOKEN"
$ claude mcp list
Checking MCP server health…

blog: http://127.0.0.1:3000/mcp (HTTP) - √ Connected
```

あとは「新しいオフィスについて記事を書いて」のように普通の言葉で頼めば、Claude Code が `articles_create` を呼び出します。このコマンドにはシェルがトークンそのものを埋め込み、Claude Code はそれをホームディレクトリの設定に保存します。次に挙げるほかのクライアントは、トークンを環境変数から読みます。

### ほかのクライアント

Cursor は `~/.cursor/mcp.json`、またはプロジェクトの `.cursor/mcp.json` を読みます：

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

VS Code の Copilot は `~/.copilot/mcp-config.json`、またはワークスペース直下の `.mcp.json` を読みます。`.vscode/mcp.json` は書式が違い、古い種類のセッションのためのものです。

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

どちらのエディターも、起動する前に設定された変数しか読めません。トークンそのものは決してコミットしないでください。

自作のプログラムからは公式の SDK を使えます。これは TypeScript のもので、`npm install @modelcontextprotocol/client@2.6.0` で入ります：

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

パッケージ自身のテストはこの SDK でアプリケーションを呼び出していて、Claude Code は手作業で接続を確かめました。Cursor と VS Code の書式は、2026 年 12 月時点のそれぞれのドキュメントによるものです。

### エージェントから見えるもの

<!-- list: points -->
- 引数は、フォームにある階層を省いて並べます：`{"id": 1, "title": "..."}`。
- JSON の応答は、フィールドとテキストの両方で届きます。一覧は名前の下に入ります：`{"articles": [...]}`。JSON のないページは HTML のまま届き、40,000 文字で切られるので、[読み取りには JSON で答えて](#answer-reads-with-json)ください。
- ほかのプログラムなら 403、404、422 になるものは、エラーの印が付いた結果として届きます。エージェントが次の手を決められる文章が付きます。
- どのツールも、読み取るだけか、何かを壊すかを示します。更新は、元の値が失われるので壊すほうに入ります。そうした呼び出しの前に確認を求めるクライアントは多くあります。
- 一覧にはすべてのツールが並びます。`before_action` がトークンの持ち主を拒否するツールも同じです。

```text
The call was refused. Correct this and call again:
title: can't be blank
body: is too short (minimum is 10 characters)
```

このアドレスが受け付けるのは `POST` だけです。プロトコルの版は 2026-07-28、2025-11-25、2025-06-18 に対応し、リクエストごとに 1 つの JSON で答えます。イベントストリームはありません。

### 接続できないクライアント

<!-- list: points -->
- **ChatGPT** の認証は OAuth か、認証なしかのどちらかで、固定のトークンを受け付けません。
- **claude.ai、Claude Desktop、モバイルアプリ**は OAuth でサーバーを追加します。固定のヘッダーは一部の組織向けのベータで、全員が 1 つのトークンを共有するため、誰が使っても記録には同じユーザーが残ります。
- **ウェブページ**は `Origin` を送ります。受け付けるのは、ホストの検査が働いているとき（開発環境と、[`CYBERTRAIN_HOSTS`](requests.md#content-security-policy-force_ssl-and-hosts) を設定した環境）に、この変数にあるホストか `localhost`、`127.0.0.1`、`[::1]` から来たものだけで、それ以外は 403 です。CORS ヘッダーも返さないので、ページはアプリケーション自身が配信するものに限られます。この変数を設定するとアプリケーション全体でホストの検査が始まるため、使われるホスト名をすべて書いてください。ブラウザーの外で動くエージェントは `Origin` を送らないので、どれも必要ありません。

## トークン

トークンは `ctat_` と 32 文字です。データベースにあるのはその SHA-256 ダイジェストだけなので、なくしたトークンをもう一度表示することはできません。失効させて、新しく発行してください。プログラムごとに別のトークンを使えば、1 つだけを失効させられます。

```shell ターミナル — 本番ホスト
./blog agent_token:issue ann@example.com "nightly report" 30   # 日数を書かなければ 90 日。トークンは最後の行
./blog agent_token:list ann@example.com
./blog agent_token:revoke 1
```

`list` はトークンごとに 1 行を出力します。先頭は `revoke` に渡す id です：

```text
1 ctat_jTJ3... expires 2027-03-25, last used never: laptop
```

ユーザーは同じことを `/account/agent_tokens` でできます。そこではトークンの期間は 30、90、365 日のどれかで、発行には現在のパスワードが必要です。タスクはパスワードを求めません。実行できる人は、すでにデータベースに触れられるからです。

### トークンが使えなくなるとき

<!-- list: points -->
- 期限が過ぎたか、失効させた。
- ユーザーのパスワードが変わった：アカウントページ、再設定、`./blog user EMAIL`、そのほか新しいパスワードのどの `save` でもです。そのユーザーのトークンはすべてなくなります。残るのは、コールバックを通らない `update_columns` と `update_all` だけです。
- ユーザーが削除された。
- `--confirmable` で、ユーザーがまだアドレスを確認していない。

ロックアウトでトークンは終わりません。開いているセッションが終わらないのと同じで、新しいサインインを拒むだけです。

無効な `ctat_` トークンの付いたリクエストは 401 です。ブラウザーのセッションや訪問者として扱われることはありません。ほかの種類の Bearer トークンはこれまでどおりアプリケーションに届くので、`authenticate_with_http_token` はそのまま使えます（[HTTP トークン認証](requests.md#parameterised-headers)）。

## 呼び出しの記録

有効なトークンによるアクションの呼び出しは、成功しても拒否されても、`agent_events` に 1 行を残します：

| カラム | 内容 |
| --- | --- |
| `agent_token_id`、`token_name`、`user_id` | 誰の呼び出しか |
| `tool_name`、`tool_route`、`record_key` | `articles_update`、`PATCH /articles/:id`、レコードの id |
| `argument_names` | 送られた名前。たとえば `id title`。値は決して残しません |
| `result`、`status` | `success`、`unconfirmed`、`invalid`、`refused`、`limited`、`redirected`、`error` のどれかと、HTTP ステータス |
| `request_id`、`ip_address` | [ログ](logs-and-errors.md#request-ids)でリクエストを探すため |
| `created_at`、`finished_at` | 始まりと終わりの時刻 |

`AgentEvent` は普通のモデルです：`AgentEvent.where(user_id: user.id).order(id: :desc)` で、プログラムがあるユーザーとして行ったことを一覧できます。

書き込みの行は、アクションが動く前に書かれます。行を書けなければ、書き込みは 503 で拒否されます。行は、トークンやユーザーがなくなっても残ります。無効なトークンのリクエスト、トークンの上限を超えたリクエスト、`/openapi.json` へのリクエスト、エージェントがツールの一覧を求めるリクエストは行を残しません。

テーブルは呼び出しのたびに大きくなるので、ときどき古い行を削除してください：

```console ターミナル — 本番ホスト
$ ./blog agent_token:prune 180
deleted 0 agent events older than 180 days
```

## OpenAPI 文書

`GET /openapi.json` は、ツールを OpenAPI 3.1 で記述します：それぞれのパス、引数とその型、バリデーションの制限、応答です。クライアントの生成ツールも、エージェントも読めます。

```console ターミナル — 任意のディレクトリ
$ curl -s http://127.0.0.1:3000/openapi.json -H "Authorization: Bearer $TOKEN"
```

その中の `articles_create` の本文です。タイトルは 100 文字までの場合です：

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

JSON Schema で表せない規則（`uniqueness`、正規表現の `format:`、`if:` の付いた規則）は、`description` に文で書かれます。モデルに `before_validation` コールバックがあると、足りないものを補うかもしれないので、どの引数も `required` になりません。

この文書には管理画面のルートも並ぶので、有効なトークンが必要です。トークンがないときは、そのパスにある自分のルートやファイルがこれまでどおり答え、なければ 401 です。どのトークンにもすべてのツールが見えます。`before_action` が持ち主を拒否するツールも同じです。

## 設定

| 変数 | 属性 | デフォルト |
| --- | --- | --- |
| `CYBERTRAIN_AGENT_RATE_LIMIT` | `agent_rate_limit` | トークンごとに毎分 `60` リクエスト |
| `CYBERTRAIN_AGENT_FAILURE_LIMIT` | `agent_failure_limit` | 無効なトークンのリクエストを、クライアントのアドレスごとに毎分 `20`。それを超えると、そのアドレスからは有効なトークンも待たされます |
| `CYBERTRAIN_OPENAPI_PATH` | `openapi_path` | `"/openapi.json"`。空にすると文書を出しません |
| `CYBERTRAIN_AGENT_PATH` | `agent_path` | `"/mcp"`。空にすると MCP サーバーを出しません。そのパスに自分のルートがあると、起動が止まります |

`0` で制限を外します。コントローラーの `rate_limit` も、プログラムとブラウザーの両方に働きます。プロキシの後ろでは、[信頼するプロキシ](requests.md#rate-limiting-and-the-client-address)を設定してください。設定しなければ、すべてのクライアントが 1 つのアドレスとして数えられます。

`agent:` で開いたものについては、トークンはユーザーのパスワードと同じ力を持ちます。アプリケーションは https で提供してください。

### できないこと

<!-- list: points -->
- 読み取り専用のトークンはありません。ツールの範囲で、持ち主にできることはすべてできます。
- `POST /articles/1/publish` のような自作のアクションは開けません。カラムの `update` で代えられることがあります。
- 一括操作とアップロードはありません。
- 応答をストリーミングするアクションは 406 になります。
- OAuth はありません。OAuth でしか接続できないサービスは、このトークンを使えません（[接続できないクライアント](#clients-that-cannot-connect)）。
- MCP サーバーが持つのはツールだけです。リソース、プロンプト、通知はありません。
- [レプリカ](models.md#read-replicas)があっても、読み取りは主データベースに行きます。

## トラブルシューティング

| 見えるもの | 確かめること |
| --- | --- |
| `config/routes.rb: agent: needs access tokens; run cybertrain generate agent_tokens` | ジェネレーターを実行していないか、`app/models/agent_token.rb` か `agent_event.rb` がありません |
| `config/routes.rb: agent: needs require "cybertrain/generator/agent" in bin/gen.rb, ...` | パッケージか、その行がありません（[gen が拒否するもの](#what-gen-refuses)） |
| 401 `The access token is not valid` | トークンが期限切れか、失効したか、古いパスワードと一緒になくなりました：`./blog agent_token:list EMAIL`。プロキシが `Authorization` ヘッダーを落とすこともあります |
| `/mcp` での 401 `An access token is required` | クライアントが `Authorization` ヘッダーを送っていません。設定が変数を参照している場合は、クライアントを起動した環境にその変数がありません |
| 403 `This Origin may not use the MCP server` | クライアントがウェブページの中で動いていて、そのホストが `CYBERTRAIN_HOSTS` にありません |
| 起動時の `agent_path ("/mcp") is the path of the route ...` | アプリケーションのルートがそのパスを使っています：`CYBERTRAIN_AGENT_PATH` で MCP サーバーを移します |
| `/session/new` への 303、または書き込みの 403 `Invalid authenticity token` | `Authorization` ヘッダーが届かず、ブラウザーのリクエストとして扱われました |
| 403 `This action is not open to access tokens` | `resume_session` に `return resume_agent if agent_request?` の行がありません：`cybertrain generate agent_tokens` をもう一度実行します |
| 403 `Not allowed` | `before_action` がトークンの持ち主をリダイレクトしました。理由を伝えるには、そこで `flash[:alert]` を設定します |
| 存在するアクションの 404 | アクションが `agent:` にありません。`destroy` は名前を書く必要があります |
| 書き込みの 415 | リクエストに `Content-Type: application/json` がありません |
| 422 `The record was not saved` | アクションは成功を返しましたが、レコードを見ると何も書き込まれていません |
| 422 `The record is still there` | `destroy` は成功を返しましたが、行はまだテーブルにあります。削除が拒否されたか、`update_columns` で印を付けただけです |
| 200 なのに何も変わらない | アクションが自分のリダイレクトで拒否しました（[拒否は before_action で](#refuse-in-a-before_action)） |
