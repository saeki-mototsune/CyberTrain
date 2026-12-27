---
source_sha256: f87ac2e64b70e4a7eb7512250ee575d152391641130344e9cb0d65297e5427f1
description: "Écrire un gem qui ajoute un générateur à cybertrain generate, et l’associer à un paquet spin : le nom de fichier qui l’enregistre, la classe de base, les versions prises en charge et la façon dont il est trouvé."
---
# Générateurs venant de gems

`cybertrain generate NAME` exécute aussi les générateurs que contiennent les paquets spin de l’application et les gems installés. Cette page explique comment en utiliser un, et comment en écrire un, en général avec un paquet spin qui contient le code qu’appellent les fichiers générés.

## Utiliser le générateur d’un paquet

Un paquet spin peut lui aussi contenir un générateur. Une application l’a dès que le paquet est dans son `spin.toml` et son `spin.lock`, et les autres applications ne l’ont pas&nbsp;:

```shell terminal — my_app/
cybertrain spin add spinel-my-lib --git https://github.com/me/spinel-my-lib --ref v1.0.0
cybertrain generate --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` le liste, avec le paquet d’où il vient. Les paquets dont dépend un paquet comptent aussi.

## Écrire le générateur d’un paquet

Placez le fichier dans `cybertrain/generators/payments_generator.rb` du paquet, à côté de la bibliothèque. Il s’écrit comme [celui d’un gem](#writing-the-generator), avec ces différences&nbsp;:

- Le paquet n’a pas besoin de gemspec, et il n’y a aucun gem à publier ni à installer.
- L’application a déjà le paquet&nbsp;: avec `add_package`, le générateur n’ajoute que les autres dont il a besoin.
- Il charge ses propres fichiers avec `require_relative`, et rien d’autre que la bibliothèque standard de Ruby. Terminez par autre chose que `.rb` le nom des modèles qui ne sont pas du Ruby valide.
- Rien ne vérifie avec quelles versions du framework il fonctionne. Dites-le dans le README du paquet.

Spinel ne compile que ce qu’un programme requiert&nbsp;: le générateur n’arrive donc pas dans le binaire de l’application. Un gem convient mieux à un générateur qui a besoin d’autres gems, ou qui ne concerne pas un paquet en particulier.

## Utiliser le générateur d’un gem

```shell terminal — my_app/
gem install my-gem
cybertrain generate --help
cybertrain generate payments --help
cybertrain generate payments LineItem
```

`cybertrain generate --help` liste les générateurs de la commande et ceux des gems installés, avec le gem d’où vient chacun. `cybertrain generate NAME --help` affiche comment l’un d’eux s’utilise.

> [!NOTE]
> Un générateur est un programme&nbsp;: il s’exécute avec les droits de votre compte, sur vos fichiers. N’installez que des gems auxquels vous faites confiance, et lisez ce qu’un générateur a écrit (`git diff`) avant de le valider. Lister les générateurs ne charge le code d’aucun gem, et en exécuter un ne charge que le gem qui le contient et les dépendances de ce gem.

### Les commandes qui chargent des gems

| La commande | Générateurs venant de gems |
|---|---|
| `gem install cybertrain` | oui |
| `ruby -I. exe/cybertrain` dans une copie de travail du framework | oui |
| `bundle exec cybertrain` | oui, seulement ceux des gems du `Gemfile` |
| `spin install`, la commande native | non&nbsp;: elle est compilée et ne peut pas charger de fichiers Ruby |

Une application n’a pas besoin de `Gemfile`. Il sert à fixer la version d’un générateur, ou à choisir entre deux gems qui ont un générateur du même nom.

### Quand un nom est déjà pris

Les générateurs de la commande passent d’abord, puis ceux des paquets de l’application, puis ceux des gems&nbsp;: le `scaffold` d’un gem ne s’exécute jamais. Quand deux paquets, ou deux gems installés, portent le même nom de générateur, la commande nomme les deux et n’exécute ni l’un ni l’autre.

## Les deux paquets

Une application est compilée par Spinel, et la commande `cybertrain` s’exécute sous Ruby&nbsp;: une bibliothèque pour CyberTrain a donc deux parties, publiées depuis un seul dépôt ou depuis deux&nbsp;:

| | `spinel-my-lib` | `my-gem` |
|---|---|---|
| Ce que c’est | un paquet spin | un gem Ruby |
| Ce qu’il contient | les primitives&nbsp;: du code où il est facile de se tromper, et qu’aucune application ne modifie | le générateur, avec les modèles des fichiers qu’il écrit |
| Où il s’exécute | compilé dans l’application | dans la commande `cybertrain`, une fois |
| Comment une application l’obtient | une ligne dans `spin.toml` | `gem install my-gem` |

Les contrôleurs, les vues, les modèles et les migrations vont dans l’application, écrits par le générateur, et non dans le paquet&nbsp;: la construction ne les lit que dans les répertoires de l’application. Ceux qui les utilisent peuvent alors les modifier. `cybertrain generate authentication` est fait de la même façon&nbsp;: le paquet cybertrain-authentication contient le générateur, et le framework les primitives.

Gardez le paquet petit et ses noms distincts (un seul module, `SpinelMyLib`)&nbsp;: Spinel le compile dans un même programme avec l’application.

## Écrire le générateur

Le gem enregistre un générateur par le nom d’un fichier&nbsp;: `lib/cybertrain/generators/payments_generator.rb` est `cybertrain generate payments`. Il définit la classe de ce nom, une sous-classe de `Cybertrain::Generators::Base`, avec une méthode `generate`&nbsp;:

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

Le fichier généré qui utilise le paquet le requiert. `add_package` ne fait que modifier `spin.toml`&nbsp;; `cybertrain spin lock` enregistre ensuite le commit du paquet dans `spin.lock`.

### Ce que donne la classe de base

| Méthode | Ce qu’elle fait |
|---|---|
| `args`, `force?` | les arguments après le nom, sans `--force`&nbsp;; si `--force` a été donné |
| `root` | le répertoire de l’application |
| `create_files(path => content, ...)` | écrit des fichiers&nbsp;; si l’un existe avec un autre contenu, s’arrête avant d’en écrire un seul, sauf avec `--force` |
| `migration_path(name)` | le chemin d’une migration dans `db/migrate/`, ou celui de la migration déjà présente |
| `add_route(source)` | une ligne ou un bloc en tête de `config/routes.rb`, sauf si c’est déjà là |
| `add_package(name, git:, ref:)` | une dépendance dans `spin.toml`, sauf si le nom y est&nbsp;; aussi `version:` ou `path:` |
| `add_subsystem(feature)` | `require "cybertrain/jobs"` et semblables dans `bin/<app>.rb` et `bin/db.rb` |
| `add_gen_extension(spec)` | `require "cybertrain/generator/payments"` et semblables dans `bin/gen.rb`, pour un paquet qui ajoute à ce qu’écrit `spin run gen` |
| `file_name(name)`, `class_name(name)` | `line_item` et `LineItem` à partir de l’une ou l’autre forme&nbsp;; tout le reste est refusé |
| `refuse(message)` | s’arrête avec `error: message` et le statut de sortie 1 |

Tout le reste est du Ruby ordinaire&nbsp;: les `args` peuvent aller à `OptionParser`, et le gem peut charger ses propres fichiers et dépendances. Exécuté deux fois, un générateur ne devrait rien changer la seconde&nbsp;; ces méthodes se comportent ainsi.

Toute autre exception est signalée avec le nom du gem et sa trace d’appels, et le statut de sortie est 1. Les fichiers écrits avant elle restent.

## Les versions prises en charge

Un générateur écrit du code pour une version donnée du framework&nbsp;: dites lesquelles dans le gemspec, par une dépendance envers `cybertrain`&nbsp;:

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

La commande exécute la version installée la plus récente du gem dont la dépendance admet la version de la commande, et refuse s’il n’y en a pas. Sans cette dépendance, rien n’est vérifié. Le `ref` ou le `version` donné à `add_package` est la version du paquet spin pour laquelle les modèles ont été écrits.

Le `summary` du gem est le texte qu’affiche `cybertrain generate --help`.

## L’essayer et le tester

Pour exécuter un générateur depuis ses sources, nommez son répertoire dans un `Gemfile` de l’application, et lancez la commande sous Bundler&nbsp;:

```ruby Gemfile
source "https://rubygems.org"
gem "cybertrain"
gem "my-gem", path: "../my-gem"
```

```shell terminal — my_app/
bundle install
bundle exec cybertrain generate payments LineItem
```

Dans les tests du gem lui-même, qui s’exécutent sous Ruby, un générateur est un objet qui prend un répertoire&nbsp;:

```ruby test/payments_generator_test.rb
require "cybertrain/cli/generator_base"
require "cybertrain/generators/payments_generator"

Cybertrain::Generators::PaymentsGenerator.new(app_dir, ["LineItem"], force: false).generate
```

Cela montre quels fichiers sont écrits, pas qu’ils se compilent. Faites aussi écrire un test dans l’application par le générateur, et lancez `cybertrain test` dans une nouvelle application qui dépend du paquet.
