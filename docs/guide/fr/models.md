---
description: "Les modèles CyberTrain au-delà du scaffold : migrations, types de colonnes, requêtes, associations, validations, colonnes chiffrées, transactions, MySQL."
source_sha256: 6dc5daf32d5e27eb8eb115bcde5cf585b545080f4136ca56a86c0969ccad2e7d
---
# Modèles et base de données

Ce que fait un modèle au-delà du scaffold&nbsp;: les migrations, les types de colonnes, les requêtes, les associations, les validations, le suivi des modifications, les colonnes chiffrées, la pagination, les transactions, les règles que suivent sous Spinel les noms de colonnes et les clauses `order`, la reprise d’une base de données créée par Rails, et ce qui change sur MySQL.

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
`NO ACTION` de SQLite). [`dependent:` ou `on_delete:`](#dependent-or-on_delete)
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

Les instructions de `dir.up` s’exécutent à la migration et celles de
`dir.down` à l’annulation, chacune dans l’ordre écrit. Seul `execute` va dans
les blocs. Non disponibles&nbsp;: `create_join_table`, `change_table`,
`rename_index`, `add_timestamps`.

`cybertrain db status` liste chaque version&nbsp;; une version présente dans
`schema_migrations` sans fichier sous `db/migrate` (une base qu’un autre outil
a migrée) apparaît comme `applied (no file)`, et le migrateur ne l’exécute ni
ne l’annule. `cybertrain db schema` écrit `db/schema.rb` à partir de la base
sans migrer ([Reprendre une base de données créée par
Rails](#taking-over-a-database-rails-created)).

## Types de colonnes

| DSL du schéma | SQL | Attribut Ruby |
| --- | --- | --- |
| `t.string`, `t.text` | `VARCHAR(n)` / `VARCHAR`, `TEXT` | String |
| `t.integer`, `t.bigint`, `t.references` | `INTEGER`, `BIGINT` | Integer |
| `t.float` | `REAL` | Float |
| `t.decimal :price, precision: 18, scale: 8` | `DECIMAL(18,8)` | Float, arrondi à l’échelle à l’enregistrement, exact jusqu’à 15 chiffres significatifs |
| `t.boolean` | `BOOLEAN` | true / false |
| `t.datetime` | `DATETIME` | Time (UTC, microsecondes) |
| `t.date` | `DATE` | Date |
| `t.json :meta, default: "{}"` | `JSON` | Hash à clés String |
| `t.binary` | `BLOB` | String d’octets ([Colonnes binaires](#binary-columns)) |

L’attribut d’une colonne qui accepte NULL peut aussi valoir nil. `new`,
`update` et `write_attribute` convertissent ce qu’on leur donne (`"42"` dans
une colonne entière donne `42`, `"2026-10-05"` dans une colonne date donne une
Date)&nbsp;; le simple writer `post.price = ...` ne convertit pas.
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
(`price_cents`)&nbsp;: l’arithmétique Integer et `sum_int` sont exactes.
Lisez un champ de formulaire avec
`(Cybertrain::Cast.round_scale(params[:price], 2) * 100).round` et
affichez-le avec `number_to_currency(price_cents / 100.0)`.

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

Un texte affecté qui n’est pas du JSON valide devient `{}`. `where` sur une
colonne json lève `ArgumentError`, et `pluck` répond son texte stocké.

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
lui-même). Seules les colonnes json ont le lecteur `_before_type_cast`. Écrire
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
espace, n’importe quelle fraction, et `Z` ou un décalage. SQLite compare une
datetime comme son texte stocké, et un Time dans `where`, `find_by`,
`where.not` ou `where_between` est lié sous ce même texte&nbsp;: il est égal
à la cellule que CyberTrain ou Rails a écrite pour cet instant, et les deux
largeurs se trient dans l’ordre du temps. Le JSON (`as_json`, `to_json`)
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
affecté doit être `YYYY-MM-DD`&nbsp;: tout le reste (ou un blanc) se relit
comme nil. Une colonne date NOT NULL reçoit une validation de présence
générée, si bien que `save` renvoie false avec «&nbsp;can't be blank&nbsp;»
au lieu que la base refuse la ligne&nbsp;; une colonne avec une valeur par
défaut commence avec celle-ci. `Cybertrain::Cast.date_or_nil(params[:from])`
lit un paramètre date de la même façon.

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
Time.current.months_ago(1)           # => un mois calendaire en arrière (pas 1.month.ago)
Time.current.beginning_of_day        # => minuit dans Time.zone, en Time UTC
Time.utc(2026, 1, 31).advance(months: 1)   # => 2026-02-28 00:00:00 UTC
Date.current                         # => aujourd’hui dans Time.zone
Time.current.in_time_zone.hour       # => l’heure dans Time.zone
```

- Durées&nbsp;: `seconds`, `minutes`, `hours`, `days`, `weeks` et leurs
  singuliers sont des secondes entières (`5.minutes == 300`, là où Rails
  renvoie une Duration)&nbsp;; `ago` et `from_now` renvoient un Time sur
  l’horloge. `1.month` et `1.year` ne sont pas définis, puisqu’un mois n’a
  pas de durée en secondes&nbsp;: ils lèvent `NoMethodError` quand ils
  s’exécutent.
- Sur Time&nbsp;: `beginning_of_day` / `end_of_day`, `_week` (lundi), `_month`,
  `_year`&nbsp;; `advance(years:, months:, weeks:, days:, hours:, minutes:,
  seconds:)` avec des entiers (les années à jours déplacent la date murale
  dans le calendrier du fuseau, le 31 janvier plus un mois étant la fin de
  février&nbsp;; les heures à secondes ajoutent ensuite du temps écoulé)&nbsp;;
  `months_ago`, `months_since`, `years_ago`, `years_since`, `yesterday`,
  `tomorrow`. Une heure murale qu’un passage à l’heure d’été saute avance&nbsp;;
  une qui arrive deux fois prend l’instant le plus tôt.
- `Time.zone` est le `Cybertrain::TimeZone` configuré&nbsp;; son nom est
  `Time.zone.zone_name`. `time.in_time_zone` (ou
  `in_time_zone("Europe/London")`) renvoie un `Cybertrain::ZonedTime`, une
  valeur avec `year`, `month`, `day`, `hour`, `min`, `sec`, `wday`,
  `yday`, `utc_offset`, `zone` (l’abréviation), `to_time` et `to_date`&nbsp;;
  elle n’a pas d’arithmétique et n’est pas stockée. `Time.find_zone!(name)`
  lève `ArgumentError` pour un nom inconnu.
- Les colonnes contiennent toujours du texte UTC, quel que soit le fuseau.

## Conditions et recherches

Les méthodes de requête de la relation générée sont aussi des méthodes de
classe (toutes sauf `or`, `not`, `page`, `to_sql` et `update_all_sql`, et
les méthodes à la manière d’un Array `to_a`, `each`, `size`, `empty?`), si bien que l’écriture
Rails fonctionne telle quelle&nbsp;: `Article.where.not(body: nil)`,
`Article.find_each { }`, `Article.pluck(:id, :title)`,
`Article.pluck_int(:id)`.

| Rails | CyberTrain |
| --- | --- |
| `where(views: 1..10)`, `where(views: 10..)` | La même chose, avec des bornes Integer seulement |
| `where(created_at: from..to)` | `where_between(:created_at, from, to)` (`exclude_end: true` pour `...`&nbsp;; nil pour une borne ouverte) |
| `where("views > ?", 10)` | La même chose |
| `where.not(state: "draft")`, `a.or(b)` | La même chose |
| `order(created_at: :desc)` | La même chose |
| `distinct`, `none`, `ids` | La même chose |
| `select(:id, :title)` | La même chose, et `id` est toujours chargé |
| `find_by!`, `find_or_create_by`, `find_or_initialize_by` | La même chose |
| `update_all`, `destroy_all`, `find_each(batch_size: 500)` | `update_all`, `destroy_all`, `find_each(batch: 500)` |
| `create!`, `record.update_columns(views: 0)` | La même chose |

- Une Range dans un Hash de `where` prend des bornes Integer. Compilée avec
  la version épinglée de Spinel, une Range de Time ou de Date lève
  `TypeError` là où elle est construite, et une Range de Float n’est pas
  reconnue comme une Range (programmes réduits&nbsp;; spikes/NOTES.md
  règle 86)&nbsp;; ces bornes passent donc par `where_between`, dont les
  bornes Time et Date sont comparées comme le texte stocké (qui se trie
  comme l’instant, et qui est le texte que Rails stocke&nbsp;:
  [Dates-heures et `db normalize`](#datetimes-and-db-normalize)). Une Range de String est reconnue dans les mêmes
  programmes, mais `where` est écrit pour des bornes Integer&nbsp;: donnez
  aussi les bornes String à `where_between`.
- Une condition String est mise entre parenthèses, si bien qu’un `OR` qu’elle
  contient reste à l’intérieur. Ses binds sont des scalaires&nbsp;:
  `where("id IN (?)", ids)` lève une erreur&nbsp;; écrivez `where(id: ids)`.
- `a.or(b)` donne `((a) OR (b))`&nbsp;; les deux doivent avoir le même
  ordre, la même limite, le même offset et le même `distinct`.
- `where` sur une colonne json ou chiffrée lève `ArgumentError`.
- `select(:title, :views)` ne charge que ces colonnes, et `id`, dans les
  enregistrements (`to_a`, `each`, `first`, `last`, `find`, `find_by`,
  `find_each`)&nbsp;; `count`, `exists?`, `pluck` et les agrégats ne changent
  pas. Une colonne laissée de côté lève `Cybertrain::MissingAttributeError`
  depuis son lecteur et depuis `read_attribute` (le lecteur d’un belongs_to
  aussi, quand sa clé étrangère est laissée de côté), et n’est pas dans
  `attributes` ni dans `to_json`. `save` n’écrit que les colonnes chargées&nbsp;:
  sélectionnez celles que lisent les validations&nbsp;; `update` et
  `write_attribute` chargent la colonne qu’ils écrivent, mais pas le simple
  écrivain (`record.body = ...`) d’une colonne laissée de côté, que `save`
  n’écrit pas. `includes` fonctionne, un belongs_to demandant que sa clé
  étrangère soit sélectionnée.
- `distinct` fait renvoyer chaque valeur une seule fois aux lecteurs de
  colonnes et fait lire des entrées distinctes aux agrégats
  (`SUM(DISTINCT x)`)&nbsp;; `count` et `to_a` ne changent pas, puisque chaque
  ligne a son propre id.
- `update_all(hash)` convertit et arrondit comme `save` stocke, sauf que `""`
  se lie à NULL dans une colonne numérique, booléenne, de date ou json (là
  où `save` stockerait 0 / false / `{}`), laisse `updated_at` tranquille et n’exécute aucun callback&nbsp;; `destroy_all`
  détruit chaque enregistrement, callbacks et `dependent:` compris.
- `update_all_sql(sql, binds = [])` fixe des colonnes par une liste SQL
  `SET`, pour une valeur calculée depuis la ligne (`User.where(id: id).update_all_sql("failed_attempts = failed_attempts + ?", [1])`)&nbsp;;
  chaque expression lit la ligne telle qu’elle était, `?` prend les
  valeurs liées dans l’ordre, et, comme `update_all`, elle ne charge aucun
  modèle et n’exécute aucun callback.
- `find_each` parcourt par id en lots et ignore l’ordre, la limite et
  l’offset de la relation, comme Rails.
- `find_or_create_by` sur une relation restreinte crée l’enregistrement à
  partir du seul Hash qu’on lui donne&nbsp;; Rails prend aussi les conditions
  d’égalité de la relation. Passez chaque attribut dont le nouvel
  enregistrement a besoin.
- `update_columns` affecte les valeurs, puis exécute un seul UPDATE de ces
  colonnes&nbsp;: aucune validation, aucun callback, `updated_at` intact.

## Scopes

```ruby
# app/models/article.rb
class Article
  scope :recent, -> { order(created_at: :desc) }
  scope :since, ->(time) { where("created_at > ?", time) }
end

Article.recent.since(Time.now - 86_400).limit(5).to_a
```

Le générateur lit chaque ligne `scope` comme du texte et recopie les
paramètres et le corps de la lambda dans une méthode de la relation du modèle
(`def since(time) = (where("created_at > ?", time))`) et dans une méthode de
classe qui lui délègue, si bien que les scopes s’enchaînent comme n’importe
quelle requête. Rien n’est évalué à la génération&nbsp;: un corps qui nomme
quelque chose que la relation n’a pas échoue quand Spinel compile
`gen/models`, à la ligne générée.

Un scope tient sur une ligne au niveau de la classe&nbsp;: une lambda `->`
avec des paramètres positionnels simples ou avec valeur par défaut, rien
après son `}` fermant (pas même un commentaire), et ni parenthèses ni
virgules dans une valeur par défaut. Un scope nommé comme une colonne, un
autre scope, une méthode de requête (`where`, `count`, `first`) ou une
méthode d’`Object` (`hash`, `then`, `raise`) arrête le générateur avec le
fichier, la ligne et la raison.

## Requêtes au-delà de `where`

Au-delà des conditions ci-dessus, les compteurs, les statistiques et les
champs de recherche dont la plupart des applications ont besoin sont des
méthodes typées (`docs/design.md` D22, D44, D45) plutôt qu’un constructeur de
requêtes&nbsp;; chacune prend des noms de colonnes SQL, vérifiés et mis entre
guillemets (tout le reste est une `ArgumentError`), et lie chaque valeur&nbsp;:

```ruby
# INSERT ... ON CONFLICT (project_id, key) DO UPDATE SET ... ; renvoie le nombre de lignes écrites
Stat.upsert({ project_id: project.id, key: path, calls: 1, max_ms: ms, seen_at: Time.now },
            conflict: [:project_id, :key],
            update: { calls: "calls + excluded.calls", max_ms: "MAX(max_ms, excluded.max_ms)",
                      seen_at: "excluded.seen_at" })
Article.where(id: article.id).increment(:views)          # UPDATE ... SET views = views + 1 (by: n for another step)
Comment.where(article_id: article.id).pluck_int(:id)      # => [3, 7]   (existent aussi : pluck_str, pluck_float)
Comment.all.count_by(:article_id)                         # => {"1" => 2, "4" => 1}
Comment.all.count_by_sql("strftime('%Y-%m-%dT%H', created_at)")  # regroupement par heure (le strftime de SQLite ; sur MySQL, DATE_FORMAT(created_at, '%Y-%m-%dT%H'))
Stat.where(project_id: 1).sum_int(:calls)                 # existe aussi : sum_float
Article.where_like(:title, params[:q].to_s)               # `title` LIKE '%...%' ESCAPE '\'
```

- Chacune est typée, car une méthode Spinel a un seul type de retour&nbsp;:
  `pluck_str` / `pluck_int` / `pluck_float` ne lisent qu’une seule colonne,
  `sum_int` / `sum_float` en additionnent une, et `count_by` renvoie un
  `Hash{String => Integer}`.
- Les valeurs `update` d’`upsert` et l’expression de `count_by_sql` sont du
  texte SQL, comme `order_sql`&nbsp;: ne les construisez jamais à partir de
  données de la requête. Un `update` vide donne `DO NOTHING`. `upsert` et
  `increment` ne chargent aucun modèle, n’exécutent ni validation ni callback,
  et ne remplissent aucun horodatage&nbsp;; `upsert` convertit chaque valeur
  comme `save` la stocke.
- Les clés de `count_by` sont des String (via `Cast.str`), en ordre
  croissant&nbsp;; NULL et `""` partagent la clé `""`. Avec un `limit` /
  `offset`, `count_by`, `sum_*` et `increment` travaillent sur cette fenêtre,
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

### Plusieurs colonnes&nbsp;: `pluck` et `pick`

```ruby
Reading.order(:id).pluck(:observed_at, :value)   # => [[2026-10-01 09:00:00 UTC, 1.0], ...]
Reading.order(:id).pick(:id, :value)             # => [1, 1.0], or nil
```

`pluck` prend deux colonnes ou plus et répond un Array par ligne, chaque
cellule convertie selon le type de sa colonne&nbsp;: un Integer, un Float
(float et decimal), `true` / `false`, un Time UTC, une Date, une String (les
colonnes string, text, json et binary répondent le texte ou les octets
stockés&nbsp;; une colonne chiffrée sa charge chiffrée), ou nil. Une seule
colonne lève `ArgumentError` en renvoyant vers `pluck_str` / `pluck_int` /
`pluck_float` / `ids`&nbsp;: Rails répond un Array plat pour une colonne et
des Arrays imbriqués pour plusieurs, et une méthode ne peut pas renvoyer les
deux. `pick` est la première ligne (`LIMIT 1`) ou nil. Seuls des noms de
colonnes sont acceptés&nbsp;; une expression passe par `DB.with`.

### Agrégats

| Rails | CyberTrain |
| --- | --- |
| `minimum(:views)`, `maximum(:views)` | `minimum_int`, `maximum_int` (`Integer` ou nil) |
| `maximum(:price)` sur un float ou un decimal | `minimum_float`, `maximum_float` |
| `maximum(:created_at)` | `minimum_time`, `maximum_time` (un Time UTC ou nil) |
| `average(:value)` | `average(:value)` (un Float ou nil) |
| `group(:kind).sum(:value)` | `sum_float_by(:kind, :value)` (aussi `sum_int_by`) |
| `group(:kind).maximum(:created_at)` | `maximum_time_by(:kind, :created_at)`, et `_by` pour chaque lecteur ci-dessus |
| `sum("price * quantity")` | `sum_float_sql("price * quantity")`, aussi `minimum_float_sql`, `maximum_float_sql`, `average_sql` |
| `group(:kind).having("SUM(value) > ?", 2)` | `having_sql("SUM(value) > ?", [2.0]).sum_float_by(:kind, :value)` |

- Les noms portent le type pour la même raison que `pluck_int`&nbsp;: le
  `maximum` de Rails répond un Integer pour une colonne et un Time pour une
  autre.
- Les lecteurs `_by` répondent un `Hash{String => T}` dont la clé est la
  valeur de la colonne de groupe en texte, en ordre croissant, comme
  `count_by`&nbsp;; NULL et `""` partagent la clé `""`.
- `having_sql` s’applique aux lecteurs groupés&nbsp;; tout autre lecteur
  d’une relation qui en a un lève une erreur, tout comme un lecteur groupé
  avec une limite ou un offset.
- Les expressions `_sql` et `having_sql` sont du SQL de confiance, comme
  `order_sql`.
- Sous `distinct`, les agrégats lisent des entrées distinctes
  (`AVG(DISTINCT x)`)&nbsp;; avec en plus une limite, la fenêtre est formée
  des n premières valeurs distinctes.
- Un agrégat sur une expression *et* un groupe, ou sur deux tables, s’écrit
  avec `DB.with`.

## Jointures (joins)

`joins` et `left_outer_joins` prennent des noms d'associations, comme dans Rails, et écrivent la jointure à partir de l'association : un `belongs_to`, un `has_many` ou `has_one` (avec `as:`, le type aussi) et une association `through:` (deux jointures).

```ruby
Film.joins(:critiques)                         # INNER JOIN critiques ON critiques.film_id = films.id
Film.joins(:studio, :genres)                   # several; :genres joins castings, then genres
Film.joins(critiques: :critic)                 # nested, as includes takes them
Film.joins(:critiques).where(critiques: { approved: true }).distinct
Film.left_outer_joins(:critiques).count        # left_joins too
Film.where.missing(:critiques)                 # films without one
Film.where.associated(:studio)                 # films with one
Film.joins("LEFT JOIN studios s ON s.id = films.studio_id")
```

- Une relation jointe qualifie ses propres colonnes (`films`.`title`), si bien qu'un nom présent dans les deux tables n'est pas ambigu ; `where(critiques: { stars: 4 })` est une condition sur la table jointe (une valeur, un Array ou nil), et `where_sql` prend n'importe quel SQL.
- Une jointure `has_many` donne une ligne par correspondance : ajoutez `distinct` pour avoir chaque enregistrement une fois.
- `count`, `exists?`, `pluck_*`, `ids`, `page`, `find_each` et les agrégats s'exécutent sur la jointure. `update_all` et `delete_all` écrivent les lignes trouvées par `id IN (SELECT ...)`, comme Rails.

Ce qui diffère de Rails :

- Une table n'est jointe qu'une fois : une seconde jointure de la même table, comme une association auto-référente, lève `ArgumentError` (Rails lui donne un alias). Écrivez alors la jointure en String.
- Un `belongs_to` polymorphe ne peut pas être joint (Rails le refuse aussi).
- `where(critiques: { ... })` lie la valeur telle quelle : les types de colonnes de la table jointe, ses colonnes json et chiffrées ne sont pas vérifiés, si bien qu'une condition sur une colonne chiffrée n'y trouve rien.
- `where(author: record)`, `merge(...)` et la lecture des colonnes de la table jointe (`select("films.*, critiques.stars")`, leur `pluck`) ne sont pas disponibles.

## Écritures en masse

```ruby
Article.insert_all([{ title: "One", body: "..." }, { title: "Two", body: "..." }]).size  # => 2
Article.insert_all!(rows)                                 # a duplicate raises
Article.upsert_all([{ id: 1, title: "Renamed" }])         # body keeps its value
Article.upsert_all(rows, unique_by: [:slug], update_only: [:title], returning: [:id, :title])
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

`belongs_to :post, touch: true` fait un touch du parent après la création, la mise à jour, la destruction ou le touch de l'enfant ; `touch: :last_comment_at` met aussi cette colonne du parent. Un enfant déplacé vers un autre parent fait un touch des deux. Comme un parent touché exécute son propre `after_touch`, une chaîne de `belongs_to ..., touch: true` remonte jusqu'en haut, ce sur quoi reposent les caches de vues imbriqués. `after_touch { |post| ... }` se déclare comme `after_save`.

Ce qui diffère de Rails :

- Les heures sont en UTC à la seconde, comme `created_at` et `updated_at`, et `time:` ne prend qu'un Time.
- `touch:` est refusé avec `polymorphic: true` (`cybertrain gen` lève une erreur).
- Les erreurs sont des `ArgumentError` (Rails lève `ActiveRecordError`) ; une colonne de touch qui n'existe pas est refusée par `cybertrain gen` pour `belongs_to`, et à l'exécution pour `touch` et `increment!`.
- `no_touching`, `touch_all` et `touch_later` ne sont pas disponibles.

## Verrouillage

### Verrouillage optimiste

Une table qui a une colonne entière `lock_version` (`t.integer "lock_version", null: false, default: "0"`) se verrouille de façon optimiste, comme dans Rails : chaque mise à jour écrit `lock_version + 1` avec `WHERE id = ? AND lock_version = ?`, et si une autre écriture a fait avancer la ligne d'abord, aucune ligne ne correspond et la sauvegarde lève `Cybertrain::StaleObjectError` ("Attempted to update a stale object: Wallet.", avec `record` et `attempted_action`). `destroy` et `touch` vérifient de la même façon. La valeur vérifiée est celle que porte l'enregistrement, si bien qu'un formulaire d'édition qui transmet `lock_version` dans un champ caché détecte une sauvegarde faite depuis l'ouverture du formulaire.

```ruby
class Gadget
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
end
```

`lock` prend `true`, `false` ou une clause (`lock("FOR SHARE")`) ; `lock!` refuse, comme Rails, un enregistrement qui a des changements à sauvegarder. `with_lock` rejoint une transaction déjà ouverte.

Ce qui diffère de Rails :

- Le verrouillage est décidé par `cybertrain gen` à partir de db/schema.rb et du fichier du modèle : lancez-le après avoir ajouté la colonne (comme après toute migration). Une colonne de verrou non entière, ou un `self.locking_column` qui ne nomme aucune colonne, y est refusé. `lock_optimistically = false` n'est pas disponible.
- SQLite n'a pas de `FOR UPDATE` : `lock` et `lock!` n'y ajoutent rien au SQL, comme l'adaptateur SQLite de Rails. À la place, `with_lock` commence sa transaction par `BEGIN IMMEDIATE`, si bien que les autres écritures attendent sa fin : c'est toute la base qui est verrouillée, pas une ligne.
- Un `StaleObjectError` non rattrapé donne une 500, comme `RecordNotFound` (Rails répond 409 Conflict) ; utilisez `rescue_from Cybertrain::StaleObjectError` pour répondre autrement.
- `with_lock` renvoie nil (comme `Cybertrain::DB.transaction`) et ne prend pas d'options de transaction.

## Associations

Une clé étrangère donne une association aux deux côtés sans une ligne de code
(`t.references :article` donne `Comment#article` et `Article#comments`). Le
fichier du modèle peut aussi les déclarer, pour en renommer une ou ajouter
des options&nbsp;:

```ruby
# app/models/article.rb
class Article
  has_many :comments, dependent: :destroy
  has_one :cover, class_name: "Image", foreign_key: :article_id
end

# app/models/comment.rb
class Comment
  belongs_to :article
  belongs_to :author, class_name: "User", optional: true, counter_cache: true
end
```

- `has_many` renvoie la relation des enfants, qui s’enchaîne donc&nbsp;:
  `@article.comments.where(approved: true).count`,
  `@article.comments.find(params[:id])`. Ajoutez `.to_a` pour un Array&nbsp;;
  les templates l’itèrent comme tel.
- Écrire un `has_many`, comme dans Rails&nbsp;: `@article.comments.build(body: "x")`,
  `create` et `create!` partent de la clé de l’article (pour toute
  relation, des égalités de son `where`&nbsp;: `Article.where(draft: true).build`)&nbsp;;
  `@article.comments << comment` pose la clé et enregistre le commentaire&nbsp;;
  `@article.comments.delete(comment)` le détruit avec `dependent:
  :destroy`, le supprime avec `:delete_all` et met sinon sa clé à NULL&nbsp;;
  `@article.comment_ids` lit les id. Contrairement à Rails, `<<` sur un
  article pas encore enregistré lève `ArgumentError` (Rails attend son
  enregistrement), `<<` répond la relation même quand le commentaire est
  invalide et `delete` répond nil (`docs/design.md` D152).
- `has_one` lit un enfant (le premier par id quand il y en a plusieurs), nil
  quand il n’y en a pas&nbsp;; il remplace le `has_many` que donnerait la clé
  étrangère.
- `belongs_to` lit le parent et le garde jusqu’à ce que la clé étrangère
  change ou jusqu’à `reload`.
- Un `belongs_to` déclaré sans `optional: true` rend l’enregistrement
  invalide tant que sa clé est nil, vide ou 0 («&nbsp;can't be blank&nbsp;»
  sur `article_id`, le `validates_foreign_key :article_id` généré), si bien
  que `save` renvoie false avant que la base refuse la ligne. Les
  associations issues d’une clé étrangère seule n’ajoutent aucune validation.
- Les options sont des littéraux&nbsp;: `class_name:` (une String ou un
  Symbol), `foreign_key:`, `dependent:` (`has_many` et `has_one` ; pour un seul DELETE, un `has_one`
  prend le `:delete` de Rails comme `:delete_all`),
  `optional:` et `counter_cache:` (`belongs_to`). Chaque macro est seule sur
  sa ligne, au niveau de la classe, sans commentaire à la fin&nbsp;; un
  modèle, une colonne ou une option qui n’existe pas arrête le générateur
  avec le fichier et la ligne.
- Non disponibles&nbsp;: une lambda de
  scope sur `has_many` (enchaînez sur la relation qu’il renvoie),
  `inverse_of`, `dependent: :restrict_with_error`.

### Associations through

```ruby
# app/models/post.rb
class Post
  has_many :taggings
  has_many :tags, through: :taggings                 # le tag de chaque Tagging
  has_many :labels, through: :taggings, source: :tag
  belongs_to :author
  has_many :co_posts, through: :author, source: :posts
end
```

`through:` nomme une autre association du même modèle (un `has_many`, un
`has_one` ou un `belongs_to`, déclaré ou issu d’une clé étrangère), et le
lecteur répond par les enregistrements auxquels mène une association de ce
modèle&nbsp;: `source:` la nomme, sinon c’est le singulier ou le pluriel du
nom du lecteur (`tag` ou `tags` sur Tagging). Le lecteur est une seule
relation sur la cible, avec une sous-requête (`tags.id IN (SELECT tag_id
FROM taggings WHERE post_id = ?)`), si bien qu’il s’enchaîne comme les
autres (`@post.tags.where(name: "ruby").order(:name)`, `.count`) et répond
par chaque tag une seule fois, même quand deux taggings y mènent&nbsp;;
Rails, qui fait une jointure, le répéterait. `includes(:tags)` charge les
lignes intermédiaires puis les cibles, deux requêtes de plus. Un seul
niveau&nbsp;: ni l’association traversée ni sa source ne peuvent être un
through. Elle ne prend ni `dependent:`, ni `class_name:`, ni `foreign_key:`
(la clé et la classe viennent des deux associations).

Un `has_many` qui passe par un `has_many` vers le modèle intermédiaire et
dont la source est son `belongs_to` (le `belongs_to :tag` de Tagging
ci-dessus) écrit aussi, comme dans Rails&nbsp;:

```ruby
@post.tag_ids                  # [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.create(name: "ruby")
```

`tag_ids=` prend des Integer ou des String et écarte les vides, si bien que
`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` avec
`permit(tag_ids: [])` enregistre les tags cochés via `Post.new(post_params)`
ou `update`. Pour un billet enregistré, `tag_ids=` et `<<` écrivent tout de
suite (dans une transaction)&nbsp;; pour un nouveau, ils attendent son
enregistrement, dans sa transaction. Les lignes intermédiaires sont
supprimées par un seul DELETE (sans callbacks, le défaut de Rails pour un
through) et créées par le `save!` du modèle intermédiaire (les callbacks
s’exécutent).

`has_one :author_profile, through: :author, source: :profile` lit un
enregistrement de la même façon (le premier de la relation through, nil
s’il n’y en a pas), et `includes` le précharge avec les deux mêmes
requêtes&nbsp;; il n’écrit pas.

Contrairement à Rails&nbsp;: ni `tags=` (des enregistrements), ni `clear`,
ni `destroy(record)`, ni `replace`&nbsp;; `build` sur un through construit
la cible sans tagging&nbsp;; un through par un `belongs_to` ou vers une
source `has_many` ne fait que lire (`docs/design.md` D152).

### `dependent:` ou `on_delete:`

`dependent:` s’exécute dans `destroy`, avant le DELETE du parent et dans la
même transaction&nbsp;: `:destroy` charge chaque enfant et le détruit (ses
callbacks et son propre `dependent:` s’exécutent), `:delete_all` exécute un
seul DELETE, `:nullify` un seul UPDATE qui met la clé à NULL. `on_delete:`
sur la clé étrangère ([Index et clés étrangères](#indexes-and-foreign-keys))
laisse SQLite le faire, quel que soit celui qui supprime la ligne. Utilisez
`dependent: :destroy` quand les enfants ont des callbacks, des compteurs ou
leurs propres enfants&nbsp;; utilisez `on_delete: :cascade` pour la vitesse,
et quand d’autres programmes écrivent dans la base. Sans l’un ni l’autre, la
clé étrangère refuse de supprimer un parent qui a encore des enfants.

### Compteurs en cache

`belongs_to :post, counter_cache: true` tient `posts.comments_count` (ou
`<nom du has_many>_count`) à jour&nbsp;: +1 après la création d’un enfant,
-1 après sa destruction, et les deux côtés quand un enfant passe à un autre
parent, chaque changement dans la transaction propre de l’enfant. La colonne
doit exister (un entier avec `default: "0"`). Le propre `save` du parent la
laisse hors de son UPDATE, puisque sa copie peut être périmée. Un parent
détruit avec `dependent: :destroy` se décrémente une fois par enfant avant de
disparaître, ce qui est sans conséquence.

### Associations polymorphes

Un `belongs_to` polymorphe pointe vers un enregistrement de l’un de plusieurs modèles&nbsp;:

```ruby
# a migration's change (db/schema.rb spells it the same way)
create_table "comments" do |t|
  t.text "body", null: false
  t.references :commentable, polymorphic: true
  t.timestamps
end

# app/models/comment.rb
class Comment
  belongs_to :commentable, polymorphic: true
end

# app/models/post.rb
class Post
  has_many :comments, as: :commentable, dependent: :destroy
end

# app/models/photo.rb
class Photo
  has_one :comment, as: :commentable
end
```

```ruby
comment = Comment.create(body: "Nice", commentable: post)
comment.commentable_type             # => "Post"
case comment.commentable
when Post then comment.commentable.title
when Photo then comment.commentable.url
end
Comment.includes(:commentable).to_a  # one query per type found
```

- `t.references :commentable, polymorphic: true` (et `add_reference ...,
  polymorphic: true` dans une migration) ajoute `commentable_type`, une
  chaîne, puis `commentable_id`, NOT NULL sauf avec `null: true`, et un index
  sur les deux nommé `index_comments_on_commentable`&nbsp;: les colonnes et l’index
  que crée Rails, si bien qu’une base créée par Rails se lit telle quelle. Il
  n’y a pas de clé étrangère (`on_delete:` est refusé)&nbsp;;
  `remove_reference ..., polymorphic: true` supprime l’index et les deux
  colonnes.
- La colonne de type contient le nom de classe du parent, comme Rails le
  stocke (`"Post"`). L’écrivain `comment.commentable = post` (et
  `Comment.new(commentable: post)`) remplit les deux colonnes et nil les vide.
  Enregistrez d’abord le parent&nbsp;: un parent non enregistré a l’id 0.
- Le lecteur répond un enregistrement de l’un des modèles qui déclarent
  `has_many` ou `has_one ..., as: :commentable` pour Comment, ou nil tant que
  le type est vide ou que la ligne n’existe plus, et lève `ArgumentError`
  pour tout autre type. Sous Spinel, le type du lecteur est l’union de ces
  modèles&nbsp;: ce sont les seuls qu’il peut répondre, et un `belongs_to`
  polymorphe auquel aucun modèle ne répond arrête le générateur. Une méthode
  que chacun d’eux a (`id`, ou une colonne qu’ils partagent) s’appelle
  directement sur la valeur&nbsp;; pour le reste, restreignez-la avec `case`.
- Sans `optional: true`, les deux colonnes sont validées («&nbsp;can’t be blank&nbsp;»
  sur `commentable_type` et `commentable_id`).
- `has_many` et `has_one` avec `as:` lisent les enfants dont le type est le
  nom de ce modèle et la clé l’id de cet enregistrement&nbsp;; `dependent:` ne
  touche qu’eux (`:nullify` met les deux colonnes à NULL, qui doivent donc
  accepter NULL). `includes` précharge l’un ou l’autre côté.
- Non disponible&nbsp;: `class_name:`, `foreign_key:`, `foreign_type:` ou
  `counter_cache:` avec `polymorphic: true`, `foreign_key:` avec `as:`, les
  noms de classe avec espace de noms dans la colonne de type (`Admin::Post`)
  et une étiquette de fixture pour le parent (`commentable: one (Post)`&nbsp;;
  remplissez les deux colonnes).

### Types délégués

`delegated_type` est un `belongs_to` polymorphe dont les modèles sont
listés là où il est déclaré, avec un lecteur par modèle (les delegated
types de Rails) :

```ruby
# db/schema.rb
create_table "entries" do |t|
  t.references :entryable, polymorphic: true
  t.string "title", null: false
end

# app/models/entry.rb
class Entry
  delegated_type :entryable, types: %w[Message Comment], dependent: :destroy
end

# app/models/message.rb
class Message
  has_one :entry, as: :entryable
end
```

```ruby
entry = Entry.create(title: "Hello", entryable: Message.create(subject: "Hi"))
entry.entryable_name   # => "message"
entry.message?         # => true
entry.message.subject  # => "Hi"
entry.comment          # => nil
entry.message_id       # => the message's id (nil for a comment)
Entry.messages         # => the entries whose entryable_type is "Message"
```

- Les colonnes, l'écrivain, le lecteur et `includes` sont ceux d'un
  `belongs_to` polymorphe (ci-dessus) ; le lecteur renvoie les modèles de
  `types:`, qui n'ont pas besoin de leur propre `has_many` / `has_one ...,
  as:`.
- `types:` est un `%w[]` ou un Array de littéraux String. `dependent:
  :destroy` détruit avec l'entrée l'enregistrement vers lequel elle
  pointe ; `optional: true` permet que les colonnes soient vides.
- `<name>_name` est le nom du type en snake_case, `""` tant que le type est
  vide. Une méthode ou une portée qu'il définirait et que le modèle a déjà
  (une colonne `message`, une portée `messages`) arrête le générateur.
- Indisponible : `entryable_class` (il renverrait une classe) et
  `build_entryable`.

### Précharger avec `includes`

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)` (et `preload`, identique) exécute une requête de plus par
association au chargement des enregistrements
(`Comment.where(article_id: ids)` pour un `has_many` ou un `has_one`, les
parents par id pour un `belongs_to`, deux pour une
[association through](#through-associations)), si bien qu’une boucle sur
`article.comments` ou `comment.article` n’exécute aucune requête à elle. Un
enregistrement sans enfant reçoit une liste vide et un parent manquant vaut
nil, sans autre requête. Sur un `has_many` préchargé, `to_a`, `each`,
`first`, `last`, `size` et `empty?` répondent depuis la mémoire (les enfants
dans l’ordre des id)&nbsp;; `count` et `exists?` interrogent toujours la
base, et une méthode de chaînage (`where`, `order`, ...) abandonne le
préchargement et interroge comme d’habitude. Un enfant préchargé n’a pas
son parent renseigné (`comment.article` le lit, ou préchargez-le aussi,
ci-dessous). `eager_load` et `joins` ne sont pas disponibles.

Les associations imbriquées prennent les formes Hash et Array de Rails, à
n’importe quelle profondeur&nbsp;:

```ruby
Article.includes(comments: :author)                        # trois requêtes
Article.includes(comments: [:author, :likes])              # quatre
Article.includes(:author, comments: { author: :profile })  # cinq
Comment.preload(article: { author: :profile })             # quatre
```

Chaque niveau ajoute une requête, quel que soit le nombre d’enregistrements
au-dessus (une par lot d’id, pour un niveau qui a plus d’id que SQLite n’en
lie dans une instruction)&nbsp;: les commentaires de tous les articles, puis les auteurs de
tous ces commentaires. Un niveau sans rien à charger (aucun commentaire, ou
des parents tous nil) n’en exécute aucune. Un second `includes` sur la même
relation s’ajoute au premier. Un nom qui n’est pas une association du modèle
à ce niveau lève `ArgumentError` (`unknown association nope for Comment`)
à l’appel d’`includes`, avant toute requête&nbsp;; la vérification a lieu à
l’exécution, pas dans le générateur (`docs/design.md` D95). Sous un
`belongs_to` polymorphe, chaque type de parent ajoute une requête, et le
chemin doit être une association de chaque type que nomment les
déclarations `as:`. Une [association through](#through-associations)
s’imbrique comme les autres, à deux requêtes pour son niveau.

### Attributs imbriqués

`accepts_nested_attributes_for` permet à un seul formulaire d'enregistrer un enregistrement et ses enfants `has_many` ou `has_one`, comme dans Rails :

```ruby
# app/models/post.rb
class Post < ApplicationRecord
  has_many :comments
  has_one :summary
  accepts_nested_attributes_for :comments, allow_destroy: true, reject_if: :all_blank
  accepts_nested_attributes_for :summary
end
```

```ruby
# app/controllers/posts_controller.rb
def post_params
  params.require(:post).permit(:title, comments_attributes: [:id, :body, :_destroy])
end
```

```erb
<%= form_with model: @post do |f| %>
  <%= f.text_field :title %>
  <%= f.fields_for :comments do |cf| %>
    <%= cf.text_area :body %>
    <%= cf.check_box :_destroy %>
  <% end %>
<% end %>
```

`Post.new(post_params)` et `post.update(post_params)` prennent `comments_attributes` tel que le formulaire l'envoie (`{"0" => {...}, "1" => {...}}`, dans l'ordre des clés) ou comme un Array de Hash. Une entrée sans `id` crée un nouveau commentaire ; une entrée avec un `id` met à jour ce commentaire, qui doit appartenir à ce billet (sinon `Cybertrain::RecordNotFound` : `Couldn't find Comment with ID=7 for Post with ID=3`) ; avec `allow_destroy: true`, un `_destroy` vrai le supprime. `reject_if: :all_blank` ignore une nouvelle entrée dont toutes les valeurs sont vides. Le `valid?` du billet valide les enfants et recopie leurs erreurs sous `comments.body` (message complet `Comments body can't be blank`) ; `save` écrit le billet et ses enfants dans une seule transaction, met la clé de chaque enfant à l'id du billet et, en cas d'échec, laisse un nouveau billet nouveau. Pour un `has_one`, une nouvelle entrée remplace l'enfant actuel, dont la clé passe à NULL si la colonne l'autorise et qui est supprimé sinon ; `update_only: true` met plutôt à jour l'enfant actuel sur place.

`permit` accepte la forme indexée, chaque entrée selon la liste donnée. `f.fields_for :comments` répète son bloc pour chaque commentaire (ceux en cours d'affectation, sinon ceux enregistrés ; ou les enregistrements passés en second argument), nomme les champs `post[comments_attributes][0][body]` et ajoute un champ caché `id` pour un enregistrement sauvegardé.

Différences avec Rails : le générateur refuse `belongs_to` et les associations through ; `reject_if:` n'accepte que `:all_blank` (ni lambda ni nom de méthode) et il n'y a pas de `limit:` ; qu'un enfant `has_one` remplacé soit mis à NULL ou supprimé dépend de sa colonne de clé, pas de `dependent:` ; il n'y a pas de `marked_for_destruction?` (`docs/design.md` D151).

## Héritage à table unique

Une classe de `app/models` dont la superclasse est un modèle est une sorte
de ce modèle, rangée dans la même table et distinguée par une colonne
`type` (l'héritage à table unique de Rails) :

```ruby
# db/schema.rb
create_table "users" do |t|
  t.string "type"
  t.string "name", null: false
end

# app/models/user.rb
class User
  has_many :notes
  validates :name, presence: true
end

# app/models/admin.rb
class Admin < User
  scope :named, ->(name) { where(name: name) }
  before_save { |admin| admin.name = admin.name.strip }

  def can_moderate? = true
end

# app/models/super_admin.rb
class SuperAdmin < Admin
end
```

```ruby
Admin.create(name: "Ada").type  # => "Admin"
Admin.all     # WHERE type IN ('Admin', 'SuperAdmin')
User.all      # every row, each as its class: a User, an Admin, a SuperAdmin
user = User.find(3)
user.can_moderate? if user.is_a?(Admin)
```

- Le modèle de la table est la classe nommée d'après la table (`users` ->
  `User`) ; gen écrit chaque sous-classe et sa Relation dans le fichier
  `gen/models` du modèle de la table. La table a besoin d'une colonne
  chaîne nommée `type`, dans laquelle un nouvel enregistrement d'une
  sous-classe commence avec le nom de sa classe. Le modèle de la table la
  laisse à nil.
- Une requête d'une sous-classe correspond à son propre nom et à ceux de
  ses descendants (`Admin` lit aussi les lignes `SuperAdmin`). Une requête
  du modèle de la table lit chaque ligne comme la classe que nomme son
  `type` ; un type qu'aucune sous-classe n'a, et nil, se lisent comme le
  modèle de la table (Rails lève `ActiveRecord::SubclassNotFound` pour un
  type inconnu).
- Une sous-classe a les colonnes, associations, portées, validations et
  callbacks des classes au-dessus d'elle. Dans son propre fichier, elle
  peut ajouter des portées, des callbacks, des règles `validates` sans
  `if:` / `unless:`, `validates_each` et des méthodes ; les callbacks
  exécutent d'abord ceux du modèle de la table, puis ceux de chaque
  sous-classe jusqu'à la classe de l'enregistrement, et les validations
  de même. Une méthode que lit un gabarit ou `as_json(methods:)` peut être
  propre à la sous-classe.
- Tout le reste appartient au modèle de la table ; dans une sous-classe,
  gen refuse les associations, `if:` / `unless:`, `validate`,
  `validates_with`, `validates_associated`, l'unicité, la confirmation et
  l'acceptation, `encrypts`, `has_secure_token`, `enum`, les attributs
  imbriqués, l'API des attributs et `self.locking_column`.
- `model_name` est le nom de la sous-classe, donc `dom_id` et `cache_key`
  sont ceux de la sous-classe (`admin_3`, `admins/3`), comme dans Rails.
- Indisponible : une autre colonne que `type` (`inheritance_column`),
  `becomes`, `sti_name`, les classes abstraites
  (`self.abstract_class = true`) et une association vers une sous-classe
  (`has_many :admins` ; utilisez une portée du modèle de la table). Une
  classe qui a sa propre table ne peut pas être une sous-classe d'un autre
  modèle.

## Validations

```ruby
class Article
  validates :title, presence: true, length: { minimum: 3, maximum: 120 }, uniqueness: true
  validates :state, inclusion: { in: ["draft", "published"] }, allow_nil: true
  validates :slug, format: { with: /\A[a-z0-9-]+\z/ }, exclusion: { in: ["new", "edit"] }
  validates :views, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :email, uniqueness: { scope: :account_id, case_sensitive: false }, on: :create
  validates :summary, presence: true, if: :published?

  def published? = state == "published"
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

- `length` accepte `minimum`, `maximum`, `is` et `in` (une Range d’Integer).
- `inclusion` et `exclusion` acceptent un Array, ou une Range d’Integer
  (toute autre Range est refusée&nbsp;:
  `in: takes a Range of Integers only`)&nbsp;; `1...5` accepte 4.5 sur une
  colonne float, comme dans Rails.
- `numericality` analyse d’abord une String (`"12"` passe)&nbsp;; un Float
  échoue à `only_integer`, comme dans Rails.
- `uniqueness` demande à la base s’il existe une autre ligne avec la valeur
  (`LOWER(col) = LOWER(?)` avec `case_sensitive: false`, `IS NULL` pour
  nil), restreinte par `scope:`. Elle ne peut pas s’utiliser sur une colonne
  chiffrée.
- `allow_nil:` et `allow_blank:` sautent une valeur nil ou vide pour chaque
  règle de leur ligne, `presence` comprise&nbsp;; `on: :create` ou
  `on: :update` n’exécute la ligne que pour un enregistrement nouveau ou
  déjà enregistré (les autres contextes plus bas).
- Une option inconnue ou une valeur du mauvais type lève `ArgumentError` au
  chargement du modèle.

### Confirmation, acceptation, absence et comparaison

```ruby
class Signup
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
  avec un autre attribut (un Symbol) ou une valeur littérale (un nombre, une
  String, une Date ou un Time)&nbsp;: «&nbsp;must be greater than
  2026-01-10&nbsp;». Une valeur vide donne «&nbsp;can't be blank&nbsp;», et
  deux valeurs qui ne se comparent pas (une Date et nil) donnent le
  «&nbsp;comparison of Date with nil failed&nbsp;» de Ruby, comme dans
  Rails.

Rails définit `email_confirmation`, et `terms_of_service` quand ce n’est
pas une colonne, pendant que le programme tourne. Spinel ne le peut pas&nbsp;:
`spin run gen` écrit donc pour eux un `attr_accessor` (une String ou nil,
qu’atteignent `read_attribute`, `write_attribute` et
`Signup.new(params)`), sauf si la table a la colonne ou si le fichier du
modèle définit le lecteur. Comme pour les autres déclarations que gen lit,
relancez-le après avoir changé une telle ligne. `comparison` ne prend pas
de lambda, pour la même raison que `if:`.

### Contextes de validation et règles strictes

```ruby
class User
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
`:create` et `:update`, comme dans Rails. `on:` prend un contexte ou un
Array de contextes, sur `validates` comme sur les lignes `validate`. Une
règle `strict: true` lève `Cybertrain::StrictValidationFailed` avec le
message complet («&nbsp;Name can't be blank&nbsp;») au lieu de l’ajouter à
`errors`&nbsp;; elle ne prend que `true`, pas une classe d’exception.

### Validations personnalisées et conditions

```ruby
class Booking
  validate :ends_after_start, on: :update, unless: :imported?

  def ends_after_start
    errors.add(:ends_on, "must be after the start") if ends_on < starts_on
  end

  def imported? = source == "import"
end
```

Les lignes `validate :method` s’exécutent après les règles `validates`, dans
l’ordre. `if:` et `unless:` (sur les deux) prennent un Symbol qui nomme une
méthode du modèle, une colonne ou une association&nbsp;; le générateur écrit
la table `case` qui l’appelle plutôt que d’utiliser `send`, et refuse un nom
qui n’est aucun des trois. Une lambda,
`:if => :x` et `"if": :x` arrêtent le générateur avec un message qui demande
de nommer une méthode, tout comme un nom de `validate` que le fichier du
modèle ne définit pas.

### Validateurs personnalisés

```ruby
# app/validators/goodness_validator.rb
class GoodnessValidator < Cybertrain::RecordValidator
  def validate(record)
    if options[:fields].any? { |f| record.read_attribute(f) == "Evil" }
      record.errors.add(:base, "This person is evil")
    end
  end
end

# app/validators/email_validator.rb
class EmailValidator < Cybertrain::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, options[:message] || "is not an email") unless value.to_s.include?("@")
  end
end

class Person
  validates_with GoodnessValidator, fields: [:first_name, :last_name]
  validates :email, presence: true, email: true
  validates_each :first_name, :last_name do |record, attr, value|
    record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
  end
  validates_associated :notes
end
```

`Cybertrain::RecordValidator` et `Cybertrain::EachValidator` sont
`ActiveModel::Validator` et `ActiveModel::EachValidator` de Rails (le nom
`Cybertrain::Validator` est pris par les règles intégrées). Spinel ne sait
pas trouver une classe par son nom pendant que le programme tourne&nbsp;:
gen lit donc les lignes `validates_with` et les clés des lignes
`validates` qui ne sont pas une règle intégrée (`email:` désigne
`EmailValidator`), et écrit les appels dans le modèle généré&nbsp;:
`EmailValidator.new({ attributes: [:email] }).validate(self)`. Les options
sont copiées telles qu’écrites et doivent donc être des littéraux&nbsp;; une
valeur Array ou Range devient `in:`, toute autre `with:`, comme dans Rails.
gen s’arrête quand aucun fichier de `app/validators` ou `app/models` ne
définit la classe, et `app/validators` est chargé avant les modèles. `on:`,
`if:` et `unless:` agissent sur ces lignes comme sur les lignes `validate`,
et `allow_nil:`, `allow_blank:` et `strict:` arrivent dans les options du
validateur.

`validates_each` prend `allow_nil:`, `allow_blank:`, `on:`, `if:` et
`unless:` et s’exécute là où il est déclaré, parmi les règles `validates`.
Sous Spinel, le `record` de son bloc est typé comme un simple modèle&nbsp;:
lisez les valeurs par `value` ou `record.read_attribute`, pas par les
lecteurs du modèle lui-même. `validates_associated` ajoute «&nbsp;is
invalid&nbsp;» à l’association quand l’un de ses enregistrements (chaque
enregistrement d’un `has_many`) est invalide.

L’ordre diffère de Rails, qui exécute toutes les validations dans l’ordre de
déclaration&nbsp;: ici, les règles `validates` et les blocs `validates_each`
passent d’abord, puis les méthodes `validate`, les classes `validates_with`,
les clés de validateurs et les contrôles `validates_associated`, chaque
groupe dans l’ordre de déclaration.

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
class Post
  before_save { |post| post.slug = post.title.downcase if post.title_changed? }
  after_save { |post| NotifyEditorsJob.perform_later({ "id" => post.id }) if post.saved_change_to_status? }
end
```

Comme dans Rails 5.1 et après, un rappel `before_*` voit la modification en attente (`title_changed?`), et un rappel `after_save`, `after_create` ou `after_update` la voit comme sauvegardée&nbsp;: là, `title_changed?` est faux et `saved_change_to_title?` vrai. `reload` et `update_columns` ne laissent rien à sauvegarder pour les colonnes qu’ils lisent ou écrivent.

`save` d’un enregistrement persisté n’écrit que les colonnes qui ont changé, plus `updated_at` (les partial updates de Rails). Quand rien n’a changé, il n’écrit rien&nbsp;: les rappels s’exécutent, mais aucun UPDATE n’a lieu, et `updated_at` et la colonne `lock_version` restent tels quels. Deux requêtes qui modifient des colonnes différentes d’une même ligne ne réécrivent donc plus les anciennes valeurs l’une de l’autre. Un `updated_at` que l’enregistrement a affecté lui-même est écrit tel qu’affecté. Pour écrire toutes les colonnes à chaque sauvegarde, comme CyberTrain avant 0.6, mettez `Cybertrain::Model.partial_updates = false` dans `config/app.rb`. L’INSERT d’un nouvel enregistrement écrit toujours toutes les colonnes, comme dans Rails 7.

Ce qui diffère de Rails&nbsp;:

- Une String modifiée sur place (`post.title << "!"`) n’est pas une modification&nbsp;: l’instantané est la même String, donc `save` ne l’écrit pas non plus. Affectez-en une nouvelle (`post.title = post.title + "!"`). Le Hash d’une colonne json modifié sur place (`post.meta["k"] = 2`) en est une, comme dans Rails.
- `title_changed?(from:, to:)` et `attribute_will_change!` ne sont pas disponibles.
- Une sauvegarde annulée (une exception dans `transaction`) garde les modifications qu’elle avait déjà passées aux modifications sauvegardées.
- L’id est suivi aussi, et celui d’un nouvel enregistrement vaut 0&nbsp;: la modification sauvegardée de l’id à la création est `[0, 5]` (Rails&nbsp;: `[nil, 5]`). `update_columns` oublie aussi la modification sauvegardée des colonnes qu’il écrit.
- Une colonne ou une association nommée comme l’une de ces méthodes garde son propre lecteur, et la méthode n’est pas générée.

## Colonnes chiffrées

```ruby
# app/models/account.rb
class Account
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
  `upsert`, `uniqueness` et les écritures en masse la refusent (`ArgumentError`)&nbsp;; `pluck` répond la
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
class ApiKey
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

## Énumérations

```ruby
# app/models/user.rb
class User
  enum :role, %i[member administrator bot], default: :member
  enum :status, { draft: 0, published: 5 }, prefix: true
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
`attributes`, `as_json`, `pluck`, `pluck_str` et `count_by` les répondent ;
`pluck_int` répond les entiers stockés.

Chaque libellé `x` reçoit `x?`, `x!` (affecte puis `save!`) et les scopes `x`
et `not_x`. Les options sont celles de Rails : `prefix:` et `suffix:` (`true`
pour le nom de l'attribut, ou un mot : `prefix: :as` donne `as_bug?`),
`scopes: false`, `instance_methods: false`, `default: :label` pour un nouvel
enregistrement, et `validate: true` (ou `validate: { allow_nil: true }`),
avec lequel une valeur qui n'est pas un libellé est gardée et rend
l'enregistrement invalide (« n'est pas inclus(e) dans la liste ») au lieu de
lever. La ligne est lue comme du texte, comme `scope` : une ligne, libellés et
options littéraux. La forme à mot-clé `enum role: [...]`, retirée de Rails 8,
est refusée, de même qu'une énumération dont les méthodes prendraient le nom
d'une colonne, d'une association, d'un scope, d'une méthode que le modèle
définit ou d'une méthode de requête : donnez-lui un préfixe ou un suffixe.

## Normaliser les valeurs, attributs déclarés et stores

```ruby
# app/models/user.rb
class User
  normalizes :email, with: -> email { email.strip.downcase }
  normalizes :name, with: -> name { name.nil? ? "anonymous" : name.strip }, apply_to_nil: true
  attribute :remember_me, :boolean, default: false
  store_accessor :settings, :theme, :locale
end

user = User.new(email: " Ada@Example.COM ")
user.email                                 # => "ada@example.com"
User.find_by(email: "ADA@example.com")     # normalisé comme par le writer
User.normalize_value_for(:email, " X@Y ")  # => "x@y"
user.remember_me                           # => false, jamais enregistré
user.theme = "dark"                        # écrit settings["theme"]
```

La lambda de `normalizes` s'exécute à chaque écriture de l'attribut : par le
writer, `new`, `update`, `assign_attributes` et `write_attribute`, ainsi
que sur les valeurs scalaires de `where` et `find_by` (un Array ou un Range
est comparé tel quel). nil n'est passé à la lambda qu'avec
`apply_to_nil: true`. La lambda reçoit la valeur déjà convertie au type de
la colonne. Elle peut viser une colonne ou un `attribute` ; une colonne
json, binary ou chiffrée est refusée, de même qu'un nom normalisé deux fois.

`attribute :name, :type, default:` déclare une valeur qui n'est pas une
colonne : `:string`, `:integer`, `:float`, `:decimal`, `:boolean`, `:date`
ou `:datetime`, convertie comme une colonne de ce type, avec une valeur par
défaut littérale. Elle a un reader et un writer, `new`, `update`,
`read_attribute`, `write_attribute` et les paramètres de formulaire
l'acceptent, et les gabarits la lisent. Elle n'est jamais enregistrée : un
enregistrement chargé depuis la base reprend la valeur par défaut.

`store_accessor :settings, :theme` lit et écrit des clés d'une colonne json
(les clés du Hash enregistré sont des String). L'écriture copie le Hash, si
bien que `settings_changed?` répond true et que `save` écrit la colonne.

Ces lignes sont lues comme du texte, comme `scope` : une déclaration par
ligne, des options littérales. Différences avec Rails : `attribute` ne prend
que ces types et ne redéfinit pas le type d'une colonne, et un attribut
déclaré n'a pas de suivi des modifications (`remember_me_changed?`) ;
`store` (une colonne text sérialisée par le modèle) et les options
`prefix:` / `suffix:` de `store_accessor` n'existent pas : utilisez une
colonne json. `normalizes` ne s'applique pas aux valeurs chargées depuis la
base (comme dans Rails) : pour normaliser les lignes enregistrées, utilisez
`User.normalize_value_for` dans une étape de données.

## Pagination

Une page de liste lit le numéro de page dans `?page=N`, restreint la relation à
une fenêtre et affiche les liens&nbsp;:

```ruby
# app/controllers/articles_controller.rb
def index
  @articles = Article.all.order("created_at DESC")
  @page = @articles.page(params.page_number, per: 20)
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
`LIMIT per OFFSET (n - 1) * per` à la relation (en remplaçant un `limit`/`offset`
antérieur&nbsp;: appelez-la donc en dernier), borne `n` de la même façon, de
sorte que l’offset ne dépasse jamais `(max_page - 1) * per`, et renvoie un
`Cybertrain::Page`&nbsp;: `number`, `per`, `row_offset`, `next?` (déterminé par
un seul `SELECT 1 ... LIMIT per + 1` sur la fenêtre, sans `COUNT(*)`), `prev?`,
`next_number`, `prev_number`. Les lignes restent sur la relation, donc
`@articles.each` produit des `Article` typés&nbsp;; un `per` hors de 1..1000 est
une `ArgumentError`.

`paginate @page, path` rend `<nav class="pager">` avec un
lien «&nbsp;Newer&nbsp;» (`rel="prev"`), «&nbsp;Page N&nbsp;» et un lien
«&nbsp;Older&nbsp;» (`rel="next"`), chacun omis quand la page correspondante
n’existe pas&nbsp;; les liens conservent la chaîne de requête courante en
remplaçant `page` (la page 1 le supprime), réencodée et échappée, de sorte
qu’une recherche ou un filtre survit à la pagination, et un chemin avec sa
propre chaîne de requête (`"/search?q=x"`) utilise plutôt celle-ci.

Pagination
par offset uniquement&nbsp;: la pagination par clé (`after: id`) pour les très
grandes tables n’est pas encore développée. La vue index du scaffold liste tous
les enregistrements&nbsp;; ajoutez les trois lignes ci-dessus pour la paginer.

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

- L’exception est `Cybertrain::DB::Rollback`, pas `ActiveRecord::Rollback`. Comme dans Rails, levée dans un appel imbriqué sans `requires_new: true`, elle y est absorbée et n’annule rien.
- Un enregistrement sauvegardé dans un savepoint annulé reçoit quand même ses callbacks `after_commit` quand la transaction externe fait son commit.
- `c.transaction { }` ne peut pas être appelé sur le `c` passé au bloc sous Spinel&nbsp;: imbriquez `DB.transaction`, ou utilisez la forme sans bloc ci-dessous.
- Un `DB.transaction` appelé dans un bloc `DB.with` (qui n’est pas une transaction) emprunte une seconde connexion&nbsp;: avec un pool d’une seule connexion (`:memory:` compris), il attend alors indéfiniment. Ouvrez d’abord la transaction et faites le travail à l’intérieur.
- Ne rattrapez pas une erreur de base de données dans le bloc pour continuer. Après «&nbsp;database or disk is full&nbsp;», une erreur d’E/S ou un délai d’attente de verrou dépassé, SQLite peut annuler toute la transaction de lui-même. Chaque instruction suivante du bloc lève alors `Cybertrain::DB::Error` («&nbsp;the enclosing transaction is no longer open&nbsp;») au lieu d’être validée seule, et la transaction lève une exception à la fin du bloc. Laissez l’erreur sortir du bloc et, si besoin, recommencez toute la transaction. Une transaction ouverte avec `c.exec_script("BEGIN")` est traitée de la même façon jusqu’à ce que `COMMIT`, `END` ou `ROLLBACK` la termine&nbsp;; ce `ROLLBACK` réussit alors sans rien faire, puisque SQLite a déjà annulé la transaction.

Le code qui doit garder son `rescue` dans une méthode simple utilise la forme sans bloc, `c.begin!(immediate: true)` ... `c.commit!`, avec `c.rollback!` dans le rescue.

### Callbacks de transaction

`after_commit` s'exécute une fois que la transaction qui a écrit l'enregistrement a fait son COMMIT, moment où les autres connexions, un job ou une diffusion peuvent voir la ligne :

```ruby
class Message
  after_create_commit { |message| BroadcastMessageJob.perform_later({ "id" => message.id }) }
  after_commit(on: [:update, :destroy]) { |message| Cybertrain.logger.info("message #{message.id} changed") }
  after_rollback { |message| Cybertrain.logger.warn("message not saved: #{message.body}") }
end
```

| Déclaration | S'exécute après |
|---|---|
| `after_commit(on: ...)` | le COMMIT ; `on:` vaut `:create`, `:update`, `:destroy` ou un Array de ceux-ci, les trois s'il est omis |
| `after_create_commit`, `after_update_commit`, `after_destroy_commit` | le COMMIT, pour cette action seulement |
| `after_save_commit` | le COMMIT d'une création ou d'une mise à jour |
| `after_rollback(on: ...)` | le ROLLBACK |

Dans `Model.transaction`, les callbacks de chaque enregistrement écrit par le bloc s'exécutent après le `COMMIT` (ou `ROLLBACK`) le plus externe, dans l'ordre de première écriture des enregistrements, et pour chacun dans l'ordre de déclaration. Un enregistrement créé puis mis à jour dans la transaction exécute les callbacks de création, un enregistrement supprimé ceux de suppression, et une ligne enregistrée par deux instances les exécute une fois, sur la dernière instance enregistrée. Les changements enregistrés du dirty tracking (`saved_change_to_body?`) y sont lisibles. Un modèle qui en déclare un enregistre dans sa propre transaction quand aucune n'est ouverte, comme Rails le fait pour tout modèle : un `after_save` qui lève une exception annule donc son écriture ; un modèle qui n'en déclare aucun n'envoie pas de `BEGIN` pour un enregistrement. Après un rollback, l'enregistrement est tel qu'avant la transaction : une création redevient un nouvel enregistrement (sans id, ses changements en attente), une mise à jour retrouve ses changements en attente, une suppression le laisse persisté. `update_columns`, `update_all` et `delete_all` n'exécutent aucun callback, comme dans Rails.

Différences avec Rails :

- Une exception levée dans `after_commit` sort du `save` (ou de l'appel à `transaction`) après le `COMMIT`, et les callbacks des enregistrements suivants ne s'exécutent pas.
- Un `save` qui échoue à la validation n'exécute pas `after_rollback` (il n'a rien écrit).
- Seule une transaction ouverte avec `transaction` les exécute : un enregistrement entre `c.begin!` et `c.commit!` n'en exécute aucun.
- Après un rollback, un enregistrement sauvegardé plusieurs fois dans la transaction n'a en attente que les changements de son dernier enregistrement.
- Il n'y a pas de `before_commit`, ni de `if:` / `unless:`, ni de Symbol nommant une méthode, ni de callbacks sur la transaction elle-même (`ActiveRecord.after_all_transactions_commit`).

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

## Fichiers attachés

```sh
cybertrain generate active_storage   # Rails' Active Storage tables, in a migration
cybertrain db migrate
```

```ruby
# app/models/user.rb
class User < ApplicationRecord
  has_one_attached :avatar
  has_many_attached :photos
end
```

```ruby
user.avatar.attach(params.upload(:avatar))                        # an upload
user.avatar.attach(io: File.binread("me.png"), filename: "me.png", content_type: "image/png")
user.avatar = params.upload(:avatar)                              # attached when the record saves
user.photos.attach(io: bytes, filename: "1.jpg")                  # a has_many keeps the others
user.avatar.attached?        # true
user.avatar.filename         # "me.png"
user.avatar.download         # the bytes
user.avatar.purge            # the attachment, the blob and the file
```

```erb
<% if user.avatar.attached? %><%= image_tag user.avatar, alt: "" %><% end %>
<% user.photos.each do |photo| %>
  <%= link_to photo.filename, rails_blob_path(photo, disposition: "attachment") %>
<% end %>
```

`has_one_attached` et `has_many_attached` gardent leurs fichiers dans les
tables de Rails, `active_storage_blobs` et `active_storage_attachments`, et
sur le disque comme les y range le service disque de Rails&nbsp;: sous
`c.storage_root` de config/app.rb (`storage` par défaut&nbsp;; `tmp/test_storage`
dans `cybertrain test`), à `<key[0,2]>/<key[2,2]>/<key>`, avec les clés de
28 caractères et les sommes MD5 de Rails. Une base de données et un
répertoire `storage/` repris d’une application Rails ([Reprendre une base
créée par Rails](#taking-over-a-database-rails-created)) gardent leurs
fichiers.

- `user.avatar` est un `Cybertrain::Storage::Attachment`&nbsp;: `attached?`,
  `attach`, `detach` (le blob reste), `purge`, `filename`,
  `content_type`, `byte_size`, `checksum`, `key`, `download`, `blob`,
  `signed_id`, `url`. `user.photos` répond à `attach`, `to_a`, `each`,
  `count`, `attached?`, `blobs` et `purge`&nbsp;; dans un gabarit, c’est un
  Array d’attachements (`user.photos.size`, `.any?`, `.each`).
- `attach` demande un enregistrement sauvegardé. `user.avatar = file` (ou
  `= nil`) et `user.photos = [files]` attendent la sauvegarde, qui remplace
  ce qui était attaché, comme dans Rails&nbsp;; `User.new(avatar: file)` n’est
  pas lu.
- Un destroy purge les fichiers de l’enregistrement (`dependent: false` les
  garde). La purge est immédiate, pas un job.
- `url_for(attachment)`, `image_tag attachment` et
  `rails_blob_path(attachment)` donnent le chemin de Rails,
  `/rails/active_storage/blobs/redirect/<id signé>/<nom du fichier>`, que
  l’application sert elle-même depuis le fichier&nbsp;: quiconque a l’URL peut
  le lire, comme avec les URL par défaut de Rails&nbsp;; un fichier que seuls
  certains utilisateurs peuvent voir est servi par une action de contrôleur
  qui les vérifie (`send_blob`). Le fichier n’est envoyé inline que si ses
  octets sont une image PNG, JPEG, GIF ou WebP, avec `nosniff` et une
  Content-Security-Policy en bac à sable, comme l’envoie `send_blob`.
- Le type de contenu enregistré est celui que montrent les octets quand ils
  en montrent un, sinon celui du client.
- Non proposés (pour l’instant)&nbsp;: les variantes et l’analyse (`metadata`
  contient `{"identified":true}`), un service par
  attachement (`service:` est refusé&nbsp;; un seul service garde tous les blobs), le préchargement `with_attached_*`, un
  attachement affecté par les attributs de `new` ou `update`, et les champs
  de fichier `multiple: true` (un formulaire envoie un fichier par champ).
  Les id signés sont ceux du framework, pas ceux de Rails (une URL faite par
  Rails ne se résout pas ici). La migration ne met pas de clé étrangère sur
  `blob_id`&nbsp;; celle que Rails a créée reste.
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments)
  reste&nbsp;: il écrit cinq colonnes sur la table du modèle et du code que
  l’application possède.

### Stockage compatible S3

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

Les blobs vont alors dans un bucket compatible S3 (AWS S3, R2, MinIO) au
lieu du disque&nbsp;; rien d’autre ne change dans les modèles, les vues ou
les tables. Les clés sont `access_key_id:` et `secret_access_key:`, ou
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` (et `AWS_SESSION_TOKEN`) quand
elles ne sont pas données. Un objet est nommé par la seule clé du blob,
comme le nomme le service S3 de Rails, et les nouveaux blobs sont écrits
avec le nom de service `"amazon"` (`service_name:` le change)&nbsp;: un
bucket et une base de données écrits par Rails se lisent tels quels.

- Les requêtes sont signées en Signature Version 4 et passent par
  [`Cybertrain::HttpClient`](external-services.md)&nbsp;: chaque attente est
  bornée, et une adresse privée est refusée sauf si `c.http_allow_private`
  est activé. Un envoi transmet Content-MD5, donc le stockage refuse des
  octets modifiés en route.
- `url_for(user.avatar)` donne toujours le chemin de redirection de
  Rails&nbsp;; l’application y répond par un 302 vers un GET présigné valable
  `url_expires_in:` secondes (300), dont le stockage envoie le type et la
  disposition. Le fichier est alors servi depuis l’origine du bucket. Le
  chemin `/proxy/` envoie les octets à travers l’application, comme le mode
  proxy de Rails.
- Un statut que S3 refuse lève `Cybertrain::Storage::Error` (l’opération,
  le statut et le code d’erreur S3)&nbsp;; une panne réseau lève
  `Cybertrain::HttpClient::Error`. Un téléchargement est gardé en mémoire,
  jusqu’à `max_body:` (100 Mio).
- Non proposés&nbsp;: le `config/storage.yml` de Rails (le service s’écrit
  en Ruby dans config/app.rb), les miroirs et les URL publiques (non
  signées).

### Envois directs

```ruby
# config/app.rb
Cybertrain::Storage.direct_uploads = true
```

```sh
cybertrain importmap pin @rails/activestorage
```

```js
// app/javascript/application.js
import * as ActiveStorage from "@rails/activestorage"
ActiveStorage.start()
```

```erb
<%= form_with model: @user do |f| %>
  <%= f.file_field :avatar, direct_upload: true %>
<% end %>
```

```ruby
# le contrôleur : le champ contient l’id signé du blob, ou un fichier sans JavaScript
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

Avec les envois directs activés, le JavaScript `@rails/activestorage` de Rails lui-même envoie le fichier choisi au stockage avant que le formulaire ne parte, et le formulaire ne transporte que l’id signé du nouveau blob. Les points d’accès sont ceux de Rails&nbsp;:

- `POST /rails/active_storage/direct_uploads` prend le nom, le type, la taille et le MD5 du fichier, crée la ligne du blob et répond son JSON avec `signed_id` et l’adresse où envoyer les octets. Il passe après la session et la vérification CSRF&nbsp;: la requête a besoin du jeton de la page, que le JavaScript envoie depuis `csrf_meta_tags`. Une description sans nom de fichier, avec une taille qui n’est pas un entier ou qui dépasse `Cybertrain::Storage.direct_upload_max_bytes` (100&nbsp;Mio), ou avec une somme de contrôle qui n’est pas un MD5 est refusée avec 422.
- Avec le service disque, les octets sont envoyés en PUT à l’application sur `/rails/active_storage/disk/<token>`, un jeton signé pour ce blob qui expire au bout de cinq minutes. Le corps doit avoir la taille, le MD5 et le Content-Type annoncés pour le blob (422 sinon) et tenir dans `c.max_body_bytes`. Le type de contenu enregistré devient celui que montrent les octets, comme pour un envoi par formulaire.
- Avec `S3Service`, le navigateur fait un PUT vers le bucket avec une URL présignée (valable `url_expires_in:`) qui signe la longueur, le MD5 et le type&nbsp;: le bucket n’accepte que ces octets. Le bucket a besoin d’une règle CORS qui autorise le PUT depuis l’origine de l’application avec les en-têtes `Content-Type` et `Content-MD5`.
- `params.attachable(:avatar)` répond le fichier envoyé, ou un fichier qui désigne le blob par l’id signé envoyé par le formulaire&nbsp;; l’enregistrement l’attache sans copier les octets. Un id signé qui ne se vérifie pas lève `Cybertrain::Storage::Error` à l’enregistrement. Renvoyé tel quel (un formulaire d’édition), le blob déjà attaché reste.
- Les points d’accès sont désactivés par défaut, contrairement à Rails où la route existe toujours&nbsp;: une fois activés, quiconque peut ouvrir un formulaire peut créer des blobs. Un blob dont le formulaire n’est jamais envoyé reste non attaché&nbsp;; rien ne supprime encore les blobs non attachés.

## Texte enrichi

```sh
cybertrain generate action_text   # Rails' Action Text table, in a migration
cybertrain db migrate
cybertrain importmap pin trix     # the editor
```

```js
// app/javascript/application.js
import "trix"
```

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_rich_text :content
end
```

```erb
<%= form_with model: @article do |f| %>
  <%= f.rich_text_area :content %>
<% end %>

<%= @article.content %>
```

```ruby
params.require(:article).permit(:title, :content)   # as any attribute
article.content = "<div>Hello</div>"                 # written at the save
article.content.body            # the HTML as stored
article.content.to_plain_text   # "Hello"
article.content.blank?          # no text (`<div><br></div>` is blank)
```

`has_rich_text` garde le HTML dans la table de Rails elle-même,
`action_text_rich_texts` (une ligne par enregistrement et par nom)&nbsp;:
une base de données écrite par l’Action Text de Rails se lit telle quelle
([Reprendre une base de données créée par
Rails](#taking-over-a-database-rails-created)).

- `article.content` est un `Cybertrain::RichText`, lu au premier usage. Il
  s’affecte avec `content=` ou par `new`, `update` et `assign_attributes`,
  et s’écrit après la ligne de l’enregistrement quand celui-ci est
  sauvegardé (pas quand la validation échoue). Une destruction supprime les
  lignes.
- `<%= article.content %>` affiche le corps nettoyé selon la liste
  d’autorisation d’Action Text (la liste sûre de balises et d’attributs de
  Rails, plus `figure` et `figcaption`) dans la mise en page
  `<div class="trix-content">` de Rails, et rien pour un corps vide. Le
  HTML est stocké tel que le navigateur l’a envoyé et nettoyé à chaque
  affichage.
- `f.rich_text_area` (ou `f.rich_textarea`) écrit la paire d’Action
  Text&nbsp;: un champ caché qui porte le HTML stocké et un `<trix-editor>`
  qui lui est lié. Le framework ne livre aucun JavaScript&nbsp;; Trix vient de
  l’import map ([L’import map](assets.md#the-import-map)), et sa feuille
  de style (`trix/dist/trix.css`) est à ajouter par l’application.
- Non proposés (pour l’instant)&nbsp;: les pièces jointes intégrées (les
  images collées dans l’éditeur demandent des envois directs, d’où
  l’absence de `@rails/actiontext`), `encrypted: true`,
  `store_if_blank: false`, le préchargement `with_rich_text_*` et
  `to_trix_html`. `to_plain_text` change les fins de blocs et `<br>` en
  sauts de ligne et décode les références de caractères courantes&nbsp;; le
  résultat est proche de celui de Rails, sans être le même.

## Tri

Là où le `order` de Rails accepte n’importe quel SQL (`order("lower(title)")`, `order("posts.title")`, `order(params[:sort])`), `order` n’accepte ici que des listes `column [ASC|DESC]` (chaque colonne entre guillemets) et lève `ArgumentError` pour tout le reste&nbsp;: une 500, puisque la chaîne vient du développeur.

Les données de la requête doivent d’abord passer par une liste blanche, car un terme bien formé peut quand même nommer une colonne absente (une 500 venant de SQLite) ou une colonne par laquelle le client ne doit pas trier&nbsp;:

```ruby
SORTS = { "title" => "title", "newest" => "created_at DESC" }
Post.order(SORTS.fetch(params[:sort].to_s, "id"))
```

Le texte ORDER BY brut passe par `order_sql` (`Post.order_sql("lower(title)")`, aussi sur une relation), qui ne doit jamais voir de données de la requête.

## Reprendre une base de données créée par Rails

Un fichier SQLite créé par une application Rails 8 se lit tel quel&nbsp;:

1. Copiez-le au chemin de la base de l’application,
   `storage/development.sqlite3` par défaut (`storage/<env>.sqlite3`, ou là
   où pointe `CYBERTRAIN_DATABASE`).
2. Lancez `cybertrain db schema` (`./<app> db schema` avec un binaire
   construit). Il écrit `db/schema.rb` à partir de la base, avec le dumper
   qu’utilise `db migrate`, affiche `wrote .../db/schema.rb from <path>`, et
   ne fait rien d’autre. `cybertrain db migrate` ne trouve ensuite rien à
   appliquer et génère les modèles.
3. Ne copiez pas les `db/migrate/*.rb` de Rails&nbsp;: les nouvelles
   migrations partent d’ici. Les versions Rails déjà présentes dans
   `schema_migrations` (la même table des deux côtés) n’ont pas de fichier
   ici, donc le migrateur ne les exécute ni ne les annule, et `db status` les
   liste comme `applied (no file)`.
4. Ce qui ne demande aucune conversion&nbsp;: les dates-heures (le format de
   Rails est celui qui est stocké), les booléens (`1` / `0`, et les anciens
   `t` / `f`), les décimaux (Rails écrit des valeurs REAL&nbsp;; elles se
   lisent comme des Float), le json (TEXT, lu comme un Hash), et les noms de
   types qu’écrit Rails (`datetime(6)`, `decimal(18,8)`, `varchar`,
   `bigint`, `json`). Les index partiels et d’expression et les actions
   `ON DELETE` sont exportés aussi.
5. Limites&nbsp;: une table dont la clé primaire n’est pas une colonne `id`
   (une table de jointure) est exportée en `create_table "articles_tags",
   id: false` et n’a pas de modèle (`spin run gen` affiche
   `skipped articles_tags: no id column, so no model (reach it with Cybertrain::DB.with)`)&nbsp;;
   une clé primaire `id` qui n’est pas un entier (`id: :uuid` ou `id: :string`
   dans Rails) est exportée de la même façon, son `id` gardé comme une
   colonne ordinaire sans PRIMARY KEY&nbsp;;
   `ar_internal_metadata` est laissée telle quelle&nbsp;; une table dont le
   `CREATE TABLE` contient ce que le schéma ne modélise pas ne peut pas être
   modifiée avec les assistants qui reconstruisent ([Modifier une
   table](#changing-a-table))&nbsp;; les colonnes que Rails a chiffrées sont
   chiffrées à nouveau ([Chiffrer une colonne qui contient déjà du
   texte](#encrypting-a-column-that-already-holds-text)).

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
- **Plusieurs processus et serveurs.** Les jobs, les flux, les baux et les tâches planifiées tiennent entre un nombre quelconque de processus et d’hôtes sur une même base, à l’horloge du serveur de base de données&nbsp;; prévoyez les connexions et les fichiers téléversés ([Configuration, «&nbsp;MySQL&nbsp;»](configuration.md#mysql)).

## Mise à jour

Ce qu’une version change pour les modèles et la base de données
figure par version dans [Mise à jour](upgrading.md#notes-by-version).
