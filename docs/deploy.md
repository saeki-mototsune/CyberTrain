# チュートリアル: `cybertrain new` から本番稼働まで

（英語版: [deploy.en.md](deploy.en.md)）

`cybertrain new` でアプリを作り、Ubuntu サーバーに HTTPS 付きでデプロイして使い始める
までを、上から順にコピペで進められるように書いています。

最終的な構成は次のとおりです。

```
ブラウザ ──HTTPS──▶ Caddy (:443, 証明書を自動取得)
                     ├─ public/ は dist/public/。静的ファイルは Caddy が直接返す
                     └─ それ以外 ──HTTP──▶ dist/notes (127.0.0.1:3000, systemd)
                                              └─ /srv/notes/shared/production.sqlite3
```

- アプリは `cybertrain build` で 1 本のネイティブバイナリ（`dist/notes`）にコンパイルされます。
  ビュー（`app/views/`）と `public/` のファイルはビルド時にバイナリへ埋め込まれます。`public/` は
  `dist/public/` にもコピーされ、この構成では Caddy がそれを返します。バイナリはシステムの
  SQLite（と libc）にリンクするので、動かすマシンと同じ
  OS・CPU でビルドする必要があります。そのため**リポジトリをサーバーに置き、サーバー上で
  ビルドする**のがこのチュートリアルのやり方です（一番ハマりにくい）。
- サーバーは TLS を話さず、HTTP/2 も h2c（平文、事前知識あり）でしか話さないので、ブラウザとの
  HTTPS と HTTP/2 は前段の Caddy が受け持ちます。
