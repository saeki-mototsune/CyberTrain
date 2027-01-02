---
description: "Associations CyberTrain : belongs_to, has_many et has_one par clé étrangère ou déclaration, through et polymorphes, delegated types, includes, STI."
source_sha256: bf4f72c1380e60ec44d78617928e9d67d318f53efab14cc1fb293b597d307725
---
# Associations et héritage

Comment les modèles se réfèrent les uns aux autres&nbsp;: les associations
qu’apporte une clé étrangère et celles qu’un modèle déclare, leurs scopes,
l’enregistrement d’un parent avec ses enfants, les associations through,
`has_and_belongs_to_many` et polymorphes, les delegated types, les compteurs en
cache, le préchargement avec `includes`, les attributs imbriqués et l’héritage
à table unique. Les colonnes, requêtes et validations sur lesquelles elles
reposent sont dans [Modèles et base de données](models.md).

## Déclarer des associations

Une clé étrangère donne une association aux deux côtés sans une ligne de code
(`t.references :article` donne `Comment#article` et `Article#comments`). Le
fichier du modèle peut aussi les déclarer, pour en renommer une ou ajouter des
options&nbsp;:

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_many :comments, dependent: :destroy
  has_one :cover, class_name: "Image", foreign_key: :article_id
end

# app/models/comment.rb
class Comment < ApplicationRecord
  belongs_to :article
  belongs_to :author, class_name: "User", optional: true, counter_cache: true
end
```

- `has_many` renvoie la relation des enfants, qui s’enchaîne donc&nbsp;:
  `@article.comments.where(approved: true).count`,
  `@article.comments.find(params[:id])`. Elle répond aussi aux méthodes d’une
  liste (`map`, `first(3)`, [Les enregistrements comme une
  liste](models.md#the-records-as-a-list))&nbsp;; ajoutez `.to_a` pour un
  Array. Les templates l’itèrent comme tel.
- `has_one` lit un enfant (le premier par id quand il y en a plusieurs), nil
  quand il n’y en a pas&nbsp;; il remplace le `has_many` que donnerait la clé
  étrangère.
- `belongs_to` lit le parent et le garde jusqu’à ce que la clé étrangère change
  ou jusqu’à `reload`. `reload_author` le relit et `reset_author`
  l’oublie&nbsp;; un `has_one` a les deux aussi.
- Un `belongs_to` déclaré sans `optional: true` rend l’enregistrement invalide
  tant qu’il n’a pas de parent («&nbsp;can't be blank&nbsp;» sur `article_id`),
  si bien que `save` renvoie false avant que la base refuse la ligne. Les
  associations issues d’une clé étrangère seule n’ajoutent aucune validation.
- Les conditions prennent l’enregistrement&nbsp;: `where(article: article)`, un
  Array d’articles ou une relation d’articles ([Conditions et
  recherches](models.md#conditions-and-finders)).

Une déclaration peut prendre plusieurs lignes et se trouver dans un bloc
`with_options`. Ses options sont des littéraux&nbsp;; un modèle, une colonne ou
une option qui n’existe pas arrête le générateur avec le fichier et la ligne,
et une option de Rails qui n’est pas suivie l’arrête en disant quoi écrire à la
place. Voici celles qui le sont&nbsp;:

| Option | Sur | |
| --- | --- | --- |
| `class_name:`, `foreign_key:`, `primary_key:` | les trois | `primary_key:` est la colonne, entière ou chaîne, que la clé désigne à la place de `id` |
| `dependent:` | les trois | [`dependent:` ou `on_delete:`](#dependent-or-on_delete) |
| `inverse_of:` | les trois | [Chaque côté tient l’autre](#both-sides-hold-each-other) |
| `autosave:`, `validate:` | les trois | [Enregistrer un parent et ses enfants](#saving-a-parent-and-its-children) |
| `through:`, `source:`, `source_type:` | `has_many`, `has_one` | [Associations through](#through-associations) |
| `as:`, `polymorphic:`, `foreign_type:` | | [Associations polymorphes](#polymorphic-associations) |
| `optional:`, `required:` | `belongs_to` | |
| `counter_cache:` | `belongs_to` | [Compteurs en cache](#counter-caches) |
| `touch:` | `belongs_to` | [Écrire une colonne](models.md#single-column-writes-counters-and-touch) |
| `default:` | `belongs_to` | une lambda, exécutée avant chaque validation tant qu’il n’y a pas de parent&nbsp;: `belongs_to :account, default: -> { board.account }` |

### Un scope sur une association

Une lambda après le nom restreint ou ordonne ce que lit l’association&nbsp;:

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_many :comments
  has_many :approved_comments, -> { where(approved: true).order(:created_at) }, class_name: "Comment"
  has_one :latest_comment, -> { order(created_at: :desc) }, class_name: "Comment"
  has_many :own_comments, ->(article) { where(author_id: article.author_id) }, class_name: "Comment"
end
```

