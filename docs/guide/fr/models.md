---
description: "Les modèles CyberTrain au-delà du scaffold : migrations, types de colonnes, requêtes, validations, colonnes chiffrées, pagination, transactions, MySQL."
source_sha256: a55469e54df75b022a4b3fc2498b3a04761cf0f877d5c07e51b97eafb318a0e8
---
# Modèles et base de données

Ce que fait un modèle au-delà du scaffold&nbsp;: son fichier, les migrations, les types de colonnes, les requêtes, les validations, les callbacks, le suivi des modifications, les colonnes chiffrées, la pagination, les transactions, les règles que suivent sous Spinel les noms de colonnes et les clauses `order`, la reprise d’une base de données créée par Rails, et ce qui change sur MySQL. La façon dont les modèles se réfèrent les uns aux autres est dans [Associations et héritage](associations.md), et les fichiers et le texte riche gardés à côté d’un modèle dans [Fichiers attachés et texte riche](attachments.md).

## Le fichier du modèle

Un modèle est une classe dans `app/models`, écrite comme dans Rails&nbsp;:

```ruby
# app/models/application_record.rb
class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  scope :newest_first, -> { order(id: :desc) }
end

# app/models/concerns/publishable.rb
module Publishable
  extend ActiveSupport::Concern

  included do
    scope :published, -> { where(state: "published") }
    before_save :set_published_at, if: :state_changed?
  end

  class_methods do
    def publish_all = update_all(state: "published")
  end

  private

  def set_published_at
    self.published_at ||= Time.now if state == "published"
  end
end

# app/models/article.rb
class Article < ApplicationRecord
  include Publishable

  validates :title, presence: true
end
```

Les colonnes, et les associations que donnent les clés étrangères, ne sont pas
dans ce fichier&nbsp;: `spin run gen` les écrit dans `gen/models/article.rb` à partir
de `db/schema.rb`.

- Ce que déclare `ApplicationRecord` se trouve dans tous les modèles en dessous&nbsp;:
  méthodes, callbacks, validations, scopes et associations. Une autre classe avec
  `primary_abstract_class` ou `self.abstract_class = true` fonctionne de même.
  Une application sans ce fichier a un `ApplicationRecord` vide.
- `class Article` seul, comme CyberTrain écrivait les modèles avant 0.7, reste un
  modèle, mais n’est pas sous `ApplicationRecord`.
- Une déclaration peut prendre plusieurs lignes, des parenthèses, `%i[...]` et
  des commentaires entre ses lignes, et se trouver dans un bloc `with_options`.
- Le bloc ou la lambda d’une déclaration qui utilise l’enregistrement devient une
  méthode du modèle. Il ne peut donc pas lire une variable locale du code qui
  l’entoure.
- Les méthodes de classe d’un concern sont dans `class_methods do` ou
  `module ClassMethods`. Un `def self.included(base)` qui ne fait qu’étendre
  `ClassMethods` et ouvrir `base.class_eval do` est lu aussi.

