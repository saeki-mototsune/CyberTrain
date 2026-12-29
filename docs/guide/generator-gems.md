---
description: "Add a generator to cybertrain generate from a spin package or a gem: the file name that registers it, the base class, the versions, and how it is found."
---
# Generators from spin packages and gems

`cybertrain generate NAME` also runs generators that the application's spin packages and installed gems hold. This page is for using one, and for writing one, usually together with a spin package that holds the code the generated files call.

## Using a package's generator

A spin package can hold a generator too. An application has it once the package is in its `spin.toml` and `spin.lock`, and other applications do not:

```shell terminal — my_app/
cybertrain spin add spinel-my-lib --git https://github.com/me/spinel-my-lib --ref v1.0.0
cybertrain generate --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` lists it, with the package it comes from. The packages that a package depends on count as well.

## Writing a package's generator

Put the file at `cybertrain/generators/payments_generator.rb` in the package, beside the library. It is written as [a gem's is](#writing-the-generator), with these differences:

- The package needs no gemspec, and there is no gem to release or to install.
- The application already has the package, so the generator adds only the others it needs with `add_package`.
- It loads its own files with `require_relative`, and only Ruby's standard library besides. End the names of templates that are not valid Ruby in something other than `.rb`.
- Nothing checks which releases of the framework it works with. Say so in the package's README.

Spinel compiles only what a program requires, so the generator does not reach the application's binary. A gem is the better home for a generator that needs other gems, or that is not about one package.

## Using a gem's generator

```shell terminal — my_app/
gem install my-gem
cybertrain generate --help
cybertrain generate payments --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` lists the command's own generators and those of the installed gems, with the gem each one comes from. `cybertrain generate NAME --help` prints how one is used.

> [!NOTE]
> A generator is a program: it runs with your account's rights, on your files. Install only gems you trust, and read what a generator wrote (`git diff`) before you commit it. Listing generators loads no gem's code, and running one loads only the gem that holds it and that gem's dependencies.

### Which commands load gems

| The command | Generators from gems |
|---|---|
| `gem install cybertrain` | yes |
| `ruby -I. exe/cybertrain` in a checkout of the framework | yes |
| `bundle exec cybertrain` | yes, only those of the gems in the `Gemfile` |
| `spin install`, the native command | no: it is compiled, and cannot load Ruby files |

An application needs no `Gemfile`. One is useful to fix a generator's version, or to choose between two gems that have a generator of the same name.

### When a name is taken

The command's own generators come first, then those of the application's packages, then the gems': a gem's `scaffold` never runs. When two packages, or two installed gems, hold the same name, the command names both and runs neither.

## The two packages

An application is compiled by Spinel, and the `cybertrain` command runs under Ruby, so a library for CyberTrain whose generator is in a gem has two parts, released from one repository or two:

| | `spinel-my-lib` | `my-gem` |
|---|---|---|
| What it is | a spin package | a Ruby gem |
| What it holds | the primitives: code that is easy to get wrong, and that no application edits | the generator, with the templates of the files it writes |
| Where it runs | compiled into the application | in the `cybertrain` command, once |
| How an application gets it | a line in `spin.toml` | `gem install my-gem` |

Controllers, views, models and migrations go into the application, written by the generator, and not into the package: the build reads them only from the application's own directories. The people who use them can then edit them. `cybertrain generate authentication` is made the same way: the package cybertrain-authentication holds the generator, and the framework the primitives.

Keep the package small and its names distinct (one module, `SpinelMyLib`): Spinel compiles it in one program with the application.

## Writing the generator

The gem registers a generator by the name of a file: `lib/cybertrain/generators/payments_generator.rb` is `cybertrain generate payments`. It defines the class of that name, a subclass of `Cybertrain::Generators::Base`, with a `generate` method:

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

The generated file that uses the package requires it. `add_package` only edits `spin.toml`; `cybertrain spin lock` then records the package's commit in `spin.lock`.

### What the base class gives

| Method | What it does |
|---|---|
| `args`, `force?` | the arguments after the name, without `--force`; whether `--force` was given |
| `root` | the application's directory |
| `create_files(path => content, ...)` | writes files; when one exists with other content, stops before writing any, unless `--force` |
| `migration_path(name)` | the path for a migration in `db/migrate/`, or that of the one already there |
| `add_route(source)` | a line or a block at the top of `config/routes.rb`, unless it is there |
| `add_package(name, git:, ref:)` | a dependency in `spin.toml`, unless the name is there; also `version:` or `path:` |
| `add_subsystem(feature)` | `require "cybertrain/jobs"` and the like in `bin/<app>.rb` and `bin/db.rb` |
| `add_gen_extension(spec)` | `require "cybertrain/generator/payments"` and the like in `bin/gen.rb`, for a package that adds to what `spin run gen` writes |
| `file_name(name)`, `class_name(name)` | `line_item` and `LineItem` from either form; anything else is refused |
| `refuse(message)` | stops with `error: message` and exit status 1 |

Everything else is plain Ruby: the `args` can go to `OptionParser`, and the gem may load its own files and dependencies. Run twice, a generator should change nothing the second time; these methods behave so.

Any other exception is reported with the gem's name and its backtrace, and the exit status is 1. Files written before it stay.

## The versions it works with

A generator writes code for one release of the framework, so say which releases in the gemspec, as a dependency on `cybertrain`:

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

The command runs the newest installed version of the gem whose dependency allows the command's own version, and refuses when there is none. Without the dependency nothing is checked. The `ref` or `version` given to `add_package` is the release of the spin package the templates were written for.

The gem's `summary` is the text `cybertrain generate --help` shows.

## Trying and testing it

To run a generator from its source, name its directory in a `Gemfile` in the application, and run the command under Bundler:

```ruby Gemfile
source "https://rubygems.org"
gem "cybertrain"
gem "my-gem", path: "../my-gem"
```

```shell terminal — my_app/
bundle install
bundle exec cybertrain generate payments LineItem
```

In the gem's own tests, which run under Ruby, a generator is an object that takes a directory:

```ruby test/payments_generator_test.rb
require "cybertrain/cli/generator_base"
require "cybertrain/generators/payments_generator"

Cybertrain::Generators::PaymentsGenerator.new(app_dir, ["LineItem"], force: false).generate
```

That shows which files are written, not that they compile. Have the generator write a test into the application too, and run `cybertrain test` in a new application that depends on the package.