Le scope s’applique partout où l’association sert&nbsp;: au lecteur, à
`includes`, à `joins`, à un through et à `dependent:`. Un enfant construit à
partir d’elle commence avec les égalités du scope
(`article.approved_comments.build.approved` est true). Un `belongs_to`
obligatoire qui a un scope n’est valide que si le scope laisse voir le parent.
Un scope qui prend l’enregistrement fonctionne dans le lecteur, et dans
`includes` avec une requête par enregistrement&nbsp;; `joins` lève une erreur,
comme dans Rails. Le corps s’écrit comme [un scope du
modèle](models.md#conditions-and-finders)&nbsp;; `readonly` y est refusé. Un scope
avec `group` donne un enregistrement par groupe
([Groupes](models.md#groups-group-and-having)) et ne peut pas être préchargé.

### Chaque côté tient l’autre

Un enfant lu depuis son parent tient ce parent, le même objet, si bien que
`article.comments.each { |c| c.article.title }` n’envoie qu’une requête.
L’autre côté se trouve comme dans Rails&nbsp;: par le nom du modèle ou par
`as:`, quand aucune des deux lignes ne donne `foreign_key:`, `through:` ni
`inverse_of: false`, et que le `belongs_to` n’a pas de scope. Dans ces cas-là,
nommez l’autre côté avec `inverse_of:`&nbsp;:

```ruby
class Article < ApplicationRecord
  has_many :remarks, class_name: "Comment", foreign_key: :article_id, inverse_of: :article
end
```

Un callback de l’enfant qui modifie `comment.article` modifie donc l’objet que
vous tenez, et `counter_cache:` et `touch:` s’y voient.

## Écrire dans une association

```ruby
comment = @article.comments.build(body: "x")   # new, saved with the article
@article.comments.create(body: "x")            # saved now; create! raises when invalid
@article.comments << comment                   # saves it with the article's key
@article.comments = [first, second]            # adds and removes, in one transaction
@article.comment_ids                           # => [3, 5]
@article.comment_ids = [3, 7]
@article.comments.delete(comment)              # by dependent:, see below
@article.comments.destroy(comment)             # destroys it, whatever dependent: says
@article.comments.clear                        # all of them, by dependent:

@article.build_cover(url: "a.png")             # has_one: new, saved with the article
@article.create_cover(url: "a.png")            # saved now; create_cover! raises
@article.cover = image                         # saved now, the old one goes by dependent:

comment.article = article                      # belongs_to: sets the key; nil clears it
comment.build_article(title: "New")            # saved with the comment
```

- `build` part de la clé du parent et des égalités de la relation, quelle que
  soit la relation (`Article.where(draft: true).build`), de même que `create`,
  `find_or_create_by` et `first_or_create`.
- `delete`, `delete_all`, `clear` et les enregistrements que `=` et
  `comment_ids=` laissent de côté suivent `dependent:`. `:destroy` les détruit
  (`delete_all` et `clear` les suppriment, sans callbacks), `:delete_all` les
  supprime, et sans `dependent:` leur clé passe à NULL. Quand la colonne
  n’accepte pas NULL, une erreur est levée&nbsp;;
  [`cybertrain check`](check.md) signale un tel `delete`, `delete_all` ou
  `clear`, mais pas `=` ni `comment_ids=`. Seules les lignes dans le scope de
  l’association partent ou perdent leur clé. `destroy` et `destroy_all`
  détruisent toujours.
- Un id qu’aucune ligne ne porte lève `Cybertrain::RecordNotFound`, avant toute
  écriture.
- `=` et `comment_ids=` existent pour un `has_many` déclaré. Celui qui vient
  d’une clé étrangère seule n’a ni l’un ni l’autre, et son `delete_all`
  supprime les lignes.
- `new`, `create` et `update` prennent des enregistrements sous le nom d’une
  association. Un id, un texte ou un Hash y lève `ArgumentError`&nbsp;: d’une
  requête, permettez `article_id`, `comment_ids` ou `comments_attributes`.
- Un enregistrement auquel vous donnez un id le garde&nbsp;:
  `Comment.create(id: 77, body: "x")`.

Un écrivain ou un lecteur que vous définissez dans le fichier du modèle
remplace celui qui est généré, `super` appelle ce dernier, et `new`, `create`
et `update` appellent le vôtre&nbsp;:

```ruby
class Article < ApplicationRecord
  has_many :comments

  def comment_ids=(ids)
    super(ids.first(100))
  end
end
```

### Enregistrer un parent et ses enfants

`save` écrit aussi ce qui tient à l’enregistrement, dans une seule
transaction&nbsp;: d’abord un nouveau parent, puis l’enregistrement, puis ses
nouveaux enfants, chacun avec sa clé.

```ruby
article = Article.new(title: "Hello", comments: [Comment.new(body: "One")])
article.comments.build(body: "Two")
article.comments.size   # => 2
article.save            # one article and two comments, or nothing
```

- Un enfant construit figure dans la liste avec ceux qui sont enregistrés
  (`each`, `size`, `any?`), même si l’article l’était déjà. `count`, `pluck` et
  `comment_ids` interrogent la base et ne le comptent pas.
- Un nouvel enfant invalide rend l’article invalide («&nbsp;Comments is
  invalid&nbsp;»).
- Les nouveaux enregistrements sont toujours écrits, les modifiés seulement
  avec `autosave: true`. Les erreurs sont alors dans
  `errors[:"comments.body"]`, et `mark_for_destruction` marque un enfant que le
  prochain `save` détruit. `autosave: false` n’écrit ni les uns ni les autres.
- `@article.changed_for_autosave?` dit si l’enregistrement est nouveau ou
  modifié, ou si l’est un enfant d’une association avec `autosave: true` ou des
  attributs imbriqués.

```ruby
class Article < ApplicationRecord
  has_many :comments, autosave: true
end

comments = article.comments.to_a
comments.first.body = "Edited"
comments.last.mark_for_destruction
article.save                         # one UPDATE, one DELETE
```

Quand la transaction est annulée, les nouveaux enregistrements redeviennent
nouveaux. Un `save` arrêté par une règle garde la liste que vous avez
affectée&nbsp;: un formulaire peut donc la réafficher.

## Associations through

```ruby
# app/models/post.rb
class Post < ApplicationRecord
  belongs_to :author
  has_many :taggings, dependent: :destroy
  has_many :tags, through: :taggings
  has_many :labels, -> { order(:name) }, through: :taggings, source: :tag
  has_many :co_posts, through: :author, source: :posts
end

# app/models/author.rb
class Author < ApplicationRecord
  has_many :posts
  has_many :tags, through: :posts     # through a through
  has_one :profile
end
```

`through:` nomme une autre association du même modèle, déclarée ou issue d’une
clé étrangère, et le lecteur répond par les enregistrements auxquels mène une
association de ce modèle&nbsp;: `source:` la nomme, sinon c’est le singulier ou
le pluriel du nom du lecteur (`tag` ou `tags` sur Tagging). L’une comme l’autre
peut être elle-même un through. `source_type: "Post"` choisit un modèle d’une
source polymorphe.

Le lecteur joint les tables du chemin, comme celui de Rails&nbsp;:

- un enregistrement vient une fois par ligne intermédiaire qui y mène. Écrivez
  `distinct` pour l’avoir une seule fois&nbsp;: `author.tags.distinct`, ou
  `has_many :tags, -> { distinct }, through: :posts`&nbsp;;
- les colonnes des tables intermédiaires servent dans les conditions, dans
  l’ordre et dans `pluck`&nbsp;: `post.tags.order("taggings.created_at")`,
  `post.tags.where(taggings: { featured: true })`&nbsp;;
- une colonne que deux des tables possèdent s’écrit avec sa table dans du texte
  SQL&nbsp;: `where("tags.created_at > ?", time)`. La base juge le nom seul
  ambigu, et [`cybertrain check`](check.md) le signale. Les conditions en Hash
  et `order(:created_at)` portent sur la cible.

`includes(:tags)` les charge en une requête. Ne joignez pas une seconde fois
une table intermédiaire&nbsp;: `post.tags.joins(:taggings)` et
`Post.joins(:tags, :taggings)` lèvent une erreur. Retirez `:taggings`&nbsp;:
les conditions peuvent nommer sa table quand même.

Un `has_many` qui passe par un `has_many` et dont la source est le `belongs_to`
du modèle intermédiaire (le `belongs_to :tag` de Tagging ci-dessus) écrit
aussi&nbsp;:

```ruby
@post.tag_ids                  # => [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags = [ruby, rails]
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.create(name: "ruby")
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.clear               # deletes every tagging of the post
```

`tag_ids=` prend des Integer ou des String et écarte les vides, si bien que
`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` avec
`permit(tag_ids: [])` enregistre les tags cochés via `Post.new(post_params)` ou
`update`&nbsp;; quand `update` répond false, aucun tagging n’a changé. Un id
qu’aucun enregistrement n’a, `"0"` et un texte qui n’est pas un nombre lèvent
`Cybertrain::RecordNotFound`. Pour un
billet enregistré, les lignes ci-dessus écrivent tout de suite&nbsp;; pour un
nouveau, elles attendent son enregistrement. Les lignes intermédiaires sont
créées par le `save!` du modèle intermédiaire (les callbacks s’exécutent) et
supprimées par un seul DELETE (sans callbacks, le défaut de Rails pour un
through), ou détruites une à une avec `destroy` et `destroy_all`. Les tags
eux-mêmes restent.

`has_one :author_profile, through: :author, source: :profile` lit un
enregistrement de la même façon, nil s’il n’y en a pas&nbsp;; il n’écrit pas.

## `has_and_belongs_to_many`

Deux modèles qu’une table relie, sans modèle pour cette table&nbsp;:

```ruby
# db/schema.rb
create_table "posts_tags", id: false do |t|
  t.references :post, foreign_key: true
  t.references :tag, foreign_key: true
end

# app/models/post.rb
class Post < ApplicationRecord
  has_and_belongs_to_many :tags
end

# app/models/tag.rb
class Tag < ApplicationRecord
  has_and_belongs_to_many :posts
end
```

Il lit et écrit comme un through (`post.tags << tag`, `tag_ids=`, `includes`,
`joins`), avec une ligne de la table de jointure par paire. Le nom de la table
est celui de Rails&nbsp;: les noms des deux tables, dans l’ordre alphabétique.
`join_table:`, `foreign_key:`, `association_foreign_key:`, `class_name:` et un
scope sont acceptés. Les lignes de jointure d’un enregistrement partent quand
il est détruit&nbsp;: il n’y a donc pas de `dependent:`. Pour une colonne
propre à la table de jointure, ou un callback, donnez un modèle à la table et
écrivez `has_many ..., through:`.

## `dependent:` ou `on_delete:`

`dependent:` dit ce que `destroy` fait des enfants, dans la même
transaction&nbsp;:

| | |
| --- | --- |
| `:destroy` | charge chaque enfant et le détruit&nbsp;: ses callbacks et son propre `dependent:` s’exécutent. Un enfant dont le `before_destroy` fait `throw :abort` garde aussi le parent, et `destroy` répond false |
| `:delete_all` | un seul DELETE, sans callbacks (`:delete` sur un `has_one`) |
| `:nullify` | un seul UPDATE qui met la clé à NULL |
| `:restrict_with_error` | tant qu’il y a des enfants, `destroy` répond false, avec une erreur sur `base` |
| `:restrict_with_exception` | tant qu’il y a des enfants, `destroy` lève `Cybertrain::DeleteRestrictionError` |

Sur un `belongs_to`, `:destroy` et `:delete` suppriment le parent, après le
DELETE de l’enregistrement lui-même. Un `has_one` agit sur le seul
enregistrement que répond son lecteur.

Comme dans Rails, les enfants partent à la ligne de l’association, parmi les
callbacks `before_destroy`. Un callback qui lit les enfants se place au-dessus
de cette ligne, ou prend `prepend: true`&nbsp;:

```ruby
class Article < ApplicationRecord
  before_destroy { Audit.create(body: "#{comments.count} comments") }
  has_many :comments, dependent: :destroy
end
```

`on_delete:` sur la clé étrangère ([Index et clés
étrangères](models.md#indexes-and-foreign-keys)) laisse la base le faire, quel
que soit celui qui supprime la ligne. Utilisez `dependent: :destroy` quand les
enfants ont des callbacks, des compteurs ou leurs propres enfants&nbsp;;
utilisez `on_delete: :cascade` pour la vitesse, et quand d’autres programmes
écrivent dans la base. Sans l’un ni l’autre, la clé étrangère refuse de
supprimer un parent qui a encore des enfants.

## Compteurs en cache

`belongs_to :post, counter_cache: true` tient `posts.comments_count` (ou
`<nom du has_many>_count`) à jour&nbsp;: +1 après la création d’un enfant, -1
après sa destruction, et les deux côtés quand un enfant passe à un autre
parent, chaque changement dans la transaction propre de l’enfant. La colonne
doit exister (un entier avec `default: "0"`). Le propre `save` du parent la
laisse hors de son UPDATE, puisque sa copie peut être périmée. Le parent que
tient un enfant ([Chaque côté tient l’autre](#both-sides-hold-each-other))
montre aussitôt le nouveau compte. Les enfants qui partent avec leur parent ne
sont pas décomptés.

## Associations polymorphes

Un `belongs_to` polymorphe pointe vers un enregistrement de l’un de plusieurs modèles&nbsp;:

```ruby
# a migration's change (db/schema.rb spells it the same way)
create_table "comments" do |t|
  t.text "body", null: false
  t.references :commentable, polymorphic: true
  t.timestamps
end

# app/models/comment.rb
class Comment < ApplicationRecord
  belongs_to :commentable, polymorphic: true
end

# app/models/post.rb
class Post < ApplicationRecord
  has_many :comments, as: :commentable, dependent: :destroy
end

# app/models/photo.rb
class Photo < ApplicationRecord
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
- La colonne de type contient le nom de classe du parent, comme Rails le stocke
  (`"Post"`). L’écrivain `comment.commentable = post` (et
  `Comment.new(commentable: post)`) remplit les deux colonnes et nil les
  vide&nbsp;; un parent non enregistré l’est avec le commentaire.
- Le lecteur répond un enregistrement de l’un des modèles qui déclarent
  `has_many` ou `has_one ..., as: :commentable` pour Comment, ou nil tant que
  le type est vide ou que la ligne n’existe plus, et lève `ArgumentError`
  pour tout autre type. Sous Spinel, le type du lecteur est l’union de ces
  modèles&nbsp;: ce sont les seuls qu’il peut répondre, et un `belongs_to`
  polymorphe auquel aucun modèle ne répond arrête le générateur. Une méthode
  que chacun d’eux a (`id`, ou une colonne qu’ils partagent) s’appelle
  directement sur la valeur&nbsp;; pour le reste, restreignez-la avec `case`.
- Sans `optional: true`, les deux colonnes sont validées («&nbsp;can't be blank&nbsp;»
  sur `commentable_type` et `commentable_id`).
- `has_many` et `has_one` avec `as:` lisent les enfants dont le type est le
  nom de ce modèle et la clé l’id de cet enregistrement&nbsp;; `dependent:` ne
  touche qu’eux (`:nullify` met les deux colonnes à NULL, qui doivent donc
  accepter NULL). `includes` précharge l’un ou l’autre côté.
- Non disponible&nbsp;: `class_name:`, `primary_key:`, `counter_cache:`,
  `touch:` ou un scope avec `polymorphic: true`, et une étiquette de fixture
  pour le parent (`commentable: one (Post)`&nbsp;; remplissez les deux
  colonnes).

## Types délégués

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
class Entry < ApplicationRecord
  delegated_type :entryable, types: %w[Message Comment], dependent: :destroy
end

# app/models/message.rb
class Message < ApplicationRecord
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
- `types:` est un `%w[]` ou un Array de littéraux String. `dependent: :destroy`
  détruit, après l’entrée, l’enregistrement vers lequel elle pointe&nbsp;;
  `optional: true` permet que les colonnes soient vides.
- `<name>_name` est le nom du type en snake_case, `""` tant que le type est
  vide. Une méthode ou une portée qu'il définirait et que le modèle a déjà
  (une colonne `message`, une portée `messages`) arrête le générateur.
- Indisponible : `entryable_class` (il renverrait une classe) et
  `build_entryable`.

## Précharger avec `includes`

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)` (et `preload`, identique pour le chargement) exécute une
requête de plus par association au chargement des enregistrements
(`Comment.where(article_id: ids)` pour un `has_many` ou un `has_one`, les
parents par id pour un `belongs_to`, une jointure pour une [association
through](#through-associations)), si bien qu’une boucle sur `article.comments`
ou `comment.article` n’exécute aucune requête à elle. Un enregistrement sans
enfant reçoit une liste vide et un parent manquant vaut nil, sans autre
requête. `first`, `last`, `find`, `find_by` et `find_by!` préchargent pour
l’enregistrement qu’ils chargent, et `find_each` pour chaque lot. Sur un
`has_many` préchargé, `to_a`, `each`, `first`, `last`, `size` et `empty?`
répondent depuis la mémoire (les enfants dans l’ordre des id, ou dans celui de
l’association), et de même `map`, `select { }` et les autres méthodes d’une
liste, ainsi que `pluck` de colonnes simples. `count`, `ids`, `exists?` et
`sum(:stars)` interrogent toujours la base. La relation que répond une méthode
de chaînage (`where`, `order`, ...) le fait aussi&nbsp;; `article.comments`
garde ses enregistrements. Un enfant préchargé tient son parent&nbsp;:
`comment.article` n’exécute donc aucune requête.

`preload` et `includes` diffèrent dans les calculs, comme dans Rails, où `includes`
joint alors la table&nbsp;: `Article.includes(:comments).pluck(:id)` lève une erreur, et
`Article.preload(:comments).pluck(:id)` non ([Agrégats](models.md#aggregates)).

`includes` joint aussi une association, par un LEFT OUTER JOIN, quand une condition
nomme sa table dans un Hash (`Article.includes(:comments).where(comments: { approved:
true })`) ou que `references(:comments)` la nomme, pour un texte SQL.
`eager_load(*names)` joint toujours. Chaque article est chargé une fois, et ses
`comments` y sont tous&nbsp;; Rails ne charge ici que ceux qui correspondent. Un nom imbriqué est préchargé sans être joint, et un
`belongs_to` polymorphe lève une erreur.

Les associations imbriquées prennent les formes Hash et Array de Rails, à
n’importe quelle profondeur&nbsp;:

```ruby
Article.includes(comments: :author)                        # trois requêtes
Article.includes(comments: [:author, :likes])              # quatre
Article.includes(:author, comments: { author: :profile })  # cinq
Comment.preload(article: { author: :profile })             # quatre
```

Chaque niveau ajoute une requête, quel que soit le nombre d’enregistrements
au-dessus (une par lot d’id, pour un niveau qui a plus d’id que SQLite n’en lie
dans une instruction)&nbsp;: les commentaires de tous les articles, puis les
auteurs de tous ces commentaires. Un niveau sans rien à charger (aucun
commentaire, ou des parents tous nil) n’en exécute aucune. Un second `includes`
dans une chaîne s’ajoute au premier. Un nom qui n’est pas une association du
modèle à ce niveau lève `ArgumentError`
(`unknown association nope for Comment`) à l’appel d’`includes`, avant toute
requête&nbsp;; la vérification a lieu à l’exécution, pas dans le générateur
(`docs/design.md` D95). Sous un `belongs_to` polymorphe, chaque type de parent
ajoute une requête, et le chemin doit être une association de chaque type que
nomment les déclarations `as:`. Une [association
through](#through-associations) s’imbrique comme les autres.

### Ce qu’un enregistrement contient&nbsp;: `association(:name)`

```ruby
post.association(:comments).loaded?            # => false
post.association(:author).target = author      # post.author now answers it, without a query
post.association(:comments).target = comments
post.association(:author).reset                # the next post.author reads it again
```

Elle répond à `loaded?`, `target`, `target=`, `reset`, `reload`, `owner` et
`reader`. `target=` n’enregistre rien. gen lit les noms dans votre code, alors
écrivez-les en toutes lettres&nbsp;: avec une variable (`association(name)`),
chaque modèle reçoit les méthodes pour toutes ses associations.

## Attributs imbriqués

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

`Post.new(post_params)` et `post.update(post_params)` prennent `comments_attributes` tel que le formulaire l'envoie (`{"0" => {...}, "1" => {...}}`, dans l'ordre des clés) ou comme un Array de Hash. Une entrée sans `id` crée un nouveau commentaire ; une entrée avec un `id` met à jour ce commentaire, qui doit appartenir à ce billet (sinon `Cybertrain::RecordNotFound` : `Couldn't find Comment with ID=7 for Post with ID=3`) ; avec `allow_destroy: true`, un `_destroy` vrai le supprime. `reject_if: :all_blank` ignore une nouvelle entrée dont toutes les valeurs sont vides. Le `valid?` du billet valide les enfants et recopie leurs erreurs sous `comments.body` (message complet `Comments body can't be blank`) ; `save` écrit le billet et ses enfants dans une seule transaction, met la clé de chaque enfant à l'id du billet et, en cas d'échec, laisse un nouveau billet nouveau. Dans les règles et les callbacks d'un enfant, `post` est le billet en cours d'enregistrement, avec ses nouvelles valeurs. Quand un `before_destroy` arrête la suppression d'un commentaire marqué `_destroy`, l'enregistrement lève `Cybertrain::RecordNotDestroyed` et n'écrit rien ; pour un enfant `has_one`, l'arrêt est ignoré et l'enfant reste, comme dans Rails. Pour un `has_one`, une nouvelle entrée remplace l’enfant actuel à l’enregistrement du billet&nbsp;; `update_only: true` met plutôt à jour l’enfant actuel sur place. L’enfant remplacé suit le `dependent:` du `has_one`, comme avec `post.cover = cover`&nbsp;; sans `dependent:`, sa clé passe à NULL, et si la colonne n’accepte pas NULL ou si le `belongs_to` de l’enfant est obligatoire, l’enregistrement lève `Cybertrain::RecordNotSaved`. Un `comments_attributes=` à vous est appelé, et son `super` est celui qui est généré.

`permit` accepte la forme indexée, chaque entrée selon la liste donnée. `f.fields_for :comments` répète son bloc pour chaque commentaire (ceux en cours d'affectation, sinon ceux enregistrés ; ou les enregistrements passés en second argument), nomme les champs `post[comments_attributes][0][body]` et ajoute un champ caché `id` pour un enregistrement sauvegardé.

Non disponibles&nbsp;: les attributs imbriqués d’un `belongs_to` ou d’un through, un `reject_if:` autre que `:all_blank`, et `limit:`.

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
class User < ApplicationRecord
  has_many :notes
  validates :name, presence: true
end

# app/models/admin.rb
class Admin < User
  scope :named, ->(name) { where(name: name) }
  before_save { self.name = name.strip }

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

- Le modèle de la table est la classe qui
  [lit la table](models.md#models-in-modules-and-table-names) (`users` -> `User`) ; gen écrit chaque sous-classe et sa Relation dans le fichier
  `gen/models` du modèle de la table. La table a besoin d'une colonne
  chaîne nommée `type`, dans laquelle un nouvel enregistrement d'une
  sous-classe commence avec le nom de sa classe, de même qu’une ligne de
  `insert`, `upsert`, `insert_all` ou `upsert_all` appelé sur la sous-classe
  quand elle ne donne pas de `type`. Le modèle de la table la laisse à nil.
- Une requête d'une sous-classe correspond à son propre nom et à ceux de
  ses descendants (`Admin` lit aussi les lignes `SuperAdmin`). Une requête
  du modèle de la table lit chaque ligne comme la classe que nomme son
  `type` ; un type qu'aucune sous-classe n'a, et nil, se lisent comme le
  modèle de la table (Rails lève `ActiveRecord::SubclassNotFound` pour un
  type inconnu).
- Une sous-classe a les colonnes, associations, portées, validations et
  callbacks des classes au-dessus d'elle. Dans son propre fichier, elle
  peut ajouter des méthodes, des portées, des callbacks (`skip_callback`
  aussi), des validations avec leurs conditions, et les déclarations
  d'[attributs](models.md#normalizing-values-declared-attributes-and-stores) ;
  callbacks et validations exécutent d'abord ceux du modèle de la table,
  puis ceux de chaque sous-classe jusqu'à la classe de l'enregistrement.
  Une méthode que lit un gabarit ou `as_json(methods:)` peut être propre à
  la sous-classe.
- Tout le reste appartient au modèle de la table ; dans une sous-classe,
  gen refuse les associations, l'unicité, la confirmation et
  l'acceptation, `encrypts`, `has_secure_password`, `has_secure_token`,
  `enum`, les attributs imbriqués, les fichiers attachés, le texte riche et
  `self.locking_column`.
- `model_name` est le nom de la sous-classe, donc `dom_id` et `cache_key`
  sont ceux de la sous-classe (`admin_3`, `admins/3`), comme dans Rails.
- Indisponible : une autre colonne que `type` (`inheritance_column`),
  `becomes`, `sti_name` et une association vers une sous-classe
  (`has_many :admins` ; utilisez une portée du modèle de la table). Une
  classe qui a sa propre table ne peut pas être une sous-classe d'un autre
  modèle.

## Différences avec Rails

Ce qui se lit ou s’écrit autrement, en plus de ce que les sections ci-dessus
disent non disponible (`docs/design.md` D273 en donne les raisons)&nbsp;:

- Une association ne garde aucun enregistrement, sauf si `includes` les a
  chargés&nbsp;: chaque lecture refait la requête. `article.comments.load` répond une
  relation qui les a, et le prochain `article.comments` en est une nouvelle.
  Avec `autosave: true` ou des attributs imbriqués, les objets que vous lisez
  sont gardés.
- `delete` répond nil, et `<<` la relation, même quand un enregistrement est
  invalide.
- `pluck` et `comment_ids` ne comptent pas les enfants construits et non
  enregistrés. Rails les compte une fois la liste chargée.
- Un nouvel enfant `has_one` invalide, un nouveau parent invalide et un enfant
  invalide d’un `has_many` avec `validate: false` font répondre false à `save`.
  Rails enregistre l’enregistrement et abandonne l’autre sans un mot.
- `build`, `new` et `create` d’une association
  prennent un seul Hash, pas une liste&nbsp;:
  `list.each { |attributes| post.comments.build(attributes) }`.
- `eager_load`, `joins` et `where.missing` ne donnent pas de second nom à une
  table déjà dans la requête&nbsp;: une association d’un modèle avec lui-même y
  lève une erreur, et fonctionne dans le lecteur et dans `includes`.
- L’`inverse_of:` d’un `belongs_to` est sans effet quand l’association qu’il
  nomme a une autre clé. Rails y place quand même l’enregistrement, si bien
  qu’enregistrer le parent l’enregistre aussi.
- `:destroy_async`, `strict_loading:`, `query_constraints:`, les callbacks
  d’une association (`before_add:`) et un bloc de méthodes après elle sont
  refusés.