- DB は SQLite 1 ファイルです。サーバー 1 台構成が前提です。
- Docker と [Kamal](https://kamal-deploy.org) で配る方法は[第 8 部](#第-8-部-kamal-でデプロイする)にあります。
  `cybertrain new` は `Dockerfile` と `config/deploy.yml` も書くので、サーバーに Docker を入れられる
  なら、第 3 部〜第 6 部の代わりにそちらを使えます。
- AWS Fargate や Google Cloud（Cloud Run、Compute Engine）で動かす方法は
  [deploy-cloud.md](deploy-cloud.md)（英語）にあります。

## この文書で使う名前

自分の値に読み替えてください。コマンド中にそのまま出てきます。

| 項目 | この文書での値 |
| --- | --- |
| アプリ名（`cybertrain new` に渡す名前。英小文字・数字・`_`） | `notes` |
| ドメイン | `notes.example.com` |
| アプリの GitHub リポジトリ（private で可） | `YOUR_GITHUB/notes` |
| サーバー | Ubuntu 24.04 LTS、x86-64 か arm64、メモリ 1GB 以上 |
| CyberTrain のバージョン | `X.Y.Z`（`cybertrain version` が表示するもの。CLI とフレームワークで共通） |
| Spinel のバージョン | `SPINEL_TAG`（`cybertrain setup` が入れるもの。`cybertrain doctor` が `pinned to Spinel` の後に表示します。[cybertrain/version.rb](../cybertrain/version.rb) の `Cybertrain::SPINEL_TAG` で、[CI](../.github/workflows/ci.yml) の `SPINEL_TAG` と同じもの） |

---

## 第 1 部: 手元の開発環境

手元は Linux か macOS を想定しています（Windows は WSL2 の Ubuntu で同じ手順が使えます）。

### 1-1. 必要なパッケージ

Spinel は 1-3 で `cybertrain` コマンドが自分でビルドして入れます。Spinel のビルドには C コンパイラ・
make・git・curl が、アプリのビルドには SQLite と zlib のヘッダ／ライブラリが要ります。`cybertrain setup` は
両方がそろっているか先に確かめるので、ここで入れておきます。

Ubuntu / Debian:

```sh
sudo apt update
sudo apt install -y build-essential git curl libsqlite3-dev zlib1g-dev libssl-dev libjemalloc-dev ruby-full ruby-dev
```

macOS: `xcode-select --install`（C コンパイラ、make、git、curl と SQLite・zlib のヘッダが入ります）。

jemalloc（`libjemalloc-dev`、macOS なら `brew install jemalloc`）は、2-2 で `allocator = "jemalloc"`
を有効にする場合だけ要ります。

OpenSSL（`libssl-dev`、macOS なら `brew install openssl@3`）は必須です。セッション Cookie を
これで暗号化するので、どのアプリもリンクします。Spinel はヘッダがあるときだけ openssl パッケージを
ビルドするので、Spinel より先に入れてください（ヘッダ無しでビルドした Spinel は
`cybertrain setup --force` で作り直します）。macOS では、Homebrew の OpenSSL(keg-only)をコンパイラに教えます:
`export LIBRARY_PATH="$(brew --prefix openssl@3)/lib" CPATH="$(brew --prefix openssl@3)/include"`。

`cybertrain` コマンドは gem で入れるので、Ruby 3.2 以上が要ります（サーバーでも
`cybertrain build` を使うので入れます。アプリ自体は Ruby 無しで動きます）。Ubuntu 24.04 の `ruby-full` は 3.2 です。macOS 付属の Ruby は古いので、
Homebrew（`brew install ruby`）や rbenv・mise などで入れてください。

Spinel のビルドには Ruby の `prism` gem も要ります。Ruby 3.3 以上には同梱されているので何もしなくて構いません。
Ruby 3.2（Ubuntu 24.04 の `ruby-full`）では 1-2 で `gem install prism` を実行します。拡張をビルドするので、
上の `apt install` に入れた `ruby-dev`（Ruby の開発用ヘッダー）が要ります。

### 1-2. cybertrain の CLI をインストールする

```sh
gem install cybertrain
gem install prism    # Ruby 3.2 のときだけ（3.3 以上は同梱）
cybertrain version
```

gem に入っているのは `cybertrain` コマンドだけです（フレームワークも Spinel も入っていません）。
Spinel は次の 1-3 で、このコマンドが入れます。

### 1-3. Spinel をインストールする

```sh
cybertrain setup
```

`cybertrain` が固定している Spinel `SPINEL_TAG` を、GitHub のリリースタグ（[saeki-mototsune/spinel](https://github.com/saeki-mototsune/spinel)。
CyberTrain が必要とする修正を本家より先に取り込んだ matz/spinel のフォーク）からビルドして
`~/.cybertrain/spinel/SPINEL_TAG/` に入れます（`git clone` → `make deps` → `make -j` →
`make install`）。初回だけで、数分かかります（4 コアのマシンで 5 分前後でした。`make -j` は CPU の数だけ
並列に動くので、CPU が少ないほど長くかかります）。CI も Spinel を同じ `cybertrain setup` で入れています。

- 足りない道具（git・make・curl・`prism` gem を読み込める Ruby・C コンパイラ・SQLite／zlib／OpenSSL の
  ヘッダとライブラリ）があると、ビルドを始める前に何が足りないかとインストールのコマンドを表示して
  止まります。
- 各手順の出力はログ `~/.cybertrain/log/spinel-SPINEL_TAG-build.log` に書かれます。途中で失敗したときは
  ログの末尾が表示されます。
- すでに入っている場合（`~/.cybertrain` にある、または同じリリースの `spinel` が PATH にある）は、
  `nothing to install` と表示して何もしません。`~/.cybertrain` のものを作り直したいときは
  `cybertrain setup --force` です。
- 入れ先 `~/.cybertrain/spinel/SPINEL_TAG/` は約 50 MB です（Linux x86-64 で確認した値）。ビルド中だけ、
  ソースと中間ファイルが `~/.cybertrain/src/spinel-SPINEL_TAG/` に 220 MB ほどでき、成功すると削除されます。

前提が足りているかは `cybertrain doctor` で確認できます（git・make・curl・prism・fiddle・cc・SQLite・
zlib・OpenSSL と Spinel を 1 行ずつ表示します。足りないものは `MISSING` と表示され、インストールの
コマンドが続きます）。`fiddle` が関係するのは開発マシンだけです。`cybertrain server` の CRuby
プレビューに必要で、無ければサーバーはコンパイル済みのバイナリだけで動きます。本番サーバーには
要りません。

`cybertrain new`・`db`・`server`・`build` は、この Spinel を自分で見つけて使うので、PATH の設定は要りません。
`spin` を直接実行したいときは `cybertrain spin ...`（例:
`SPIN_DEBUG=1 cybertrain spin run gen -- --check`。`SPIN_DEBUG=1` は CLI が generator をビルドする
モードで、付けておくと generator をもう一度コンパイルせずに済みます）でも動きます。それでも `spin` をそのまま打ちたい場合だけ、`~/.cybertrain/bin` を PATH に通します（zsh なら
`~/.zshrc`）。`~/.cybertrain/bin` には現在使っているリリースへの `spinel`・`spin` のリンクが置かれるので、
リリースが上がっても書き換えは要りません。`cybertrain setup` は、自分が入れた Spinel を使う場合に、
同じ内容の `export PATH=...` の行を表示します。

```sh
echo 'export PATH="$HOME/.cybertrain/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
spinel --version
```

`spinel` の直後が `SPINEL_TAG` になっていれば OK です
（`spinel SPINEL_TAG (1a2b3c4d) [gcc ...]` のように表示されます。括弧の中はコミットです）。

**補足: 手動で入れる場合**

`cybertrain setup` を使わず、Spinel を自分でビルドして入れることもできます。手順は `cybertrain setup` と
同じです（`prism` gem を読み込める Ruby が要るのも同じです）。

```sh
git clone --depth 1 --branch SPINEL_TAG https://github.com/saeki-mototsune/spinel.git ~/src/spinel
cd ~/src/spinel
make deps
make -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu)"
make install PREFIX="$HOME/.local"
```

入れたものを `cybertrain` に使わせるには、次のどちらかにします。

- `~/.local/bin` に PATH を通す（`echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc`）。
  `spinel --version` が `SPINEL_TAG` なら、`cybertrain` は PATH 上のそれをそのまま使います。別のリリース
  だと使わず、`cybertrain` が自分用のものを `~/.cybertrain` に入れます。
- 環境変数で入れ先を指定する（`~/.bashrc` に `export CYBERTRAIN_SPINEL_HOME="$HOME/.local"` を書きます）。
  そこの `spinel` が `SPINEL_TAG` でなければ、エラーで止まります。

---

## 第 2 部: アプリを作る

### 2-1. `cybertrain new`

```sh
cd ~/src
cybertrain new notes
cd notes
git init -b main
```

1-3 で Spinel を入れてあれば `cybertrain new` はそれをそのまま使います（まだなら、最初に入れます）。

### 2-2. フレームワークの参照を確認する

`cybertrain new` は `spin.toml` に、CLI と同じバージョンのフレームワーク（GitHub のタグ）を
書きます。

```toml
[package]
name = "notes"
version = "0.1.0"
# jemalloc is another malloc for a server: between no gain and 1.4 times
# the requests per second on examples/blog, depending on the run
# (docs/benchmark.md). Building then needs its development package
# (libjemalloc-dev on Debian/Ubuntu, `brew install jemalloc` on macOS).
# allocator = "jemalloc"

[dependencies]
cybertrain = { git = "https://github.com/saeki-mototsune/cybertrain", ref = "vX.Y.Z" }
```

`# allocator = "jemalloc"` の行の `#` を外すと、アプリが glibc の malloc の代わりに jemalloc を
リンクしてビルドされます。サーバーはリクエストごとに大量の小さなメモリ確保をします。
examples/blog での効果は、記録のある 2 回の計測で違いました。2026-10-09 の計測では動的なページで
1 秒あたりのリクエスト数が 1.3〜1.4 倍、最新の 2026-11-24 の計測では計測ごとのばらつきの範囲内です
（[benchmark.md](benchmark.md)。それより前の 2026-11-05 の計測では、1 コアで POST が 18% 増でした）。頼る前に自分のアプリで測ってください。手元とサーバーの両方に `libjemalloc-dev` が要ります（1-1 と 3-2 で入れています）。
入っていないと `cannot find -ljemalloc` でビルドが止まります。

続けて `new` が `spin lock` と `spin run gen` を実行しています。フレームワークは spin の
キャッシュ（`~/.cache/spin/packages/`）に取得され、使うコミットは `spin.lock` に固定されます。
アプリのリポジトリにフレームワークのコードは入りません。`spin.toml` と `spin.lock` を
コミットしておけば、サーバーでも同じコミットでビルドされます（Gemfile.lock と同じ役割です）。

### 2-3. 画面を作る

```sh
cybertrain generate scaffold note title:string body:text
```

トップページをノート一覧にします。`config/routes.rb`:

```ruby
Rails.application.routes.draw do
  root "notes#index"
  resources :notes
end
```

マイグレーションを流します。

```sh
cybertrain db migrate
```

中身は生成 → マイグレーション → 再生成の 3 段です。gen が新しいマイグレーションを
`gen/migrations.rb` に取り込み、db ツール（開発用の `bin/db.rb`）が
`storage/development.sqlite3` を作って `db/schema.rb` を書き直し、もう一度 gen が
`db/schema.rb` と routes から `gen/` を作り直します。

### 2-4. 手元で動かす

```sh
cybertrain server
```

http://127.0.0.1:3000 を開き、ノートの作成・編集・削除ができることを確かめます。
開発モードでは Ruby のコードを保存するとすぐに CRuby のプレビューが応答し、裏のビルドが終わるとコンパイル済みのバイナリに切り替わります。ビューは保存するだけで反映されます。
`Ctrl-C` で止めます。

### 2-5. （任意）`*_url` ヘルパーを使う場合

scaffold が書くのは `*_path`（`/notes/1` のような相対パス）だけなので、普通は不要です。
メール本文や JSON に絶対 URL を書くために `note_url(@note)` などを使うときは、
`config/app.rb` の末尾に本番のオリジンを書いておきます（既定値は `http://localhost:3000`）。

```ruby
Cybertrain.url_root = "https://notes.example.com" if Cybertrain.config.production?
```

### 2-6. 本番モードのリハーサル

サーバーに行く前に、手元で本番と同じ起動のしかたを一度試しておくと、設定漏れに早く気づけます。

```sh
cybertrain build
export CYBERTRAIN_SECRET_KEY_BASE="$(openssl rand -hex 32)"
export CYBERTRAIN_DATABASE="$PWD/dist/storage/rehearsal.sqlite3"
(cd dist && ./notes migrate && ./notes)
```

`cybertrain build` はビューと `public/` を埋め込んだバイナリ `dist/notes` と、`dist/public/` を作ります。
本番では systemd が `dist/` を作業ディレクトリにしてバイナリを起動する（5-1）ので、リハーサルも
`dist/` に入ってから `./notes` を実行します。このとき静的ファイルは
バイナリに埋め込まれたものが返り、`storage/` は `dist/storage/` が使われます。サブシェル `( ... )` で入るので、止めたあとのシェルは
アプリ直下のままです。
ビルドしたバイナリは既定で本番モードなので、`CYBERTRAIN_ENV` を設定する必要はありません
（開発モードで動かしたいときだけ、アプリ直下で `CYBERTRAIN_ENV=development dist/notes` とします。
開発モードのビューは作業ディレクトリの `app/views/` から読むので、`dist/` の中では動きません。
静的ファイルは、開発モードでもバイナリに埋め込まれたものが先に返ります）。
`./notes migrate` はバイナリに組み込まれたマイグレーションを `CYBERTRAIN_DATABASE` に流します。

起動時の表示が次のようになっていれば OK です。

```
=> Booting cybertrain X.Y.Z
=> production environment (1 worker)
* Listening on http://127.0.0.1:3000
```

`=> Watching app/, config/ and db/schema.rb for changes` の行が**出ていない**ことを確認して
ください（出ていたら開発モードで動いています）。

ブラウザでは **http://localhost:3000** を開いて一通り触ります。本番モードのセッション Cookie には
`Secure` 属性が付くので、ブラウザは HTTPS でしか送り返しません。例外として Chrome と Firefox は
`localhost` を安全な接続として扱うのでそのまま試せますが、`127.0.0.1` で開いたり他のブラウザを
使ったりすると、フォーム送信が `Invalid authenticity token`（403）になります。本番では Caddy が
HTTPS にするので問題ありません。

試し終わったら `Ctrl-C` で止め、環境変数を戻します。

```sh
unset CYBERTRAIN_SECRET_KEY_BASE CYBERTRAIN_DATABASE
rm -f dist/storage/rehearsal.sqlite3*
```

`dist/` は `cybertrain new` の `.gitignore` に入っているのでコミットされません。

### 2-7. コミットして GitHub に置く

`gen/` は生成物ですが**コミットします**（ビルドは `gen/` がすでに最新であることを前提にしています）。
コミット前に鮮度を確認します。

```sh
SPIN_DEBUG=1 cybertrain spin run gen -- --check   # 何も出ず終了コード 0 なら最新
git add -A
git commit -m "Create notes"
```

GitHub に private リポジトリ `YOUR_GITHUB/notes` を作り（README などは追加しない）、push します。

```sh
git remote add origin git@github.com:YOUR_GITHUB/notes.git
git push -u origin main
```

### 2-8. `dist/` に入っているもの

- **`dist/notes`** はアプリ本体です。ビューと `public/` のファイル（`404.html`、`/assets/` の
  ダイジェスト付きファイル、`up.html` など）も中に入っているので、サーバーに置くのは
  このファイル一つで足ります。ただし、静的リンクではありません。動かすマシンは、ビルドした
  マシンと OS・CPU が同じで、バイナリがリンクする共有ライブラリが入っている必要があります。Ubuntu 24.04 では
  `libsqlite3-0`・`libssl3t64`・`zlib1g` と、`spin.toml` に `allocator = "jemalloc"` があるときの `libjemalloc2` です。
  タイムゾーンを設定しているアプリには `tzdata` も要ります。
- **`dist/public/`** は `public/` のコピーで、Caddy のような Web サーバーが静的ファイルを自分で
  返すときに使います（第 6 部）。アプリに返させるなら、置かなくてもかまいません。
- **`dist/storage/`** と **`dist/tmp/`** は空の状態で作られ、次のビルドでも消されません。

アプリは、埋め込まれたファイルをディスクのファイルより先に返します。そのため、ビルドの後で
`dist/public/` のファイルを書き換えても、アプリが返す内容は変わりません（Caddy が返す内容は
変わります）。変えるときは `public/` を直してビルドし直してください。埋め込まれていない名前の
ファイルは、作業ディレクトリの `public/` から返します。

`public/` の中にある、ディレクトリへのシンボリックリンクは埋め込まれません。ビルドは
`skipped public/NAME: a symlink to a directory` と表示します。その中のファイルはディスクからしか
返せないので、`dist/public/` をバイナリと一緒に置いてください。`public/` の外へ向かう
リンクの先は、ディスクからも返しません。

大きなファイルが多いときなど、`public/` をバイナリに入れたくない場合は
`cybertrain build --no-embed-public` でビルドします。このときは `dist/public/` が必ず要ります。

Linux で `cybertrain build --static` を使うと、上の共有ライブラリが要らない `dist/notes` ができます。
SQLite・OpenSSL・zlib と C ライブラリが中に入るので、ビルドしたマシンと CPU が同じなら、
ディストリビューションを問わず動きます。サーバーと OS や CPU の違うマシン（Mac など）では、
`cybertrain build --target=linux-x86_64`（サーバーが arm64 なら `linux-arm64`）でビルドします。
できた `dist/notes-linux-x86_64` をサーバーに `notes` という名前で置けば、あとは同じです
（[別のシステム向けのビルド](guide/ja/how-it-works.md#building-for-another-system)）。使う前に、次のことを知っておいてください（詳しくは
[静的バイナリ](guide/ja/how-it-works.md#static-binaries)）。

- サーバーのパッケージを更新しても、バイナリの中の OpenSSL と SQLite は更新されません。セキュリティ
  修正をサーバーに届けるには、修正済みのバージョンを含む CyberTrain のリリースでビルドし直し、
  デプロイする必要があります。
- CA 証明書はこれまでどおりサーバーのもの（`ca-certificates`）を読みます。UTC 以外のタイムゾーンには
  `tzdata` も要ります。
- バイナリが libvips を読み込めないので、画像のバリアントは使えません。
- 複数のスレッドが同時に大量のメモリを確保する処理では、通常のビルドより遅くなります。小さなアプリの
  ページなら、ほぼ同じ速さで、より少ないメモリで返せます。
- ホスト名は `/etc/hosts` と `/etc/resolv.conf` の DNS サーバーだけで、ユーザーは `/etc/passwd` だけで
  調べます。mDNS の名前（`.local`）や LDAP のユーザーは見つかりません。
- `allocator = "jemalloc"` とは一緒に使えません。
- 最初のビルドは C コンパイラとライブラリのソースをダウンロードするので、数分長くかかります。
  `perl` と `unzip` も要ります。

`./notes licenses` は、バイナリに含まれるソフトウェアのライセンスを表示します。バイナリをほかの人に
渡すときは、これらも添えてください。

---

## 第 3 部: サーバーを用意する

ここからはサーバー上の作業です。sudo できるユーザーで SSH ログインできる状態から始めます。

### 3-1. DNS

ドメインの DNS に、`notes.example.com` → サーバーの IP アドレスの A レコード（IPv6 があれば
AAAA も）を登録します。第 6 部で Caddy が証明書を取るときに必要なので、先にやっておきます。

### 3-2. パッケージとファイアウォール

```sh
sudo apt update && sudo apt -y upgrade
sudo apt install -y build-essential git curl libsqlite3-dev zlib1g-dev libssl-dev libjemalloc-dev sqlite3 ufw ruby-full ruby-dev

sudo ufw allow OpenSSH
sudo ufw allow 80,443/tcp
sudo ufw enable
```

アプリ自体は `127.0.0.1:3000` でしか待ち受けないので、3000 番は開けません。

### 3-3. アプリ専用ユーザー

アプリのビルドと実行は専用ユーザー `notes` で行います。ホームディレクトリ `/srv/notes` が
アプリの置き場になります。

```sh
sudo useradd --system --create-home --home-dir /srv/notes --shell /bin/bash notes
sudo chmod 711 /srv/notes    # Caddy が public/ まで辿れるように（中身の一覧は見せない）
```

### 3-4. `notes` ユーザーで cybertrain と Spinel をインストールする

```sh
sudo -iu notes
```

以降、**第 3 部の終わりまで `notes` ユーザーのシェル**で作業します。手順は 1-2、1-3 と同じで、先に
`cybertrain` コマンド、次に Spinel の順です。Ruby は 3-2 の `ruby-full`（3.2）で入っているので、1-2 と同じく `prism` gem も入れます。

まず `cybertrain` コマンドを `notes` ユーザーのホームに入れます（デプロイスクリプトが
`cybertrain build` を使います）。実行ファイルは gem のディレクトリに入るので、`~/.local/bin` に
リンクを置いて PATH に通します。

```sh
gem install --user-install cybertrain -v X.Y.Z
gem install --user-install prism
mkdir -p ~/.local/bin
ln -sfn "$(ruby -e 'print Gem.user_dir')/bin/cybertrain" ~/.local/bin/cybertrain
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
cybertrain version
```

`-v` はアプリの `spin.toml` の `ref`（タグ `vX.Y.Z`）と同じバージョンにそろえてください。CLI と
`spin.lock` が固定するフレームワーク（`spin run gen` はそのフレームワーク自身の generator を
実行します）は対で更新するものです。バージョンがずれていると、`cybertrain build` は何もビルドせずに
止まり、見つけた二つのバージョンを表示します
（[アプリを新しいリリースに移す](guide/ja/install.md#moving-an-app-to-a-new-release)）。

続けて、同じ `notes` ユーザーで Spinel を入れます。

```sh
cybertrain setup
```

1-3 と同じ処理で、初回だけ数分かかります（CPU が少ないサーバーほど長くかかります）。ここでは `~` が
`/srv/notes` なので、Spinel は `/srv/notes/.cybertrain/spinel/SPINEL_TAG/` に入ります。3-2 で
入れたパッケージで前提はそろっていますが、足りないと言われたら `cybertrain doctor` で確認してください。

### 3-5. デプロイキー

サーバーがアプリの private リポジトリを読めるように、読み取り専用のデプロイキーを作ります
（フレームワークは spin が `spin.lock` のコミットを公開リポジトリから取得するので鍵は不要です）。

```sh
ssh-keygen -t ed25519 -N "" -C "deploy@notes.example.com" -f ~/.ssh/id_ed25519
cat ~/.ssh/id_ed25519.pub
```

表示された公開鍵を GitHub の `YOUR_GITHUB/notes` → Settings → Deploy keys → Add deploy key
に貼ります（"Allow write access" はチェックしない）。接続を確認します。

```sh
ssh -T git@github.com
```

初回はホスト鍵の確認が出ます。表示されたフィンガープリントが
[GitHub の公開値](https://docs.github.com/ja/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints)
と一致することを確かめてから `yes` と答えてください。
`Hi YOUR_GITHUB/notes! You've successfully authenticated` と出れば OK です。

### 3-6. ディレクトリ

```sh
mkdir -p ~/releases ~/shared ~/backups
chmod 700 ~/shared ~/backups
exit    # notes ユーザーを抜けて、sudo できるユーザーに戻る
```

- `~/releases/<日時>/` … デプロイごとのチェックアウト（ビルド結果の `dist/` もここ）
- `~/current` … 動かすリリースへのシンボリックリンク
- `~/shared/` … リリースをまたいで残すもの（SQLite の DB、アップロードされたファイル）

---

## 第 4 部: 秘密鍵と環境変数

本番の設定は環境変数で渡します。`CYBERTRAIN_SECRET_KEY_BASE` はセッション Cookie を暗号化する秘密鍵で、
本番では未設定だと起動しません。リポジトリには入れず、サーバーのファイルにだけ置きます。

sudo できるユーザーで:

```sh
sudo install -d -m 750 -o root -g notes /etc/notes
SECRET="$(openssl rand -hex 32)"
sudo tee /etc/notes/notes.env > /dev/null <<EOF
CYBERTRAIN_ENV=production
CYBERTRAIN_SECRET_KEY_BASE=$SECRET
CYBERTRAIN_DATABASE=/srv/notes/shared/production.sqlite3
PORT=3000
CYBERTRAIN_TRUSTED_PROXY=1
SPINEL_GC_FULL_INTERVAL=8
EOF
unset SECRET
sudo chown root:notes /etc/notes/notes.env
sudo chmod 640 /etc/notes/notes.env
```

| 変数 | 意味 |
| --- | --- |
| `CYBERTRAIN_ENV=production` | `cybertrain build` のバイナリは既定で本番モードなので省略できますが、明示しておきます。`development` にすると開発モードで起動し、ファイル監視と再ビルドまで始めます |
| `CYBERTRAIN_SECRET_KEY_BASE` | **必須**。変えると全員のセッションが切れます |
| `CYBERTRAIN_DATABASE` | DB ファイル。リリースをまたいで残るよう `shared/` に置きます |
| `PORT` | 待ち受けポート。Caddy の設定と合わせます |
| `CYBERTRAIN_TRUSTED_PROXY=1` | Caddy は 127.0.0.1 から接続し、訪問者のアドレスを `X-Forwarded-For` に書きます。これを指定するとアプリは `request.client_ip` をそのヘッダから取るので、`rate_limit`（`cybertrain generate authentication` が書くサインインの制限）が Caddy ではなく訪問者ごとに数え、`request.base_url` も https になります |
| `SPINEL_GC_FULL_INTERVAL=8` | Spinel の GC が full collection を 8 回に 1 回にします。既定の自動調整では、Web サーバーの負荷でほぼ毎回 full になり、8 に固定すると 1 CPU で毎秒のリクエスト数が約 16% 増えます。メモリ使用量は変わりません（[spinel-feedback.md](spinel-feedback.md) の 5） |

必要ならログとエラー報告も設定します。エラー報告をすべてコレクター（GlitchTip や Sentry 互換の
サービスなど、エンベロープのプロトコルを受け付けるもの）に送るには、
プロジェクトの DSN を同じファイルに足し、`bin/notes.rb` に
`require "cybertrain/telemetry"` を足してデプロイします（新しいアプリは
`cybertrain/core` だけを読み込みます。DSN があってこの行がないと、アプリは起動を拒み、足すべき行を
表示します）。`CYBERTRAIN_LOG_FORMAT=json` にするとログを 1 行 1 つの JSON
オブジェクトで書きます（ログ収集ツール向け。journal はどちらでも読めます）。

```sh
sudo tee -a /etc/notes/notes.env > /dev/null <<EOF
CYBERTRAIN_TELEMETRY_DSN=https://PUBLIC_KEY@errors.example.com/42
CYBERTRAIN_RELEASE=2026-11-14
EOF
```

`CYBERTRAIN_RELEASE` は報告がどのバージョンから来たかを示します。デプロイスクリプトでコミットを
書き込んでもかまいません。変数と報告される内容は
[エラー報告](guide/ja/logs-and-errors.md#error-reporting)にあります。

`cybertrain new` が書く `.env.example` には、アプリが読むほかの変数がコメントで並んでいます。
そのうち一つは、モデルが `encrypts` を宣言したときから必須になります。`CYBERTRAIN_ENCRYPTION_KEY` が
ないと、そういうアプリは起動しません。鍵は開発マシンで `cybertrain secret --hex` で作り、
`/etc/notes/notes.env` に足してください。暗号化したカラムはこの鍵がないと読めないので、控えも
保管します。

---

## 第 5 部: systemd とデプロイスクリプト

### 5-1. systemd ユニット

`/etc/systemd/system/notes.service` を作ります。

```sh
sudo tee /etc/systemd/system/notes.service > /dev/null <<'EOF'
[Unit]
Description=notes (cybertrain)
After=network.target

[Service]
Type=simple
User=notes
Group=notes
WorkingDirectory=/srv/notes/current/dist
EnvironmentFile=/etc/notes/notes.env
ExecStart=/srv/notes/current/dist/notes
Restart=always
RestartSec=2
TimeoutStopSec=15

# 書き込めるのは DB のディレクトリだけにする
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=/srv/notes/shared
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable notes
```

ここではまだ起動しません（`/srv/notes/current` がまだないため）。最初のデプロイで起動します。

- `WorkingDirectory` が重要です。サーバーは `storage/`（`CYBERTRAIN_DATABASE` を
  指定しないときの DB の置き場）と、バイナリに埋め込まれていないファイルを探す `public/` を
  **作業ディレクトリからの相対パス**で解決します。ビューはバイナリに埋め込まれているので、
  ディスクからは読みません。ここでは DB を
  `CYBERTRAIN_DATABASE` で `/srv/notes/shared/` に置くので、書き込みが要るのは
  `ReadWritePaths` のそこだけです。
- ファイルのアップロード（`cybertrain generate attachment`）があるアプリは、作業ディレクトリの
  `storage/uploads/` にファイルを置きます。この構成ではそこはリリースの中なので、サービスからは
  書き込めず、デプロイのたびに新しくなります。`config/app.rb` に
  `c.upload_root = "/srv/notes/shared/uploads" if c.production?` と書いて `shared/` に置き、
  データベースと一緒にバックアップしてください（「バックアップ」）。2-6 のリハーサルも本番モードで
  動くので、この行があると、`/srv/notes/shared/` のないマシンではアップロードを保存できません。
- ログは標準出力に出るので、journald（`sudo journalctl -u notes`）に集まります。
- 停止は SIGTERM で、受け付けを止め、処理中のリクエストに応答し終えてから終了します（最大 10 秒。
  `TimeoutStopSec=15` はこれより長くしてあります）。

### 5-2. `notes` ユーザーにサービスの再起動だけ許可する

```sh
echo 'notes ALL=(root) NOPASSWD: /usr/bin/systemctl restart notes' | sudo tee /etc/sudoers.d/notes > /dev/null
sudo chmod 440 /etc/sudoers.d/notes
sudo visudo -c
```

### 5-3. デプロイスクリプト

`notes` ユーザーでスクリプトを置きます。`REPO` の行を自分のリポジトリに変えてください。

```sh
sudo -iu notes
cat > ~/deploy.sh <<'EOF'
#!/usr/bin/env bash
# 使い方: ~/deploy.sh [ブランチ・タグ・コミット]   （省略時は main）
set -euo pipefail

APP=notes
ROOT=/srv/notes
REPO=git@github.com:YOUR_GITHUB/notes.git
REF="${1:-main}"
KEEP=5   # 残すリリースの数

export PATH="$HOME/.cybertrain/bin:$HOME/.local/bin:$PATH"
set -a; . /etc/notes/notes.env; set +a

release="$ROOT/releases/$(date +%Y%m%d%H%M%S)"

echo "==> $REF を取得: $release"
git clone --quiet "$REPO" "$release"
cd "$release"
git checkout --quiet "$REF"

echo "==> gen/ が最新か確認"
SPIN_DEBUG=1 spin run gen -- --check

echo "==> ビルド（ビューと public/ を埋め込んだ dist/notes と、dist/public/）"
cybertrain build

echo "==> マイグレーション"
dist/notes migrate

echo "==> 切り替えて再起動"
previous="$(readlink "$ROOT/current" || true)"   # 戻す先（初回は空）
ln -sfn "$release" "$ROOT/current.new"
mv -T "$ROOT/current.new" "$ROOT/current"
sudo /usr/bin/systemctl restart "$APP"

echo "==> 新しいリリースが応答するまで待つ（約 30 秒）"
up=""
deadline=$((SECONDS + 30))   # 1 回 2 秒まで、全体で約 30 秒（最後の試行は期限を少し越えうる）
while [ "$SECONDS" -lt "$deadline" ]; do
  if curl -fs --max-time 2 -o /dev/null "http://127.0.0.1:$PORT/up.html"; then up=1; break; fi
  sleep 1
done
if [ -z "$up" ]; then
  echo "==> 新しいリリースが応答しない（原因は sudo できるユーザーで journalctl -u $APP）"
  if [ -n "$previous" ]; then
    echo "==> 前のリリースに戻す: $previous"
    ln -sfn "$previous" "$ROOT/current.new"
    mv -T "$ROOT/current.new" "$ROOT/current"
    sudo /usr/bin/systemctl restart "$APP"
  fi
  exit 1
fi

echo "==> 古いリリースを削除（新しい $KEEP 個を残す）"
ls -1d "$ROOT"/releases/* | sort -r | tail -n +$((KEEP + 1)) | xargs -r rm -rf

echo "==> 完了: $(git rev-parse --short HEAD)"
EOF
chmod 700 ~/deploy.sh
```

`PATH` の先頭に `~/.cybertrain/bin` を入れているのは、`gen/` の確認で `spin` を直接呼ぶためです
（`cybertrain build` は Spinel を自分で見つけます）。`SPIN_DEBUG=1` は `cybertrain build` が
generator をビルドするモードで、こうしておくと generator のコンパイルは 1 回で済みます。
`~/.cybertrain/bin` は `cybertrain setup` が
現在のリリースに向けて張り直すリンクなので、Spinel のリリースが上がっても書き換えは要りません。

途中のどこかで失敗した場合（`gen/` が古い、コンパイルエラー、マイグレーション失敗）は、
`current` を切り替える前に止まるので、動いているアプリはそのまま古いリリースで動き続けます。
ただし、マイグレーションは古いリリースが動いている間に流れ、成功したマイグレーションはその後の手順が
失敗しても適用されたまま残ります。マイグレーションは動いているコードと両立する形にしてください（列は
まず足し、古い列は別のデプロイで消す）。

`systemctl restart` は、新しいバイナリが起動直後に落ちても成功を返します（`Type=simple` のため）。
そこでスクリプトは、切り替えて再起動したあと `http://127.0.0.1:$PORT/up.html` が応答するまで約
30 秒待ち、応答しなければ `current` を前のリリースに戻して再起動し、失敗で終わります。原因
（秘密鍵が空、ポートが使われている、など）は、`notes` ユーザーを抜けて sudo できるユーザーで
`sudo journalctl -u notes` を見ます（`notes` に許しているのは `systemctl restart notes` だけです）。

- `public/up.html` は `cybertrain new` が書く（Kamal のヘルスチェックと同じ）静的ファイルで、
  アプリ自身が返します。古い `cybertrain` で作ったアプリにない場合は、
  `echo OK > public/up.html` で作ってコミットしてください。
- マイグレーションは戻しません。前のリリースに戻せるのは、上のとおりマイグレーションが古いコードと
  両立しているからです。
- 初回のデプロイには戻す先がないので、失敗したら原因を直してもう一度 `~/deploy.sh` を実行します。

### 5-4. 最初のデプロイ

`notes` ユーザーのまま:

```sh
~/deploy.sh
```

初回はマイグレーションが `/srv/notes/shared/production.sqlite3` を作ります。

```sh
exit    # sudo できるユーザーに戻る
systemctl status notes --no-pager
sudo journalctl -u notes -n 20 --no-pager
curl -sI http://127.0.0.1:3000/
```

`=> production environment` と `* Listening on http://127.0.0.1:3000` がログにあり、
curl が `HTTP/1.1 200 OK` を返せば、アプリは動いています。

---

## 第 6 部: Caddy で HTTPS 公開する

### 6-1. インストール

[Caddy 公式の手順](https://caddyserver.com/docs/install#debian-ubuntu-raspbian)どおり、
公式の apt リポジトリから入れます。

```sh
sudo apt install -y debian-keyring debian-archive-keyring apt-transport-https curl
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | sudo gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | sudo tee /etc/apt/sources.list.d/caddy-stable.list
sudo chmod o+r /usr/share/keyrings/caddy-stable-archive-keyring.gpg
sudo chmod o+r /etc/apt/sources.list.d/caddy-stable.list
sudo apt update
sudo apt install -y caddy
```

### 6-2. Caddyfile

`/etc/caddy/Caddyfile` を次の内容で置き換えます。

```sh
sudo tee /etc/caddy/Caddyfile > /dev/null <<'EOF'
notes.example.com {
	encode zstd gzip
	root * /srv/notes/current/dist/public

	# public/ にあるファイルは Caddy が直接返す
	@static file
	handle @static {
		file_server
	}

	handle {
		reverse_proxy 127.0.0.1:3000
	}

	# アプリが落ちている・再起動中（502 など）のとき
	handle_errors {
		rewrite * /500.html
		file_server
	}
}
EOF
caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
sudo systemctl reload caddy
```

アプリの 404 / 500 は、アプリ自身が本番モードで、バイナリに埋め込まれた `404.html` / `500.html` を返すので、
Caddy 側で差し替える必要はありません。Caddy の `handle_errors` は、アプリに繋がらないとき
（再起動中など）用です。

最初のアクセスで Caddy が Let's Encrypt から証明書を取ります（DNS が向いていて、80/443 が
開いている必要があります）。HTTP へのアクセスは自動で HTTPS にリダイレクトされます。

### 6-3. 確認

```sh
curl -sI https://notes.example.com/
```

`HTTP/2 200` が返れば公開完了です。ブラウザで https://notes.example.com/ を開き、
ノートを作成・編集・削除してみてください。うまくいかないときは
`sudo journalctl -u caddy -n 50 --no-pager` を見ます。

### 6-4. 堅くする（任意）

サイトが動いたあとでできる変更が五つあります。どれも Caddyfile のサイトブロック（変えたら
`sudo systemctl reload caddy`）か `/etc/notes/notes.env`（変えたら `sudo systemctl restart notes`）を
書き換えます。

- **HTTPS に固定する。** 動作を確認した後で Caddyfile のサイトブロックに
  `header Strict-Transport-Security "max-age=31536000"` を足してください（セッション Cookie は
  本番では `Secure` 付きです）。アプリにさせることもできます。`/etc/notes/notes.env` に
  `CYBERTRAIN_FORCE_SSL=1` を書くと、HSTS を送り、`X-Forwarded-Proto` を見て http を https に
  リダイレクトします（アプリが組み立てる URL を https にするのは、第 4 部で書いた
  `CYBERTRAIN_TRUSTED_PROXY=1` です）。`CYBERTRAIN_FORCE_SSL=1` にしたときはデプロイスクリプトの確認も
  `http://127.0.0.1:$PORT/up` に変えてください。リダイレクトされないのはヘルスチェックのパスだけで、
  素の http での `/up.html` はリダイレクトされ、確認がアプリの応答を証明しなくなります。
- **ホスト名を一つにする。** `CYBERTRAIN_HOSTS=notes.example.com` を書くと、それ以外の `Host` へのリクエストは 403 になります。
  ループバックの名前（`localhost`・`127.0.0.1`・`[::1]`）は通るので、デプロイスクリプトの
  `curl http://127.0.0.1:...` はそのまま動きます。
- **アップロードされたファイルを別のホスト名で配信する。** 2 つ目のドメインをサーバーに向けて
  `CYBERTRAIN_FILES_ORIGIN=https://files.example-usercontent.com` を書くと、添付ファイルをそこから
  署名付き URL で配信し、サイトの Cookie から切り離します。そのホスト名には専用のサイトブロックを作り、
  `reverse_proxy 127.0.0.1:3000` だけを書いて、`public/` を返す行は入れません
  （[ファイル専用のオリジン](guide/ja/attachments.md#files-on-an-origin-of-their-own)）。
- **静的ファイルのセキュリティヘッダ。** アプリは全レスポンスに `X-Content-Type-Options: nosniff`・
  `X-Frame-Options: SAMEORIGIN`・`Permissions-Policy` を付けます（アプリの応答、エラー応答、`Static` ミドルウェアが返す `public/` のファイルも）。ただし 6-2 の
  Caddyfile では `public/` のファイルを Caddy が直接返すので、アプリを通らず、これらは付きません。
  揃えたいときは、サイトブロックに `header ?X-Content-Type-Options nosniff` と
  `header ?X-Frame-Options SAMEORIGIN` を足してください（`?` は、アプリがすでに付けているときは
  上書きしない指定です。埋め込み用のページがアプリ側で値を変えていても、それが残ります）。
- **`/assets/` のキャッシュ。** `public/assets/` のダイジェスト付きファイルも同じです。アプリは
  `Cache-Control: public, max-age=31536000, immutable` で返しますが、Caddy は自分のヘッダで返します。
  サイトブロックに `header /assets/* Cache-Control "public, max-age=31536000, immutable"` のような
  行を足すと、アプリと同じキャッシュになります。リリースは毎回まっさらなクローンなので、その
  `public/assets/` にはそのリリースのダイジェストしかありません。また、アプリは `public/` の外へ
  向かうシンボリックリンク越しにはファイルを返しません。`public/assets/` を `shared/` に置くなら、
  リンクではなくマウントしてください。

---

## 第 7 部: 日々の運用

### 更新をデプロイする

手元で変更してコミットし、push してから:

```sh
ssh YOUR_SERVER
sudo -iu notes /srv/notes/deploy.sh          # main を出す
sudo -iu notes /srv/notes/deploy.sh v1.2     # タグやコミットを指定することもできる
```

手元での変更の流れは開発時と同じです。スキーマ・ルート・コントローラのコールバックやインスタンス
変数を変えたら `SPIN_DEBUG=1 cybertrain spin run gen` をしてから `gen/` ごとコミットしてください（忘れるとデプロイが
`gen/ が最新か確認` で止まります）。

再起動の間（数秒）は Caddy が 500.html を返します。

### ログを見る

```sh
sudo journalctl -u notes -f             # アプリ（1 リクエスト 2 行: Started / Completed）
sudo journalctl -u caddy -f             # Caddy
sudo journalctl -u notes | grep 3f2a9c1e-6c1d-4f0b-9a52-0d1e2f3a4b5c   # 1 つのリクエストとそのジョブの行
```

各行は UTC の時刻とレベルで始まり、続く角括弧にリクエストの ID が入ります
（`2026-11-14T09:30:00.120Z INFO [3f2a9c1e-...] Started GET "/" for 127.0.0.1`）。レスポンスの
`X-Request-Id` ヘッダーにも同じ ID が入り、リクエストがキューに入れたジョブも自分のタグの後にこの ID を
出すので、1 回の grep でリクエストが起こしたことをすべて拾えます。

リクエストログの接続元 IP は常に `127.0.0.1`（Caddy）になります。実際のクライアント IP が
必要なら Caddyfile のサイトブロックに `log` を足して Caddy のアクセスログを使ってください。

### ロールバック

`notes` ユーザーで、戻す先のリリースを確かめます。

```sh
sudo -iu notes
ls -1 ~/releases                                         # 残っているリリース
```

戻したいリリース以降に**マイグレーションを追加していなければ**、そのまま切り替えて再起動します。

```sh
ln -sfn ~/releases/20260926120000 ~/current.new && mv -T ~/current.new ~/current
sudo /usr/bin/systemctl restart notes
```

**マイグレーションを追加していた場合**は、切り替える**前に**、いま動いている（新しい方の）リリースで
DB を戻します（古いリリースは新しいマイグレーションを知らないため）。戻している途中のスキーマに
リクエストが当たらないよう、アプリを止めてから行います（その間、Caddy は 500.html を返します）。
`notes` のシェルを抜け、sudo できるユーザーで:

```sh
sudo systemctl stop notes
sudo -iu notes
cd ~/current                                  # いま動いている（新しい方の）リリース
set -a; . /etc/notes/notes.env; set +a
dist/notes db status                          # 適用済みのマイグレーションを確認
dist/notes db rollback 1                      # 戻す数を指定
dist/notes db status                          # 戻ったことを確認
ln -sfn ~/releases/20260926120000 ~/current.new && mv -T ~/current.new ~/current
exit                                          # sudo できるユーザーに戻る
sudo systemctl start notes
```

### バックアップ

SQLite は WAL モードで動いているので、DB ファイルを `cp` せず `sqlite3` の `.backup` を使います
（アプリを止めずに一貫したコピーが取れます）。`notes` ユーザーの crontab に毎日 3:15 の
バックアップと 14 日より古いものの削除を登録します。

```sh
sudo -iu notes
crontab -e
```

```cron
15 3 * * * sqlite3 /srv/notes/shared/production.sqlite3 ".backup '/srv/notes/backups/production-$(date +\%F).sqlite3'" && find /srv/notes/backups -name 'production-*.sqlite3' -mtime +14 -delete
```

サーバーが壊れたときのために、`/srv/notes/backups/` は別の場所（別サーバーやオブジェクト
ストレージ）にも定期的にコピーしてください。アップロードされたファイル
（`/srv/notes/shared/uploads/`、5-1）はデータベースの中にはありません。このディレクトリも
バックアップと一緒にコピーしてください。

`sqlite3` の代わりに、アプリのバイナリ自身でもバックアップを取れます（`db backup` のある
フレームワークで作ったアプリ。
[運用](guide/ja/background-and-operations.md#operations-backups-vacuum-health-check)）。
`CYBERTRAIN_DATABASE=/srv/notes/shared/production.sqlite3 /srv/notes/current/dist/notes db backup /srv/notes/backups/ --keep 14`
は `notes-<UTC の日時>.sqlite3` を一時ファイル経由でモード 0600 で書き、その形のファイルを新しい
14 個だけ残します。crontab の `sqlite3 ... && find ...` をこの 1 コマンドに置き換えられます。行を
たくさん消した後は、同じ変数を付けた `notes db vacuum` で空いた領域をディスクに返せます（ファイル
全体を書き直すので、空いている時間帯に）。

復元するとき:

```sh
sudo systemctl stop notes
sudo -u notes cp /srv/notes/backups/production-2026-09-26.sqlite3 /srv/notes/shared/production.sqlite3
sudo -u notes rm -f /srv/notes/shared/production.sqlite3-wal /srv/notes/shared/production.sqlite3-shm
sudo systemctl start notes
```

### フレームワークを更新する

ここでは、このチュートリアルのサーバーでの更新の順番を説明します。どのリリースにも共通する手順の全体
（再生成、ジェネレーターの再実行、テスト）と、書き換えを手で行う手順、各リリースがアプリに求める変更は
[アップグレードのガイド](guide/ja/upgrading.md) にあります。

手元で、新しいリリースの CLI を入れ、アプリの更新を任せます:

```sh
gem install cybertrain -v X.Y.Z   # 新しいリリースのコマンド
cybertrain update         # spin.toml・spin.lock・Dockerfile・CI のワークフローを書き換え、ロックし直し、テストを実行する
cybertrain server         # 動作確認
git add -A && git commit -m "Update cybertrain"
git push
```

`cybertrain update` は `spin.toml` の `ref` を新しいタグ（`"vX.Y.Z"`）に向け、`spin.lock` から
フレームワークの表を外してロックし直し（`spin lock` だけでは固定済みのコミットが残ります）、
`cybertrain test --compiled` と同じようにテストをコンパイルして実行します。テストの前に生成もするので、フレームワークに合わせて
変わった生成コードもここで書き出されます。そのあとサーバーでも、`notes` ユーザーで同じバージョンの CLI を
入れます（`gem install --user-install cybertrain -v X.Y.Z`）。二つがずれているとデプロイが止まります
（3-4）。

そのあと普段どおりデプロイします。新しい `cybertrain` が固定している Spinel のリリース
（`Cybertrain::SPINEL_TAG`。そのタグの [`.github/workflows/ci.yml`](https://github.com/saeki-mototsune/cybertrain/blob/main/.github/workflows/ci.yml) の `SPINEL_TAG` と同じもの）が上がっていたら、
上のコマンドの前に `cybertrain setup` で入れ直してください。新しいリリースは
`~/.cybertrain/spinel/<リリース>/` に入り、古いリリースはそのまま残ります。`~/.cybertrain/bin` の
リンクは新しいリリースに張り直されるので、PATH の行（1-3、5-3）はそのままで構いません。
サーバーでは `gem install` のあとに `notes` ユーザーで `cybertrain setup` を実行しておくと（3-4）、
デプロイの途中でビルドを待たずに済みます。

0.4 か 0.5 のリリースから更新するときは、データベースの日時も一度だけ書き換えます。0.4 は
`2026-10-05T09:00:00Z` の形で、0.5 は秒ちょうどの時刻を `2026-10-05 09:00:00.000000` の形で
保存していましたが、その後のリリースは Rails と同じ `2026-10-05 09:00:00` の形で保存します
（小数六桁が付くのは小数が 0 でないときだけ）。形が混ざったカラムは、時刻の順に並ばず、時刻として比較もできません
（[モデルのガイド](guide/ja/models.md#datetimes-and-db-normalize)）。その一回のデプロイでは
`~/deploy.sh` の `dist/notes migrate` のあとに二行足します:

```sh
echo "==> Rewriting old datetimes"
dist/notes db normalize
```

そして先にアプリを止めておきます。古いリリースがその間に書き込まないようにするためです（sudo できる
ユーザーで `sudo systemctl stop notes`。新しいリリースはデプロイの再起動が起動します）。
`db normalize` は日時のカラムごとに一行を表示し、二回実行しても問題ありません。書き換えられない
テーブル（`WITHOUT ROWID` のテーブルや、`_rowid_` という名前のカラムを持つテーブル）に古い値が残っていると
終了コード 1 で終わり、切り替えの前にデプロイが止まります。アプリはその間止まったままです。その行を手で
直してからもう一度デプロイするか、それまでのあいだ `sudo systemctl start notes` で古いリリースを戻してください。
書き換えられるテーブルはその時点でもう書き換わっています。0.5 のリリースはその行を読めますが、秒ちょうどの時刻との
比較は、更新をデプロイするまでその行を外します（[0.5 から 0.6 へ](guide/ja/upgrading.md#from-05-to-06)）。
それまでのあいだも比較が要るなら、デプロイの前に取ったバックアップから戻してください。
サーバーの SQLite が 3.37.0 より古い場合も、何も読む前に終了コード 1 で終わります（`sqlite3 --version`）。二行はそのあと残しておいても
構いません。書き換えるものが見つからないだけです。

### 秘密鍵を変える

`/etc/notes/notes.env` の `CYBERTRAIN_SECRET_KEY_BASE` を新しい値（`openssl rand -hex 32`）に
書き換えて `sudo systemctl restart notes`。全員のセッションとフラッシュが消え、開きっぱなしの
フォームは CSRF エラーになります。

---

## 第 8 部: Kamal でデプロイする

（英語版: [deploy-kamal.md](deploy-kamal.md)）

第 3 部〜第 6 部（サーバー上でビルドし、systemd と Caddy で動かす）の代わりに、Docker イメージに
して [Kamal 2](https://kamal-deploy.org) で配ることもできます。`cybertrain new` は次のファイルを
書いています。

| ファイル | 中身 |
| --- | --- |
| `Dockerfile` | 2 段のビルド。1 段目（Ubuntu 24.04）で `gem install cybertrain`・`cybertrain setup`（Spinel）・`cybertrain build` を実行し、2 段目（同じ Ubuntu）に `dist/` と実行時に要るライブラリ（SQLite・zlib・jemalloc・OpenSSL）だけを入れる。起動時に `./notes migrate` してから `./notes` を `exec` する |
| `.dockerignore` | `build/`・`dist/`・`log/`・`storage/` と `tmp/` の中身すべて・`.git/`・`.kamal/` をビルドに渡さない |
| `config/deploy.yml` | Kamal の設定。kamal-proxy が HTTPS（Let's Encrypt）を受けてアプリの 3000 番に渡し、`/up.html` でヘルスチェックする。DB とアップロードされたファイル（`storage/uploads/`）はボリューム `notes_storage`（コンテナの `/app/storage`）に置き、`asset_path: /app/public/assets` で前のリリースのダイジェスト付きアセットを引き継ぐ |
| `.kamal/secrets` | `KAMAL_REGISTRY_PASSWORD` と `CYBERTRAIN_SECRET_KEY_BASE` を、kamal を実行するシェルの環境変数から読む。値そのものは書かない（コミットするファイル） |
| `public/up.html` | ヘルスチェック用のページ。アプリ自身が静的ファイルとして返す |

[examples/blog](../examples/blog#deploying-with-kamal) にも同じ設定が入っています（フレームワークは
このリポジトリのものを使うので、`Dockerfile` は gem を入れずにチェックアウトの CLI を使い、ビルド
コンテキストはリポジトリのルートです）。

バイナリは Docker の中でビルドされるので、「動かすマシンと同じ OS でビルドする」制約はイメージが
満たします。CPU は合わせる必要があります（`builder.arch`。下記）。

### 8-1. 用意するもの

- 手元: Docker と Kamal（`gem install kamal`）。
- サーバー: Ubuntu など、root（または sudo できるユーザー）で SSH できるマシン。Docker は
  `kamal setup` が入れます。80 と 443 を開けておきます。
- DNS: `notes.example.com` の A（AAAA）レコードをサーバーに向けておきます（3-1 と同じ）。
- イメージの置き場: Docker Hub か GitHub Container Registry（ghcr.io）のアカウントと、push できる
  トークン。
- フレームワークの参照: `spin.toml` の `cybertrain =` が git のタグ（`cybertrain new` の既定）か
  バージョンであること。`--path` で作ったアプリは、イメージの中からそのパスが見えないのでビルド
  できません。

### 8-2. `config/deploy.yml` を書き換える

`CHANGE ME` と書いた値を自分のものにします。書き換える部分は次のとおりです（ジョブのある
アプリの例です。新しいアプリでは `worker` の役割はコメントになっています。下で説明します）。

```yaml
service: notes
image: YOUR_DOCKERHUB_USER/notes      # ghcr.io なら YOUR_GITHUB/notes

servers:
  web:
    hosts:
      - 203.0.113.10                  # サーバーの IP アドレスかホスト名
  worker:
    hosts:
      - 203.0.113.10
    cmd: ./notes worker
    options:
      restart: unless-stopped

proxy:
  ssl: true
  host: notes.example.com
  app_port: 3000
  healthcheck:
    path: /up.html

registry:
  # server: ghcr.io                   # ghcr.io を使うときだけ
  username: YOUR_DOCKERHUB_USER
  password:
    - KAMAL_REGISTRY_PASSWORD
```

`builder.arch` はサーバーの CPU に合わせます（x86-64 なら `amd64`、arm64 なら `arm64`）。
イメージのビルドでは Spinel もコンパイルするので、手元と違う CPU 向けにエミュレーションでビルド
すると非常に遅くなります。Apple Silicon の Mac から x86-64 のサーバーに配るときは
`builder.remote: ssh://root@203.0.113.10` を有効にして、サーバー上でビルドさせるのがおすすめです。

`proxy.ssl` は外さないでください。本番のセッション Cookie は `Secure` なので、HTTP ではフォーム
送信が 403 になります。

#### 役割

`servers` の役割はどれも同じイメージで動きます。`web` は HTTP（と、`CYBERTRAIN_WORKER=0` で
ない限りジョブと定期タスク）、`worker` はジョブと定期タスクだけを `./notes worker` で動かします。
同じボリュームのデータベースを共有し、定期タスクはリースを持つ 1 つだけが動かします（第 9 部
「役割を分ける」）。WebSocket の購読を自分のコンテナで動かすときは、生成されたファイルで
コメントになっている `feeds` の役割（`cmd: ./notes feeds trades`）を有効にし、`web` に
`env: clear: CYBERTRAIN_WORKER: 0` を足します（`feeds` の役割には `bin/notes.rb` の
`require "cybertrain/feeds"` が必要です）。ハートビートのない古い cybertrain のリリースから
上げる 1 回目は、`kamal app stop` で古いコンテナをすべて止めてから `kamal deploy` してください
（古いワーカーの実行中のジョブを新しいワーカーが二重に実行しないように）。

`worker` の役割にはジョブのサブシステム、つまり `bin/notes.rb` と `bin/db.rb` の
`require "cybertrain/jobs"` が必要です（[サブシステム](guide/ja/how-it-works.md#subsystems)）。
新しいアプリはコアだけを読み込むので、`cybertrain new` はこの役割をコメントにして書きます。
`cybertrain generate job` と `generate authentication` がその行を足し、コメントを外します。
ジョブを使わないなら外したままにしてください。`./notes worker` が
`the worker role needs require "cybertrain/jobs" in bin/notes.rb` と出して 1 で終了し、
Docker が再起動し続けます。

`worker` の役割（とコメントになっている `feeds`）には `options: restart: unless-stopped` が
付いています。kamal-proxy がヘルスチェックを見るのは `web` の役割だけで、それもデプロイ中だけ
なので、これらのコンテナを再起動するものはほかにありません。プロセスが終了したときに Docker が
再起動します。ワーカーは起動できないときに 0 以外で終了し、feeds プロセスはスレッドが死んだ
フィードを再起動しますが、同じフィードが死に続けると（600 秒のうちに 10 回の再起動）終了
ステータス 1 で終わり、Docker が新しいコンテナを起動します。フィードを自分のコンテナで動かすと、
フィードかそのプロセスが 180 秒黙っているとき `web` の `/up` が `503 feed stale` を返します
（フィードは状態をデータベースに書きます）。リリースで消したり名前を変えたりしたフィードは
数えられず、きれいに止めた feeds コンテナ（`kamal app stop -r feeds`、台数の削減）は自分の行を
消すので、どちらも次の web のデプロイを止めません。クラッシュしたコンテナの行は残り、古く
なります。プロキシのヘルスチェックを `/up` に向けていて、
静かなフィードでデプロイを止めたくないときは、`env.clear` に `CYBERTRAIN_HEALTH_FEEDS: 0` を
足してください。

#### ヘルスチェック

組み込みのヘルスチェック（`GET /up`。
[運用](guide/ja/background-and-operations.md#operations-backups-vacuum-health-check)）がある
フレームワークで作ったアプリなら、
`healthcheck` の `path` を `/up.html` から `/up` に変えられます。`/up` はデータベースのスキーマを
読む問い合わせをして、読めなければ 503 を返すので、ボリュームやデータベースが壊れたリリースに
トラフィックが切り替わりません。`/up.html` は静的ファイルで、プロセスが HTTP に応えることしか
示しません。古い cybertrain で作ったアプリは `/up.html` のままにしてください。

kamal-proxy はすでに http を https にリダイレクトし、アプリには `X-Forwarded-Proto: https` が
届きます。（HSTS ヘッダのために）`CYBERTRAIN_FORCE_SSL: 1` も有効にするなら、`healthcheck` を
`/up` に向けてください。`CYBERTRAIN_HOSTS: notes.example.com`（ほかの `Host` を拒否します）を
有効にする場合も同じです。プロキシのチェックはコンテナへの素の http で、アドレスに対して行われ、
リダイレクトと Host の検査を免れるのはヘルスチェックのパス（`/up`）だけです。`/up.html` のままだと
リダイレクトされるか 403 になり、新しいコンテナは正常になりません。

#### プロキシのアドレス

生成される `config/deploy.yml` は `env.clear` に `CYBERTRAIN_TRUSTED_PROXIES: 172.16.0.0/12` を
書きます。kamal-proxy は別のコンテナで動き、Docker のネットワーク上のアドレス（既定では
172.16.0.0/12 の中）からアプリにつなぐので、そこからの接続に限って `X-Forwarded-For` の最後の
アドレス（kamal-proxy が付けたもの）を `request.client_ip` にします。これがないと、サインインの
レート制限（`rate_limit`）が訪問者全員を kamal-proxy の一つのアドレスとして数えます。Docker の
ネットワークを別の範囲にしているときは、その範囲に書き換えてください（`docker network inspect kamal`
で確かめられます）。`proxy.forward_headers` は設定しません。TLS を終端する kamal-proxy は
`X-Forwarded-For` を自分で付け、クライアントが送ったものは渡さないので、それが望む動きです。

#### デプロイをまたぐアセット

生成される `config/deploy.yml` には `asset_path: /app/public/assets` があります。イメージには
そのリリースのダイジェスト付きのスタイルシートとスクリプトしか入っていないので、Kamal が前の
リリースのファイルを新しいコンテナへ引き継ぎ、切り替えの間も、デプロイ前に読み込んだページが
HTML に書かれたファイルを取得できます。古い cybertrain で作った `config/deploy.yml` にはこの行を
足してください。どのアプリも OpenSSL をリンクするようになったので、その `Dockerfile` には
ビルド段に `libssl-dev`、実行段に `libssl3t64` も要ります。アプリがタイムゾーンを設定している
（`c.time_zone`）なら、実行段に `tzdata` も要ります。ゾーンのファイルが無いと、アプリは起動時に
`time_zone "..." is not a known time zone` で止まります。

### 8-3. 秘密鍵を用意する

`.kamal/secrets` は環境変数を読むだけなので、kamal を実行するシェルで設定します。
`CYBERTRAIN_SECRET_KEY_BASE` は一度だけ作り、パスワードマネージャーなどに保管してください
（変えると全員のセッションが切れます）。

```sh
export KAMAL_REGISTRY_PASSWORD=...                      # レジストリのトークン
export CYBERTRAIN_SECRET_KEY_BASE="$(openssl rand -hex 32)"   # 初回だけ作り、保管した値を使う
```

パスワードマネージャーから直接読む書き方は
[Kamal のドキュメント](https://kamal-deploy.org/docs/commands/secrets/)にあります。

`cybertrain new` が書く `.env.example` には、アプリが読むほかの変数が並んでいます。そのうち一つは、
モデルが `encrypts` を宣言したときから必須になります。`CYBERTRAIN_ENCRYPTION_KEY` がないと、
そういうアプリは起動しません。鍵は `cybertrain secret --hex` で作ってもう一つの秘密鍵と一緒に
保管し、下のエラーコレクターの DSN と同じ形で渡します。そのための行も、生成されたファイルにコメントで
用意してあります。`config/deploy.yml` の `env: secret:` の `- CYBERTRAIN_ENCRYPTION_KEY` と、
`.kamal/secrets` の `CYBERTRAIN_ENCRYPTION_KEY=$CYBERTRAIN_ENCRYPTION_KEY` のコメントを外し、
シェルで export します（古い cybertrain で作ったファイルにはこの 2 行を足してください）。

エラー報告をコレクターに送るための行は、生成されたファイルにコメントで用意して
あります。`config/deploy.yml` の `env: secret:` の `- CYBERTRAIN_TELEMETRY_DSN` と、`.kamal/secrets` の
`CYBERTRAIN_TELEMETRY_DSN=$CYBERTRAIN_TELEMETRY_DSN` のコメントを外し、`bin/notes.rb` に
`require "cybertrain/telemetry"` を足し（新しいアプリはコアだけを読み込みます。この行が
ないと、DSN を渡されたコンテナは起動を拒んでそう表示します）、同じシェルで DSN を export します。
`env: clear:` のコメントになっている `CYBERTRAIN_LOG_FORMAT: json` を有効にすると、ログを 1 行
1 つの JSON オブジェクトで書きます（ログ収集ツール向け）。`kamal app logs` はどちらでも行を
そのまま表示します。

```sh
export CYBERTRAIN_TELEMETRY_DSN=https://PUBLIC_KEY@errors.example.com/42   # コレクターのプロジェクトの DSN
```

### 8-4. 最初のデプロイ

Kamal は手元の git の HEAD からイメージをビルドします。`gen/` を含めてコミットしてから実行します
（2-7）。

```sh
SPIN_DEBUG=1 cybertrain spin run gen -- --check
git add -A && git commit -m "Configure Kamal"
kamal setup
```

`kamal setup` はサーバーに Docker と kamal-proxy を入れ、イメージをビルドして push し、
コンテナを起動します。初回は Spinel のコンパイルがあるので数分かかります（Docker のレイヤー
キャッシュに残るので、2 回目からはアプリのビルドだけです）。コンテナは起動時に
`./notes migrate` を流してからサーバーを起動し、`/up.html` が 200 を返すと kamal-proxy が
トラフィックを切り替えます。`deploy_timeout`（30 秒）のうちに応答しなければデプロイは失敗し、
トラフィックは古いコンテナのままです（初回は古いコンテナがありません）。
https://notes.example.com を開いて確かめます。

### 8-5. 日々の運用

| やりたいこと | コマンド |
| --- | --- |
| 更新をデプロイする（コミットしてから） | `kamal deploy` |
| ログを見る | `kamal app logs -f` |
| マイグレーションの状態 | `kamal db_status`（`config/deploy.yml` の `aliases`） |
| コンテナでシェルを開く | `kamal shell` |
| 失敗したジョブを見て、1 つ再試行する | `kamal app exec --reuse --roles=web "./notes jobs list"`、続けて `"./notes jobs retry 42"` |
| フィードが最後に報告した状態を見る | `kamal app exec --reuse "./notes feeds status"` |
| 前のバージョンに戻す | `kamal rollback VERSION`（`kamal app containers` で一覧） |

- DB はサーバーの Docker ボリューム `notes_storage`（サーバー上の
  `/var/lib/docker/volumes/notes_storage/_data/`）にあります。バックアップはサーバーで
  `sudo apt install -y sqlite3` してから、SQLite の `.backup` で取ります（書き込み中でも壊れません）。

  ```sh
  sudo sqlite3 /var/lib/docker/volumes/notes_storage/_data/production.sqlite3 ".backup /root/notes-$(date +%Y%m%d).sqlite3"
  ```

  アップロードのあるアプリは、DB の隣の `/var/lib/docker/volumes/notes_storage/_data/uploads/` に
  ファイルがあります。バックアップのたびにこのディレクトリもコピーしてください。

- `kamal deploy` は新しいコンテナがヘルスチェックに通ってから古いコンテナを止めるので、第 7 部の
  systemd の再起動と違い、デプロイ中も接続は拒否されません。ただし新旧のコンテナが短い間同じ
  SQLite ファイルを開き、新しいコンテナのマイグレーションは古いコンテナが動いている間に流れます。
  列を消すようなマイグレーションは、古いコードがその列を使わなくなってから別のデプロイで流します。
- サーバーは 1 台にしてください（SQLite のファイルはそのサーバーのボリュームにしかありません）。
- フレームワークを上げるとき（第 7 部の「フレームワークを更新する」）は、`Dockerfile` の
  `gem install cybertrain -v ...` も `spin.toml` の `ref` と同じバージョンにします。

## 第 9 部: プロセスを増やす（任意）

最初のデプロイには要りません。CPU が複数あるサーバーや、ジョブや WebSocket の購読を Web の
プロセスの外で動かしたいアプリのための部です。下のユニットは第 3 部〜第 6 部の systemd の構成に
足すものです。Kamal で同じ役割を分ける方法は 8-2 にあります。

### 複数のプロセスで動かす

CPU が複数あるサーバーでは、同じポートで複数のプロセスを動かせます。`CYBERTRAIN_REUSE_PORT=1`
にすると各プロセスが `SO_REUSEPORT` で listen し、Linux のカーネルが接続を振り分けます。
バイナリは親として子を起動しないので、独立したプロセスを systemd で並べます。
`examples/blog` の記事ページでは、1 プロセスで約 9,100 req/s、2 プロセスで約 16,000、4 プロセスで
約 27,600 でした（Linux arm64、wrk 32 接続。`docs/design.md` の D35）。

`notes.service` はそのまま残して定期タスクとジョブを担当させ、増やす分はテンプレートユニット
`notes@.service` にします。`CYBERTRAIN_WORKER=0` はテンプレートにだけ書きます（`notes.env` に
書くと全プロセスに効き、ワーカーがなくなります）。

```sh
echo 'CYBERTRAIN_REUSE_PORT=1' | sudo tee -a /etc/notes/notes.env > /dev/null
sudo sed -e 's/^After=.*/&\nPartOf=notes.service/' \
  -e 's/^ExecStart=/Environment=CYBERTRAIN_WORKER=0\n&/' \
  /etc/systemd/system/notes.service | sudo tee /etc/systemd/system/notes@.service > /dev/null
sudo systemctl daemon-reload
sudo systemctl restart notes
sudo systemctl enable --now notes@2 notes@3
```

`PartOf=notes.service` により、`systemctl restart notes` は `notes@2` と `notes@3` も再起動するので、
5-2 の sudo の設定はこのままで使えます。`systemctl stop notes` も両方を止めますが、
`systemctl start notes` は起動しません。「ロールバック」と「バックアップ」の手順では、
`sudo systemctl start notes` のあとに `sudo systemctl start notes@2 notes@3` も実行してください。

デプロイスクリプトは 1 か所だけ変えます。バックグラウンドサービスの起動前チェックで失敗すると `notes` は
ポートを開く前に終了しますが、このチェックを飛ばす `notes@2` は `/up.html` に応答するので、
ワーカーがないままデプロイが成功扱いになります。そこで、ページの応答に加えて `notes` の状態も確認します
（`sleep 3` は `RestartSec=2` より長く待つためです。`is-active` に sudo は要りません）:

```sh
  if curl -fs --max-time 2 -o /dev/null "http://127.0.0.1:$PORT/up.html" \
     && sleep 3 && systemctl is-active --quiet "$APP"; then up=1; break; fi
```

知っておくこと:

- **振り分けは Linux だけです。** macOS でも bind はできますが、接続は分散しません。振り分けは
  接続単位なので、Caddy が keep-alive で持ち続ける接続は同じプロセスに届き続けます。
- **`CYBERTRAIN_WORKER=0` は HTTP だけにしたいプロセスに付けます。** 指定しないと各プロセスが
  ジョブのスレッドと `Background` のサービス（WebSocket の購読など）を動かしますが、それで問題はありません。
  ジョブは 1 つのプロセスでだけ実行され、定期タスクと各フィードは `cybertrain_leases` のリースを持つ
  1 プロセスだけが動かし、ほかのプロセスは待機します。ジョブにスレッドを割かせたくないプロセスに付けてください。
- **`rate_limit` のカウントは共有されます。** カウントはデータベース（`Cybertrain::Cache`）にあるので、すべてのプロセスがまとめて数えます。`cybertrain generate authentication` が書くサインインの制限（`rate_limit to: 10`）は、プロセスがいくつでも 1 アドレスあたり 10 回のままで、再起動してもカウントは残ります。プロセスごとに数えるのは `store: :memory` と宣言した制限だけです。N プロセスならその制限は実質 N 倍ゆるくなり、時間枠はプロセスごと、アドレスごとに始まり、再起動でカウントも消えます。
- **`--invite-only` の初回セットアップは1プロセスで行います。** セットアップトークンは起動時にプロセスごとに作られるので、他のプロセスでは `/setup` が 404 になります。最初のユーザーはプロセスを増やす前に作るか、`./notes user EMAIL` で作ります。
- **POST は増えません。** SQLite の書き込みは同時に 1 つなので、読み取りだけが伸びます。
- **`SPINEL_WORKERS` は 1 のままにします。** プロセスを増やしてください。
- **古いプロセスが残っていても、bind エラーは出ません。** 2 つ目のプロセスが同じポートに
  入れること自体がこの機能なので、消し忘れたプロセスは古いコードのまま接続を受け続けます。
  プロセス数を減らしたら `sudo systemctl disable --now notes@3` で止め、
  `systemctl list-units 'notes*' --no-pager` で確認してください。一方、`CYBERTRAIN_REUSE_PORT`
  のないプロセスとは同じポートを共有できず、これまでどおり「ポートが使用中」で起動に失敗します。
- 開発環境では無視されます（警告が 1 回出ます）。開発では変更のたびにサーバーのプロセスが
  入れ替わる（`cybertrain server` は保持しているソケットで新しい子プロセスを起動し、
  `--spinel` のループは自分自身を再実行する）ので、2 つ目のプロセスが古いコードで応答してしまうからです。
- `CYBERTRAIN_HOST` には IPv6 アドレスも、アドレスが 1 つのホスト名も使えます。解決できない
  ホスト、このマシンのものではないアドレス、アドレスが複数あるホスト名は、`reuse_port` の名前を
  出して起動を止めます。`localhost` はたいてい `127.0.0.1` と `::1` の両方を持つので、どちらかを
  直接指定してください。そうしないと、設定のないプロセスが残ったアドレスで起動できてしまいます。

同じバイナリを顧客ごとに 1 つずつ、別々のデータベースで、リクエストが来たときだけ動かす方法は、
[顧客ごとに 1 つのプロセス](guide/ja/scaling.md#one-process-per-customer)にあります。

### 役割を分ける（`worker` と `feeds`）

1 つのバイナリは 3 つの役割で動きます。`./notes`（`server`）は HTTP に加えて、
`CYBERTRAIN_WORKER=0` でない限りジョブ、定期タスク、WebSocket の購読も動かします。
`./notes worker` はポートを開かず、ジョブ（`job_threads` 本のスレッド。既定は 3、
`CYBERTRAIN_JOB_THREADS`）と定期タスクだけを動かします。`./notes feeds [NAME...]` は
WebSocket の購読だけを動かします（名前を並べるとその購読だけ）。

`worker` の役割と `jobs` コマンドにはジョブのサブシステム（`bin/notes.rb` と `bin/db.rb` の
`require "cybertrain/jobs"`。`cybertrain generate job` と `generate authentication` が足します）が、
`feeds` の役割には `require "cybertrain/feeds"` が必要です
（[サブシステム](guide/ja/how-it-works.md#subsystems)）。新しいアプリはコアだけを読み込み、この
チュートリアルの `notes` もそうです。この行がないとバイナリは
`the worker role needs require "cybertrain/jobs" in bin/notes.rb` と出して 1 で終了し、
`Restart=always` がそれを繰り返します。下のユニットは、ジョブのあるアプリにだけ足してください。

ジョブを Web のプロセスから切り離すには、`notes.service` と同じ形のユニットをもう一つ作ります。

```sh
sudo tee /etc/systemd/system/notes-worker.service > /dev/null <<'EOF'
[Unit]
Description=notes worker (cybertrain)
After=network.target

[Service]
Type=simple
User=notes
Group=notes
WorkingDirectory=/srv/notes/current/dist
EnvironmentFile=/etc/notes/notes.env
ExecStart=/srv/notes/current/dist/notes worker
Restart=always
RestartSec=2
TimeoutStopSec=15

# 書き込めるのは DB のディレクトリだけにする
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=/srv/notes/shared
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now notes-worker
```

- 同じデータベースを複数のプロセスで使えます。定期タスクを動かすのはリース（`cybertrain_leases`
  テーブル）を持つ 1 プロセスだけで、ジョブは各プロセスがハートビートを書き、止まった
  プロセスのジョブは 5 分（`job_heartbeat_stale`）後に別のプロセスが拾い直します。
- Web 側でジョブを動かさないなら `sudo systemctl edit notes` で `[Service]` に
  `Environment=CYBERTRAIN_WORKER=0` を足します。
- 停止（SIGTERM）では実行中のジョブを最大 10 秒（`job_drain_timeout`）待ってから終了します。
  終わらなかったジョブは、ハートビートが古くなった時点で次に動くプロセスが再実行します。
- ジョブは少なくとも 1 回実行されます（止まったプロセスのジョブは再実行されるので、2 回
  動いても困らないハンドラーにしてください）。
- デプロイスクリプト（5-3）の再起動に `notes-worker` を足し、5-2 の sudoers にも同じ形の行を
  加えてください。
- ハートビートのない古い cybertrain から上げるときは、古いプロセス（`notes` と `notes-worker`）を
  すべて止めてから、新しいものを起動してください。古いワーカーはハートビートを書かないので、
  新しいワーカーの回収がその実行中のジョブをキューに戻し、二重に実行してしまいます。
- 購読ごとにプロセスを分けるときは、`ExecStart` を `/srv/notes/current/dist/notes feeds %i` に
  した `notes-feeds@.service` を作り、`sudo systemctl enable --now notes-feeds@trades` のように
  購読の名前で起動します（Web 側は `CYBERTRAIN_WORKER=0` にして、同じ購読を二重に開かないように
  します）。そのユニットの `Restart=always` は残してください。feeds プロセスはスレッドが死んだ
  フィードを再起動しますが、同じフィードが死に続けると（600 秒のうちに 10 回の再起動、
  `CYBERTRAIN_FEED_RESTART_LIMIT` と `CYBERTRAIN_FEED_RESTART_WINDOW`）`FATAL` の行を出して
  終了ステータス 1 で終わるので、systemd が新しいプロセスを起動します。
- フィードを別のプロセスで動かしても、Web プロセスの `/up` はそれを見ています。各 feeds
  プロセスが 10 秒ごとにフィードの状態をデータベースに書き、フィードかそのプロセスが 180 秒
  （`CYBERTRAIN_HEALTH_FEED_STALE`）黙っていると `/up` が `503 feed stale` を返します。デプロイ
  スクリプトの確認は `/up.html` を見るのでデプロイは止まりませんが、`/up` を見ている監視は
  気づきます。リリースで消したり名前を変えたりしたフィードは数えられず、きれいに止めた feeds
  プロセス（`systemctl stop`）は自分の行を消します。クラッシュしたプロセスの行は残り、古くなります。
  `/etc/notes/notes.env` に `CYBERTRAIN_HEALTH_FEEDS=0` を書くと、この部分の確認を止められます。

### シェルからジョブとフィードを見る

バイナリには、設定されたデータベースのジョブキューとフィードを見るコマンドもあります
（スレッドを起動しないので、動いているサービスの横で実行できます）。

```sh
sudo -iu notes
cd ~/current
set -a; . /etc/notes/notes.env; set +a
dist/notes jobs list                          # 失敗したジョブを新しい順に
dist/notes jobs retry 42                      # ほかに retry --all、discard 42、delete 42
dist/notes jobs prune --before 30             # 30 日より古い failed と discarded のジョブを消す
dist/notes feeds status                       # 各フィードが最後に報告した状態
```

- `jobs list [STATE]` は既定で `failed` の行を、指定すれば `queued`・`running`・`done`・
  `discarded` の行を、新しいものから最大 1000 行表示します（それより多いときは全体の数も
  表示します）。`retry` は failed か discarded のジョブを試行回数を戻して
  キューに戻し、`discard` と `delete` は 1 行に作用し、`prune` は 7 日（または `--before DAYS`）
  より古い failed と discarded の行を消します。ジョブページ（`config/routes.rb` の `jobs_page`）を
  載せたアプリなら、同じことがブラウザからできます。
- `deliver_later` で送るメールは、SMTP の設定が間違っていると再試行されません。
  `CYBERTRAIN_SMTP_HOST` がなければ failed に、ログインを拒否されれば discarded になります。
  `/etc/notes/notes.env` を直したら `jobs list failed` と `jobs list discarded` を見て、
  メールのジョブを `jobs retry` してください。
- `feeds status` は各フィードが最後に報告した状態（つながっているか、プロセス、最後に何かを
  受け取ってからの時間、再起動の回数、行の古さ）を表示します。

## トラブルシューティング

| 症状 | 原因と対処 |
| --- | --- |
| 起動ログに `CYBERTRAIN_SECRET_KEY_BASE is not set` | `/etc/notes/notes.env` がない・読めない・値が空。`EnvironmentFile=` のパスと、ファイルの所有者 `root:notes`・権限 `640` を確認 |
| 起動ログに `=> development environment` や `Watching app/...` | `/etc/notes/notes.env` の `CYBERTRAIN_ENV` が `development` になっている。このモードでは `app/views/` をディスクから読み、`spin` で再ビルドしようとするので、必ず直す |
| `status=203/EXEC` で起動しない | `/srv/notes/current/dist/notes` がない。`~/deploy.sh` が最後まで成功しているか確認 |
| 起動ログに `error: views are not embedded in this binary` | ビューを埋め込まずにビルドしたバイナリ（`spin build notes` の `build/bin/notes` など）を本番モードで起動している。`cybertrain build` で作った `dist/notes` を使う |
| 500 になり、ログに `Missing template ...` が出る | ビルド時に `app/views/` に無かったテンプレート。`cybertrain build` をやり直す |
| `attempt to write a readonly database` / `unable to open database file` | DB のパスが `ReadWritePaths=` の外にある、または `/srv/notes/shared` の所有者が `notes` でない |
| デプロイが `stale: gen/...` で止まる | 手元で `SPIN_DEBUG=1 cybertrain spin run gen` して `gen/` をコミットし忘れている |
| デプロイが `this application's framework is cybertrain X.Y.Z (spin.lock), but this cybertrain command is A.B.C` で止まる | `notes` ユーザーの CLI がアプリのリリースと違う。メッセージが示すバージョンを `gem install --user-install cybertrain -v X.Y.Z`（3-4）で入れ、`cybertrain setup` を実行する |
| デプロイが「新しいリリースが応答しない」で終わる | 新しいリリースが約 30 秒のうちに `/up.html` に応答しなかった（スクリプトは前のリリースに戻している）。`sudo journalctl -u notes -n 50` で原因を見る。起動はしているのに応答しないなら、アプリに `public/up.html` が無い（5-3） |
| `spin: command not found`（デプロイ時） | `notes` ユーザーに Spinel が入っていない（3-4 の `cybertrain setup`）、または `~/deploy.sh` の `PATH` に `~/.cybertrain/bin` が無い（5-3） |
| `cybertrain: command not found`（デプロイ時） | `notes` ユーザーに cybertrain の CLI が入っていない（3-4 の `gem install --user-install cybertrain -v X.Y.Z`） |
| `git clone` が `Permission denied (publickey)` | デプロイキーが未登録か、別ユーザーの鍵を使っている（3-5 は `notes` ユーザーで実行） |
| ブラウザで 500.html が出続ける | アプリが落ちている。`sudo journalctl -u notes -n 50` を見る |
| 証明書が取れない | DNS がサーバーを向いているか、80/443 が開いているか。`sudo journalctl -u caddy` を見る |
| 静的ファイルが 403 / 404 | `/srv/notes` の権限（`chmod 711`）と、ファイルが `dist/public/` にあるか（`cybertrain build` が `public/` からコピーする）。Caddy を通さずアプリに返させていて 404 になるなら、そのファイルがビルドしたときの `public/` にあったかと、ビルドの出力に `skipped public/...` の行がないかを見る（2-8） |
| フォーム送信が 403 `Invalid authenticity token` になる・フラッシュが出ない | HTTP で開いている。本番のセッション Cookie は `Secure` なので HTTPS でしか届かない。`https://` で開く（どうしても HTTP で運用するなら `config/app.rb` で `c.session_secure = false`） |

## いまの cybertrain の制約（本番で気にしておくこと）

- **このチュートリアルの DB は SQLite** です。サーバー 1 台で動かす前提で、横に並べることはできません（同じサーバーの
  中でプロセスを増やす方法は第 9 部にあります）。cybertrain はビルド時に選べば MySQL 8.0 でも動きますが
  （[MySQL](guide/ja/configuration.md#mysql)）、その場合は複数のサーバーで 1 つのデータベースを共有できます。
- **再起動（デプロイ）のあいだは数秒つながりません**。SIGTERM を受けると新しい接続の受け付けを
  止め、処理中のリクエストには応答し終えてから終了しますが、新しいプロセスが listen するまでの
  間に来た接続は拒否されます（Caddy は 502 を返します）。処理中のリクエストを待つのは最大 10 秒
  で、それより長くかかるリクエストはそこで切れます。
- scaffold だけのアプリにはログインがなく、サイトに届く人は誰でも書き込めます。公開前に
  パッケージ cybertrain-authentication を加えて `cybertrain generate authentication` を実行するか
  （[認証](guide/ja/authentication.md#generating-it)）、
  誰が書き込めるべきかを決めてください。
- ビューと `public/` のファイルはビルド時にバイナリへ埋め込まれます。それだけの変更でも、本番ではデプロイ
  （再ビルドと再起動）が必要です。
