---
source_sha256: b5cb0327eaf6d10ac85a3dff1f65f99a32f8aadc21a781de489b32a8debbdc6f
description: "spin パッケージか gem から cybertrain generate にジェネレータを追加する方法。登録に使うファイル名、基底クラス、対応するバージョン、見つけ方。"
---
# spin パッケージと gem のジェネレータ

`cybertrain generate NAME` は、アプリケーションの spin パッケージとインストールされた gem が持つジェネレータも実行します。このページは、それを使う人と書く人のためのものです。書く場合は、生成されるファイルが呼び出すコードを持つ spin パッケージと組にするのが普通です。

## パッケージのジェネレータを使う

spin パッケージもジェネレータを持てます。パッケージがアプリケーションの `spin.toml` と `spin.lock` に入ると、そのアプリケーションでだけ使えるようになります。

```shell terminal — my_app/
cybertrain spin add spinel-my-lib --git https://github.com/me/spinel-my-lib --ref v1.0.0
cybertrain generate --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` は、それをパッケージの名前とともに一覧に出します。パッケージが依存するパッケージのジェネレータも使えます。

## パッケージのジェネレータを書く

パッケージの中の、ライブラリと並ぶ `cybertrain/generators/payments_generator.rb` にファイルを置きます。書き方は [gem のもの](#writing-the-generator)と同じで、違うのは次の点です。

- gemspec は要りません。リリースやインストールをする gem もありません。
- パッケージはすでにアプリケーションに入っているので、`add_package` で足すのは、ほかに必要なものだけです。
- 自分のファイルは `require_relative` で読み込み、ほかに使えるのは Ruby の標準ライブラリだけです。Ruby として正しくないテンプレートの名前は、`.rb` 以外で終わらせてください。
- フレームワークのどのリリースで動くかは確かめられません。パッケージの README に書いてください。

Spinel がコンパイルするのはプログラムが require するものだけなので、ジェネレータはアプリケーションのバイナリに入りません。ほかの gem を必要とするジェネレータや、一つのパッケージのためのものではないジェネレータには、gem のほうが向いています。

## gem のジェネレータを使う

```shell terminal — my_app/
gem install my-gem
cybertrain generate --help
cybertrain generate payments --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` は、コマンド自身のジェネレータと、インストールされた gem のジェネレータを、それぞれがどの gem のものかとともに一覧にします。`cybertrain generate NAME --help` は、そのジェネレータの使い方を表示します。

> [!NOTE]
> ジェネレータはプログラムです。あなたのアカウントの権限で、あなたのファイルに対して動きます。信頼できる gem だけをインストールし、ジェネレータが書いたものはコミットする前に読んでください（`git diff`）。一覧の表示はどの gem のコードも読み込みません。実行のときに読み込むのは、そのジェネレータを持つ gem と、その gem の依存だけです。

### gem を読み込むコマンド

| コマンド | gem のジェネレータ |
|---|---|
| `gem install cybertrain` | 使える |
| フレームワークのチェックアウトでの `ruby -I. exe/cybertrain` | 使える |
| `bundle exec cybertrain` | 使える。`Gemfile` にある gem のものだけ |
| `spin install`（ネイティブのコマンド） | 使えない。コンパイル済みで、Ruby のファイルを読み込めない |

アプリケーションに `Gemfile` は必要ありません。ジェネレータのバージョンを固定したいときや、同じ名前のジェネレータを持つ二つの gem から一つを選びたいときに役立ちます。

### 名前が重なったとき

コマンド自身のジェネレータが最優先で、次がアプリケーションのパッケージ、最後が gem です。gem の `scaffold` が動くことはありません。二つのパッケージ、またはインストールされた二つの gem が同じ名前を持つとき、コマンドは両方の名前を示し、どちらも実行しません。

## 二つのパッケージ

アプリケーションは Spinel がコンパイルし、`cybertrain` コマンドは Ruby で動きます。そのため、ジェネレータを gem に置く CyberTrain 向けのライブラリは二つの部分からなります。リポジトリは一つでも二つでもかまいません。

| | `spinel-my-lib` | `my-gem` |
|---|---|---|
| 種類 | spin パッケージ | Ruby の gem |
| 中身 | プリミティブ：間違えやすく、アプリケーションが編集しないコード | ジェネレータと、それが書くファイルのテンプレート |
| 動く場所 | アプリケーションにコンパイルされる | `cybertrain` コマンドの中で一度だけ |
| 導入の方法 | `spin.toml` の一行 | `gem install my-gem` |

コントローラ、ビュー、モデル、マイグレーションは、パッケージではなく、ジェネレータがアプリケーションの中に書きます。ビルドはそれらをアプリケーション自身のディレクトリからしか読まないからです。使う人はそれを編集できます。`cybertrain generate authentication` も同じ作りです。ジェネレータはパッケージ cybertrain-authentication に、基本の部品はフレームワークにあります。

パッケージは小さくし、名前は重ならないものにしてください（モジュールは一つ、`SpinelMyLib`）。Spinel はパッケージをアプリケーションと一つのプログラムとしてコンパイルします。

## ジェネレータを書く

gem はファイルの名前でジェネレータを登録します。`lib/cybertrain/generators/payments_generator.rb` が `cybertrain generate payments` です。このファイルは、その名前のクラスを `Cybertrain::Generators::Base` のサブクラスとして定義し、`generate` メソッドを持たせます。

```ruby lib/cybertrain/generators/payments_generator.rb
class Cybertrain::Generators::PaymentsGenerator < Cybertrain::Generators::Base
  usage "usage: cybertrain generate payments NAME [--force]"

  def generate
    refuse self.class.usage unless args.size == 1

    name = file_name(args[0])
    create_files(
      "app/controllers/#{name}_controller.rb" => controller(class_name(args[0])),
      migration_path("create_payments") => MIGRATION
    )
    add_route "get \"/#{name}\", to: \"#{name}#show\""
    add_package "spinel-my-lib", git: "https://github.com/me/spinel-my-lib", ref: "v1.0.0"
    puts "", "next:", "  cybertrain spin lock", "  cybertrain db migrate"
  end

  MIGRATION = <<~RUBY
    class CreatePayments < Cybertrain::Migration::Base
      def change
        create_table :payments do |t|
          t.string :reference, null: false
          t.timestamps
        end
      end
    end
  RUBY

  def controller(class_name)
    <<~RUBY
      require "spinel-my-lib"

      class #{class_name}Controller < ApplicationController
        def show
          render plain: SpinelMyLib.greet("#{class_name}")
        end
      end
    RUBY
  end
end
```

パッケージを使う生成ファイルが、それを require します。`add_package` は `spin.toml` を編集するだけです。続けて `cybertrain spin lock` が、パッケージのコミットを `spin.lock` に記録します。

### 基底クラスが用意するもの

| メソッド | すること |
|---|---|
| `args`、`force?` | 名前の後の引数（`--force` を除く）、`--force` が渡されたかどうか |
| `root` | アプリケーションのディレクトリ |
| `create_files(path => content, ...)` | ファイルを書く。内容の違うファイルが既にあれば、`--force` がない限り、一つも書かずに止まる |
| `migration_path(name)` | `db/migrate/` のマイグレーションのパス。既にあればそのパス |
| `add_route(source)` | `config/routes.rb` の先頭に一行またはブロックを加える。既にあれば何もしない |
| `add_package(name, git:, ref:)` | `spin.toml` に依存を加える。その名前が既にあれば何もしない。`version:` と `path:` も使える |
| `add_subsystem(feature)` | `bin/<app>.rb` と `bin/db.rb` に `require "cybertrain/jobs"` などを加える |
| `add_gen_extension(spec)` | `bin/gen.rb` に `require "cybertrain/generator/payments"` などを加える。`spin run gen` が書き出すものを増やすパッケージのため |
| `file_name(name)`、`class_name(name)` | どちらの形からも `line_item` と `LineItem` を返す。それ以外は拒否する |
| `refuse(message)` | `error: message` を表示し、終了ステータス 1 で止まる |

ほかはすべて普通の Ruby です。`args` は `OptionParser` に渡せますし、gem は自分のファイルや依存を読み込めます。二度実行したとき、二度目は何も変えないのが望ましく、これらのメソッドはそのように動きます。

それ以外の例外は、gem の名前とバックトレースとともに報告され、終了ステータスは 1 です。それまでに書かれたファイルは残ります。

## 対応するバージョン

ジェネレータはフレームワークの特定のリリースに向けたコードを書きます。どのリリースかを、gemspec に `cybertrain` への依存として書いてください。

```ruby my-gem.gemspec
Gem::Specification.new do |spec|
  spec.name = "my-gem"
  spec.version = "1.0.0"
  spec.summary = "cybertrain generate payments: a payments page"
  spec.authors = ["Me"]
  spec.files = Dir["lib/**/*.rb"]
  spec.add_dependency "cybertrain", "~> X.Y.0"
end
```

コマンドは、インストールされた gem のバージョンのうち、依存がコマンド自身のバージョンを許す最も新しいものを実行し、なければ拒否します。依存がなければ何も確かめません。`add_package` に渡す `ref` や `version` は、テンプレートが前提とする spin パッケージのリリースです。

gem の `summary` は、`cybertrain generate --help` が表示する文です。

## 試すこととテスト

ジェネレータをソースから実行するには、アプリケーションの `Gemfile` にそのディレクトリを書き、Bundler の下でコマンドを実行します。

```ruby Gemfile
source "https://rubygems.org"
gem "cybertrain"
gem "my-gem", path: "../my-gem"
```

```shell terminal — my_app/
bundle install
bundle exec cybertrain generate payments LineItem
```

gem 自身のテストは Ruby で動きます。そこではジェネレータは、ディレクトリを受け取るオブジェクトです。

```ruby test/payments_generator_test.rb
require "cybertrain/cli/generator_base"
require "cybertrain/generators/payments_generator"

Cybertrain::Generators::PaymentsGenerator.new(app_dir, ["LineItem"], force: false).generate
```

これで分かるのはどのファイルが書かれるかで、それがコンパイルできるかどうかではありません。ジェネレータにはアプリケーションのテストも書かせ、パッケージに依存する新しいアプリケーションで `cybertrain test` を実行してください。