gen lit les déclarations comme du texte
([Ce que lit le générateur](how-it-works.md#what-the-generator-reads)). Il refuse
celle qu’il ne peut pas lire, avec le fichier, la ligne et ce qu’il faut écrire.
Sont toujours refusés&nbsp;:

- `connects_to`, `establish_connection` et `connected_to`&nbsp;: une application a une
  seule base de données&nbsp;;
- `attr_accessor`, `delegate` et `define_method` dans le `class_methods` d’un
  concern&nbsp;;
- dans une classe abstraite, une méthode du même nom qu’une que gen écrit dans les
  modèles (`def title`), et un [validateur à vous](#custom-validators) donné par
  sa clé&nbsp;: utilisez `validates_with`.

Deux choses diffèrent de Rails dans le `class_methods` d’un concern&nbsp;: une méthode
placée sous `private` peut y être appelée de l’extérieur, et `super` dans une
méthode de classe du modèle n’atteint pas celle du concern.

### Modèles dans des modules et noms de tables

Un modèle peut se trouver dans un module ou dans un autre modèle, et lire une
table d’un autre nom, comme dans Rails&nbsp;:

```ruby
# app/models/account/import.rb: la table account_imports
class Account::Import < ApplicationRecord
  belongs_to :account
end

# app/models/feeds.rb
module Feeds
  def self.table_name_prefix = "feeds_"
end

# app/models/feeds/source.rb: la table feeds_sources
class Feeds::Source < ApplicationRecord
end

# app/models/billboard.rb
class Billboard < ApplicationRecord
  self.table_name = "display_ads"
end
```

- Une classe dans un modèle a le nom de ce modèle devant sa table
  (`account_imports`). Une classe dans un module ne l’a pas (`sources`), sauf si
  le module a un `table_name_prefix`.
- Une association trouve d’abord la classe placée dans son propre modèle&nbsp;:
  `has_many :imports` dans `Account` est `Account::Import`. Écrivez
  `class_name: "::Import"` pour celle de l’extérieur.
- Un type polymorphe est le nom complet (`"Account::Import"`). Les formulaires,
  les routes et les ids du DOM prennent `account_import`, les partiels
  `account/imports/_import` et les dictionnaires `account/import`.
- Une table qu’aucune classe ne lit a un modèle nommé d’après elle
  (`audit_lines`&nbsp;: `AuditLine`).
- gen a besoin des noms avant que le programme ne tourne&nbsp;: il refuse donc un
  `table_name` ou un `table_name_prefix` qui n’est pas écrit en toutes lettres,
  en String ou en Symbol, ainsi que `table_name_suffix`. Il refuse aussi deux
  modèles d’une même table, et une classe abstraite dans un modèle&nbsp;:
  donnez-lui un module.

### Clés qui ne sont pas un `id` entier

Une clé peut être un UUID, une autre String, ou un entier d’un autre nom, comme
dans Rails&nbsp;:

```ruby
# une migration
create_table :accounts, id: :uuid do |t|
  t.string :name, null: false
  t.datetime :created_at, null: false
end
create_table :posts, id: :uuid do |t|
  t.references :account, type: :uuid, null: false, foreign_key: true
end
create_table :countries, primary_key: :code, id: :string, limit: 2 do |t|
  t.string :name, null: false
end

# app/models/account.rb
class Account < ApplicationRecord
  self.implicit_order_column = "created_at"
  has_many :posts
end
```

- Un UUID est une String de 36 caractères, dans SQLite comme dans MySQL.
  L’application en crée un (version 4) avant l’INSERT&nbsp;; celui qu’un
  `before_create` a donné est gardé. `t.uuid` est une colonne String de cette
  longueur.
- Toute autre clé String est à donner vous-même&nbsp;: enregistrer un nouveau
  `Country` sans `code` lève `ArgumentError`.
- Une clé d’un autre nom se lit par `country.code` et par `country.id`, et
  `where` prend les deux.
- `first` et `last` suivent la clé, qui ne dit rien de l’âge d’un UUID. Nommez la
  colonne à suivre avec `self.implicit_order_column =`.
- `self.primary_key = "key"` fait d’une colonne String la clé d’une table créée
  avec `id: false`. Dans une autre table, il doit nommer la clé de
  `db/schema.rb`.
- Les tables d’Active Storage et d’Action Text gardent leurs ids entiers. Donnez
  à leur `record` le type de vos clés&nbsp;: `t.references :record, polymorphic:
  true, type: :uuid`. Les enregistrements à clé entière y tiennent aussi.
- L’étiquette d’une fixture désigne le même UUID que dans Rails.
- Absents&nbsp;: une clé de plusieurs colonnes, et une clé d’un autre type. gen
  refuse aussi une référence entière vers une table à clé String.

## Migrations

Une migration dans `db/migrate/<version>_<name>.rb` est une sous-classe de
`Cybertrain::Migration::Base`. Son `change` enregistre des opérations de schéma
(`create_table`, `add_column`, `add_index`, `rename_column`, `add_reference`,
`remove_column`, `remove_index`, `drop_table`, et celles de [Modifier une
table](#changing-a-table))&nbsp;; `cybertrain db migrate`
applique chaque version en attente dans sa propre transaction et réécrit
`db/schema.rb` à partir de la base de données, et `cybertrain db rollback [N]`
exécute l’inverse de `change`. `create_table`, `add_column`, `add_index` et
`rename_column` s’inversent d’eux-mêmes&nbsp;; un `change` qui contient
`add_reference`, `remove_column`, `remove_index` ou `drop_table` arrête un
rollback avec
`version N is irreversible: no automatic inverse for <operation>`&nbsp;:
écrivez `up` et `down` pour ceux-là.

Les migrations d’une application Rails, `class X < ActiveRecord::Migration[8.0]`, s’exécutent telles qu’elles sont écrites&nbsp;: voir [Les migrations de Rails](#rails-migrations), qui dit aussi en quoi les deux superclasses diffèrent.

Un changement de schéma qui a besoin d’une étape sur les données pour être sûr
utilise `execute(sql, binds =
[])`. Elle s’exécute à sa place dans la migration, sur la propre connexion du
migrateur et dans la même transaction que les opérations de schéma de la
version&nbsp;: la colonne ajoutée avant elle existe donc quand elle s’exécute,
et un échec annule toute la version&nbsp;:

```ruby
class AddRetentionDaysToBackups < Cybertrain::Migration::Base
  def change
    add_column "backups", "retention_days", :integer, null: false, default: "90"
    execute "UPDATE backups SET retention_days = ?", [0]   # les lignes existantes restent « pour toujours »
  end

  def down
    remove_column "backups", "retention_days"
  end
end
```

Sans binds, le SQL peut comporter plusieurs instructions séparées par
des `;`&nbsp;; avec binds, c’est une seule instruction avec des marqueurs `?`.
`execute` n’a pas d’inverse&nbsp;: annuler un `change` qui exécute du SQL, sans
`down` qui lui soit propre, s’arrête avec
`version N is irreversible: it executes SQL in change; write down` avant que
quoi que ce soit ne soit défait. Une instruction sur les données n’apparaît
jamais dans `db/schema.rb`, qui est extrait de la base de données. Enregistrer
une migration n’exécute rien, donc l’instruction s’exécute exactement une fois
par `migrate` de sa version.

### Index et clés étrangères

`add_index` accepte `where:` pour un index partiel&nbsp;; `t.references`
accepte `on_delete:` et `index: false`, et `add_reference` accepte
`on_delete:` et ajoute toujours l’index&nbsp;:

```ruby
create_table "comments" do |t|
  t.references :article, on_delete: :cascade   # ON DELETE CASCADE
  t.references :author, null: true, on_delete: :nullify, index: false
  t.text "body"
  t.timestamps
end
add_index "comments", ["body"], where: "body IS NOT NULL"
```

`on_delete:` vaut `:cascade`, `:nullify` (la colonne doit accepter NULL) ou
`:restrict`&nbsp;; par défaut aucune clause `ON DELETE` n’est écrite (le
`NO ACTION` de SQLite). [`dependent:` ou `on_delete:`](associations.md#dependent-or-on_delete)
dit lequel choisir. Un index d’expression (`LOWER(email)`) n’a pas d’assistant
de migration&nbsp;: créez-le avec
`execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users (LOWER(email))"`.
`db/schema.rb` le restitue sous la forme `s.add_index "users", "LOWER(email)", unique:
true, name: "index_users_on_lower_email"`, et le dump garde aussi le `where:`
d’un index partiel.

### Modifier une table

```ruby
class TidyPosts < Cybertrain::Migration::Base
  def up
    rename_table :posts, :articles
    change_column :articles, :views, :bigint, null: false, default: "0"
    change_column_default :articles, :state, from: nil, to: "'draft'"
    change_column_null :articles, :title, false, "untitled"
    remove_reference :articles, :legacy_owner
    remove_foreign_key :articles, :authors
  end

  def down
    # write the reverse of each step
  end
end
```

- `rename_table` est un `ALTER TABLE ... RENAME TO`, et les clés étrangères
  qui pointent vers la table la suivent. Ses index gardent leur nom (Rails
  les renomme d’après la nouvelle table).
- Les cinq autres reconstruisent la table, car SQLite n’a pas
  d’`ALTER COLUMN`&nbsp;: une nouvelle table est créée à partir de la
  définition modifiée, les lignes sont copiées, l’ancienne table est supprimée
  et la nouvelle renommée, puis ses index, ses triggers et la marque haute de
  `AUTOINCREMENT` sont rétablis. Les vues et les triggers d’autres tables qui
  la nomment continuent de fonctionner.
- `change_column` redéclare la colonne&nbsp;: les options qu’on ne lui donne
  pas (une valeur par défaut, `null: false`) disparaissent, comme dans Rails.
- `change_column_default` exige `to:` (texte littéral SQL, `nil` pour retirer
  la valeur par défaut)&nbsp;; `from:` nomme la valeur précédente et rend
  l’opération réversible.
- Le quatrième argument de `change_column_null` est une valeur écrite dans
  les cellules NULL avant l’ajout de `NOT NULL`&nbsp;; elle ne devient jamais
  la valeur par défaut de la colonne.
- `remove_foreign_key :articles, :authors` supprime la clé et garde la
  colonne et son index (`column:` nomme une autre colonne que `author_id`).
- `add_foreign_key :comments, :posts` (`column:` comme ci-dessus, `on_delete:`
  comme pour `t.references`) ajoute une clé à une colonne existante sous
  MySQL&nbsp;; SQLite ne sait pas en ajouter à une table existante et la
  refuse&nbsp;: déclarez la clé dans `create_table` ou ajoutez-la avec
  `add_reference`.

`rename_table`, et `change_column_default` avec `from:`, s’inversent
d’eux-mêmes dans `change`&nbsp;; `change_column_null` aussi, sauf qu’annuler
un `null: true` demande le quatrième argument pour les cellules devenues NULL
depuis. `change_column`, `remove_reference`, `add_foreign_key` et
`remove_foreign_key` sont irréversibles dans `change`&nbsp;: écrivez `up` et `down`.

<details><summary>Ce qu’une reconstruction refuse, et les clés étrangères pendant ce temps — CHECK, COLLATE, colonnes générées et le reste</summary>

Une reconstruction déclare la table à partir de ce que `db/schema.rb` sait
dire. Avant de toucher une table, elle lit son texte `CREATE TABLE` et refuse
une table qui contient ce que le schéma ne modélise pas (`rebuilding posts
would drop a CHECK constraint: rewrite the migration with execute`), et la
version est annulée. Cela couvre une contrainte `CHECK` ou `UNIQUE` en ligne
(un index unique convient), `COLLATE`, une colonne générée, `ON UPDATE`,
`ON DELETE SET DEFAULT`, `DEFERRABLE`, une clé étrangère vers une autre
colonne que `id`, une colonne sans type, une clé primaire autre que `id`, et
les tables `WITHOUT ROWID` ou `STRICT`. La vérification cherche ces mots dans
le texte SQL, ce n’est pas un analyseur&nbsp;: lisez le schéma exporté d’une
table écrite à la main avant de la reconstruire. Un simple
`id INTEGER PRIMARY KEY` revient en `AUTOINCREMENT`, ce qui garde chaque
ligne et chaque id. Les orthographes exactes des types sont normalisées
(`datetime(6)` devient `DATETIME`).

Une version qui reconstruit s’exécute avec `PRAGMA foreign_keys` désactivé
(on ne peut pas le désactiver dans une transaction, le migrateur le fait donc
autour de la version) et lance `PRAGMA foreign_key_check` avant de valider&nbsp;:
une violation annule la version et nomme les lignes. La vérification couvre
toute la base, si bien qu’une violation déjà présente dans une autre table
arrête aussi la version, comme dans Rails.

</details>

### Étapes de données dans les deux sens&nbsp;: `reversible`

```ruby
class BackfillSlugs < Cybertrain::Migration::Base
  def change
    add_column "posts", "slug", :string
    reversible do |dir|
      dir.up { execute "UPDATE posts SET slug = lower(title)" }
      dir.down { execute "UPDATE posts SET slug = NULL" }
    end
  end
end
```

Les instructions de `dir.up` s’exécutent à la migration et celles de `dir.down`
à l’annulation, chacune dans l’ordre écrit. Seul `execute` va dans les blocs.
`change_table`, `create_join_table`, `rename_index`, `add_timestamps` et
`add_check_constraint` n’existent que dans [les migrations de
Rails](#rails-migrations).

`cybertrain db status` liste chaque version&nbsp;; une version présente dans
`schema_migrations` sans fichier sous `db/migrate` (une base qu’un autre outil
a migrée) apparaît comme `applied (no file)`, et le migrateur ne l’exécute ni
ne l’annule. `cybertrain db schema` écrit `db/schema.rb` à partir de la base
sans migrer ([Reprendre une base de données créée par
Rails](#taking-over-a-database-rails-created)).

### Les migrations de Rails

Les fichiers du `db/migrate` d’une application Rails s’exécutent sans changement, de `ActiveRecord::Migration[4.2]` à `[8.2]`&nbsp;:

```ruby
class ChangeArticles < ActiveRecord::Migration[7.1]
  def change
    change_table :articles, bulk: true do |t|
      t.integer :views, null: false, default: 0
      t.rename :title, :headline
      t.index [:headline, :views]
    end
    create_join_table :articles, :tags
    add_check_constraint :articles, "views >= 0", name: "articles_views"
    reversible do |dir|
      dir.up { execute "UPDATE articles SET views = 1" }
    end
  end
end
```

Les deux superclasses fonctionnent, y compris côte à côte dans une même application. Les générateurs écrivent `Cybertrain::Migration::Base`. Voici ce qui les distingue&nbsp;:

| | `Cybertrain::Migration::Base` | `ActiveRecord::Migration[8.0]` |
| --- | --- | --- |
| `default:` | du texte SQL&nbsp;: `"'draft'"`, `"0"` | une valeur Ruby&nbsp;: `"draft"`, `0` |
| `t.references`, `add_reference` | NOT NULL, avec une clé étrangère | peut être NULL, pas de clé étrangère sans `foreign_key: true` |
| Étapes | celles ci-dessus | celles de Rails aussi&nbsp;: `change_table`, `create_join_table`, `add_columns`, `add_timestamps`, `rename_index`, `add_check_constraint`, `up_only`, `revert { }`, `if_not_exists:`, `index_exists?`, `say`, `disable_ddl_transaction!` |
| Annulation de `change` | les étapes nommées ci-dessus | toute étape que Rails sait annuler |
| Une clé étrangère ou un CHECK ajouté à une table existante, sur SQLite | refusé | la table est reconstruite |
| Fichiers que gen écrit | aucun | une copie de chaque migration dans `gen/migrate`&nbsp;: ajoutez-la au commit avec le reste de `gen/` |

Un programme qui contient des migrations de Rails est un peu plus gros. Le numéro entre crochets a le même effet que dans Rails sur les différences suivantes entre versions. Une migration `[4.2]` crée des `timestamps` qui peuvent être NULL, et des références sans index. Une migration antérieure à `[6.1]` donne à l’index d’une référence polymorphe son nom plus long, et une migration antérieure à `[7.1]` donne à un index long son ancien nom.

Certaines options sont acceptées et ne font rien. `cybertrain db migrate` les liste une seule fois, après la dernière migration, chacune avec la première migration qui la contient&nbsp;:

```text
== options of the migrations that have no effect here
   a jsonb column is a json column here (in 20240101000000 CreateArticles)
   algorithm: has no effect (in 20240101000000 CreateArticles)
   bulk: has no effect (in 20240201000000 ChangeArticles)
```

D’autres sont le `limit:` d’un text ou d’un petit entier, la `precision:` d’un datetime (toujours 6), `collation:`, `comment:`, `unsigned:`, `on_update:` d’une clé étrangère et, sur SQLite, son `name:` (MySQL donne ce nom à la clé, et db/schema.rb le garde), `length:` d’un index, `validate: false` et, dans une migration antérieure à `[7.1]`, une option que Rails ne connaît pas non plus. À partir de `[7.1]`, une option inconnue est une erreur, comme dans Rails.

Ce qui changerait le sens arrête la migration avant sa première étape. Pour la plupart des types, des options et des extensions, le message dit quoi écrire&nbsp;; pour une méthode ou une classe qui n’existe pas, il peut n’en donner que le nom. Voici ce qu’il faut écrire&nbsp;:

| Non disponible | Écrivez |
| --- | --- |
| un `primary_key:` de plusieurs colonnes, un `id:` qui n’est ni un entier, ni `:uuid`, ni `:string` | l’un de ceux-là, et un index unique sur les colonnes |
| `array: true`, `t.hstore` | `t.json`, ou une table à part |
| `t.inet`, `t.cidr`, `t.citext` | `t.string` |
| `t.time` | `t.string` ou `t.integer` |
| `t.xml`, `t.oid` | `t.text`, `t.bigint` |
| `t.point`, `t.line`, `t.lseg`, `t.box`, `t.circle`&nbsp;; `t.path`, `t.polygon` | un `t.float` pour chaque nombre&nbsp;; `t.json` |
| `using: :gin` et les autres index de PostgreSQL | un index ordinaire, ou aucun |
| `enable_extension` | rien&nbsp;: supprimez la ligne |
| `create_view`, les triggers, les tables virtuelles | `execute` avec le SQL |
| `select_value`, `select_rows` et tout ce qui lit des lignes | un seul `execute` qui fait le travail en SQL |
| un modèle, un helper ou `Rails` | `execute` avec le SQL&nbsp;: `cybertrain db migrate` ne charge que les migrations |

gen refuse un fichier, en indiquant la ligne, pour une classe sans version (`< ActiveRecord::Migration`), pour une version qu’il ne connaît pas et pour une classe dont le nom ne correspond pas à celui du fichier. Un fichier dont le nom ne commence pas par un nombre ne s’exécute pas, comme dans Rails&nbsp;; gen le signale par un avertissement. Un `change` à côté d’un `up` ou d’un `down` s’exécute à leur place, comme dans Rails&nbsp;; gen refuse le fichier quand il ne peut pas déterminer à quelle classe appartient ce `change`. Il refuse aussi une migration dont le seul `up` vient d’un `extend` ou d’un `define_singleton_method`&nbsp;: écrivez `def up` dans la classe.

Ce qui reste après une migration qui a échoué&nbsp;:

| | Ce qui reste | Le `db migrate` suivant |
| --- | --- | --- |
| Avant la première étape&nbsp;: une option inconnue, un type absent, `change_column` sur une colonne absente | rien | la même erreur, tant que le fichier n’est pas modifié |
| SQLite | rien&nbsp;: une migration est une seule transaction | la recommence |
| SQLite, avec `disable_ddl_transaction!` | les étapes qui précèdent celle qui a échoué&nbsp;; le message en donne le nombre | s’arrête à la première étape déjà faite |
| MySQL | les instructions qui précèdent celle qui a échoué, car MySQL valide chacune d’elles | la même chose |

Dans les deux derniers cas, annulez à la main ce qui a été appliqué, ou donnez `if_not_exists: true` aux étapes, puis relancez. Un `execute` déjà exécuté s’exécute alors une seconde fois&nbsp;: retirez-le, ou écrivez-le de sorte qu’il puisse s’exécuter deux fois.

Différences avec Rails&nbsp;:

- `rename_index` sur un index absent et `remove_column` sur une colonne absente lèvent une erreur&nbsp;; Rails sur SQLite les ignore.
- `remove_foreign_key` choisit la clé par `column:`, `on_delete:` ou, sur MySQL, `name:`. Si deux clés correspondent encore, l’étape est refusée. SQLite ne garde pas le nom des clés&nbsp;: deux clés identiques ne peuvent donc pas y être distinguées.
- `index_exists?` et les autres questions reçoivent leur réponse avant la première étape, d’après la base de données et les étapes écrites au-dessus. Une question placée sous un `execute` qui change le schéma est refusée&nbsp;: posez-la avant.
- `revert` prend un bloc, pas la classe d’une autre migration.
- `execute` renvoie nil.

## Types de colonnes

| DSL du schéma | SQL | Attribut Ruby |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.uuid` | `VARCHAR(36)` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float, arrondi à l’échelle à l’enregistrement, exact jusqu’à 15 chiffres significatifs |
| `t.exact_decimal :price, precision: 18, scale: 8` | `EXACT_DECIMAL_INT(18,8)`, un entier | BigDecimal ([Décimaux exacts](#exact-decimals)) |
| `t.boolean` | `BOOLEAN` | true / false |
| `t.datetime` | `DATETIME` | Time (UTC, microsecondes) |
| `t.date` | `DATE` | Date |
| `t.json :meta, default: "{}"` | `JSON` | Hash à clés String |
| `t.binary` | `BLOB` | String d’octets ([Colonnes binaires](#binary-columns)) |

L’attribut d’une colonne qui accepte NULL peut aussi valoir nil. `new`,
`update` et `write_attribute` convertissent ce qu’on leur donne (`"42"` dans
une colonne entière donne `42`, `"2026-10-05"` dans une colonne date donne une
Date)&nbsp;; le simple écrivain `post.price = ...` ne convertit pas.
`write_attribute(:id, 5)` (et `Post.new(id: 5)`) fixe l’id, comme `set_id`,
pour un enregistrement construit à la main à partir de colonnes `pluck`ées&nbsp;;
le `save` d’un nouvel enregistrement laisse toujours la base choisir son id. L’INTEGER
de SQLite fait 64 bits, donc `t.bigint` est une colonne entière sous un autre
nom. `t.datetime :x, precision: 6` est accepté&nbsp;; chaque datetime garde
les microsecondes.

`default:` est du texte de littéral SQL, tel que `db/schema.rb` l’écrit&nbsp;:
`"0"`, `"false"`, `"'draft'"`, et `"''"` pour une chaîne vide. Une valeur
vide (`default: ""`, la façon dont Rails écrit la chaîne vide) est refusée par
une `ArgumentError` qui nomme `"''"`, au lieu d’être écrite en un `DEFAULT`
que la base de données ne sait pas lire.

### Les décimaux sont des Float

Rails lit une colonne `decimal` comme un BigDecimal&nbsp;; ici c’est un Float
dans une colonne `DECIMAL(p,s)`, avec ce contrat (`docs/design.md` D73)&nbsp;:

- **Exact jusqu’à 15 chiffres significatifs.** Avec une `precision:` de 15
  ou moins, toute valeur de `scale:` chiffres après la virgule comprise dans
  la précision déclarée est stockée et relue telle quelle. Au-delà de 15
  chiffres, c’est le Float le plus proche&nbsp;: `decimal(18,8)` est exact
  jusqu’à 9,999,999.99999999, non jusqu’à ses dix chiffres entiers déclarés.
- **Arrondi à l’échelle là où il est stocké** (`save`, `update`,
  `update_columns`, `update_all`, les écritures en masse), en s’éloignant de
  zéro, sur les chiffres décimaux&nbsp;: 1.005 à l’échelle 2 donne 1.01,
  comme Rails le stocke, et de la même façon sous CRuby et sous Spinel.
- **Hors plage, c’est une erreur de validation.** Pour une colonne decimal
  dotée d’une précision, `spin run gen` écrit une validation `numericality`,
  si bien que `save` répond false pour une valeur au-delà de la précision,
  pour Infinity et pour NaN au lieu de la stocker.
- **Les sommes sont des sommes de Float.** Arrondissez un total au bord avec
  `Cybertrain::Cast.round_scale(total, 2)`, et non `total.round(2)`.

Gardez l’argent en unités mineures dans une colonne entière
(`price_cents`)&nbsp;: l’arithmétique Integer et `sum` sont exactes.
Lisez un champ de formulaire avec `Cast.minor_units` et affichez-le avec
`minor_units:`&nbsp;; ni l’un ni l’autre ne passe par un Float, si bien que
tout montant sur 64 bits est exact&nbsp;:

```ruby
product.update(price_cents: Cybertrain::Cast.minor_units(params[:price], 2)) # "19.99" is 1999
```

```erb
<%= number_to_currency(product.price_cents, minor_units: 2) %>
```

Le `2` est le nombre de décimales de la devise&nbsp;: 0 pour le yen, 3 pour
le dinar koweïtien (qui demande aussi `precision: 3` pour afficher les
trois). `minor_units` arrondit au demi en s’éloignant de zéro (`"1.005"`
donne 101) et ne lève jamais d’exception pour ce qu’envoie un
formulaire&nbsp;: un champ vide, un texte qui n’est pas en entier un nombre
(`"1,999"`, `"12.5 dollars"`) et un montant au-delà de 64 bits donnent nil.
`new` et `update` transforment en 0 un nil destiné à une colonne entière NOT
NULL&nbsp;: rendez donc la colonne nullable et validez sa présence, ou
vérifiez nil d’abord.

Sur SQLite, vous pouvez aussi déclarer la colonne `t.exact_decimal`, décrite
ci-dessous.

### Décimaux exacts

`t.exact_decimal` est une colonne décimale dont l’attribut est un BigDecimal
et dont chaque chiffre déclaré est stocké et relu (`docs/design.md`
D187)&nbsp;:

```ruby
create_table "invoices" do |t|
  t.exact_decimal "total", precision: 18, scale: 2, null: false, default: "0"
end
```

```ruby
invoice = Invoice.create!(total: "9999999999999999.99")
Invoice.find(invoice.id).total                    # => a BigDecimal, 9999999999999999.99
Invoice.where(total: "19.99").sum(:total)         # => a BigDecimal
```

La colonne contient un entier, le nombre d’unités de sa dernière
décimale&nbsp;: 19.99 à l’échelle 2 est stocké `1999`. Les `=`, `<`,
`ORDER BY`, `MIN`, `MAX` et `SUM` de SQL sont donc des opérations entières, et
exactes.

- **La précision et l’échelle sont toutes deux obligatoires**&nbsp;: une
  précision de 1 à 18, ce que contient un entier de 64 bits, et une échelle de
  0 à la précision.
- **Arrondi à l’échelle à l’affectation**, en s’éloignant de zéro, sur les
  chiffres décimaux, par `new`, `update` et `write_attribute`&nbsp;; le writer
  simple (`invoice.total = ...`) garde jusqu’à l’enregistrement la valeur
  reçue, qui doit être un BigDecimal ou nil.
- **Hors plage, la valeur est refusée, jamais ramenée dans la plage.** `save`
  répond false avec une erreur `numericality`&nbsp;; les écritures qui sautent
  les validations lèvent `Cybertrain::DB::Error` (une contrainte `CHECK` sur
  la colonne), ou `RangeError` au-delà de 18 chiffres.
- **Un champ vide vaut nil**, stocké comme NULL&nbsp;; une colonne NOT NULL
  signale "is not a number" là où `t.decimal` stocke 0.0. Un texte qui n’est
  pas un nombre est refusé avec le même message dans les deux sortes de colonne
  ([Valeurs malformées et valeurs vides](#malformed-and-empty-values)).
- **Les conditions comparent la valeur exacte.** `where(total: "19.995")` à
  l’échelle 2 ne trouve aucune ligne&nbsp;; rien n’est arrondi. Les bornes
  d’un intervalle sont exactes aussi&nbsp;: `where(total: "10".."19.99")`.
- **JSON** contient les chiffres dans une String (`"19.99"`), comme Rails.
  Dans un template, la valeur s’affiche `19.99` et les helpers de nombres
  l’acceptent&nbsp;; calculez et comparez dans le modèle, car les opérateurs
  d’un template n’acceptent pas un BigDecimal.

`sum`, `minimum`, `maximum`, `pluck` et `pick` répondent des BigDecimal, les trois
premiers aussi après un `group`. Les [lecteurs typés](#typed-readers) sont
`sum_decimal`, `minimum_decimal`, `maximum_decimal`, `sum_decimal_by` et
`pluck_decimal`. Ce qui prendrait le nombre stocké pour la valeur lève
`ArgumentError`&nbsp;: les lecteurs `_int` et `_float`, `average` (divisez
la `sum` par `count`), `where_like`, et un fragment SQL qui nomme la
colonne (`where("total > 10")`, `order(Arel.sql("total * 2"))`). Dans le SQL que
vous exécutez vous-même avec `DB.with`, la colonne est ce nombre&nbsp;:
convertissez avec `Cybertrain::ExactDecimal.to_units("19.99", 2)` (1999) et
`Cybertrain::ExactDecimal.from_units(1999, 2)`. Un fragment est vérifié pour
sa propre table et les tables jointes avant lui&nbsp;: écrivez donc `joins`
d’abord.

Il faut SQLite&nbsp;: une migration qui en déclare une sur MySQL est refusée.

**Faire passer une colonne `t.decimal`.** Rien ne convertit une colonne
existante, et `change_column` s’y refuse. Ajoutez une colonne, copiez,
vérifiez, et basculez l’application avant de supprimer l’ancienne (ici
`price`, à l’échelle 2)&nbsp;:

```ruby
class AddExactPriceToProducts < Cybertrain::Migration::Base
  def up
    add_column "products", "exact_price", :exact_decimal, precision: 18, scale: 2
    execute "UPDATE products SET exact_price = CAST(ROUND(price * 100) AS INTEGER) WHERE price IS NOT NULL"
  end

  def down
    remove_column "products", "exact_price"
  end
end
```

`SELECT count(*) FROM products WHERE price IS NOT NULL AND exact_price / 100.0 <> price`
doit répondre 0&nbsp;; examinez chaque ligne comptée. La copie est aussi exacte
que l’était le Float&nbsp;: les chiffres au-delà du quinzième ont été perdus
quand la valeur a été stockée, et doivent être repris à leur source. Une base
créée par Rails stocke les mêmes Float&nbsp;: les étapes sont les mêmes.

### Colonnes JSON

Une colonne `json` contient un objet, lu comme un `Hash` (`{}` pour une
colonne NOT NULL dont le texte n’est pas un objet JSON, nil pour une colonne
qui accepte NULL) et écrit avec `JSON.generate`. Ses valeurs sont emballées,
comme toute valeur JSON analysée sous Spinel&nbsp;: lisez-les avec
`Cybertrain::Cast`&nbsp;:

```ruby
event.meta = { "attempts" => 2, "tags" => ["a", "b"] }
event.save
Cybertrain::Cast.int(event.meta["attempts"])   # => 2
Cybertrain::Cast.array(event.meta["tags"])     # => ["a", "b"]
```

Un texte affecté qui n’est pas un objet JSON fait refuser l’enregistrement
([Valeurs malformées et valeurs vides](#malformed-and-empty-values)). `where`
sur une colonne json lève `ArgumentError`, tout comme `sum`, `minimum`, `maximum` et
`group`. `pluck` répond ce que dit le texte stocké&nbsp;: le Hash, un Array pour `[1, 2]`,
nil pour NULL.

Une valeur stockée dont la racine n’est pas un objet (`[1, 2]`, `"x"`, `3`,
écrits par Rails ou à la main) se lit `{}` par le lecteur Hash, là où Rails
répond l’Array ou le scalaire. La colonne reste alors telle qu’elle a été
stockée&nbsp;: enregistrer le record réécrit son texte. `meta_before_type_cast`
répond le texte stocké quelle que soit sa racine (nil pour NULL), et
`Cybertrain::Cast.json_value` l’analyse en la valeur qu’il contient&nbsp;:

```ruby
event.meta                                                  # => {}
event.meta_before_type_cast                                 # => "[1, 2]"
Cybertrain::Cast.array(Cybertrain::Cast.json_value(event.meta_before_type_cast))   # => [1, 2]
```

Une fois la colonne lue comme objet ou affectée, `meta_before_type_cast`
répond le JSON de ce Hash, ce que `save` écrit (Rails répond le Hash affecté
lui-même). Seules les colonnes json et les attributs enum ont le lecteur `_before_type_cast`. Écrire
une racine qui n’est pas un objet n’est pas pris en charge&nbsp;: stockez une
telle valeur dans une colonne `text`.

Une colonne json est analysée au premier appel de son lecteur, et non au
chargement de la ligne, comme Rails la désérialise&nbsp;: une liste qui ne lit
jamais une grande colonne json des lignes qu’elle charge, y compris par
`includes`, ne paie jamais son analyse. Enregistrer un enregistrement dont la
colonne json n’a été ni lue ni affectée réécrit le texte stocké tel quel&nbsp;;
une validation de la colonne la lit, et donc l’analyse. Le code de
`app/models` lit la colonne par son lecteur (`meta`, `self.meta`), pas par son
ivar&nbsp;: jusqu’à la première lecture ou affectation, `@meta` contient une
valeur provisoire.

### Dates-heures et `db normalize`

Une datetime est stockée comme Rails la stocke dans SQLite&nbsp;:
`2026-10-05 09:00:00` pour une seconde entière, `2026-10-05 09:00:00.123456`
pour tout autre instant (UTC, une espace, et six chiffres de fraction
seulement quand la fraction n’est pas nulle). Elle se lit avec un `T` ou une
espace, n’importe quelle fraction, et `Z` ou un décalage. Une Date donnée à une
colonne datetime, dans une condition ou comme attribut, est son minuit
UTC&nbsp;; pour un jour de `Time.zone`, passez `time.beginning_of_day`. SQLite compare une
datetime comme son texte stocké, et un Time dans `where`, `find_by`,
`where.not` ou `where_between` est lié sous ce même texte&nbsp;: il est égal
à la cellule que CyberTrain ou Rails a écrite pour cet instant, et les deux
largeurs se trient dans l’ordre du temps (à l’exception des horodatages que
`insert_all` de Rails remplit lui-même&nbsp;:
[Reprendre une base de données créée par Rails](#taking-over-a-database-rails-created)). Le JSON (`as_json`, `to_json`)
écrit la forme d’affichage de Rails, `2026-10-05T09:00:00.000Z`. En SQL écrit à la main,
`Cybertrain::Cast.sql_datetime(time)` donne le texte stocké et
`Cast.iso8601(time)` le texte d’affichage.

`db normalize` réécrit les cellules qu’une version antérieure a stockées
sous une autre forme&nbsp;: `2026-10-05T09:00:00Z`, qui se trie après toute
valeur au format Rails, quelle que soit la date, et une seconde entière
écrite avec une fraction nulle, `2026-10-05 09:00:00.000000`, à laquelle un
Time de cet instant n’est pas égal et qui se trie après lui. Lancez-la une
fois après la mise à jour depuis une telle version
([Mise à jour](upgrading.md#notes-by-version))&nbsp;:

```console
$ cybertrain db normalize
normalized articles.created_at: 12 rows (0 unreadable left alone)
normalized articles.updated_at: 12 rows (0 unreadable left alone)
done
```

La commande réécrit chaque cellule de chaque colonne `DATETIME`
(`datetime(6)` compris) qui n’est pas déjà au format stocké, ligne par ligne
dans une seule transaction, et peut être lancée deux fois sans risque. Une
cellule qu’elle ne peut pas lire comme une heure (un texte en trop comme
` UTC`) est laissée telle quelle et comptée. Une table `WITHOUT ROWID`, ou
une table avec une colonne nommée `_rowid_`, est sautée&nbsp;; si elle
contient encore d’anciennes cellules, la commande affiche `skipped t.c:
without rowid (N rows still need normalization)` (ou `declares _rowid_`) et
sort avec 1&nbsp;: mettez ces lignes à jour à la main et relancez-la. Elle
demande SQLite 3.37.0 ou plus récent&nbsp;: CyberTrain lie la libsqlite3 du
système (`sqlite3 --version` l’affiche), et avec une version plus ancienne la
commande s’arrête sur `db normalize failed: ...` avant de lire quoi que ce
soit. En
production, lancez `./<app> db normalize` entre `migrate` et le démarrage des
nouveaux binaires ([déployer la mise à jour](../deploy.en.md#upgrading-the-framework)).

### Dates

Une colonne `date` est une `Date` (`Date.new(2026, 10, 5)`), stockée sous la
forme `2026-10-05`&nbsp;; `where(day: date)` la lie sous ce texte. Le texte
affecté doit être `YYYY-MM-DD`, ou une date-heure, dont le jour est retenu, comme
celui d’un Time&nbsp;: tout le reste se relit comme nil et fait
refuser l’enregistrement
([Valeurs malformées et valeurs vides](#malformed-and-empty-values)). Une colonne date NOT NULL reçoit une validation de présence
générée, si bien que `save` renvoie false avec «&nbsp;can't be blank&nbsp;»
au lieu que la base refuse la ligne&nbsp;; une colonne avec une valeur par
défaut commence avec celle-ci. `Cybertrain::Cast.date_or_nil(params[:from])`
lit un paramètre date de la même façon.

### Valeurs malformées et valeurs vides

Une valeur donnée mais illisible n’est pas une absence de valeur. Pour une
colonne `date`, `datetime` ou `json`, `new`, `update` et `write_attribute`
distinguent les deux, de même que le simple écrivain d’une colonne `date` ou
`datetime` (`event.held_on = params[:held_on]`)&nbsp;:

| Valeur affectée | Colonne acceptant NULL | Colonne NOT NULL |
| --- | --- | --- |
| nil, `""` ou seulement des espaces | nil, stocké comme NULL | json&nbsp;: `{}`&nbsp;; date&nbsp;: «&nbsp;can't be blank&nbsp;»&nbsp;; datetime&nbsp;: nil, que la base refuse si aucune validation ne le fait |
| une valeur que le type ne sait pas lire (`"2026-02-30"`, `"{"`, `"[1]"`) | `save` renvoie false avec «&nbsp;is invalid&nbsp;» | idem |

La ligne garde ce qu’elle contenait. Une colonne datetime lit aussi
`2026-10-05T09:00` et `2026-10-05`, que les champs `datetime-local` et `date`
envoient. Une colonne decimal sans précision répond «&nbsp;is not a
number&nbsp;» pour Infinity et NaN. `save!` lève `Cybertrain::MalformedInput`,
une `RecordInvalid`&nbsp;; si l’action ne la rattrape pas, la réponse est 400,
pas 500.

Les écritures qui sautent la validation (`update_columns`, `update_all`, les
écritures en masse, `save(validate: false)`) stockent NULL ou `{}` pour une
telle valeur. Après une valeur malformée, videz un attribut json avec `update` ou
`write_attribute`&nbsp;: son simple écrivain qui reçoit `{}` laisse
l’erreur en place.

Une cellule stockée illisible (un autre programme l’a écrite) ne lève
rien&nbsp;: le lecteur répond nil, 1970-01-01 pour une date NOT NULL, ou `{}`.
Le journal reçoit une ligne `WARN` par colonne, avec la colonne et l’id de la
première ligne concernée, et l’enregistrement vous dit quelle valeur est une
valeur de remplacement&nbsp;:

```ruby
event.held_on                             # => 1970-01-01
event.unreadable_attribute?(:held_on)     # => true: the cell holds something else
```

`save` laisse une telle cellule telle quelle quand vous changez d’autres
attributs. Affectez une valeur pour la réparer, ou videz une colonne acceptant
NULL avec `update_columns(held_on: nil)`. Une clé `store_accessor` n’est pas
écrite par-dessus un texte json qui n’est pas un objet&nbsp;: l’enregistrement
est refusé.

### Analyser des heures

`Time.iso8601(text)`, `Time.rfc2822(text)` et `Time.strptime(text, format)`
existent sous leurs noms Ruby, et chacun lève `ArgumentError` sur un texte
qu’il ne sait pas lire. `strptime` accepte `%Y %m %d %H %M %S %L %z %Z %b %B
%a %A %j %s %%` (`%Z` seulement `UTC`, `GMT` ou `Z`). `Time.at(ms / 1000.0)`
transforme une époque en millisecondes en Time. Dans l’autre sens,
`time.iso8601` (`iso8601(3)` pour les millisecondes), `xmlschema`, `httpdate`
et `rfc2822` ne demandent pas de `require "time"`&nbsp;: le framework charge la
bibliothèque time de Ruby. `Cybertrain::Cast.time_or_nil(v)` lit une Time, des
secondes d’époque ou ce texte sans lever d’exception (nil pour le reste), et
`Cast.time(v)` fait de même pour une valeur qui doit être une Time&nbsp;:
l’époque, 1970-01-01 00:00:00 UTC, là où `time_or_nil` répond nil, comme
`Cast.date` se rabat sur 1970-01-01.

### Les heures et le fuseau horaire

Un Time est toujours un instant UTC&nbsp;: ce qu’une colonne lit,
`Time.current` et chaque méthode ci-dessous renvoient un `Time` UTC, et il
n’y a pas de TimeWithZone. Ainsi `time.hour` est l’heure UTC, là où Rails
renvoie celle du fuseau. Le fuseau (`c.time_zone`,
[Fuseaux horaires](configuration.md#time-zones)) décide du calendrier&nbsp;: où
commencent un jour, une semaine, un mois ou une année, `Date.current`, et
ce que montrent `l` et `time_tag`.

```ruby
Time.current                         # => le Time UTC de l’horloge (il suit travel_to dans un test)
5.minutes                            # => 300, des secondes entières
2.weeks.ago                          # => un Time, 14 jours avant Time.current
3.days.from_now                      # => un Time
Time.current.months_ago(1)           # => un mois calendaire en arrière, comme 1.month.ago
Time.current.beginning_of_day        # => minuit dans Time.zone, en Time UTC
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => aujourd’hui dans Time.zone
Time.current.in_time_zone.hour       # => l’heure dans Time.zone
```

- Durées&nbsp;: `seconds`, `minutes`, `hours`, `days`, `weeks` et leurs
  singuliers sont des secondes entières (`5.minutes == 300`, là où Rails
  renvoie une Duration)&nbsp;; `ago` et `from_now` renvoient un Time sur
  l’horloge.
- `1.month` et `2.years` n’ont pas de durée en secondes&nbsp;: ce sont des
  `Cybertrain::CalendarSpan`, qui se déplacent dans le calendrier de
  `Time.zone`, si bien que le 31 janvier plus `1.month` est la fin de février.
  `1.month.ago`, `time + 1.year` et `1.month + 2.days` fonctionnent, et aussi
  là où l’on attend des secondes (`expires_in: 1.month`, 2&nbsp;629&nbsp;746 secondes
  comme dans Rails). Une Date accepte les deux&nbsp;: `date + 1.week`,
  `date - 1.month`.
- Sur Time&nbsp;: `beginning_of_day` / `end_of_day`, `_week` (lundi), `_month`,
  `_year`&nbsp;; `advance(years:, months:, weeks:, days:, hours:, minutes:,
  seconds:)` avec des entiers (les années à jours déplacent la date murale
  dans le calendrier du fuseau, le 31 janvier plus un mois étant la fin de
  février&nbsp;; les heures à secondes ajoutent ensuite du temps écoulé)&nbsp;;
  `months_ago`, `months_since`, `years_ago`, `years_since`, `yesterday`,
  `tomorrow`. Une heure murale qu’un passage à l’heure d’été saute avance&nbsp;;
  une qui arrive deux fois prend l’instant le plus tôt. Les méthodes de
  bornes et `advance` acceptent `zone:`, pour un fuseau autre que
  `Time.zone` ([ci-dessous](#a-zone-for-each-record)).
- Comme dans Rails, un Time et une Date ont aussi `past?`, `future?`, `today?`,
  `yesterday?`, `tomorrow?`, `before?`, `after?`, `days_ago`, `weeks_since`,
  `next_week(:friday)`, `next_occurring(:monday)`, `next_month`, `last_year`,
  `beginning_of_quarter`, `all_day` à `all_year` (un Range pour `where`),
  `change(hour: 9)` et les noms `at_beginning_of_...`&nbsp;; un Time a en plus
  `beginning_of_hour`, `noon` et `seconds_since_midnight`. La semaine commence
  le lundi&nbsp;; ces méthodes n’acceptent pas d’autre jour.
- `Time.zone.now`, `.today`, `.local(2026, 3, 1, 9)`, `.parse(text)` et
  `.at(seconds)` existent. Ils renvoient eux aussi un Time UTC, donc
  `Time.zone.now.hour` est l’heure UTC. `parse` lit les formats d’un attribut
  datetime et lève `ArgumentError` pour un autre texte.
- `Time.zone` est le `Cybertrain::TimeZone` configuré&nbsp;; son nom est
  `Time.zone.zone_name`. `time.in_time_zone` (ou
  `in_time_zone("Europe/London")`) renvoie un `Cybertrain::ZonedTime`, une
  valeur avec `year`, `month`, `day`, `hour`, `min`, `sec`, `wday`,
  `yday`, `utc_offset`, `zone` (l’abréviation), `to_time` et `to_date`,
  et les méthodes de bornes et `advance` dans son propre fuseau, qui
  renvoient des Time UTC, et `strftime`, qui écrit son heure murale&nbsp;; elle n’a pas d’autre arithmétique et n’est
  pas stockée. `Time.find_zone!(name)`
  lève `ArgumentError` pour un nom inconnu.
- Les colonnes contiennent toujours du texte UTC, quel que soit le fuseau.

### Un fuseau par enregistrement

`Time.zone` est un seul fuseau pour toute l’application, partagé par toutes
les requêtes&nbsp;: ne le modifiez pas le temps d’un calcul. Quand chaque
compte a son propre fuseau (une colonne `time_zone` contenant un nom IANA),
passez ce fuseau aux méthodes de bornes ou à `advance`. «&nbsp;Aujourd’hui&nbsp;»
pour un compte&nbsp;:

```ruby
now = Time.current
from = now.beginning_of_day(zone: account.time_zone)   # minuit dans le fuseau du compte, en Time UTC
to = now.end_of_day(zone: account.time_zone)
account.orders.where_between(:created_at, from, to)    # les commandes du jour, selon son calendrier

week_ago = now.advance(days: -7, zone: account.time_zone)   # la même heure murale, sept jours plus tôt
week_ago.beginning_of_day(zone: account.time_zone)          # minuit de ce jour-là
```

`zone:` accepte un nom ou un `Cybertrain::TimeZone`, et un nom inconnu (un
nom vide aussi) lève `ArgumentError`, comme `in_time_zone`. Les jours de 23
ou 25 heures sont pris en compte&nbsp;: sept jours avant un minuit, ce n’est
pas toujours 7 * 86&nbsp;400 secondes.

`now.in_time_zone(account.time_zone).beginning_of_day` est le même instant.
C’est aussi un Time UTC, et non un `ZonedTime` (Rails renvoie un
TimeWithZone)&nbsp;; une méthode de calendrier appelée sur le résultat suit
donc de nouveau `Time.zone`&nbsp;: passez-lui `zone:`, comme à la dernière
ligne ci-dessus.

Les autres méthodes de calendrier (`months_ago`, `months_since`, `years_ago`,
`years_since`, `yesterday`, `tomorrow`) n’acceptent pas `zone:` et restent
dans `Time.zone`. Hier, pour un compte, s’écrit
`now.advance(days: -1, zone: account.time_zone)`.

## Conditions et recherches

Les méthodes de requête de la relation générée sont aussi des méthodes de
classe (toutes sauf `or`, `not`, `reverse_order`, `page`, `keyset_page`,
`to_sql` et `update_all_sql`, et
celles qui lisent la relation [comme une liste](#the-records-as-a-list), `to_a`,
`each`, `map`, `size`), si bien que l’écriture
Rails fonctionne telle quelle&nbsp;: `Article.where.not(body: nil)`,
`Article.find_each { }`, `Article.pluck(:id)`,
`Article.group(:state).count`.

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(created_at: from...)`, `where(views: [1..5, 10])` | La même chose&nbsp;: bornes Integer, Float, String, Time et Date, l’une d’elles pouvant être ouverte |
| `where(author: user)`, `where(author: [ann, nil])` | La même chose, pour un `belongs_to` polymorphe aussi |
| `where(id: Like.where(user_id: 1).select(:post_id))` | La même chose&nbsp;: `IN (SELECT ...)` |
| `where("views > ?", 10)`, `where("id IN (?)", ids)`, `where("title = :t", t: "Hi")` | La même chose |
| `where.not(state: "draft")`, `a.or(b)`, `a.merge(b)`, `excluding(article)` | La même chose |
| `rewhere`, `unscope(:order, where: :state)`, `invert_where` | La même chose |
| `order(created_at: :desc)`, `reorder`, `reverse_order`, `in_order_of` | La même chose&nbsp;; le SQL brut est marqué ([Tri](#ordering)) |
| `distinct`, `none`, `ids` | La même chose |
| `select(:id, :title)`, `select("posts.*, score * 2 AS points")` | La même chose&nbsp;; des colonnes seules chargent toujours `id` aussi ([Valeurs et enregistrements d’un SELECT](#values-and-records-of-a-select)) |
| `from`, `with`, `with_recursive`, `create_with`, `reselect`, `except`, `only` | La même chose ([Les parties d’une requête](#parts-of-a-query)) |
| `find(3, 1)`, `find_by!`, `first(2)`, `last(2)`, `take(2)`, `second`, `sole`, `find_sole_by` | La même chose |
| `find_or_create_by`, `find_or_initialize_by`, `create_or_find_by`, `first_or_create` | La même chose, avec un bloc et avec `!` |
| `update_all`, `destroy_all`, `destroy_by`, `delete_by`, `touch_all` | La même chose |
| `find_each(batch_size: 500)`, `find_in_batches`, `in_batches(of: 500)` | La même chose&nbsp;; sans bloc, `each`, `map` et `with_index` suivent |
| `create!`, `update!`, `destroy!`, `record.update_columns(views: 0)` | La même chose |
| `exists?(5)`, `exists?(slug: "x")`, `any?`, `none?`, `many?` | La même chose&nbsp;; une String est un id, donc une condition SQL s’écrit `where("...").exists?`&nbsp;; un Array est un texte SQL et ses valeurs, et une liste de la requête lève une erreur |

- `new`, `create`, `update` et `assign_attributes` lèvent
  `Cybertrain::UnknownAttributeError` (`unknown attribute 'titel' for
  Article.`) pour un nom que le modèle ne sait pas écrire. Un `attr_accessor`
  ou un `def headline=(text)` dans le fichier du modèle suffit à le rendre
  accessible en écriture.
- Les bornes Time et Date d’une Range sont comparées comme le texte stocké
  (qui se trie comme l’instant, et qui est le texte que Rails stocke&nbsp;:
  [Dates-heures et `db normalize`](#datetimes-and-db-normalize)).
  `where_between(:created_at, from, to, exclude_end: true)` est la même
  condition quand vous tenez les deux bornes séparément, nil pour une borne
  ouverte.
- `where(author: record)` compare la clé, et le type d’une association
  polymorphe. Un enregistrement pas encore sauvegardé ne trouve aucune ligne.
  Sous le nom de la clé elle-même, on donne l’id&nbsp;:
  `where(author_id: user.id)`.
- Une condition String est mise entre parenthèses, si bien qu’un `OR` qu’elle
  contient reste à l’intérieur. Ses valeurs sont liées, jamais écrites dans le
  texte&nbsp;: une pour chaque `?`, où un Array est la liste d’un `IN (?)`, ou
  un Hash pour des marqueurs `:name`. Une valeur qui manque ou qui ne sert pas
  lève `ArgumentError`.
- `a.or(b)` donne `((a) OR (b))`&nbsp;; les deux doivent avoir le même
  ordre, la même limite, le même offset et le même `distinct`, et b ne peut rien
  joindre que a ne joigne pas&nbsp;: écrivez les jointures des deux côtés.
- `a.merge(b)` remplace les conditions de a sur les colonnes pour lesquelles b
  en a, prend la limite et l’offset de b, et ajoute son ordre, son `select`,
  ses jointures et ses `includes`. b peut être une relation du modèle d’une
  table jointe ([Joindre des tables](#joining-tables)). `merge` prend aussi un
  Hash des parties d’une requête, `merge(where: { state: "draft" })`&nbsp;;
  `merge(state: "draft")` lève une erreur, comme dans Rails.
- `where` sur une colonne json ou chiffrée lève `ArgumentError`.
- `select(:title, :views)` ne charge que ces colonnes, et `id`, dans les
  enregistrements (`to_a`, `each`, `first`, `last`, `find`, `find_by`,
  `find_each`)&nbsp;; `exists?`, `pluck` et les agrégats ne changent
  pas. `count` compte la colonne quand `select` n’en nomme qu’une, donc sans les
  lignes où elle vaut NULL, comme dans Rails&nbsp;; `count(:all)` compte toutes les
  lignes. Un second `select` ajoute à la liste. Une colonne laissée de côté lève `Cybertrain::MissingAttributeError`
  depuis son lecteur et depuis `read_attribute` (le lecteur d’un belongs_to
  aussi, quand sa clé étrangère est laissée de côté), et n’est pas dans
  `attributes` ni dans `to_json`. `save` n’écrit que les colonnes chargées&nbsp;:
  sélectionnez celles que lisent les validations&nbsp;; `update` et
  `write_attribute` chargent la colonne qu’ils écrivent, comme le simple
  écrivain d’une colonne date ou datetime, mais pas celui d’une colonne d’un
  autre type (`record.body = ...`), que `save` n’écrit pas si elle a été
  laissée de côté. `includes` fonctionne, un belongs_to demandant que sa clé
  étrangère soit sélectionnée.
- `distinct` fait renvoyer chaque valeur une seule fois aux lecteurs de
  colonnes et fait lire des entrées distinctes aux agrégats
  (`SUM(DISTINCT x)`). Après un `select`, les enregistrements
  sont les lignes différentes de ses colonnes, comme dans Rails&nbsp;:
  `Article.select(:state).distinct` en a un par état, et `size` les compte. Ils
  n’ont pas d’id (`record.id` vaut 0, et nil dans `attributes` et `to_json`)&nbsp;:
  écrivez `select(:id, :state)` s’il vous le faut.
  `Article.select(:state).distinct.count` laisse de côté les lignes sans état.
  Après le `select` de plusieurs colonnes, `distinct.count` lève une erreur&nbsp;:
  écrivez `count(:all)`. `average` lève une erreur, puisque Rails n’y regarde pas `distinct`&nbsp;: retirez-le,
  ou écrivez `average_sql("DISTINCT views")`.
- `update_all(hash)` convertit et arrondit comme `save` stocke, sauf que `""`
  se lie à NULL dans une colonne numérique, booléenne, de date ou json (là
  où `save` stockerait 0 / false / `{}`), laisse `updated_at` tranquille et n’exécute aucun callback&nbsp;; `destroy_all`
  détruit chaque enregistrement, callbacks et `dependent:` compris.
- `update_all` prend aussi une liste SQL `SET`, pour une valeur calculée depuis
  la ligne&nbsp;:
  `User.where(id: id).update_all(["failed_attempts = failed_attempts + ?", 1])`,
  une String sans valeurs, ou `update_all(views: Arel.sql("views + 1"))`.
  Chaque expression lit la ligne telle qu’elle était.
  `update_all_sql(sql, binds = [])` est l’ancien nom.
- `find_each`, `find_in_batches` et `in_batches` avancent par id
  (`order: :desc` pour commencer par le plus grand, `start:` et `finish:` pour
  une partie) et respectent la limite et l’offset de la relation. Un ordre de
  la relation est ignoré, avec un avertissement dans le journal. Une ligne
  qu’une jointure trouve deux fois compte deux fois dans `of:`, comme dans Rails. `in_batches`
  donne des relations au bloc et, sans bloc, écrit lot par lot&nbsp;:
  `Article.where(state: "old").in_batches(of: 500).delete_all`.
- Un enregistrement que `find_or_create_by`, `find_or_initialize_by`,
  `first_or_create` ou `create` crée sur une relation commence avec les
  conditions d’égalité de celle-ci&nbsp;:
  `Article.where(state: "draft").find_or_create_by(title: "Hi")` enregistre un
  brouillon. Les conditions écrites en texte SQL n’en font pas partie.
- `find_or_create_by` cherche d’abord&nbsp;; si un autre processus insère la
  ligne entre-temps et qu’un index unique refuse celle-ci, il renvoie cette
  ligne-là. `create_or_find_by` insère d’abord et cherche après un refus. Sans
  index unique sur les colonnes, les deux peuvent créer une ligne en double.
- Les deux prennent un Hash d’attributs, comme `find_or_initialize_by`&nbsp;; un
  texte SQL lève `ArgumentError`.
- Avec SQLite, leur transaction prend le verrou d’écriture dès son début&nbsp;:
  une validation d’unicité faite dedans n’entre pas en conflit avec un autre
  processus. Dans une `transaction` à vous qui a déjà lu, l’insertion échoue
  toujours avec `database is locked` si un autre processus a validé une
  transaction depuis&nbsp;: ouvrez la vôtre avec `transaction(immediate: true)`.
- Le bloc, les validations et les callbacks `before_*` s’exécutent pendant que ce
  verrou est tenu, et toutes les autres écritures les attendent. Faites un
  travail lent, comme un appel HTTP, avant cet appel ou après lui.
- Cette insertion se fait dans un savepoint&nbsp;: une transaction qui
  l’entoure continue quand l’insertion est refusée. Le savepoint annule aussi
  ce que le bloc a enregistré&nbsp;: ces enregistrements redeviennent nouveaux,
  et leur `after_rollback` s’exécute.
- `update_columns` affecte les valeurs, puis exécute un seul UPDATE de ces
  colonnes&nbsp;: aucune validation, aucun callback, `updated_at` intact.

### Une chaîne renvoie une nouvelle relation

Comme dans Rails, chaque méthode de chaînage (`where`, `order`, `limit`, `includes`, un
scope) renvoie une nouvelle relation et laisse telle quelle celle sur laquelle elle est
appelée&nbsp;:

```ruby
published = Article.where(state: "published")
popular = published.where("views > ?", 100)
published.count                                # toujours tous les articles publiés

articles = Article.recent
articles = articles.where(author: author) if author   # gardez la réponse
@articles = articles.to_a
```

- Un appel dont rien n’utilise la réponse ne fait rien. La seule ligne
  `articles.where(state: "published")` laisse les brouillons dans `articles`&nbsp;;
  `cybertrain check` signale une telle ligne.
- Une relation est une requête et ne garde ses enregistrements qu’après `load`, là où
  Rails les garde dès la première lecture. Deux `to_a` font deux requêtes, tout comme
  `each` puis `map`&nbsp;: appelez `to_a` une fois et travaillez sur l’Array, ou appelez
  `load` et continuez avec la relation. `reload` relit les enregistrements, `reset` les
  oublie, et `loaded?` dit s’ils sont là.
  Une association que `includes` a chargée a bien ses enregistrements
  ([Précharger](associations.md#preloading-with-includes)).
- `page` et `keyset_page` répondent un objet page et restreignent la relation sur
  laquelle ils sont appelés, dont le `to_a` donne ensuite les lignes de cette page
  ([Pagination](#pagination)). Comptez avant, ou appelez-les sur une copie&nbsp;:
  `articles.dup.page(2)`. Une relation dans une constante a toujours besoin de la
  copie&nbsp;: `LATEST.page(2)` restreint `LATEST` pour toutes les requêtes suivantes.

### Les enregistrements comme une liste

Une relation répond aux méthodes d’une liste de ses enregistrements. Chacune les charge,
comme `to_a`, et la plupart répondent un Array&nbsp;:

```ruby
articles = Article.order(:id)
articles.map(&:title)
articles.select { |article| article.views > 100 }   # select(:title) choisit les colonnes
articles.group_by(&:state)                          # les enregistrements, en Ruby
articles.sum { |article| article.title.size }
articles.first(3)                                   # LIMIT 3 ; par id sans autre ordre
articles[0, 5]
```

- Ce sont celles d’Enumerable et la plupart de celles d’Array, avec `index_by`,
  `index_with`, `in_groups_of`, `including`, `exclude?` et `compact_blank`
  d’ActiveSupport. `fourth`, `fifth`, `second_to_last` et leurs semblables existent,
  avec `!` aussi.
- `size`, `length`, `any?`, `empty?`, `present?` et `include?(article)` ne demandent à
  la base que ce qu’il leur faut. `length` compte, comme `size`.
- N’existent pas&nbsp;: `lazy`, `to_set`, `chunk`, `slice_before`, `slice_after`,
  `grep`, `in_groups` et `to_sentence`, ni un nombre pour `min`, `max`,
  `min_by` et `max_by`. Écrivez `to_a.` devant ceux qu’a un Array&nbsp;:
  `articles.to_a.min_by(2) { |article| article.views }`.
- `==` compare les enregistrements et leur ordre avec ceux d’une autre relation ou
  d’un Array, et les charge pour cela. Entre deux relations, Rails compare le SQL.
- Une vue parcourt un Array&nbsp;: donnez-lui donc `to_a`
  ([Langage de template](template-language.md)).
- `articles.to_json(only: [:id, :title])` et `as_json` prennent les options d’un
  enregistrement ([Formats et `respond_to`](requests.md#formats-and-respond_to)).

### Formes qui lèvent une erreur

Ces formes lèvent `ArgumentError`, sauf mention contraire dans la table&nbsp;;
la plupart des messages disent quoi écrire&nbsp;:

| Rails | À écrire |
| --- | --- |
| `where(author_id: user)` | `where(author: user)` ou `where(author_id: user.id)` |
| `where(id: Like.select(:id, :post_id))` | une sous-requête qui sélectionne une seule colonne |
| `order("views * 2 DESC")` | `order(Arel.sql("views * 2 DESC"))` |
| `unscoped { Article.count }` d’un modèle qui a un `default_scope` | `Article.unscoped.count` |
| `count("LOWER(title)")` | `count(Arel.sql("LOWER(title)"))`&nbsp;; `count("DISTINCT title")` fonctionne tel quel |
| `find_each(cursor: ...)`, `in_batches(load: true)` | les options sont `start:`, `finish:`, `order:` et la taille |
| `update([1, 2], [{ ... }, { ... }])` | `find([1, 2]).each { \|article\| article.update(...) }` |
| `limit(5).sum(:views)`, `minimum`, `maximum` | `unscope(:limit).sum(:views)` pour toutes les lignes, ce que répond Rails&nbsp;; `sum_int(:views)` ou `pluck(:views).compact.sum` pour les cinq |
| `includes(:comments).pluck(:id)`, `sum`, `average` | `preload` à la place d’`includes`&nbsp;; `eager_load` pour la jointure de Rails, où un enregistrement vient une fois par commentaire |
| `pluck(Arel.sql("title, views"))` | un `Arel.sql` pour chacune&nbsp;: `pluck(:title, :views)` |
| `group(:state).to_a`, `each`, `pluck(:state)` hors de `app/` | la requête dans un scope ou une méthode du modèle ([Groupes](#groups-group-and-having)) |
| `group(:state).recent.count` (cette méthode n’existe pas) | le scope d’abord&nbsp;: `recent.group(:state).count` |
| `{ articles: articles }.to_json` | `render json: { articles: articles }`, `{ articles: articles.as_json }.to_json` |
| `articles.lazy`, `to_set` (ces méthodes n’existent pas) | [Les enregistrements comme une liste](#the-records-as-a-list) |

### Les parties d’une requête

```ruby
Article.create_with(state: "draft").find_or_create_by(title: "Hi")   # seul un nouvel article reçoit state
Article.recent.except(:order, :limit)                                 # sans ces parties
Article.recent.only(:where)                                           # avec celles-ci seulement
Article.select(:id).reselect(:title)                                  # à la place du premier select

Article.from(Article.where(views: 10..), :articles).order(:title)     # une requête comme table
busy = Comment.group(:article_id).having("COUNT(*) > ?", 9).select(:article_id)
Article.with(busy: busy).joins("JOIN busy ON busy.article_id = articles.id")
Article.with_recursive(steps: [Arel.sql("SELECT 1 AS n"), Arel.sql("SELECT n + 1 FROM steps WHERE n < 9")])
```

- `from` prend une relation avec un nom, ou le SQL qui suit `FROM`. Les conditions
  nomment la table du modèle&nbsp;: donnez donc ce nom à la requête.
- `with` prend des relations, des `Arel.sql("SELECT ...")`, ou un Array de ceux-ci,
  réunis par un `UNION ALL`.
- `async_count`, `async_sum`, `async_minimum`, `async_maximum`, `async_average`,
  `async_pluck`, `async_pick`, `async_ids` et `load_async` existent et exécutent la
  requête aussitôt&nbsp;: `value` donne la réponse.
- `uncached { ... }` exécute son bloc. Il n’y a pas de cache de requêtes à couper.

## Scopes

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  POPULAR = 100

  scope :recent, -> { order(created_at: :desc) }
  scope :popular, ->(least = POPULAR) { where("views >= ?", least) }
  scope :between, ->(from:, to: nil) do
    found = where("views >= ?", from)
    to ? found.where("views <= ?", to) : found
  end
  scope :titled, ->(title) { where(title: title) if title }
end

Article.recent.popular.between(from: 200).limit(5).to_a
```

Un scope prend une lambda ou une proc avec des paramètres de toute sorte, sur
autant de lignes qu’il en faut, ou un objet qui a une méthode `call`. Il s’appelle
sur le modèle et sur n’importe quelle relation. Comme dans Rails, un scope qui
répond nil ou false ne restreint rien&nbsp;: il donne une copie de la relation sur
laquelle il a été appelé. Contrairement
à Rails, une méthode de classe du modèle (`def self.search`) ne s’appelle pas sur
une relation&nbsp;: pour `Article.recent.search("x")`, écrivez un scope.

`spin run gen` recopie le corps dans une méthode de la relation du modèle et ne
l’exécute jamais. Un corps qui nomme quelque chose que la relation n’a pas échoue
donc quand Spinel compile `gen/models`, à la ligne générée.

gen refuse, avec le fichier, la ligne et la raison&nbsp;:

- un scope nommé comme une colonne, un autre scope, une méthode de requête
  (`where`, `count`, `take`, `without`), une méthode de la
  [liste](#the-records-as-a-list) (`filter`, `index`, `sample`), une méthode de tout
  objet (`hash`, `then`, `raise`) ou d’une relation d’ici (`preloaded`), ou comme un mot-clé de
  Ruby (`for`)&nbsp;;
- un corps qui appelle une méthode de classe du modèle par son seul nom&nbsp;: écrivez
  `Article.the_method`&nbsp;;
- un bloc de méthodes d’extension (`scope :x, -> { } do ... end`)&nbsp;: écrivez un
  scope par méthode&nbsp;;
- `_1` comme paramètre&nbsp;: nommez-le, ou utilisez `it`.

### Une condition dans chaque requête&nbsp;: `default_scope`

```ruby
class Post < ApplicationRecord
  default_scope { where(draft: false).order(:title) }
end

Post.count                # drafts are left out
Post.unscoped.count       # every row
Post.new.draft            # => false
```

Chaque requête du modèle commence par lui, de même que les associations vers le
modèle, `includes`, `joins` et une sous-classe sur la même table. `unscoped`
l’enlève, et `unscope(:order)` ou `rewhere(draft: true)` en enlève une partie.
`update` et `destroy` d’un enregistrement, `reload` et la règle `uniqueness`
regardent toutes les lignes, comme dans Rails. Un nouvel enregistrement prend les
valeurs de ses égalités.

- Un modèle a un seul `default_scope`&nbsp;: écrivez-y toutes les conditions. Une
  sous-classe sur la table de son parent ne peut pas avoir le sien.
- Il ne prend ni arguments ni `all_queries:`, et ne peut pas utiliser `group` ou
  `limit`.
- `Post.unscoped { ... }` lève une erreur, car les requêtes du bloc garderaient le
  scope&nbsp;: appelez-les sur `Post.unscoped`.
- `Post.unscoped.new` prend aussi ses valeurs&nbsp;; dans Rails, non.

## Requêtes au-delà de `where`

Au-delà des conditions ci-dessus, les compteurs, les statistiques et les
champs de recherche dont la plupart des applications ont besoin sont des
méthodes à part (`docs/design.md` D22, D270) plutôt qu’un constructeur de
requêtes&nbsp;; chacune prend des noms de colonnes SQL, vérifiés et mis entre
guillemets (tout le reste est une `ArgumentError`), et lie chaque valeur&nbsp;:

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ... ; renvoie le nombre de lignes écrites
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Stat.upsert({ project_id: 1, key: "/", calls: 1 }, unique_by: [:project_id, :key])  # la forme de Rails
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- Les valeurs `update` d’`upsert` sont du texte SQL, comme `order_sql`&nbsp;: ne les construisez jamais à partir de
  données de la requête. Un `update` vide donne `DO NOTHING`. `upsert` et
  `increment` ne chargent aucun modèle et n’exécutent ni validation ni
  callback&nbsp;; `upsert` convertit chaque valeur comme `save` la stocke et,
  avec `conflict:`, ne remplit aucun horodatage. Sans `conflict:`, c’est un
  `upsert_all` d’une ligne, avec ses options `unique_by:`, `update_only:` et
  `record_timestamps:` ([Écritures en masse](#bulk-writes)), et avec l’option
  `on_duplicate:` de Rails (`:skip`, `:update` ou
  `Arel.sql("calls = stats.calls + 1")`). Les deux formes renvoient le nombre de
  lignes écrites, pas le résultat de Rails. Avec `returning: [:id]`, la réponse est
  la liste des lignes, chacune un Hash.
- Avec un `limit` / `offset`, `increment` travaille sur cette fenêtre,
  comme le font `count` et `delete_all` (par une sous-requête).
- `where_like` échappe `\`, `%` et `_` dans le texte pour vous, et recherche
  une sous-chaîne (sans tenir compte de la casse pour l’ASCII, comme le LIKE de
  SQLite). Une recherche par préfixe écrit son propre motif&nbsp;:
  `Article.all.where_sql("title LIKE ? ESCAPE '\\'", [Cybertrain::Cast.like_escape(q) + "%"])`.
- Pour du SQL écrit à la main, `Cybertrain::Cast.binds(a, b, c)` construit
  l’Array de binds que prend `execute` (un Time au format datetime stocké, une
  Date en `YYYY-MM-DD`, les booléens en 1/0)&nbsp;:
  `Cybertrain::DB.with { |c| c.execute(sql, Cybertrain::Cast.binds(id, since)) }`.
- `Cybertrain::Cast.hash(v)` / `Cast.array(v)` restreignent une valeur JSON
  analysée à un Hash / un Array, ou à un nouveau conteneur vide quand elle n’en
  est pas un. Elles
  renvoient une copie superficielle typée, pas `v` lui-même&nbsp;;
  `Cast.empty_hash` / `Cast.empty_array` sont les conteneurs vides
  pré-typés.

### Les valeurs des colonnes&nbsp;: `pluck` et `pick`

```ruby
Article.pluck(:id)                                      # => [1, 2, 3]
Reading.order(:id).pluck(:observed_at, :value)          # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)                    # => [1, 1.0], ou nil
Comment.joins(:article).pluck("articles.title", :body)  # la colonne d’une table jointe
Article.pluck(Arel.sql("LENGTH(title)"))                # du SQL, marqué comme tel
```

Comme dans Rails, `pluck` répond un Array plat pour une colonne et un Array par
ligne pour plusieurs, et `pick` le premier d’entre eux (`LIMIT 1`) ou nil. Une
cellule est ce que répond le lecteur de l’attribut&nbsp;: un Integer, un Float (float
et decimal), `true` / `false`, un Time UTC, une Date, le libellé d’un enum, le
texte d’une colonne chiffrée, ou nil. La cellule d’un `Arel.sql` est ce que donne
la base. Aucun enregistrement n’est créé et aucun callback ne s’exécute. Un nom qui
n’est pas une colonne lève `ArgumentError`, avant la requête.

### Agrégats

```ruby
Article.sum(:views)                     # 0 sans aucune ligne
Article.maximum(:created_at)            # un Time ; nil sans aucune ligne
Article.average(:views)                 # un Float, ou nil
Article.calculate(:minimum, :views)
Order.sum(Arel.sql("price * quantity"))
```

- `sum`, `minimum` et `maximum` répondent selon le type de la colonne&nbsp;: un
  Integer, un Float, un BigDecimal pour un [décimal exact](#exact-decimals), et,
  pour les deux derniers, un Time, une Date ou une String. `minimum` et `maximum`
  d’un enum sont la valeur stockée.
- `sum` et `average` prennent une colonne de nombres. Comptez les lignes d’un booléen avec
  `where(featured: true).count`.
- `sum`, `minimum` et `maximum` d’une relation qui a une limite ou un offset lèvent
  une erreur ([Formes qui lèvent une erreur](#forms-that-raise)). `average` fait la
  moyenne des lignes de la fenêtre, là où Rails les regarde toutes.
- `average` prend le nom d’une colonne (pour un booléen, c’est la part de true) ou
  `Arel.sql(...)`, comme les autres. `average_sql("price * quantity")` revient au même.
- Après l’`includes` d’un `has_many` ou d’un `has_one`, `sum` et `average` lèvent une erreur, comme
  `pluck`&nbsp;: Rails joint alors l’association et compte un enregistrement une fois
  par enfant. Prenez `preload`, qui ne change aucun calcul. `count(:state)` compte
  les valeurs différentes après `includes`, comme dans Rails.

### Groupes&nbsp;: `group` et `having`

```ruby
Article.group(:state).count                       # => {"draft" => 1, "published" => 3}
Article.group(:state, :featured).maximum(:views)  # => {["draft", true] => 10, ["published", false] => 200}
Comment.group(:article).count                     # => {#<Article id: 1> => 2, #<Article id: 3> => 1}
Article.group(:state).having("COUNT(*) > ?", 1).sum(:views)
Article.group(:state).order(count_all: :desc).limit(3).count
Article.group(Arel.sql("strftime('%Y-%m', created_at)")).count   # le strftime de SQLite

Review.select("book_id, COUNT(*) AS total").group(:book_id).each { |row| row.total }   # un enregistrement par groupe
Review.group(:book_id).pluck(:book_id)
```

- Comme dans Rails, `group` donne un Hash avec une valeur par groupe quand `count`,
  `sum`, `minimum`, `maximum` ou `average` suit, et des enregistrements partout ailleurs. Une clé est ce que répond le lecteur de l’attribut (nil
  pour NULL), un Array de ces valeurs pour plusieurs colonnes, et l’enregistrement
  pour un `belongs_to`, qu’une requête de plus charge.
- L’ordre des clés n’est pas garanti. Triez par la colonne ou par la valeur, qui
  s’appelle `count_all`, `sum_views`, `maximum_created_at`. `limit` et `offset`
  coupent la liste des groupes.
- `where`, `joins`, `order`, `merge` et leurs semblables peuvent suivre `group`. Devant
  un calcul, un scope et `includes` se placent avant `group`. MySQL refuse un tri par une colonne qui n’est pas
  groupée&nbsp;: retirez celui d’un scope, `Article.recent.reorder(nil).group(:state)`.
- Lequel des deux, gen le lit dans les fichiers de `app/`&nbsp;: dans la suite de la
  chaîne et, pour un scope, une méthode ou une variable, dans l’usage que
  l’application fait de ce nom. Un scope employé des deux façons compte comme celui
  d’un calcul&nbsp;: écrivez-en un second pour les enregistrements. Hors de `app/` (dans
  `lib/` et `test/`), `group` sert toujours à un calcul, et `to_a` ou `pluck` derrière lui
  lève une erreur&nbsp;: mettez la requête dans le modèle.
- Les enregistrements d’un groupe ne répondent à aucun calcul. Demandez leur nombre à
  `to_a.size`.
- `having` sans `group` lève une erreur.
- Une colonne json ou chiffrée, une association polymorphe et un nom qui n’est pas
  une colonne lèvent `ArgumentError`. `regroup`, et `group` avec plusieurs colonnes
  dans une seule String, n’existent pas.

### Lecteurs typés

Les méthodes ci-dessus répondent une valeur dont le type dépend de la colonne, et le
compilateur ne l’apprend donc qu’à l’exécution. Pour chacune, il existe des lecteurs
qui nomment le type&nbsp;:

```ruby
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   (existent aussi : pluck_str, pluck_float)
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Stat.where(project_id: 1).sum_int(:calls)                 # existe aussi : sum_float
```

| Nom de Rails | Typé |
| --- | --- |
| `pluck(:id)` | `ids`, `pluck_int`, `pluck_str`, `pluck_float`, `pluck_decimal` |
| `sum(:views)` | `sum_int`, `sum_float`, `sum_decimal` |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `minimum_float`, `minimum_time`, `minimum_decimal`, et `maximum_` avec les mêmes terminaisons |
| `sum(Arel.sql("price * quantity"))` | `sum_float_sql("price * quantity")`, `minimum_float_sql`, `maximum_float_sql`, `average_sql` |
| `group(:kind).count` | `count_by(:kind)` |
| `group(:kind).sum(:value)` | `sum_int_by(:kind, :value)`, `sum_float_by`, `average_by`, et `_by` pour les minimums et les maximums |
| `group(:kind).having("SUM(value) > ?", 2)` | `having("SUM(value) > ?", 2).sum_float_by(:kind, :value)`&nbsp;; `having_sql(text, [2.0])` est l’ancien nom |

- Écrivez par défaut les noms de Rails. Prenez un lecteur typé quand les valeurs
  entrent dans beaucoup de calculs, pour les lignes d’une limite ou d’un offset, que
  `sum_int` et ses semblables additionnent, et quand du texte est la meilleure clé.
- Les lecteurs `_by` répondent un `Hash{String => T}` dont la clé est la
  valeur de la colonne de groupe en texte, en ordre croissant&nbsp;; NULL et `""`
  partagent la clé `""`. Avec une limite ou un offset, ils groupent les lignes de
  cette fenêtre, là où `group(...).limit(3)` coupe la liste des groupes&nbsp;; avec
  `having` en plus, ils lèvent une erreur.
- Les expressions `_sql` et `having` sont du SQL de confiance, comme `order_sql`.
- Sous `distinct`, ils lisent des entrées distinctes (`SUM(DISTINCT x)`)&nbsp;; avec en
  plus une limite, la fenêtre est formée des n premières valeurs distinctes.
- Un agrégat sur une expression *et* un groupe s’écrit
  `group(:kind).sum(Arel.sql("price * quantity"))`, ou avec `DB.with`.

## Votre propre SQL

### Expressions&nbsp;: `arel_table`

```ruby
posts = Post.arel_table

Post.where(posts[:score].gt(3).or(posts[:title].matches("%ruby%")))
Post.order(posts[:score].desc.nulls_last, posts[:title].lower.asc)
Post.joins(:author).where(Author.arel_table[:name].eq("Ann"))
Author.where(Post.where("posts.author_id = authors.id").arel.exists)   # une sous-requête
```

Une colonne de `arel_table` a `eq`, `not_eq`, `gt`, `gteq`, `lt`, `lteq`, `in`,
`not_in`, `between`, `matches` et `does_not_match`&nbsp;; `and`, `or` et
`not`&nbsp;; `asc`, `desc`, `nulls_first` et `nulls_last`&nbsp;; `lower`, `count`,
`sum`, `average`, `minimum` et `maximum`&nbsp;; `+`, `-`, `*` et `/`&nbsp;; et
`as`. Ce qu’elles renvoient et `Arel.sql(...)` les ont aussi. Les valeurs sont
liées, jamais écrites dans le SQL. `where`, `order`, `select`, `pluck`, `group`
et les agrégats les acceptent.

Les classes internes d’Arel n’existent pas ici&nbsp;: au lieu de `Arel::Nodes`,
`Arel::Table.new`, `project` ou d’une jointure construite à la main, écrivez
`Arel.sql(...)` ou une clause JOIN dans `joins`.

### Valeurs et enregistrements d’un SELECT

```ruby
posts = Post.where("posts.author_id = authors.id").select(Arel.sql("COUNT(*)"))
author = Author.select(:id, :name, posts.as("total")).first!
author.total                                        # => 2, le nombre d’articles

Post.select("posts.*, score * 2 AS points").first!.points
Post.find_by_sql(["SELECT * FROM posts WHERE score > ?", 3])        # [Post, ...]
Post.count_by_sql(["SELECT COUNT(*) FROM posts WHERE score > ?", 3])  # => 2
```

- Un enregistrement répond à un nom qui n’est pas une colonne quand le SQL le
  nomme là où gen peut le lire&nbsp;: `AS points` ou `.as("total")`, dans un
  fichier de `app/` ou `lib/`. Pour un autre nom, demandez
  `read_attribute(:points)`. Un enregistrement dont la requête ne l’a pas
  sélectionné lève `MissingAttributeError`.
- La valeur est celle que donne la base de données&nbsp;: une heure y est du texte.
- Comme dans Rails, cette valeur figure dans `attributes`, et donc dans `as_json` et
  `render json:`, sous le nom que le SELECT lui donne. `only:` et `except:` acceptent
  aussi ce nom&nbsp;: `author.as_json(except: [:total])`.
- Comme dans Rails, une String donnée à `select` est du SQL&nbsp;: ne la construisez jamais
  à partir de données de la requête. Des colonnes seules (`"id, title"`) sont lues comme
  des colonnes.

### Instructions&nbsp;: `connection`

```ruby
connection = ActiveRecord::Base.connection
connection.select_value("SELECT MAX(score) FROM posts")
connection.select_rows("SELECT title, score FROM posts")      # [["Hi", 3], ...]
connection.select_all(Post.where(score: 3)).to_a              # [{"id" => 1, ...}, ...]
connection.exec_update("UPDATE posts SET score = score + 1")  # => 4
connection.execute("DELETE FROM posts WHERE title = #{connection.quote(title)}")
```

Elle a `execute`, `exec_query`, les méthodes en `select_`, `insert`, `update`,
`delete`, `exec_update`, `exec_delete`, `quote` et ses semblables, `transaction`,
`table_exists?` et `column_exists?`. `lease_connection` et `with_connection`
donnent le même objet.

- C’est la connexion qu’utilise la requête ou la transaction en cours. Il n’y a ni
  pool à interroger ni `connected_to`.
- `execute` renvoie les lignes dans un Array de Hash, sur MySQL aussi.
- `to_sql` écrit les valeurs dans le texte, qui s’exécute donc tel quel.

Les données de la requête HTTP n’entrent jamais dans le texte SQL&nbsp;: liez-les,
comme dans `["... > ?", value]`, ou passez-les par `quote`.

## Jointures (joins)

`joins` et `left_outer_joins` prennent des noms d'associations, comme dans Rails, et écrivent la jointure à partir de l'association : un `belongs_to`, un `has_many` ou `has_one` (avec `as:`, le type aussi), une association `through:` (chaque table du chemin) et un `has_and_belongs_to_many`, chacun avec son scope.

```ruby
Film.joins(:critiques)                         # INNER JOIN critiques ON critiques.film_id = films.id
Film.joins(:studio, :genres)                   # several; :genres joins castings, then genres
Film.joins(critiques: :critic)                 # nested, as includes takes them
Film.joins(:critiques).where(critiques: { approved: true }).distinct
Film.joins(:critiques).merge(Critique.where(approved: true)).distinct
Film.joins(:studio).order(studio: { name: :desc })   # or order("studios.name DESC")
Film.eager_load(:studio).where(studio: { name: "A" })  # a LEFT OUTER JOIN, and preloaded
Film.left_outer_joins(:critiques).count        # left_joins too
Film.where.missing(:critiques)                 # films without one
Film.where.associated(:studio)                 # films with one
Film.joins("LEFT JOIN studios s ON s.id = films.studio_id")
```

- Une relation jointe qualifie ses propres colonnes (`films`.`title`), si bien qu'un nom présent dans les deux tables n'est pas ambigu ; `where(critiques: { stars: 4 })`, ou `where("critiques.stars" => 4)`, est une condition sur la table jointe, sous le nom de l’association ou celui de la table, et prend ce que `where` prend pour les colonnes du modèle. Les valeurs sont converties selon les colonnes de cette table, et ses colonnes json et chiffrées sont refusées.
- Une jointure `has_many` donne une ligne par correspondance : ajoutez `distinct` pour avoir chaque enregistrement une fois.
- `count`, `exists?`, `pluck`, `ids`, `group`, `page`, `find_each` et les agrégats s'exécutent sur la jointure. `update_all` et `delete_all` écrivent les lignes trouvées par `id IN (SELECT ...)`, comme Rails.

Ce qui diffère de Rails :

- Une table n'est jointe qu'une fois : une seconde jointure de la même table, comme une association auto-référente, lève `ArgumentError` (Rails lui donne un alias). Écrivez alors la jointure en String.
- Un `belongs_to` polymorphe ne peut pas être joint (Rails le refuse aussi).
- Un Hash à l’intérieur du Hash d’une table jointe lève `ArgumentError`. Nommez directement la table plus éloignée&nbsp;: `Film.joins(critiques: :critic).where(critics: { name: "Ann" })`. Il en va de même du Hash d’une association qui revient à la même table&nbsp;: joignez-la par une String, avec un alias.
- Les types des colonnes d’une table jointe par une String sous un alias ne sont pas connus&nbsp;: les valeurs sont liées telles quelles, et ses colonnes json et chiffrées ne sont pas refusées.
- La lecture des colonnes de la table jointe dans les enregistrements (`select("films.*, critiques.stars")`) n’est pas disponible. `pluck`, `group` et les agrégats les prennent&nbsp;: `Film.joins(:critiques).pluck(:title, "critiques.stars")`.

## Écritures en masse

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
Article.insert({ title: "One", body: "..." })             # one row; insert! raises on a duplicate
```

`insert_all` écrit de nombreuses lignes en instructions `INSERT` multi-lignes
avec `ON CONFLICT DO NOTHING`, en sautant une ligne qui entre en collision
avec une ligne existante&nbsp;; `insert_all!` lève une erreur à la
place&nbsp;; `upsert_all` met à jour la ligne en collision avec
`ON CONFLICT (unique_by) DO UPDATE`. Le résultat est l’ensemble des lignes de
`RETURNING` (par défaut `[{"id" => 3}, ...]`), converties selon leur type, si
bien que `.size` est le nombre de lignes écrites.

- Chaque ligne a les mêmes clés, sinon `ArgumentError` avant toute
  écriture&nbsp;; une colonne inconnue, ou des lignes sans clé (`[{}]`),
  lèvent de la même façon. Les colonnes
  qu’aucune ligne ne nomme prennent le DEFAULT de la table.
- Les valeurs reçoivent les conversions que leur donne `save` (un Time au
  format stocké, un Hash en JSON, un decimal arrondi à son échelle, une Date
  en texte).
- `upsert_all` met à jour les colonnes que fournissent les lignes, sauf `id`,
  les colonnes de `unique_by` et `created_at`&nbsp;; `update_only:` restreint
  cette liste, et un nom qu’elle contient mais que les lignes ne fournissent
  pas est ignoré.
- `returning:`, `unique_by:` et `update_only:` acceptent un Array ou un seul
  nom (`returning: :id`)&nbsp;; `false` n’en désigne aucun&nbsp;; toute autre
  valeur lève `ArgumentError`.
- `created_at` / `updated_at` reçoivent un seul `now` pour tout l’appel quand
  la table les a et que les lignes ne les donnent pas, sauf avec
  `record_timestamps: false`.
- Les instructions sont découpées selon la limite de binds de SQLite et
  s’exécutent dans une seule transaction (qui rejoint une transaction déjà
  ouverte), si bien qu’un échec ne laisse rien de l’appel&nbsp;; dans une
  transaction que vous avez ouverte, c’est votre rollback qui décide.
- Aucune validation, aucun callback ni chiffrement ne s’exécute&nbsp;: une
  colonne chiffrée dans une ligne lève `ArgumentError`. Comme dans Rails, un
  doublon sauté consomme quand même un id.
- `RETURNING` demande SQLite 3.35.0 ou plus récent (la bibliothèque du
  système que lie CyberTrain)&nbsp;; une version plus ancienne refuse
  l’instruction avec sa propre erreur de syntaxe (`Cybertrain::DB::Error`).

## Écrire une colonne, les compteurs et `touch`

Les raccourcis de Rails pour écrire une ou deux colonnes sans `save` complet :

```ruby
post.update_column(:title, "Draft")    # update_columns of one column
post.update_attribute(:title, "Hi")    # assign, then save(validate: false)
post.save(validate: false)             # the callbacks run, validation does not
post.increment!(:views)                # UPDATE posts SET views = COALESCE(views, 0) + 1
post.decrement!(:likes, 2, touch: true)
post.toggle!(:published)               # flip, then update_attribute
post.touch                             # updated_at = now
post.touch(:last_comment_at, time: Time.utc(2026, 1, 1))
Post.increment_counter(:views, post.id)
Post.update_counters([1, 2], views: 1, likes: -1, touch: true)
```

- `increment(:views, by)` / `decrement` / `toggle` changent l'attribut en mémoire seulement et renvoient l'enregistrement ; un compteur nil compte pour 0, et `toggle` change nil en true.
- `increment!` / `decrement!` additionnent en SQL, si bien que deux processus qui incrémentent en même temps comptent tous les deux, et mettent aussi l'attribut à jour en mémoire, sans laisser de changement en attente. Aucune validation ni callback ne s'exécute. `touch: true` met aussi `updated_at` dans le même UPDATE (un nom de colonne, ou un Array de noms, met aussi celles-ci) puis exécute `after_touch`.
- `touch(*names, time: nil)` met `updated_at` (si la table l'a) et les colonnes nommées en un seul UPDATE, puis exécute `after_touch` ; aucune validation ni callback de save ne s'exécute. Sans rien à écrire, il n'écrit rien. Un enregistrement nouveau ou détruit lève `ArgumentError`.
- `Post.update_counters(id, counters)` prend un id ou un Array d'ids et écrit tous les compteurs en un seul UPDATE sans charger d'enregistrement ; `increment_counter(:views, id, by: 1, touch: nil)` et `decrement_counter` sont les formes à une colonne. Chacun renvoie le nombre de lignes mises à jour. Une relation a aussi `update_counters(views: 1)`.

`belongs_to :post, touch: true` fait un touch du parent après la création, la mise à jour, la destruction ou le touch de l'enfant ; `touch: :last_comment_at` met aussi cette colonne du parent. Un enfant déplacé vers un autre parent fait un touch des deux. Comme un parent touché exécute son propre `after_touch`, une chaîne de `belongs_to ..., touch: true` remonte jusqu'en haut, ce sur quoi reposent les caches de vues imbriqués.

Ce qui diffère de Rails :

- Les heures sont en UTC à la seconde, comme `created_at` et `updated_at`, et `time:` ne prend qu'un Time.
- `touch:` est refusé avec `polymorphic: true` (`cybertrain gen` lève une erreur).
- Les erreurs sont des `ArgumentError` (Rails lève `ActiveRecordError`) ; une colonne de touch qui n'existe pas est refusée par `cybertrain gen` pour `belongs_to`, et à l'exécution pour `touch` et `increment!`.
- `no_touching` et `touch_later` ne sont pas disponibles. `touch_all(*names, time: nil)` l’est, sur une relation et sur la classe.

## Verrouillage

### Verrouillage optimiste

Une table qui a une colonne entière `lock_version` (`t.integer "lock_version", null: false, default: "0"`) se verrouille de façon optimiste, comme dans Rails : chaque mise à jour écrit `lock_version + 1` avec `WHERE id = ? AND lock_version = ?`, et si une autre écriture a fait avancer la ligne d'abord, aucune ligne ne correspond et la sauvegarde lève `Cybertrain::StaleObjectError` ("Attempted to update a stale object: Wallet.", avec `record` et `attempted_action`). `destroy` et `touch` vérifient de la même façon. La valeur vérifiée est celle que porte l'enregistrement, si bien qu'un formulaire d'édition qui transmet `lock_version` dans un champ caché détecte une sauvegarde faite depuis l'ouverture du formulaire.

```ruby
class Gadget < ApplicationRecord
  self.locking_column = :lock_gadget   # another integer column
end

begin
  wallet.update(wallet_params)
rescue Cybertrain::StaleObjectError
  wallet.reload   # show the current values and ask again
end
```

`increment!`, `decrement!` et les compteurs de classe font avancer le verrou sans le vérifier ; `update_columns` et `update_all` n'y touchent pas. Un verrou NULL refuse la sauvegarde avec le message de Rails. `Post.locking_column` et `Post.locking_enabled?` répondent comme dans Rails.

### Verrouillage pessimiste

```ruby
Wallet.lock.where(owner: "ann").first      # SELECT ... FOR UPDATE (MySQL)
wallet.lock!                               # re-read the row with FOR UPDATE
wallet.with_lock do                        # a transaction, then lock!
  wallet.balance -= 100
  wallet.save!
end                                        # => the block's value
```

`lock` prend `true`, `false` ou une clause (`lock("FOR SHARE")`) ; `lock!` refuse, comme Rails, un enregistrement qui a des changements à sauvegarder. `with_lock` rejoint une transaction déjà ouverte. Sur une relation verrouillée, les méthodes qui lisent des lignes les verrouillent&nbsp;: `to_a`, `first`, `last`, `take`, `find`, `find_by`, `find_each`, `pluck`, `pick`, `ids`, `exists?`, `any?`, `empty?`, `include?`, `in_batches` et `keyset_page`. `count`, `sum`, les autres agrégats et `group` ne verrouillent rien.

Ce qui diffère de Rails :

- Le verrouillage est décidé par `cybertrain gen` à partir de db/schema.rb et du fichier du modèle : lancez-le après avoir ajouté la colonne (comme après toute migration). Une colonne de verrou non entière, ou un `self.locking_column` qui ne nomme aucune colonne, y est refusé. `lock_optimistically = false` n'est pas disponible.
- SQLite n'a pas de `FOR UPDATE` : `lock` et `lock!` n'y ajoutent rien au SQL, comme l'adaptateur SQLite de Rails. À la place, `with_lock` commence sa transaction par `BEGIN IMMEDIATE`, si bien que les autres écritures attendent sa fin : c'est toute la base qui est verrouillée, pas une ligne.
- Un `StaleObjectError` non rattrapé donne une 409 Conflict, comme dans Rails ; utilisez `rescue_from Cybertrain::StaleObjectError` pour répondre autrement.
- `with_lock` ne prend aucun argument&nbsp;: ni options de transaction, ni clause (pour une clause, appelez `lock!("FOR SHARE")` dans une transaction).

## Validations

```ruby
class Article < ApplicationRecord
  validates :title, presence: true, length: { minimum: 3, maximum: 120 }, uniqueness: true
  validates :state, inclusion: { in: ["draft", "published"] }, allow_nil: true
  validates :slug, format: { with: /\A[a-z0-9-]+\z/ }, exclusion: { in: ["new", "edit"] }
  validates :views, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :email, uniqueness: { scope: :account_id, case_sensitive: false }, on: :create
  validates :summary, presence: true, if: -> { state == "published" }
  validates_length_of :summary, maximum: :summary_limit, allow_nil: true

  def summary_limit = 500
end
```

Les messages sont ceux de Rails, tirés du dictionnaire fourni dans la
locale de la requête&nbsp;: en anglais «&nbsp;can't be blank&nbsp;»,
«&nbsp;is too short (minimum is 3 characters)&nbsp;», «&nbsp;is the wrong
length (should be 5 characters)&nbsp;», «&nbsp;is not included in the
list&nbsp;», «&nbsp;is reserved&nbsp;», «&nbsp;is invalid&nbsp;», «&nbsp;is
not a number&nbsp;», «&nbsp;must be an integer&nbsp;», «&nbsp;must be
greater than or equal to 0&nbsp;», «&nbsp;has already been taken&nbsp;», en
japonais «&nbsp;を入力してください&nbsp;», etc. Une limite de 1 donne
«&nbsp;1 character&nbsp;». `message:` en remplace un, sur la ligne ou dans
le Hash d’une règle&nbsp;; `config/locales/` peut les remplacer pour tous
les modèles ou pour un seul
([Modèles et messages de validation](i18n.md#models-and-validation-messages)).
`errors.full_messages` nomme chaque attribut par
`Post.human_attribute_name(:title)` («&nbsp;Title&nbsp;»&nbsp;; `author_id`
donne «&nbsp;Author&nbsp;»), et écrit seul un message sur `:base`.

- Une règle lit ce que répond la méthode de ce nom, comme dans Rails&nbsp;: une
  colonne, une association, une pièce jointe ou un texte riche, un
  `attr_accessor`, une clé de store, ou un `def` du modèle, d’un concern ou
  d’une classe parente. Une association sans enregistrement est vide, et celui
  d’un `belongs_to` pas encore enregistré compte comme présent&nbsp;; `length`
  compte les enregistrements d’un `has_many`. Un nom auquel rien ne répond
  arrête gen, là où Rails lève `NoMethodError` à la validation.
- `presence` refuse ce qui est vide&nbsp;: nil, `""`, les espaces (ceux d’Unicode
  aussi), un Array ou un Hash vide, et false. Pour un booléen qui doit être
  renseigné, écrivez `inclusion: { in: [true, false] }`.
- `length` accepte `minimum`, `maximum`, `is` et `in` (ou `within`), et
  `too_short`, `too_long` et `wrong_length` pour les messages. nil est trop court
  pour un `minimum`, un `is` ou un `in`&nbsp;: ajoutez `allow_nil: true` pour le
  laisser passer.
- `inclusion` et `exclusion` acceptent un Array ou une Range, de nombres, de
  String, de Date ou de Time, ouverte aussi à l’une de ses extrémités.
- `format` prend `with:` ou `without:`, et lit nil comme `""`.
- `numericality` prend les limites de `comparison`, `in:`, `odd:`, `even:` et
  `only_integer:`. Elle examine la valeur telle qu’elle a été affectée&nbsp;: `"12"`,
  `" 3 "` et `"1_000"` sont des nombres, `"abc"` et `"12abc"` non, et `3.7` n’est
  pas un entier, même pour une colonne integer&nbsp;; `only_integer:` n’accepte que
  des chiffres et un signe, donc pas `" 3 "`. Un decimal est comparé une fois
  arrondi au scale de la colonne. Un formulaire montre une valeur refusée telle
  qu’elle a été saisie.
- Une règle a une forme courte, `length: 2..5`, `inclusion: %w[a b]`,
  `format: /x/`, et l’ancienne écriture, `validates_presence_of :title`,
  `validates_length_of`, etc. `validates!` est `validates` avec `strict: true`.
- Une liste, une limite, un motif et `message:` peuvent être un Symbol qui nomme
  une méthode, ou une lambda qui prend l’enregistrement&nbsp;; ils sont demandés à
  chaque validation. Une telle lambda appelle les méthodes de l’enregistrement sur
  son paramètre&nbsp;: `in: ->(event) { event.kinds }`.
- `if:`, `unless:`, `on:`, `message:`, `strict:`, `allow_nil:` et `allow_blank:`
  se placent sur la ligne, ou dans le Hash d’une règle pour cette règle seule.
- `uniqueness` demande à la base s’il existe une autre ligne avec la valeur
  (`LOWER(col) = LOWER(?)` avec `case_sensitive: false`, `IS NULL` pour
  nil), restreinte par `scope:`. Elle ne peut pas s’utiliser sur une colonne
  chiffrée. Deux requêtes simultanées peuvent la passer toutes les deux&nbsp;:
  ajoutez aussi un index unique, `add_index "posts", ["title"], unique: true`.
- `allow_nil:` et `allow_blank:` sautent une valeur nil ou vide pour chaque
  règle de leur ligne, `presence` comprise&nbsp;; `on: :create` ou
  `on: :update` n’exécute la ligne que pour un enregistrement nouveau ou
  déjà enregistré (les autres contextes plus bas).
- Une option inconnue ou une valeur du mauvais type lève `ArgumentError` au
  chargement du modèle. `uniqueness: { conditions: }` n’existe pas, et le
  `scope:` de l’unicité nomme des colonnes ou un `belongs_to`, pas des méthodes.

### Confirmation, acceptation, absence et comparaison

```ruby
class Signup < ApplicationRecord
  validates :email, confirmation: true
  validates :terms_of_service, acceptance: true
  validates :spam_trap, absence: true
  validates :ends_on, comparison: { greater_than: :starts_on }
  validates :seats, comparison: { greater_than: 0, less_than_or_equal_to: 10 }
end
```

- `confirmation` compare la valeur avec `email_confirmation` et met
  «&nbsp;doesn't match Email&nbsp;» sur `email_confirmation`. Une
  confirmation nil n’est pas vérifiée, si bien que seuls les formulaires qui
  envoient le champ la vérifient&nbsp;; `case_sensitive: false` ignore la
  casse.
- `acceptance` accepte `"1"` et `true` (`accept:` remplace la liste) et
  saute nil sauf si `allow_nil: false` est donné&nbsp;: «&nbsp;must be
  accepted&nbsp;».
- `absence` refuse toute valeur que `presence` accepterait&nbsp;:
  «&nbsp;must be blank&nbsp;».
- `comparison` prend `greater_than`, `greater_than_or_equal_to`,
  `equal_to`, `less_than`, `less_than_or_equal_to` et `other_than`, chacun
  avec un autre attribut ou une méthode (un Symbol), une lambda, ou une valeur
  littérale (un nombre, une String, une Date ou un Time)&nbsp;: «&nbsp;must be greater than
  2026-01-10&nbsp;». Une valeur vide donne «&nbsp;can't be blank&nbsp;», et
  deux valeurs qui ne se comparent pas (une Date et nil) donnent le
  «&nbsp;comparison of Date with nil failed&nbsp;» de Ruby, comme dans
  Rails.

Rails définit `email_confirmation`, et `terms_of_service` quand ce n’est
pas une colonne, pendant que le programme tourne. Ici,
`spin run gen` écrit pour eux un `attr_accessor` (une String ou nil,
qu’atteignent `read_attribute`, `write_attribute` et
`Signup.new(params)`), sauf si la table a la colonne ou si le fichier du
modèle définit le lecteur. Comme pour les autres déclarations que gen lit,
relancez-le après avoir changé une telle ligne.

### Contextes de validation et règles strictes

```ruby
class User < ApplicationRecord
  validates :nickname, presence: true, on: :account_setup
  validates :age, comparison: { greater_than: 12 }, on: [:create, :account_setup]
  validates :name, presence: true, strict: true
  validate :check_invite, on: :account_setup
end

user.valid?(:account_setup)        # the rules without on: and those listing :account_setup
user.invalid?
user.validate!                     # raises Cybertrain::RecordInvalid
user.save(context: :account_setup)
```

`valid?` sans contexte valide en `:create` un enregistrement nouveau et en
`:update` un enregistrement déjà sauvegardé. Un contexte donné par son nom
exécute les règles sans `on:` et celles qui le citent, et saute celles de
`:create` et `:update`, comme dans Rails. `on:` et `except_on:`
prennent un contexte ou un Array de contextes, sur `validates` comme sur les
lignes `validate`&nbsp;; `validation_context` répond celui qui s’exécute. `valid?`
lui-même prend un seul contexte et lève `ArgumentError` pour un Array, que Rails
accepte. Une
règle `strict: true` lève `Cybertrain::StrictValidationFailed` avec le
message complet («&nbsp;Name can't be blank&nbsp;») au lieu de l’ajouter à
`errors`&nbsp;; elle ne prend que `true`, pas une classe d’exception.

### Validations personnalisées et conditions

```ruby
class Booking < ApplicationRecord
  validate :ends_after_start, on: :update, unless: [:imported?, -> { ends_on.nil? }]
  validate do
    errors.add(:base, :invalid) if title == "bad"
  end

  private

  def ends_after_start
    errors.add(:ends_on, "must be after the start") if ends_on < starts_on
  end

  def imported? = source == "import"
end
```

`validate` prend des noms de méthodes, privées comprises, ou un bloc. Chaque
validation s’exécute là où se trouve sa ligne, `validates` comme `validate`. `if:` et `unless:`
prennent un Symbol, une lambda ou un Array des deux. Un Symbol nomme une méthode
du modèle, une colonne, une association ou un prédicat&nbsp;: `published?` pour une
colonne booléenne, ou `title?` pour une autre, vrai quand le titre n’est pas vide.
Une colonne booléenne a toujours son prédicat, une autre quand un callback ou une
validation le nomme, ou l’appelle dans un bloc ou une lambda. gen refuse un nom auquel rien ne répond.

`errors.add` prend le message, ou une clé du dictionnaire&nbsp;:
`errors.add(:title, :too_short, count: 3)`. `errors.add(:title)` dit que la
valeur n’est pas valide, et `errors.add(:title, message: "is odd")` donne un
message à vous. `%{value}` dans un `message:` est la valeur de l’attribut.

`errors.each` donne une erreur à la fois, avec ses `attribute`, `type`, `options`,
`message` et `full_message`. Les autres méthodes de Rails sont là aussi&nbsp;:
`details`, `messages`, `where`, `added?`, `of_kind?`, `delete`,
`full_messages_for`, `import`, `merge!` et le reste&nbsp;:

```ruby
article.errors.each { |error| puts "#{error.attribute}: #{error.message}" }
article.errors.added?(:title, :too_short, count: 8)
article.errors.details   # => { title: [{ error: :too_short, count: 8 }] }
```

Un message garde la langue dans laquelle il a été ajouté&nbsp;; Rails le relit
dans la langue du moment.

### Validateurs personnalisés

```ruby
# app/validators/goodness_validator.rb
class GoodnessValidator < ActiveModel::Validator
  def validate(record)
    if options[:fields].any? { |f| record.read_attribute(f) == "Evil" }
      record.errors.add(:base, "This person is evil")
    end
  end
end

# app/validators/email_validator.rb
class EmailValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, options[:message] || "is not an email") unless value.to_s.include?("@")
  end
end

class Person < ApplicationRecord
  validates_with GoodnessValidator, fields: [:first_name, :last_name]
  validates :email, presence: true, email: true
  validates_each :first_name, :last_name do |record, attr, value|
    record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
  end
  validates_associated :notes
end
```

`Cybertrain::RecordValidator` et `Cybertrain::EachValidator`, les noms d’avant
0.7, sont les deux mêmes classes. Rails trouve
la classe par son nom pendant que le programme tourne&nbsp;; ici,
gen lit les lignes `validates_with` et les clés des lignes
`validates` qui ne sont pas une règle intégrée (`email:` désigne
`EmailValidator`), et écrit les appels dans le modèle généré&nbsp;:
`EmailValidator.new({ attributes: [:email] }).validate(self)`. Les options
sont copiées telles qu’écrites et doivent donc être des littéraux&nbsp;; une
valeur Array ou Range devient `in:`, toute autre `with:`, comme dans Rails.
gen s’arrête quand aucun fichier de `app/validators` ou `app/models` ne
définit la classe, et les fichiers de `app/validators`, comme
ceux de `app/models` qui commencent par un validateur, sont chargés avant les modèles. `on:`,
`if:` et `unless:` agissent sur ces lignes comme sur les lignes `validate`,
et `allow_nil:`, `allow_blank:` et `strict:` arrivent dans les options du
validateur.

`validates_each` prend `allow_nil:`, `allow_blank:`, `on:`, `if:` et
`unless:`.
`validates_associated` ajoute «&nbsp;is
invalid&nbsp;» à l’association quand l’un de ses enregistrements (chaque
enregistrement d’un `has_many`) est invalide.

## Objets formulaire

Une classe sans table qui contient `include ActiveModel::Model` a les validations, les erreurs et les formulaires d’un modèle&nbsp;:

```ruby
# app/forms/signup_form.rb
class SignupForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :email, :string
  attribute :age, :integer
  attribute :terms, :boolean, default: false

  validates :email, presence: true
  validates :age, numericality: { greater_than: 17 }, allow_nil: true
  validate :email_is_free

  def save
    return false unless valid?

    User.create!(email: email)
    true
  end

  private

  def email_is_free
    errors.add(:email, :taken) if User.exists?(email: email)
  end
end
```

```ruby
form = SignupForm.new(email: "", age: "16")
form.valid?                 # => false
form.errors.full_messages   # => ["Email can't be blank", "Age must be greater than 17"]
form.age                    # => 16
form.attributes             # => {"email"=>"", "age"=>16, "terms"=>false}
form.validate!              # raises ActiveModel::ValidationError
SignupForm.new(nme: 1)      # raises ActiveModel::UnknownAttributeError
```

Le contrôleur et le template sont ceux d’un modèle. `form_with` a besoin d’un `url:`, ou d’une route au nom du formulaire (`signup_forms_path`). Les champs portent le nom de la classe&nbsp;:

```ruby
class SignupsController < ApplicationController
  def new
    @form = SignupForm.new
  end

  def create
    @form = SignupForm.new(params.expect(signup_form: [:email, :age, :terms]))
    if @form.save
      redirect_to root_path
    else
      render :new, status: :unprocessable_entity
    end
  end
end
```

```erb
<%= form_with model: @form, url: "/signup" do |f| %>
  <%= f.label :email %>
  <%= f.email_field :email %>
  <%= f.submit %>
<% end %>
```

`scope: :user` donne un autre nom aux champs, `user[email]`. Pour `f.fields_for :address`, le formulaire a besoin d’un `address_attributes=` public, et de `address` pour les valeurs.

| Module | Ce qu’il apporte |
| --- | --- |
| `ActiveModel::Model`, `ActiveModel::API` | `new` et `assign_attributes` avec un Hash ou des paramètres autorisés, les validations, `persisted?` (false&nbsp;; vous pouvez écrire le vôtre) |
| `ActiveModel::Validations` | les validations seules&nbsp;: `validates`, `validate`, `errors`, `valid?(context)`, `validate!` |
| `ActiveModel::Attributes` | `attribute` avec un type et une valeur par défaut, `attributes`, `attribute_names` |
| `ActiveModel::Validations::Callbacks` | `before_validation`, `after_validation` |

Les types d’`attribute` sont `:string`, `:immutable_string`, `:integer`, `:big_integer`, `:float`, `:decimal`, `:boolean`, `:date`, `:datetime` et `:binary`&nbsp;; sans type, la valeur reste telle qu’elle est donnée. Les attributs d’`attr_accessor` fonctionnent à côté d’eux, avec ou sans `ActiveModel::Attributes`. Une liste de noms peut être une constante de la classe&nbsp;: `KEYS = %i[a b].freeze` et `attr_accessor(*KEYS)`.

gen lit ces classes&nbsp;: lancez-le donc après en avoir modifié une. Il regarde dans `app/forms` et dans `app/models`&nbsp;:

- Un objet formulaire par fichier, qui porte le nom de sa classe. Elle peut être dans un module, mais pas dans le corps d’une autre classe.
- Une classe qui hérite d’un objet formulaire en est un aussi, et n’a pas besoin d’`include`. Elle se trouve elle aussi dans l’un des deux dossiers&nbsp;; `Class.new(SignupForm)` est refusé.
- `app/forms` est chargé dès qu’une de ses classes est un objet formulaire, et tous ses fichiers le sont alors. Un dossier qui ne contient que des classes ordinaires n’est pas chargé.
- `include ActiveModel::Model` dans un autre dossier est refusé dans un fichier que l’application charge (`app/controllers`, `app/jobs`, ...). Dans un fichier que rien ne charge, gen se contente d’un avertissement.

Les textes sont sous `activemodel` ([Traductions](i18n.md#models-and-validation-messages)).

Différences avec Rails&nbsp;:

- Un `:decimal` est un Float, comme dans un modèle sans `t.exact_decimal`.
- La classe n’a pas de `model_name` et ne peut pas le définir&nbsp;: donnez un `scope:` à `form_with`. `i18n_scope` ne peut pas être défini non plus.
- `normalizes`, `alias_attribute`, `has_secure_password`, `validates_associated`, `uniqueness:`, `ActiveModel::Dirty` et `ActiveModel::Serialization` sont refusés, chacun avec ce qu’il faut écrire. Pour `normalizes`, c’est une méthode d’écriture, `def email=(value)`, qui contient `super(value.to_s.strip)`.
- gen doit pouvoir lire les noms&nbsp;: `define_method(name)` dans une boucle est refusé.
- `render json: form.errors` fonctionne, `render json: form` non.
- `[:admin, form]` n’est pas une adresse&nbsp;: écrivez `url:`.

## Callbacks

```ruby
class Article < ApplicationRecord
  before_validation :strip_title
  before_save :set_slug, if: :title_changed?
  before_save { self.summary ||= title }
  around_update :note_time, unless: -> { views.zero? }
  before_destroy :keep_published
  after_create_commit -> { NotifyEditorsJob.perform_later(self) }

  private

  def strip_title
    self.title = title.to_s.strip
  end

  def set_slug
    self.slug = title.downcase.tr(" ", "-")
  end

  def note_time
    started = Cybertrain::Clock.monotonic
    yield
    Cybertrain.logger.info("#{Cybertrain::Clock.monotonic - started} s")
  end

  def keep_published
    throw :abort if state == "published"
  end
end
```

Les callbacks sont ceux de Rails et s’exécutent dans l’ordre de Rails&nbsp;: `before_`,
`around_` et `after_` avec `save`, `create`, `update` et `destroy`&nbsp;;
`before_validation` et `after_validation`&nbsp;; `after_touch`, `after_find` et
`after_initialize`&nbsp;; et ceux d’une [transaction](#transaction-callbacks).
`skip_callback` retire un callback d’un concern ou d’une classe au-dessus.

- Un callback prend des noms de méthodes, privées comprises, un bloc, une lambda ou
  un objet qui a une méthode du nom du callback. Les options sont `if:`,
  `unless:`, `prepend:`, et `on:` pour ceux de la validation et de la transaction.
- Un bloc sans paramètre s’exécute en tant qu’enregistrement. Un bloc qui en a un,
  `before_save { |article| article.normalize }`, reçoit l’enregistrement. Un nom
  sans receveur y est celui de la classe, comme dans Rails&nbsp;: gen refuse un nom que
  ni l’enregistrement ni la classe n’a, et demande `article.x` ou `Article.x`.
- `throw :abort` dans un callback `before_` arrête l’écriture&nbsp;: `save` répond false
  et `save!` lève `Cybertrain::RecordNotSaved`&nbsp;; `destroy` répond false et
  `destroy!` lève `Cybertrain::RecordNotDestroyed`. Un enfant
  `dependent: :destroy` qui arrête son propre `destroy` garde aussi son parent.
- Un modèle qui a un callback sur un enregistrement, une validation, un touch ou un
  destroy les fait dans une transaction, ou dans celle qui est ouverte&nbsp;: une
  exception dans `after_save` annule l’écriture. Sur SQLite, les callbacks
  s’exécutent pendant que le verrou d’écriture est tenu&nbsp;; confiez donc à un job un
  travail lent, comme un appel HTTP.
- Les enfants d’une association avec `dependent:` partent à sa ligne, parmi les
  callbacks `before_destroy`&nbsp;: écrivez au-dessus de cette ligne celui qui
  les lit, ou donnez-lui `prepend: true` ([`dependent:` ou
  `on_delete:`](associations.md#dependent-or-on_delete)).
- Les callbacks d’un concern s’exécutent à la place de sa ligne `include`.
- gen refuse un nom auquel rien ne répond dans le modèle&nbsp;: un callback mal
  orthographié se trouve avant la compilation.

Différences avec Rails&nbsp;: `save` répond false quand un callback l’a arrêté,
là où Rails répond nil dans certains cas&nbsp;; et un objet callback est créé
de nouveau à chaque appel. `set_callback`, `define_model_callbacks` et une
liste de noms dans une constante (`before_save(*NAMES)`) n’existent pas.

## Suivi des modifications (dirty tracking)

Un enregistrement sait quels attributs ont reçu une valeur différente de celle que détient la base de données, avec les noms de Rails (ActiveModel::Dirty). La valeur de la base est celle qui a été chargée, ou écrite par la dernière sauvegarde&nbsp;; pour un nouvel enregistrement, c’est la valeur par défaut de la colonne. Par colonne, pour un `title`&nbsp;:

| Méthode | Répond |
| --- | --- |
| `title_changed?`, `will_save_change_to_title?` | si la valeur diffère de celle de la base |
| `title_was`, `title_in_database` | la valeur de la base, du même type que le lecteur |
| `title_change`, `title_change_to_be_saved` | `[avant, après]`, ou nil sans modification |
| `saved_change_to_title?`, `title_previously_changed?` | si la dernière sauvegarde l’a modifiée |
| `saved_change_to_title` | `[avant, après]` de la dernière sauvegarde, ou nil |
| `title_before_last_save`, `title_previously_was` | la valeur avant la dernière sauvegarde |
| `restore_title!` | réaffecte la valeur de la base |

Pour l’enregistrement entier&nbsp;: `changed?`, `has_changes_to_save?`, `changed` (les noms de colonnes, dans l’ordre du schéma), `changed_attribute_names_to_save`, `attribute_changed?(:title)`, `will_save_change_to_attribute?(:title)`, `saved_changes?`, `saved_change_to_attribute?(:title)`, `attribute_previously_changed?(:title)`, `changes`, `changes_to_save`, `saved_changes`, `previous_changes`, `restore_attributes`, `clear_changes_information` et `changes_applied`. `changes` et ses semblables associent à un nom de colonne `[avant, après]`, chaque valeur typée comme le lecteur la répond (un Time, true ou false, le Hash d’une colonne json, le libellé d’un enum).

```ruby
class Post < ApplicationRecord
  before_save -> { self.slug = title.downcase }, if: :title_changed?
  after_save -> { NotifyEditorsJob.perform_later(self) }, if: :saved_change_to_status?
end
```

Comme dans Rails 5.1 et après, un rappel `before_*` voit la modification en attente (`title_changed?`), et un rappel `after_save`, `after_create` ou `after_update` la voit comme sauvegardée&nbsp;: là, `title_changed?` est faux et `saved_change_to_title?` vrai. `reload` et `update_columns` ne laissent rien à sauvegarder pour les colonnes qu’ils lisent ou écrivent.

`save` d’un enregistrement persisté n’écrit que les colonnes qui ont changé, plus `updated_at` (les partial updates de Rails). Quand rien n’a changé, il n’écrit rien&nbsp;: les rappels s’exécutent, mais aucun UPDATE n’a lieu, et `updated_at` et la colonne `lock_version` restent tels quels. Deux requêtes qui modifient des colonnes différentes d’une même ligne ne réécrivent donc plus les anciennes valeurs l’une de l’autre. Un `updated_at` que l’enregistrement a affecté lui-même est écrit tel qu’affecté. Pour écrire toutes les colonnes à chaque sauvegarde, comme CyberTrain avant 0.6, mettez `Cybertrain::Model.partial_updates = false` dans `config/app.rb`. L’INSERT d’un nouvel enregistrement écrit toujours toutes les colonnes, comme dans Rails 7.

Ce qui diffère de Rails&nbsp;:

- Une String modifiée sur place (`post.title << "!"`) n’est pas une modification&nbsp;: l’instantané est la même String, donc `save` ne l’écrit pas non plus. Affectez-en une nouvelle (`post.title = post.title + "!"`). Le Hash d’une colonne json modifié sur place (`post.meta["k"] = 2`) en est une, comme dans Rails.
- `title_changed?(from:, to:)` et `attribute_will_change!` ne sont pas disponibles.
- L’id est suivi aussi, et celui d’un nouvel enregistrement vaut 0&nbsp;: la modification sauvegardée de l’id à la création est `[0, 5]` (Rails&nbsp;: `[nil, 5]`). `update_columns` oublie aussi la modification sauvegardée des colonnes qu’il écrit.
- Une colonne ou une association nommée comme l’une de ces méthodes garde son propre lecteur, et la méthode n’est pas générée.

## Colonnes chiffrées

```ruby
# app/models/account.rb
class Account < ApplicationRecord
  encrypts :api_key
end
```

`encrypts` nomme des colonnes string ou text (text est le meilleur choix&nbsp;:
la charge stockée est plus longue que le texte). Le modèle généré chiffre la
valeur quand il écrit la ligne et la déchiffre quand il en lit une, si bien
que `account.api_key` est le texte et que la table contient `1:` suivi du
Base64 d’un nonce aléatoire, du chiffré AES-256-GCM et de son tag. Deux
enregistrements d’une même valeur stockent des charges différentes, donc la
colonne ne peut pas être cherchée&nbsp;:

- `where`, `where_like`, `where_between`, `update_all`, `increment`,
  `upsert`, `uniqueness`, `minimum`, `maximum`, `group` et les écritures en masse la
  refusent (`ArgumentError`). `pluck` et `pick` répondent le texte, `pluck_str` la
  charge chiffrée.
- `to_json` et `as_json` incluent le texte déchiffré, comme dans
  Rails&nbsp;; laissez la colonne hors de ce qu’affiche une page.
- Une valeur stockée vide se lit `""`, si bien qu’une colonne NOT NULL
  ajoutée avec `default: "''"` reste lisible avant que ses lignes soient
  enregistrées à nouveau.
- Une fixture donne à la colonne son texte, et la ligne est stockée
  chiffrée au chargement des fixtures (voir [Fixtures](testing.md#fixtures)).
- Non disponibles&nbsp;: `deterministic: true`, et la lecture des charges de
  l’`ActiveRecord::Encryption` de Rails (sa dérivation de clé et son format
  diffèrent).

### Clés et rotation

Un modèle avec `encrypts` fait échouer
le démarrage si `CYBERTRAIN_ENCRYPTION_KEY` ne contient pas 64 caractères
hexadécimaux (créez-en une avec `cybertrain secret --hex`&nbsp;; [les
variables](configuration.md#configuration-and-environment-variables)). La
clé n’est pas dérivée de `CYBERTRAIN_SECRET_KEY_BASE`, donc changer le secret
de session laisse les données lisibles&nbsp;; perdez la clé de chiffrement et
les données sont perdues. Pour la changer, mettez la nouvelle clé dans
`CYBERTRAIN_ENCRYPTION_KEY` et l’ancienne dans
`CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS` (séparées par des virgules&nbsp;;
essayées pour la lecture seulement), puis réécrivez chaque
enregistrement&nbsp;:

```ruby
Account.find_each { |account| account.update_columns(api_key: account.api_key) }
```

Le code d’une application sans `encrypts` peut appeler lui-même
`Cybertrain::Crypto.encrypt(text)` / `Crypto.decrypt(payload)` une fois la
clé définie&nbsp;: le démarrage ne la demande pas dans ce cas, et un appel
sans elle lève `Cybertrain::Encryptor::Error`.

### Chiffrer une colonne qui contient déjà du texte

Les lignes écrites avant l’ajout d’`encrypts` contiennent du texte en clair,
et en lire une lève `Cybertrain::Encryptor::Error`. Chiffrez-les une fois
avec une migration&nbsp;:

```ruby
# db/migrate/20261201000000_encrypt_account_api_keys.rb
class EncryptAccountApiKeys < Cybertrain::Migration::Base
  def change
    encrypt_column :accounts, :api_key
  end
end
```

`cybertrain db migrate` réécrit chaque valeur qui n’est ni NULL, ni vide, ni
déjà une charge (qui commence par `1:`), dans la transaction de la version,
si bien qu’un second passage ne change rien&nbsp;; une valeur en clair qui
commence elle-même par `1:` est prise pour une charge et laissée telle
quelle. `db rollback` exécute `decrypt_column :accounts, :api_key`, qui
réécrit le texte (on peut aussi l’écrire dans `up` ou `down`). Les deux ont
besoin de `CYBERTRAIN_ENCRYPTION_KEY` et s’arrêtent sans elle avant de lire
une ligne, et la table doit avoir une colonne `id`. Sur MySQL, où une
version n’a pas de transaction, un échec en cours de route laisse chiffrées
les lignes déjà traitées, et migrer à nouveau termine les autres. Les
valeurs que Rails a chiffrées sont d’abord déchiffrées dans l’application
Rails, puis chiffrées ici de la même façon.

## Jetons sécurisés

```ruby
# app/models/api_key.rb
class ApiKey < ApplicationRecord
  has_secure_token
  has_secure_token :invite_code, length: 36
end
```

`has_secure_token` remplit une colonne string ou text (`token` si aucun nom
n'est donné) d'une chaîne Base58 aléatoire à la première création de
l'enregistrement, sauf si la colonne a déjà une valeur. `api_key.regenerate_token`
écrit un nouveau jeton et enregistre l'objet, et `ApiKey.generate_unique_secure_token`
renvoie un nouveau jeton sans enregistrement. `length:` vaut 24 par défaut et ne
peut pas être plus petit ; `on: :initialize` n'est pas disponible, le jeton
apparaît donc au `save` et non au `new`. Comme dans Rails, rien ne vérifie les
doublons dans la table : donnez à la colonne un index unique.

## Mots de passe et jetons signés

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_secure_password

  generates_token_for :email_confirmation, expires_in: 24.hours do
    email_address
  end
end
```

`has_secure_password` a besoin d’une colonne `password_digest` et donne au
modèle ce que donne celui de Rails&nbsp;:

- `password=` hache dans la colonne avec `Cybertrain::Password` (PBKDF2). Une
  String vide est ignorée, et nil efface le condensat.
- `user.authenticate(plain)` répond true ou false, là où Rails répond
  l’enregistrement ou false. Un condensat bcrypt écrit par Rails est vérifié
  aussi, et remplacé à la première réussite, sauf avec
  `Cybertrain::Password.rehash_bcrypt = false`.
- `User.authenticate_by(email_address: address, password: plain)` répond
  l’enregistrement ou nil, et prend autant de temps pour une adresse inconnue.
- Un mot de passe doit être présent, tenir en 1&nbsp;024 octets (72 dans Rails)
  et être égal à `password_confirmation` quand elle est donnée.
  `password_challenge`, quand il est donné, doit être le mot de passe actuel.
  `validations: false` supprime ces validations.
- `user.password_reset_token` et `User.find_by_password_reset_token(token)`
  fonctionnent pendant 15 minutes et tant que le mot de passe ne change pas.
  `reset_token: false` les supprime.
- `has_secure_password :pin` travaille sur `pin_digest`, avec
  `authenticate_pin`, et sans `authenticate_by` ni le jeton de réinitialisation.

Écrivez les options comme des littéraux. Une
méthode du même nom dans le fichier du modèle remplace celle qui est générée.

`generates_token_for` déclare une sorte de jeton signé.
`user.generate_token_for(:email_confirmation)` en fait un qui peut figurer dans
une URL, et `User.find_by_token_for(:email_confirmation, token)` répond
l’enregistrement, ou nil si le jeton est faux ou expiré, ou si ce que répond le
bloc a changé depuis. `find_by_token_for!` lève à la place
`Cybertrain::InvalidToken`. Le bloc s’exécute en tant qu’enregistrement,
ou le reçoit en paramètre. Les jetons sont signés avec
`CYBERTRAIN_SECRET_KEY_BASE`&nbsp;: ceux que Rails a faits ne fonctionnent donc
pas ici.

`cybertrain generate authentication` écrit les mêmes méthodes en toutes lettres
dans le `User` de l’application ([Authentification](authentication.md)).

## Énumérations

```ruby
# app/models/user.rb
class User < ApplicationRecord
  enum :role, %i[member administrator bot], default: :member
  enum :status, { draft: 0, published: 5 }, prefix: true
  enum :theme, %w[light dark].index_by(&:itself), default: "light", suffix: true
end

user = User.new(role: :administrator)
user.role                     # => "administrator"
user.administrator?           # => true
user.bot!                     # affecte "bot" et enregistre (save!)
User.bot.count                # et User.not_bot
User.where(role: [:member, "bot"])
User.roles                    # => {"member" => 0, "administrator" => 1, "bot" => 2}
user.status_published?        # prefix: true place le nom de l'attribut devant
```

`enum` nomme les valeurs d'une colonne integer (une liste stocke 0, 1, 2,
... ; un Hash ses propres entiers) ou d'une colonne string ou text (un Hash
de chaînes : `{ active: "active" }`), comme le `enum` de Rails. Le lecteur
répond le libellé en String (nil pour NULL), et `role_before_type_cast` la
valeur stockée. L'écrivain, `new`, `update` et les paramètres de formulaire
prennent un libellé, en Symbol ou en String, ou une valeur stockée ; une
valeur vide (nil, false, "" ou des espaces) vaut nil, et toute autre lève `ArgumentError` (`'owner' is not a
valid role`). `where`, `find_by`, `where.not`, `update_all`, les écritures en
masse et les fixtures (`role: administrator`) prennent aussi des libellés (nil
y vaut NULL, et une valeur qui n’est pas un libellé lève la même
`ArgumentError`, là où Rails comparerait à NULL), et
`attributes`, `as_json`, `pluck`, `pluck_str`, `count_by` et les clés de `group` les
répondent&nbsp;; `pluck_int`, `minimum` et `maximum` répondent les entiers stockés.

Chaque libellé `x` reçoit `x?`, `x!` (affecte puis `save!`) et les scopes `x`
et `not_x`. Les options sont celles de Rails : `prefix:` et `suffix:` (`true`
pour le nom de l'attribut, ou un mot : `prefix: :as` donne `as_bug?`),
`scopes: false`, `instance_methods: false`, `default: :label` pour un nouvel
enregistrement, et `validate: true` (ou `validate: { allow_nil: true }`),
avec lequel une valeur qui n'est pas un libellé est gardée et rend
l'enregistrement invalide (« n'est pas inclus(e) dans la liste ») au lieu de
lever. Les écritures plus anciennes, `enum role: [...]` et
`enum :role, member: 0, bot: 1`, sont lues aussi.

gen lit les libellés comme du texte. Ce sont des littéraux, ou une constante
définie une seule fois, avec des littéraux&nbsp;: une constante définie deux fois,
dans une branche, ou modifiée sur place est refusée. Le sont aussi une lambda pour
`default:`, et une énumération dont les méthodes prendraient le nom d’une colonne,
d’une association, d’un scope, d’une méthode que le modèle définit ou d’une méthode
de requête&nbsp;: donnez-lui un préfixe ou un suffixe.

## Normaliser les valeurs, attributs déclarés et stores

```ruby
# app/models/user.rb
class User < ApplicationRecord
  normalizes :email, with: -> email { email.strip.downcase }
  normalizes :name, with: -> name { name.nil? ? "anonymous" : name.strip }, apply_to_nil: true
  attribute :remember_me, :boolean, default: false
  attribute :invited_on, :date, default: -> { Date.today }
  store_accessor :settings, :theme, :locale
  store_accessor :settings, :color, prefix: true
  alias_attribute :login, :email
  attr_readonly :email
end

user = User.new(email: " Ada@Example.COM ")
user.email                                 # => "ada@example.com"
User.find_by(email: "ADA@example.com")     # normalisé comme par le writer
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false, jamais enregistré
user.theme = "dark"                        # écrit settings["theme"]
user.settings_color = "red"                # writes settings["color"]
User.find_by(login: "ada@example.com")     # the email column
```

La lambda de `normalizes` s'exécute à chaque écriture de l'attribut : par le
writer, `new`, `update`, `assign_attributes` et `write_attribute`, ainsi
que sur les valeurs de `where`, `where.not` et `find_by` (chaque élément d'un
Array, et les bornes d'un Range) et sur celles de `update_all` et des écritures en masse (`insert_all`, `upsert_all`, `insert`, `upsert`). nil n'est passé à la lambda qu'avec
`apply_to_nil: true`. La lambda reçoit la valeur déjà convertie au type de
la colonne. Elle peut viser une colonne ou un `attribute` ; une colonne
json, binary ou chiffrée est refusée, de même qu'un nom normalisé deux fois.

`attribute :name, :type, default:` déclare une valeur qui n’est pas une
colonne&nbsp;: `:string`, `:integer`, `:float`, `:decimal`, `:boolean`, `:date`,
`:datetime` ou `:json`, convertie comme une colonne de ce type&nbsp;; sans type, elle
contient n’importe quelle valeur. Elle a un reader et un writer, `new`, `update`,
`read_attribute`, `write_attribute` et les paramètres de formulaire
l’acceptent, et les gabarits la lisent. Elle n’est jamais enregistrée&nbsp;: un
enregistrement chargé depuis la base, ou rechargé, reprend la valeur par défaut.
Avec le nom d’une colonne, `attribute` donne à celle-ci une valeur par défaut.
Une valeur par défaut est un littéral, ou une lambda appelée pour chaque nouvel
enregistrement.

`store_accessor :settings, :theme` lit et écrit des clés d’une colonne json
(les clés du Hash enregistré sont des String). `prefix:` et `suffix:` ajoutent aux
méthodes le nom de la colonne, ou un mot. L’écriture copie le Hash, si
bien que `settings_changed?` répond true et que `save` écrit la colonne.

`alias_attribute :login, :email` donne à un attribut un second nom, pour le reader,
le writer, le prédicat et les méthodes du suivi des modifications, ainsi que dans
les requêtes, `update` et `validates`. `insert_all` et `upsert_all` ne prennent que
le nom de la colonne.

`attr_readonly :email` laisse un nouvel enregistrement recevoir l’attribut, et lève
`Cybertrain::ReadonlyAttributeError` quand on l’affecte sur un enregistrement
sauvegardé.

Différences avec Rails&nbsp;: `attribute` ne prend que ces types, aucun qui soit à vous,
et ne peut pas changer celui d’une colonne&nbsp;; un attribut déclaré qui n’est pas une
colonne n’est pas dans `changed`&nbsp;; `store` (une colonne text sérialisée par le
modèle) n’existe pas&nbsp;: utilisez une colonne json. Un nom est normalisé par une seule
ligne `normalizes`&nbsp;; gen en refuse une seconde. `normalizes` ne s’applique pas aux
valeurs chargées depuis la base (comme dans Rails)&nbsp;: pour normaliser les lignes
enregistrées, utilisez `User.normalize_value_for` dans une étape de données.

## Pagination

Une page de liste lit le numéro de page dans `?page=N`, restreint la relation à
une fenêtre et affiche les liens&nbsp;:

```ruby
# app/controllers/articles_controller.rb
def index
  articles = Article.all.order("created_at DESC")
  @page = articles.page(params.page_number, per: 20)
  @articles = articles.to_a
end
```

```erb
<%# app/views/articles/index.html.erb %>
<% @articles.each do |article| %>
  <p><%= link_to article.title, article %></p>
<% end %>
<%= paginate @page, articles_path %>
```

`params.page_number` est le paramètre `page`, numéroté à partir de 1, qui vaut
1 quand il est absent ou n’est pas un nombre, et est borné à `1..max_page`
(`config.max_page`, 10000 par défaut, `CYBERTRAIN_MAX_PAGE`)&nbsp;; il ne passe
jamais de texte non borné à `String#to_i`, qui lève `RangeError` au-delà de
2**63-1 sous Spinel. `params.int(:per, default: 20,
min: 1, max: 100)` est la même lecture bornée pour n’importe quelle clé (un `-`
facultatif et au plus 18 chiffres, sinon la valeur par défaut&nbsp;; borné à
`min..max`).

`relation.page(n, per: 50)` applique
`LIMIT per OFFSET (n - 1) * per` à la relation sur laquelle elle est appelée (en
remplaçant un `limit`/`offset` antérieur&nbsp;: appelez-la donc en dernier&nbsp;;
`articles.dup.page(n)` laisse `articles` entière), borne `n` de la même façon, de
sorte que l’offset ne dépasse jamais `(max_page - 1) * per`, et renvoie un
`Cybertrain::Page`&nbsp;: `number`, `per`, `row_offset`, `next?` (déterminé par
un seul `SELECT 1 ... LIMIT per + 1` sur la fenêtre, sans `COUNT(*)`), `prev?`,
`next_number`, `prev_number`. Les lignes restent sur la relation, donc
`articles.to_a` les donne en `Article` typés, le tableau que le template
parcourt&nbsp;; un `per` hors de 1..1000 est une `ArgumentError`.

`paginate @page, path` rend `<nav class="pager">` avec un
lien «&nbsp;Newer&nbsp;» (`rel="prev"`), «&nbsp;Page N&nbsp;» et un lien
«&nbsp;Older&nbsp;» (`rel="next"`), chacun omis quand la page correspondante
n’existe pas&nbsp;; les liens conservent la chaîne de requête courante en
remplaçant `page` (la page 1 le supprime), réencodée et échappée, de sorte
qu’une recherche ou un filtre survit à la pagination, et un chemin avec sa
propre chaîne de requête (`"/search?q=x"`) utilise plutôt celle-ci.

La vue index du scaffold liste tous les enregistrements&nbsp;; ajoutez les quatre
lignes ci-dessus pour la paginer.

Quand `page` a déjà un autre sens, ou qu’une page affiche deux listes, donnez un
autre nom au paramètre aux deux endroits, sous forme de String ou de Symbol&nbsp;:

```ruby
@page = @articles.page(params.page_number, per: 20)
@comments_page = @comments.page(params.page_number(:comments_page), per: 20)
```

```erb
<%= paginate @page, articles_path %>
<%= paginate @comments_page, articles_path, param: :comments_page %>
```

Chaque `paginate` ne remplace que son propre paramètre et conserve les autres,
si bien que parcourir une liste laisse l’autre où elle était. Le nom est celui
d’un paramètre de premier niveau&nbsp;: `param: "list[page]"` est une
`ArgumentError`.

### Pagination par clé

Avec `page`, la base de données lit et écarte toutes les lignes qui précèdent la
page&nbsp;: la page 5000 d’une grande table est donc lente, et une ligne insérée
entre deux requêtes décale les autres, si bien qu’un lecteur en voit une deux
fois. `keyset_page` demande plutôt les lignes qui suivent la dernière
affichée&nbsp;:

```ruby
def index
  articles = Article.all.order("created_at DESC")
  @page = articles.keyset_page(after: params[:after], per: 20)
  @articles = articles.to_a
end
```

<!-- list: points -->
- **Laquelle choisir.** Utilisez `page` pour les pages numérotées d’une liste de
  taille ordinaire. Utilisez `keyset_page` pour une table grande ou qui grossit
  vite, un fil d’actualité ou le curseur d’une API&nbsp;: chaque page coûte ce que
  coûte la première, et les lignes insérées ou supprimées entre deux requêtes n’en
  répètent ni n’en masquent aucune autre. Elle ne va que vers l’avant et n’a pas
  de numéro de page.
- **La page.** `keyset_page(after: "", per: 50)` restreint la relation à une page,
  comme `page` (appelez-la en dernier&nbsp;; `per` va de 1 à 1000), et renvoie un
  `Cybertrain::KeysetPage`&nbsp;: `per`, `next?`, `next_cursor` (ce que prend
  `after:` pour la page suivante, `""` sur la dernière) et `first?`. Un `after:`
  nil ou `""` est la première page. `paginate @page, articles_path` rend un lien
  «&nbsp;First&nbsp;», sauf sur la première page, et un lien
  «&nbsp;Older&nbsp;» avec `after=` s’il y a une page suivante, en conservant le
  reste de la chaîne de requête. `param: "older_than"` renomme `after` dans les
  liens&nbsp;; lisez-le avec `after: params[:older_than]`.
- **L’ordre.** Les colonnes propres à la relation, chacune croissante ou
  décroissante (`order("views DESC, title")`), par id quand il n’y en a pas. L’id
  est ajouté en dernière colonne, dans le sens de celle qui le précède, de sorte
  que les lignes de valeurs égales gardent un même ordre d’une page à l’autre.
  NULL vient avant toute valeur, dans les deux bases de données. Du SQL
  (`Arel.sql`, `order_sql`, `LOWER(title)`, `NULLS LAST`), une colonne d’une
  autre table et une colonne json, binaire ou chiffrée lèvent `ArgumentError`. Une jointure
  qui répète une ligne a besoin de `distinct`.
- **L’index.** Ajoutez-en un sur les colonnes de l’ordre, après les colonnes que
  compare `where`&nbsp;: `add_index :articles, [:user_id, :created_at]` pour
  `where(user_id: id).order("created_at DESC")`. L’id n’a pas besoin d’y figurer.
- **Le curseur.** Pour un ordre par id seul, c’est l’id, donc `?after=42`
  fonctionne. Pour tout autre ordre, c’est un texte qui contient les valeurs des
  colonnes de l’ordre dans la dernière ligne et son id&nbsp;: il fonctionne donc
  encore une fois cette ligne supprimée. Il est encodé, ni signé ni
  chiffré&nbsp;: ne triez pas par une colonne dont le client ne doit pas voir les
  valeurs, ni par un texte long, qui donne une longue URL.
- **Un mauvais curseur.** Un curseur qui ne se décode pas, ou qui a été fait pour
  un autre ordre, lève `Cybertrain::CursorInvalid`, qui reçoit une réponse
  400&nbsp;; un lien qui change le tri doit donc retirer `after`.

## Transactions

`Cybertrain::DB.transaction { |c| ... }` (ou `Article.transaction`, la même chose sous le nom de Rails) emprunte une connexion, lance `BEGIN`, passe la connexion au bloc, fait `COMMIT` quand le bloc se termine, et annule puis relève l’exception quand il en lève une. `immediate: true` lance `BEGIN IMMEDIATE`, qui prend le verrou d’écriture de SQLite dès le début&nbsp;: utilisez-le pour une transaction qui lit puis écrit, pour qu’un écrivain concurrent la fasse attendre à `BEGIN` plutôt qu’échouer avec «&nbsp;database is locked&nbsp;» à sa première écriture. Pendant l’exécution du bloc, tout ce qui, sur ce thread, passe par le pool (`save`, `update`, `destroy`, les requêtes Relation, `DB.with`) utilise la connexion de la transaction, et fait donc partie de la transaction&nbsp;:

```ruby
Article.transaction(immediate: true) do |c|
  article.save!
  c.execute("UPDATE authors SET articles_count = articles_count + 1 WHERE id = ?", [article.author_id])
end
```

Sur MySQL, `immediate: true` n’a aucun effet&nbsp;: MySQL n’a pas de verrou d’écriture à prendre au `BEGIN`, les deux formes envoient donc `BEGIN`, et deux tels blocs ne s’exécutent pas l’un après l’autre. Chaque bloc lit un instantané qui ne prend aucun verrou (REPEATABLE READ)&nbsp;: deux blocs qui vérifient quelque chose puis écrivent peuvent passer tous les deux la vérification, et écrire tous les deux. Faites porter la vérification par l’écriture (un index unique&nbsp;; un `UPDATE ... WHERE` qui nomme l’ancienne valeur, et un coup d’œil à `c.changes`), ou verrouillez ce que lit le bloc avec du SQL à vous&nbsp;: `c.execute("SELECT id FROM accounts WHERE id = ? FOR UPDATE", [id])` garde la ligne jusqu’au `COMMIT`. Sur un résultat vide, il verrouille l’intervalle où la ligne irait, si bien que l’insertion d’un second bloc à cet endroit attend&nbsp;; quand deux blocs lisent le même intervalle vide en même temps, MySQL annule l’un d’eux (`Cybertrain::DB::Deadlock`). Le `SetupController` qu’écrit `generate authentication --invite-only` sur MySQL vérifie ainsi l’existence du premier utilisateur.

`durable: true` fait arriver le `COMMIT` de la transaction sur le disque avant que l’appel ne rende la main. SQLite tourne en mode WAL avec `synchronous = NORMAL` ([Comment ça marche](how-it-works.md#sqlite-via-ffi))&nbsp;: un commit survit à un plantage du processus, mais une coupure de courant ou un plantage du système peut perdre les commits faits depuis le dernier point de contrôle (le fichier reste cohérent). Pour une écriture que rien ne pourrait rattraper ensuite (un paiement, une écriture dans un grand livre), `durable: true` met `synchronous = FULL` sur la connexion de la transaction pour cette transaction seulement, si bien que son `COMMIT` synchronise le WAL sur le disque&nbsp;:

```ruby
Payment.transaction(durable: true) do |c|
  payment.save!
  c.execute("UPDATE accounts SET balance = balance - ? WHERE id = ?", [payment.amount, payment.account_id])
end
```

La connexion revient à `NORMAL` quand elle retourne au pool, y compris quand le bloc lève une exception, et les autres connexions et threads restent en `NORMAL` pendant ce temps. Le coût est un `fsync` du WAL par commit de ce genre&nbsp;: quelques dixièmes de milliseconde sur un SSD local, davantage sur un disque réseau ou cloud, et le worker du thread n’exécute rien d’autre pendant l’attente. Réservez-le aux commits qui en ont besoin&nbsp;; les transactions sans lui ne changent pas. Mettez-le sur la transaction la plus externe&nbsp;: SQLite synchronise au `COMMIT` le plus externe et ne peut pas changer le niveau à l’intérieur d’une transaction, si bien qu’une transaction `durable: true` imbriquée dans une transaction qui ne l’est pas lève `Cybertrain::DB::Error` avant que son bloc ne s’exécute (imbriquée dans une transaction durable, elle s’y joint simplement). Sur MySQL, il n’a aucun effet&nbsp;: un `COMMIT` est écrit comme le dit le réglage `innodb_flush_log_at_trx_commit` du serveur, dont la valeur par défaut (1) synchronise chaque commit.

Comme dans Rails, l’appel renvoie la valeur du bloc. Lever `Cybertrain::DB::Rollback` annule la transaction sans erreur (l’appel renvoie nil)&nbsp;; toute autre exception l’annule et continue. Un `DB.transaction` imbriqué dans le bloc rejoint la transaction externe&nbsp;: seule la plus externe fait le commit, et une exception qui sort du bloc externe annule tout. `requires_new: true` sur l’appel imbriqué crée plutôt un savepoint&nbsp;: une exception sortie de son bloc n’annule que jusqu’au savepoint.

```ruby
order = Order.transaction do
  created = Order.create!(total: 300)
  begin
    Order.transaction(requires_new: true) do
      Coupon.redeem!(code)            # raises: only this part is rolled back
    end
  rescue Coupon::Invalid
  end
  raise Cybertrain::DB::Rollback if created.total.zero?   # rolls everything back; nil
  created
end
```

En quoi elle diffère du `transaction` de Rails, et ce qu’il faut éviter&nbsp;:

- `ActiveRecord::Rollback` est un autre nom de `Cybertrain::DB::Rollback`. Comme dans Rails, levée dans un appel imbriqué sans `requires_new: true`, cette exception y est absorbée et n’annule rien.
- `isolation: :serializable` et les autres niveaux fonctionnent sur MySQL, pour la transaction la plus externe. Sur SQLite, et dans une autre transaction, ils lèvent `ActiveRecord::TransactionIsolationError`, comme dans Rails.
- `c.transaction { }` sur le `c` passé au bloc renvoie nil, pas la valeur du bloc, et laisse sortir `Cybertrain::DB::Rollback`&nbsp;: imbriquez `DB.transaction`, ou utilisez la forme sans bloc ci-dessous.
- Un `DB.transaction` appelé dans un bloc `DB.with` (qui n’est pas une transaction) emprunte une seconde connexion&nbsp;: avec un pool d’une seule connexion (`:memory:` compris), il attend alors indéfiniment. Ouvrez d’abord la transaction et faites le travail à l’intérieur.
- Ne rattrapez pas une erreur de base de données dans le bloc pour continuer. Après «&nbsp;database or disk is full&nbsp;», une erreur d’E/S ou un délai d’attente de verrou dépassé, SQLite peut annuler toute la transaction de lui-même. Chaque instruction suivante du bloc lève alors `Cybertrain::DB::Error` («&nbsp;the enclosing transaction is no longer open&nbsp;») au lieu d’être validée seule, et la transaction lève une exception à la fin du bloc. Laissez l’erreur sortir du bloc et, si besoin, recommencez toute la transaction. Une transaction ouverte avec `c.exec_script("BEGIN")` est traitée de la même façon jusqu’à ce que `COMMIT`, `END` ou `ROLLBACK` la termine&nbsp;; ce `ROLLBACK` réussit alors sans rien faire, puisque SQLite a déjà annulé la transaction.

Le code qui doit garder son `rescue` dans une méthode simple utilise la forme sans bloc, `c.begin!(immediate: true)` ... `c.commit!`, avec `c.rollback!` dans le rescue.

### Callbacks de transaction

`after_commit` s'exécute une fois que la transaction qui a écrit l'enregistrement a fait son COMMIT, moment où les autres connexions, un job ou une diffusion peuvent voir la ligne :

```ruby
class Message < ApplicationRecord
  after_create_commit :broadcast_later, unless: :draft?
  after_commit(on: [:update, :destroy]) { Cybertrain.logger.info("message #{id} changed") }
  after_rollback { Cybertrain.logger.warn("message not saved: #{body}") }

  private

  def broadcast_later
    BroadcastMessageJob.perform_later(self)
  end
end
```

| Déclaration | S'exécute après |
|---|---|
| `after_commit(on: ...)` | le COMMIT ; `on:` vaut `:create`, `:update`, `:destroy` ou un Array de ceux-ci, les trois s'il est omis |
| `after_create_commit`, `after_update_commit`, `after_destroy_commit` | le COMMIT, pour cette action seulement |
| `after_save_commit` | le COMMIT d'une création ou d'une mise à jour |
| `after_rollback(on: ...)` | le ROLLBACK |
| `before_commit(on: ...)` | avant le COMMIT, dans la transaction |

Dans `Model.transaction`, les callbacks de chaque enregistrement écrit par le bloc s'exécutent après le `COMMIT` (ou `ROLLBACK`) le plus externe (ceux d’un `requires_new: true` annulé, juste après cette annulation), dans l'ordre de première écriture des enregistrements, et pour chacun dans l'ordre de déclaration. Un enregistrement créé puis mis à jour dans la transaction exécute les callbacks de création, un enregistrement supprimé ceux de suppression, et une ligne enregistrée par deux instances les exécute une fois, sur la dernière instance enregistrée. Les changements enregistrés du dirty tracking (`saved_change_to_body?`) y sont lisibles. Un modèle sans callbacks n'envoie pas de `BEGIN` pour un enregistrement. Après un rollback, l'enregistrement est tel qu'avant la transaction : une création redevient un nouvel enregistrement (sans id, ses changements en attente), une mise à jour retrouve ses changements en attente, une suppression le laisse persisté. `update_columns`, `update_all` et `delete_all` n'exécutent aucun callback, comme dans Rails.

Différences avec Rails :

- Une exception levée dans `after_commit` sort du `save` (ou de l'appel à `transaction`) après le `COMMIT`, et les callbacks des enregistrements suivants ne s'exécutent pas.
- Un `save` qui échoue à la validation n'exécute pas `after_rollback` (il n'a rien écrit).
- Seule une transaction ouverte avec `transaction` les exécute : un enregistrement entre `c.begin!` et `c.commit!` n'en exécute aucun.
- Après un rollback, un enregistrement avec un `lock_version` peut être sauvegardé de nouveau. Dans Rails, ce `save` lève `StaleObjectError`.
- Il en va de même pour `requires_new: true` : ce qui a été sauvegardé dedans est de nouveau en attente, alors que Rails le tient pour sauvegardé si l’enregistrement avait déjà été écrit avant.
- Il n'y a pas de callbacks sur la transaction elle-même (`ActiveRecord.after_all_transactions_commit`).

## Noms de colonnes

Un nom de colonne doit être un identifiant ASCII (`[A-Za-z_][A-Za-z0-9_]*`), là où Rails accepte n’importe lequel. `spin run gen` refuse un schéma avec un nom de colonne non ASCII (`名前`, `prénom`), qu’un ancien générateur acceptait quand il tournait sous CRuby&nbsp;: renommez la colonne (un nom comme `first-name` n’a jamais été un nom de méthode).

Une colonne nommée comme une méthode que la classe générée ou le framework appelle sur un enregistrement (`errors`, `save`, `attributes`, `hash`, `to_s`, `to_ary`, `raise`, ...) ou comme un mot-clé Ruby (`end`, `class`, `begin`) est générée sous `<column>_column` (`hash_column`&nbsp;: lecteur, écrivain et ivar) avec une note dans le fichier généré. Ses deux noms s’utilisent ainsi&nbsp;:

- Son nom SQL continue de fonctionner dans `read_attribute`, les params et `attributes["hash"]`.
- Un template l’atteint sous l’un ou l’autre nom (`post.hash`, `post.hash_column`), sauf `errors` et `to_param`, qu’un template résout comme les méthodes du modèle&nbsp;: utilisez donc `post.errors_column` à cet endroit.
- L’API de requête (`where`, `order`, `find_by`) prend toujours le nom de colonne SQL (`Post.where(hash: 1)`)&nbsp;; le nom Ruby n’est que celui du lecteur/écrivain et du template.

Une colonne nommée comme une autre méthode d’Object (`display`, `tap`, `methods`) est générée sous son propre nom avec une note. `cybertrain generate scaffold` refuse les mots-clés et les noms réservés (il devrait appeler un lecteur renommé) et accepte un nom masquant avec une note, comme le générateur.

Une colonne nommée comme une méthode du framework qui n’a qu’un type de
retour garde son nom quand son lecteur renvoie ce type, et est refusée
sinon. `request_id` (`Cybertrain::Request#request_id`) et `release`
(`Cybertrain::Config#release`) renvoient une String, donc une colonne
string, text ou binary de ces noms, nullable ou non, est acceptée, et tout
autre type arrête `spin run gen`. Un `request_id` entier issu de
`t.references :request` reçoit plutôt le conseil de renommer la
référence&nbsp;: `t.integer "source_request_id"` et
`s.add_foreign_key "audit_entries", "requests", column: "source_request_id"`
(le `belongs_to` se lit alors `source_request`).

`handle` nomme des méthodes du framework de types différents, donc une
colonne `handle` se lit `handle_column` comme les noms réservés ci-dessus
(l’application appelle `user.handle_column`&nbsp;; les requêtes gardent
`"handle"`).

`cybertrain generate scaffold` vérifie ces noms avant d’écrire quoi que ce
soit. Un champ string ou text nommé `request_id` ou `release`, ou un champ
sans type, est accepté, et tout autre type est refusé (statut de
sortie 1)&nbsp;; sont refusés aussi un champ `references` dont la colonne
ou le lecteur `belongs_to` prendrait l’un de ces noms, et un champ nommé
`handle`.

<details><summary>Les messages exacts — ce qu’affichent gen et le générateur de scaffold pour ces noms</summary>

- `spin run gen`, pour une colonne boolean nommée `release`&nbsp;:
  `table audit_entries: column "release" is boolean, so model AuditEntry's reader release would answer true or false or nil, but the framework's Cybertrain::Config#release answers String, and a method name answers one type across the program (spikes/NOTES.md rules 10, 34); rename the column`
- `generate scaffold`, pour `request_id:integer`&nbsp;:
  `'request_id:integer' would give the model a reader request_id answering Integer or nil, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; pick another field name, or make it a string or text field`
- `generate scaffold`, pour `request:references`&nbsp;:
  `'request:references' adds the column request_id, an Integer, but the framework's Cybertrain::Request#request_id answers String, and one method name answers one type in the program; name the reference differently: the scaffold cannot point another name at requests, so add an integer field such as source_request_id:integer and write the foreign key and belongs_to :source_request, class_name: "Request", foreign_key: :source_request_id by hand`
- `generate scaffold`, pour un champ nommé `handle`&nbsp;:
  `'handle' names framework methods that answer different types (Cybertrain::ErrorReporter#handle (its block's value), Cybertrain::Server#handle (a Response) and the jobs subsystem's handle (nil)), and a model reader of that name would be one more; pick another field`

</details>

Les noms et les types sont `Cybertrain::Ident::FRAMEWORK_METHOD_TYPES`. Non
vérifiés&nbsp;: un `belongs_to` que gen tire d’une clé étrangère comme
`release_id`, et un scope nommé `release` ou `request_id`.

Une association dont le nom simple est déjà pris par une colonne, une autre association ou une méthode de `Model` (Rails en laisse une masquer `errors`) est émise sous un nom de repli, avec un commentaire dans le fichier généré&nbsp;: `<table>_as_<column stem>` pour un `has_many` (`comments_as_article`), `<stem>_as_<column>` pour un `belongs_to` (`author_as_author_id`).

## Colonnes binaires

`t.binary` crée une colonne `BLOB`, pour des octets qui ne sont pas du
texte&nbsp;: une vignette, un instantané compressé, une clé. L’attribut est
une String qui contient exactement les octets stockés, octets NUL et octets
au-dessus de 127 compris, ou `nil` pour un `NULL` (la colonne accepte NULL
sauf si elle est déclarée `null: false`&nbsp;: une photo enregistrée avant
l’ajout de la colonne n’a pas de vignette, vérifiez `nil` avant
`bytesize`)&nbsp;:

```ruby
# db/migrate/20261105090000_add_thumbnail_to_photos.rb
class AddThumbnailToPhotos < Cybertrain::Migration::Base
  def change
    add_column "photos", "thumbnail", :binary
  end
end
```

```ruby
photo.thumbnail = File.binread("thumb.webp")
photo.save
Photo.find(photo.id).thumbnail.bytesize   # les mêmes octets en retour
```

- Le modèle généré lie une colonne binaire comme un BLOB à
  l’enregistrement&nbsp;; toute autre String se lie toujours comme TEXT, qui
  s’arrête à un octet NUL. En SQL brut, enveloppez les octets dans
  `Cybertrain::DB::Blob.new(bytes)` pour les lier comme un BLOB
  (`c.execute("INSERT INTO photos (thumbnail) VALUES (?)", [Cybertrain::DB::Blob.new(bytes)])`).
- Une cellule BLOB lue en SQL brut est une String de ses octets&nbsp;;
  `Cybertrain::Cast.binary(value)` la restreint (`""` pour `NULL`).
- `Photo.where(thumbnail: bytes)` lie aussi les octets comme un BLOB (un
  TEXT lié n’est jamais égal à un BLOB stocké).
- `db/schema.rb` réécrit la colonne sous la forme `t.binary`, et la console
  affiche une valeur binaire comme `<N bytes>`.
- Gardez les gros fichiers hors de la base&nbsp;: un envoi de fichier
  ([Ajouter une image de couverture](advanced-tutorial.md#attachments)) est un fichier
  sous `storage/uploads/`, alors qu’un BLOB est lu entièrement en mémoire
  avec sa ligne et grossit chaque sauvegarde et le WAL.

## Tri

`order` accepte ce que celui de Rails accepte&nbsp;:

```ruby
Post.order(:title, created_at: :desc)
Post.order("created_at DESC NULLS LAST, posts.id")
Post.order("LOWER(title)")                          # a function of one argument
Post.joins(:author).order(author: { name: :asc })   # a joined table's column
Post.order(Arel.sql("views * 2 + likes DESC"))      # any other SQL, marked
```

- Une String est une liste de colonnes, chacune seule, avec sa table, ou dans une fonction à un argument, suivie de `ASC` ou `DESC`, de `COLLATE name` et de `NULLS FIRST` ou `NULLS LAST` (MySQL n’a pas cette clause&nbsp;; le framework y écrit l’équivalent). Tout autre texte lève `ArgumentError`&nbsp;: une 500, puisque la chaîne vient du développeur. Marquez avec `Arel.sql` le SQL que vous avez écrit vous-même&nbsp;; `order_sql(text)` revient au même.
- Un second `order` ajoute ses colonnes derrière celles du premier. `reorder(:title)` remplace l’ordre, `reorder(nil)` le retire, et `order(nil)` ou `order("")` ne change rien.
- `reverse_order` et `last` inversent chaque terme.
- `in_order_of(:state, ["draft", "published"])` garde les lignes qui ont ces valeurs, dans l’ordre des valeurs&nbsp;; `filter: false` garde aussi les autres, à la fin.

Les données de la requête doivent d’abord passer par une liste blanche, car un terme bien formé peut quand même nommer une colonne absente (une 500 venant de SQLite) ou une colonne par laquelle le client ne doit pas trier&nbsp;:

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

`Arel.sql` et `order_sql` ne doivent jamais voir de données de la requête. Le premier argument de `where`, `where.not`, `rewhere`, `find_by`, `find_by!`, `find_sole_by`, `delete_by`, `destroy_by` et `update_all` non plus&nbsp;: une String y est du texte SQL, comme dans Rails, donc `where(params[:q])` exécute ce que le client a écrit. Nommez la colonne, `where(title: params[:q])`&nbsp;; `cybertrain check` avertit pour l’autre forme. Un Array y est, comme dans `exists?`, un texte SQL et ses valeurs (`exists?(["views > ?", 10])`), mais une liste de la requête (`params[:ids]` pour `?ids[]=1`, `params.list(:ids)`, une liste permise) lève `ArgumentError`&nbsp;: écrivez `where(id: params[:ids])`. Un Array que votre propre code fait de ses éléments, comme `params[:ids].compact`, n’est pas distingué.

## Exceptions

Ce que le framework lève porte le nom de Rails en plus du sien&nbsp;: un `rescue`, un `rescue_from`, un `retry_on` et un `discard_on` d’une application Rails restent donc tels quels&nbsp;:

```ruby
def create
  Vote.create!(article_id: params[:article_id], user_id: current_user.id)
  head :created
rescue ActiveRecord::RecordInvalid => e
  render json: e.record.errors, status: :unprocessable_entity
rescue ActiveRecord::RecordNotUnique
  head :conflict
end
```

| Nom dans Rails | Classe de CyberTrain |
| --- | --- |
| `ActiveRecord::ActiveRecordError` | `Cybertrain::RecordError`, au-dessus des noms `ActiveRecord` ci-dessous, sauf `UnknownAttributeError` |
| `ActiveRecord::RecordNotFound`, `RecordInvalid`, `RecordNotSaved`, `RecordNotDestroyed`, `SoleRecordExceeded`, `StaleObjectError`, `DeleteRestrictionError`, `ReadonlyAttributeError`, `UnknownAttributeError` | le même nom sous `Cybertrain::` |
| `ActiveRecord::StatementInvalid`, `AdapterError` | `Cybertrain::DB::Error` |
| `ActiveRecord::RecordNotUnique` | `Cybertrain::DB::UniqueViolation` |
| `ActiveRecord::InvalidForeignKey` | `Cybertrain::DB::ForeignKeyViolation` |
| `ActiveRecord::NotNullViolation`, `CheckViolation`, `ValueTooLong` | le même nom sous `Cybertrain::DB::` |
| `ActiveRecord::RangeError` | `Cybertrain::DB::ValueOutOfRange` |
| `ActiveRecord::Deadlocked`, `TransactionRollbackError` | `Cybertrain::DB::Deadlock` |
| `ActiveRecord::LockWaitTimeout` | `Cybertrain::DB::LockTimeout` |
| `ActiveRecord::StatementTimeout` | `Cybertrain::DB::StatementTimeout`&nbsp;; sur SQLite, "database is locked" |
| `ActiveRecord::ConnectionFailed` | `Cybertrain::DB::ConnectionLost` |
| `ActiveRecord::ConnectionNotEstablished` | `Cybertrain::DB::NotConnected` |
| `ActiveRecord::TransactionIsolationError` | `Cybertrain::DB::IsolationError` |
| `ActiveRecord::Rollback` | `Cybertrain::DB::Rollback` |
| `ActiveRecord::MigrationError`, `IrreversibleMigration` | le même nom sous `Cybertrain::Migration::` |
| `ActiveModel::ValidationError`, `StrictValidationFailed`, `MissingAttributeError`, `UnknownAttributeError`, `ForbiddenAttributesError` | le même nom sous `Cybertrain::` |
| `ActiveJob::DeserializationError`, `SerializationError` | le même nom sous `Cybertrain::Job::` |

Les deux noms désignent une seule classe&nbsp;: elle s’affiche donc comme `Cybertrain::RecordNotFound` dans les logs, dans les jobs échoués et dans les rapports d’erreurs.

Dans une requête, une `RecordNotFound` que rien ne rattrape donne une 404, `RecordInvalid` et `RecordNotSaved` une 422, et `StaleObjectError` une 409.

Rails a d’autres exceptions que rien ne lève ici, comme `ActiveRecord::QueryCanceled`. gen et `cybertrain check` refusent un tel nom dans `app/`, `config/`, `lib/tasks/` et `db/migrate/`, et disent ce qui est levé à la place. Ils refusent aussi qu’une application définisse elle-même un nom du tableau.

Différences avec Rails&nbsp;:

- `rescue ActiveRecord::StatementInvalid` prend aussi les erreurs de la connexion, et `ConnectionFailed` une connexion qui n’a pas pu être établie.
- `RecordNotFound#id` est le nombre que `find` a cherché, ou nil&nbsp;: nil pour `find("abc")` et pour plusieurs ids. Écrivez `e.id.to_s` dans un texte.
- `DeleteRestrictionError.new` prend le nom de l’association et en fait son message.
- Dans `config/app.rb`, hors d’un bloc ou d’une méthode, ces noms ont d’abord besoin de `require "cybertrain/active_record"`, et ceux d’`ActiveModel` de `require "cybertrain/active_model"`.

Une valeur hors d’un modèle se convertit avec les types de Rails, `ActiveModel::Type::Boolean.new.cast(params[:all])`&nbsp;: il y a `Boolean`, `Integer`, `Float`, `String`, `Date` et `DateTime`, sans options. `Date` lit `2026-02-03` et une heure qui commence ainsi, mais pas `Feb 3 2026`.

## Reprendre une base de données créée par Rails

Un fichier SQLite créé par une application Rails 8 se lit tel quel&nbsp;:

1. Copiez-le au chemin de la base de l’application,
   `storage/development.sqlite3` par défaut (`storage/<env>.sqlite3`, ou là
   où pointe `CYBERTRAIN_DATABASE`), Rails arrêté ou avec
   `sqlite3 FILE ".backup COPY"`&nbsp;: tant que Rails tourne, des lignes
   validées peuvent être encore dans le fichier `-wal` voisin.
2. Lancez `cybertrain db schema` (`./<app> db schema` avec un binaire
   construit). Il écrit `db/schema.rb` à partir de la base, avec le dumper
   qu’utilise `db migrate`, affiche `wrote .../db/schema.rb from <path>`, et
   ne fait rien d’autre. `cybertrain db migrate` ne trouve ensuite rien à
   appliquer et génère les modèles.
3. Copiez les `db/migrate/*.rb` de Rails pour les tests&nbsp;:
   `cybertrain test` construit sa base à partir de `db/migrate` seulement.
   Gardez les noms de fichier et le contenu des fichiers ([Les migrations de
   Rails](#rails-migrations) dit ce qui en arrête une). Les versions Rails déjà présentes dans `schema_migrations`
   (la même table des deux côtés) ne s’exécutent pas de nouveau. Une version
   sans fichier ici n’est ni exécutée ni annulée, et `db status` la liste
   comme `applied (no file)`.
4. Ce qui ne demande aucune conversion&nbsp;: les dates-heures (le format de
   Rails est celui qui est stocké), les booléens (`1` / `0`), les
   décimaux (des cellules REAL, ou INTEGER pour les valeurs entières&nbsp;;
   les deux se lisent comme des Float, et Rails avait déjà arrondi à un Float,
   en la stockant, une valeur de plus de 15 chiffres significatifs), le json
   (TEXT, lu comme un Hash), les paires polymorphes, et les noms de types
   qu’écrit Rails (`datetime(6)`, `decimal(18,8)`, `varchar`,
   `bigint`, `json`). Les index partiels et d’expression et les actions
   `ON DELETE` sont exportés aussi.
5. Ce qui se lit correctement mais demande une étape avant qu’une condition le
   trouve, dans Rails comme ici&nbsp;: les horodatages que `insert_all` et
   `upsert_all` de Rails remplissent eux-mêmes ont trois chiffres de fraction
   (`2026-03-01 09:00:00.250`), auxquels aucun Time d’un `where` n’est égal,
   lancez donc une fois `cybertrain db normalize`&nbsp;; et les booléens qu’un
   ancien Rails a stockés en `t` / `f`, que `where(active: true)` manque, se
   réécrivent en SQL (`UPDATE shops SET active = 1 WHERE active = 't'`, et de
   même pour `f`). Une colonne `time` est exportée en `t.text` et se lit comme
   la String que Rails a stockée, `2000-01-01 09:30:00`.
6. Limites&nbsp;: une table sans clé primaire d’une seule colonne
   (une table de jointure) est exportée en
   `create_table "articles_tags", id: false` et n’a pas de modèle
   (`spin run gen` affiche
   `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)`,
   sauf si un `has_and_belongs_to_many` l’utilise)&nbsp;;
   `has_and_belongs_to_many` lit et écrit une table de jointure sans modèle
   ([has_and_belongs_to_many](associations.md#has_and_belongs_to_many))&nbsp;;
   une clé entière ou textuelle est exportée avec son nom et son type ([Clés qui
   ne sont pas un `id` entier](#keys-that-are-not-an-integer-id))&nbsp;; `ar_internal_metadata` est laissée telle
   quelle&nbsp;; une table dont le `CREATE TABLE` contient ce que le schéma ne
   modélise pas ne peut pas être modifiée avec les assistants qui
   reconstruisent ([Modifier une table](#changing-a-table))&nbsp;; les colonnes
   que Rails a chiffrées sont chiffrées à nouveau ([Chiffrer une colonne qui
   contient déjà du texte](#encrypting-a-column-that-already-holds-text)).

Écrivez ensuite `app/models/*.rb` avec les validations, les associations et
les scopes qu’avaient les modèles Rails, sous les formes que montre cette
page.

Les utilisateurs gardent leur mot de passe&nbsp;:
`Cybertrain::Password.verify?` lit les condensats bcrypt que
`has_secure_password` a écrits dans `password_digest`, et la connexion
qu’écrit `cybertrain generate authentication` remplace chacun par un
condensat PBKDF2 la première fois que son utilisateur se connecte. Tant que
l’application Rails connecte encore des utilisateurs sur la même base,
mettez `Cybertrain::Password.rehash_bcrypt = false` dans `config/app.rb`,
car Rails ne lit pas les nouveaux condensats. Ce réglage n’arrête que ce
remplacement à la connexion&nbsp;: une inscription, un changement ou une
réinitialisation de mot de passe faits dans la nouvelle application écrivent
toujours un condensat PBKDF2 (le `User#password=` généré appelle
`Cybertrain::Password.hash`), et cet utilisateur ne peut plus se connecter à
l’application Rails. Le framework n’a aucun réglage qui écrive du bcrypt
([Authentification](authentication.md#the-pieces-the-framework-provides)).

## MySQL

Une application compilée avec `require "cybertrain/mysql"` ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)) exécute les mêmes modèles, migrations et requêtes sur MySQL 8.0, et ils répondent ce qu’ils répondent sur SQLite&nbsp;; `docs/compatibility.md` liste les différences avec les tests qui les fixent. Ce que rencontre le code d’un modèle&nbsp;:

- **Types de colonnes.** `string` est `VARCHAR(255)` (`limit:` le change), `text` `MEDIUMTEXT`, `integer` `INT` (un `id` et tout `*_id` entier sont `BIGINT`), `boolean` `TINYINT(1)`, `decimal` `DECIMAL(p,s)`, `float` `DOUBLE`, `date` `DATE`, `datetime` `DATETIME(6)` en UTC, `json` `JSON`, `binary` `LONGBLOB`. Les attributs se lisent comme sur SQLite.
- **Les comparaisons sont exactes.** Les tables utilisent `utf8mb4` avec la collation binaire `utf8mb4_0900_bin`&nbsp;: `where`, `uniqueness` et un index unique distinguent `"A"` de `"a"` et `"a"` de `"a "`, comme SQLite. `LIKE` et `where_like` sont donc sensibles à la casse aussi, là où le LIKE de SQLite ignore la casse ASCII&nbsp;: pour un champ de recherche, comparez `LOWER(title) LIKE ?` à un motif en minuscules.
- **Le JSON est normalisé.** Le serveur stocke `{"k": [1, 2]}` pour `{"k":[1,2]}`&nbsp;: le Hash que lit l’attribut est le même, le texte stocké (dans `execute`, un dump, un `ORDER BY`) ne l’est pas.
- **Les décimaux hors limites sont refusés.** Le `sql_mode` strict de la connexion refuse une valeur hors de la précision de la colonne (`Out of range value for column 'price'`, erreur 1264) là où SQLite stocke le Float&nbsp;; cela touche `update_columns`, `update_all` et les écritures en masse, qui sautent la validation que fait `save` ([Les décimaux sont des Floats](#decimals-are-floats)). Un Float non fini (`Infinity`, `NaN`) est refusé comme valeur liée, dans toute colonne, avec `Cybertrain::DB::Error` avant l’envoi de l’instruction&nbsp;; SQLite stocke les infinis, et stocke NaN comme NULL.
- **Le texte d’un décimal.** Une colonne `DECIMAL(p,s)` lue comme texte (`execute`) porte son échelle sur MySQL, `"9.50"` là où SQLite répond `"9.5"`&nbsp;; l’attribut décimal d’un modèle est le même Float sur les deux.
- **Pas de `t.exact_decimal`.** La migration est refusée&nbsp;: le pilote lit un `DECIMAL` comme un Float, et les contrôles de la forme entière sont ceux de SQLite. Gardez les unités mineures dans un `t.bigint`.
- **Erreurs.** Une violation de contrainte lève les mêmes classes sur les deux (`Cybertrain::DB::UniqueViolation`, `ForeignKeyViolation`&nbsp;; sur MySQL aussi `Deadlock`, `LockTimeout` et `ConnectionLost`)&nbsp;; le message est celui du serveur (`Duplicate entry 'x' for key ... (MySQL 1062, 23000)`)&nbsp;: comparez la classe, pas le texte.
- **Le `update:` de `upsert`.** La nouvelle ligne est `excluded` sur les deux, mais un nom de colonne nu est ambigu sur MySQL (erreur 1052)&nbsp;: qualifiez les colonnes de la table, et utilisez `GREATEST` / `LEAST` pour le `MAX` / `MIN` à deux arguments de SQLite&nbsp;:

```ruby
# MySQL : INSERT ... AS excluded ON DUPLICATE KEY UPDATE ...
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "stats.calls + excluded.calls", max_ms: "GREATEST(stats.max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
```

- **La cible du conflit.** Le `conflict:` de `upsert` et le `unique_by:` de `upsert_all` doivent être exactement les colonnes de la clé primaire ou d’un index unique (dans n’importe quel ordre), comme sur SQLite, sinon `Cybertrain::DB::Error` (`upsert: ... is not the primary key or a unique index of ...`) avant que rien ne soit écrit. Une ligne qui entre en conflit sur une autre clé unique lève `Cybertrain::DB::UniqueViolation`, et l’instruction n’écrit rien. Une différence est gardée&nbsp;: une ligne en conflit à la fois sur la cible et sur une autre clé unique lève une erreur, là où SQLite peut mettre à jour la ligne de la cible. `upsert` répond 1 pour une ligne insérée ou mise à jour et 0 pour une ligne qu’un `update:` vide a laissée, comme sur SQLite. Les clés uniques sont lues une fois par table et par connexion&nbsp;: après qu’un autre processus a changé le schéma, redémarrez celui-ci.
- **`returning:`.** MySQL n’a pas de `RETURNING`&nbsp;: `insert_all` et `upsert_all` relisent les lignes dans la même transaction et répondent les lignes que SQLite répondrait. Sur une table qui a un index unique (en plus de la clé primaire), `insert_all(..., returning:)` demande que les lignes fournissent toutes les colonnes d’un tel index, sinon il lève `Cybertrain::DB::Error` avant d’écrire&nbsp;: un doublon ignoré ne pourrait pas être distingué autrement.
- **Les migrations ne sont pas annulées.** Le DDL de MySQL est validé à mesure qu’il s’exécute&nbsp;: une migration qui échoue à mi-chemin garde ce qui a tourné avant l’instruction en échec&nbsp;: `migration V failed at statement 2 of 3; statements 1..1 were applied and cannot be rolled back (MySQL DDL commits implicitly): ...`. La version n’est pas enregistrée&nbsp;; défaites la partie appliquée (ou terminez-la à la main) avant de relancer `db migrate`. L’adaptateur MySQL de Rails fait de même. Gardez un changement par migration quand c’est possible.
- **Pas d’index partiels.** `add_index ..., where:` arrête `spin run gen` avec le fichier et la ligne (`partial indexes (where:) are not supported on MySQL`) avant que rien ne soit écrit&nbsp;; indexez la colonne entière, ou mettez la condition dans une colonne générée.
- **Index sur une expression.** MySQL n’accepte une expression qu’entre ses propres parenthèses&nbsp;: `execute "CREATE UNIQUE INDEX index_users_on_lower_email ON users ((LOWER(email)))"`. La forme à une seule paire de parenthèses de [Migrations](#migrations) est celle de SQLite, et une erreur de syntaxe (1064) sur MySQL. `db/schema.rb` écrit l’index comme MySQL l’épelle, ``"(lower(`email`))"``.
- **Le schéma.** `db/schema.rb` est extrait de `information_schema`. Pour les types et les options de colonne qu’utilise examples/blog, les mêmes migrations écrivent le même fichier que sur SQLite&nbsp;; les autres sont écrits tels que MySQL les conserve&nbsp;: le `limit: 255` d’une chaîne disparaît, le `scale: 0` d’un décimal disparaît ou apparaît, un `t.bigint` nommé `*_id` est écrit `t.integer`, la valeur par défaut d’un décimal porte son échelle, une valeur par défaut qui est une expression est écrite entre parenthèses (`(rand())`), un index sur une expression est le texte de MySQL, et une clé étrangère sans index en reçoit un. Un `db/schema.rb` écrit sur SQLite peut donc changer au premier `db migrate` sur MySQL&nbsp;; `docs/compatibility.md` en donne la liste. `db normalize`, `db backup` et `db vacuum` sont propres à SQLite.
- **`transaction(immediate: true)` est un simple `BEGIN`.** Il ne fait pas s’exécuter l’un après l’autre deux blocs qui lisent puis écrivent, comme le fait le verrou d’écriture de SQLite&nbsp;: verrouillez les lignes que lit le bloc (`SELECT ... FOR UPDATE`), ou laissez un index unique ou un `UPDATE` gardé refuser la seconde écriture ([Transactions](#transactions)).
- **Plusieurs processus et serveurs.** Les jobs, les flux, les baux et les tâches planifiées tiennent entre un nombre quelconque de processus et d’hôtes sur une même base, à l’horloge du serveur de base de données&nbsp;; prévoyez les connexions et les fichiers téléversés ([Plusieurs processus et serveurs](scaling.md)).

## Réplicas en lecture

```ruby
# config/app.rb
c.database_replica_url = ENV.fetch("DATABASE_REPLICA_URL", "") # MySQL (DATABASE_REPLICA_URL is the default)
c.database_replica_path = "/litefs/app.sqlite3"                # SQLite: a read-only copy of the file
c.automatic_replica_reads = true                               # optional: GET and HEAD read the replica
```

```ruby
Cybertrain::DB.connected_to(role: :reading) do
  @posts = Post.order(created_at: :desc).limit(20).to_a       # read from the replica
end
```

- Avec un réplica défini, l’application ouvre au démarrage un second pool
  de `pool_size` connexions vers lui, sur l’adaptateur du primaire. Ses
  connexions refusent les écritures (`SET SESSION TRANSACTION READ ONLY`
  sur MySQL, `PRAGMA query_only` sur SQLite).
- `Cybertrain::DB.connected_to(role: :reading) { ... }` envoie les
  lectures des modèles (les SELECT de `where`, `find`, `find_by`, `count`,
  `pluck`, des associations) au réplica&nbsp;; `connected_to(role: :writing)`
  à l’intérieur revient au primaire&nbsp;; `DB.current_role` répond le rôle.
  Sans réplica, les deux rôles lisent le primaire&nbsp;: le même code tourne
  en développement.
- Contrairement à Rails, une écriture dans le rôle reading n’est pas
  refusée&nbsp;: `save`, `update`, `destroy`, le SQL brut de `DB.with`,
  `DB.transaction` et chaque requête dans une transaction s’exécutent sur
  le primaire, comme les tables du framework lui-même (jobs, cache,
  limites de débit, flux) et les lectures avec `lock` (`FOR UPDATE`).
  `DB.with_reading { |c| ... }` est du SQL brut qui suit le rôle.
- `c.automatic_replica_reads = true` est le sélecteur de base de données
  de Rails&nbsp;: une requête GET ou HEAD s’exécute dans le rôle reading, sauf
  si la même session a fait une autre requête (une écriture) il y a moins
  de `c.replica_read_delay` secondes (2.0)&nbsp;; l’heure est gardée dans la
  session sous `_last_write`.
- Un réplica est en retard sur son primaire&nbsp;: une lecture peut y manquer
  une écriture qu’une autre session vient de faire.
- Non proposés&nbsp;: plusieurs bases (plus d’un `connects_to` de Rails, des
  shards), un réplica sur un autre adaptateur, `prevent_writes`.

## Mise à jour

Ce qu’une version change pour les modèles et la base de données
figure par version dans [Mise à jour](upgrading.md#notes-by-version).
