---
source_sha256: b5cb0327eaf6d10ac85a3dff1f65f99a32f8aadc21a781de489b32a8debbdc6f
description: "通过 spin 包或 gem 为 cybertrain generate 添加生成器：用于注册的文件名、基类、适用的版本，以及命令如何找到它。"
---
# 来自 spin 包和 gem 的生成器

`cybertrain generate NAME` 也会运行应用的 spin 包和已安装的 gem 所带的生成器。本页说明如何使用这样的生成器，以及如何编写一个；编写时通常还会配一个 spin 包，存放生成的文件所调用的代码。

## 使用包的生成器

spin 包也可以带有生成器。包写入应用的 `spin.toml` 和 `spin.lock` 之后，该应用就能使用它，其他应用则不能：

```shell terminal — my_app/
cybertrain spin add spinel-my-lib --git https://github.com/me/spinel-my-lib --ref v1.0.0
cybertrain generate --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` 会列出它，并注明来自哪个包。包所依赖的包也算在内。

## 编写包的生成器

把文件放在包中的 `cybertrain/generators/payments_generator.rb`，与库并列。写法与 [gem 的生成器](#writing-the-generator)相同，区别如下：

- 包不需要 gemspec，也没有需要发布或安装的 gem。
- 应用已经有了这个包，所以生成器只用 `add_package` 添加它需要的其他包。
- 它用 `require_relative` 加载自己的文件，除此之外只能使用 Ruby 标准库。不是合法 Ruby 的模板，文件名不要以 `.rb` 结尾。
- 没有任何机制检查它适用于框架的哪些版本。请在包的 README 中说明。

Spinel 只编译程序 require 的内容，所以生成器不会进入应用的二进制文件。如果生成器需要其他 gem，或者不只针对某一个包，放在 gem 中更合适。

## 使用 gem 的生成器

```shell terminal — my_app/
gem install my-gem
cybertrain generate --help
cybertrain generate payments --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` 列出命令自带的生成器和已安装 gem 的生成器，并注明各自来自哪个 gem。`cybertrain generate NAME --help` 显示某个生成器的用法。

> [!NOTE]
> 生成器是一个程序：它以您账户的权限运行，操作您的文件。只安装您信任的 gem，并在提交之前阅读生成器写入的内容（`git diff`）。列出生成器不会加载任何 gem 的代码；运行时只加载带有该生成器的 gem 及其依赖。

### 哪些命令会加载 gem

| 命令 | 来自 gem 的生成器 |
|---|---|
| `gem install cybertrain` | 可用 |
| 在框架检出目录中运行 `ruby -I. exe/cybertrain` | 可用 |
| `bundle exec cybertrain` | 可用，仅限 `Gemfile` 中的 gem |
| `spin install`，原生命令 | 不可用：它是编译好的，无法加载 Ruby 文件 |

应用不需要 `Gemfile`。需要固定生成器的版本，或者在两个带有同名生成器的 gem 之间选择时，它才有用。

### 名称冲突时

命令自带的生成器优先，其次是应用的包，最后是 gem：gem 的 `scaffold` 永远不会运行。当两个包或两个已安装的 gem 带有相同的名称时，命令会指出这两者，并且都不运行。

## 两个包

应用由 Spinel 编译，而 `cybertrain` 命令在 Ruby 下运行，因此把生成器放在 gem 中的 CyberTrain 库分为两部分，可以放在一个仓库中发布，也可以放在两个仓库中：

| | `spinel-my-lib` | `my-gem` |
|---|---|---|
| 是什么 | spin 包 | Ruby gem |
| 包含什么 | 基础功能：容易写错、且应用不会去改的代码 | 生成器，以及它所写文件的模板 |
| 在哪里运行 | 编译进应用 | 在 `cybertrain` 命令中，运行一次 |
| 应用如何获得它 | `spin.toml` 中的一行 | `gem install my-gem` |

控制器、视图、模型和迁移由生成器写入应用，而不是放进包里：构建只从应用自己的目录读取它们。这样使用者就可以修改它们。`cybertrain generate authentication` 也是这样做的：生成器在包 cybertrain-authentication 中，基础部分在框架中。

让包保持小巧，名称保持独特（一个模块，`SpinelMyLib`）：Spinel 把它和应用编译成同一个程序。

## 编写生成器

gem 通过文件名注册生成器：`lib/cybertrain/generators/payments_generator.rb` 就是 `cybertrain generate payments`。该文件定义对应名称的类，它是 `Cybertrain::Generators::Base` 的子类，带有 `generate` 方法：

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

使用该包的生成文件会 require 它。`add_package` 只修改 `spin.toml`；随后 `cybertrain spin lock` 把包的提交记录到 `spin.lock` 中。

### 基类提供的方法

| 方法 | 作用 |
|---|---|
| `args`、`force?` | 名称之后的参数，不含 `--force`；是否给出了 `--force` |
| `root` | 应用的目录 |
| `create_files(path => content, ...)` | 写入文件；如果某个文件已存在且内容不同，则在写入任何文件之前停止，除非给出 `--force` |
| `migration_path(name)` | `db/migrate/` 中迁移的路径；如果已有该迁移，则为它的路径 |
| `add_route(source)` | 在 `config/routes.rb` 顶部加入一行或一个块，已存在时除外 |
| `add_package(name, git:, ref:)` | 在 `spin.toml` 中加入依赖，该名称已存在时除外；也可用 `version:` 或 `path:` |
| `add_subsystem(feature)` | 在 `bin/<app>.rb` 和 `bin/db.rb` 中加入 `require "cybertrain/jobs"` 之类的行 |
| `add_gen_extension(spec)` | 在 `bin/gen.rb` 中加入 `require "cybertrain/generator/payments"` 之类的行，用于扩充 `spin run gen` 所写内容的软件包 |
| `file_name(name)`、`class_name(name)` | 从任一形式得到 `line_item` 和 `LineItem`；其他内容会被拒绝 |
| `refuse(message)` | 输出 `error: message` 并以退出状态 1 停止 |

其余都是普通的 Ruby：`args` 可以交给 `OptionParser`，gem 也可以加载自己的文件和依赖。生成器运行第二次时不应改变任何内容；这些方法就是这样工作的。

其他任何异常都会连同 gem 的名称和回溯一起报告，退出状态为 1。在此之前写入的文件会保留。

## 适用的版本

生成器写出的代码针对框架的某个版本，因此请在 gemspec 中以对 `cybertrain` 的依赖来说明是哪些版本：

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

命令会运行已安装的 gem 版本中，其依赖允许命令自身版本的最新一个；没有这样的版本时则拒绝。没有该依赖时，不做任何检查。传给 `add_package` 的 `ref` 或 `version` 是模板所针对的 spin 包版本。

gem 的 `summary` 就是 `cybertrain generate --help` 显示的文字。

## 试用与测试

要从源码运行生成器，请在应用的 `Gemfile` 中写明它的目录，并在 Bundler 下运行命令：

```ruby Gemfile
source "https://rubygems.org"
gem "cybertrain"
gem "my-gem", path: "../my-gem"
```

```shell terminal — my_app/
bundle install
bundle exec cybertrain generate payments LineItem
```

gem 自己的测试在 Ruby 下运行，在其中生成器是一个接收目录的对象：

```ruby test/payments_generator_test.rb
require "cybertrain/cli/generator_base"
require "cybertrain/generators/payments_generator"

Cybertrain::Generators::PaymentsGenerator.new(app_dir, ["LineItem"], force: false).generate
```

这能说明写入了哪些文件，但不能说明它们能否编译。请让生成器也在应用中写入一个测试，并在一个依赖该包的新应用中运行 `cybertrain test`。
