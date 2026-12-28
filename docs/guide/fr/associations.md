---
description: "Associations CyberTrain : belongs_to, has_many et has_one par clé étrangère ou déclaration, through et polymorphes, delegated types, includes, STI."
source_sha256: d8f2dea903b0bddc41fcfb3a1e271743519744699dc25698e73aa075a1fed1e9
---
# Associations et héritage

Comment les modèles se réfèrent les uns aux autres : les associations qu'apporte une clé étrangère et celles qu'un modèle déclare, les associations through et polymorphes, les delegated types, les compteurs en cache, le préchargement avec `includes`, les attributs imbriqués et l'héritage à table unique. Les colonnes, requêtes et validations sur lesquelles elles reposent sont dans [Modèles et base de données](models.md).

## Déclarer des associations

Une clé étrangère donne une association aux deux côtés sans une ligne de code
(`t.references :article` donne `Comment#article` et `Article#comments`). Le
fichier du modèle peut aussi les déclarer, pour en renommer une ou ajouter
des options&nbsp;:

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
  `@article.comments.find(params[:id])`. Elle répond aussi aux méthodes d’une liste
  (`map`, `first(3)`, [Les enregistrements comme une liste](models.md#the-records-as-a-list))&nbsp;;
  ajoutez `.to_a` pour un Array. Les templates l’itèrent comme tel.
- Écrire un `has_many`, comme dans Rails&nbsp;: `@article.comments.build(body: "x")`,
  `create` et `create!` partent de la clé de l’article (pour toute
  relation, des égalités de son `where`&nbsp;: `Article.where(draft: true).build`),
  de même que `find_or_create_by` et `first_or_create`&nbsp;;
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
  change ou jusqu’à `reload`. Il s’écrit aussi, comme dans Rails&nbsp;:
  `comment.article = article` (et `Comment.new(article: article)`, `create`,
  `update`) pose la clé et garde l’enregistrement, et nil vide la clé&nbsp;; un
  enregistrement d’un autre modèle lève `ArgumentError`. Enregistrez d’abord
  le parent&nbsp;: contrairement à Rails, enregistrer le commentaire ne
  l’enregistre pas, et un parent non enregistré a l’id 0, qu’`optional: true`
  laisse passer jusqu’à la ligne. Dans les attributs
  d’une requête, un texte sous `article` est ignoré&nbsp;; permettez
  `article_id`. Les conditions prennent aussi l’enregistrement&nbsp;:
  `where(article: article)`, un Array d’articles ou une relation d’articles
  ([Conditions et recherches](models.md#conditions-and-finders)). Un
  `def article=` dans le fichier du modèle remplace celui qui est généré (`docs/design.md` D230).
- Un `belongs_to` déclaré sans `optional: true` rend l’enregistrement
  invalide tant que sa clé est nil, vide ou 0 («&nbsp;can't be blank&nbsp;»
  sur `article_id`, le `validates_foreign_key :article_id` généré), si bien
  que `save` renvoie false avant que la base refuse la ligne. Les
  associations issues d’une clé étrangère seule n’ajoutent aucune validation.
- Les options sont des littéraux&nbsp;: `class_name:` (une String ou un
  Symbol), `foreign_key:`, `dependent:` (`has_many` et `has_one` ; pour un seul DELETE, un `has_one`
  prend le `:delete` de Rails comme `:delete_all`),
  `optional:` et `counter_cache:` (`belongs_to`). Une déclaration peut prendre
  plusieurs lignes et se trouver dans un bloc `with_options`&nbsp;; un
  modèle, une colonne ou une option qui n’existe pas arrête le générateur
  avec le fichier et la ligne.
- Non disponibles&nbsp;: une lambda de
  scope sur `has_many` (enchaînez sur la relation qu’il renvoie),
  `inverse_of`, `dependent: :restrict_with_error`.

## Associations through

```ruby
# app/models/post.rb
class Post < ApplicationRecord
  has_many :taggings
  has_many :tags, through: :taggings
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
suite (`tag_ids=` dans une transaction)&nbsp;; pour un nouveau, ils attendent son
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

## `dependent:` ou `on_delete:`

`dependent:` s’exécute dans `destroy`, avant le DELETE du parent et dans la
même transaction&nbsp;: `:destroy` charge chaque enfant et le détruit (ses
callbacks et son propre `dependent:` s’exécutent&nbsp;; un enfant dont le
`before_destroy` fait `throw :abort` garde aussi le parent, et `destroy` répond
false), `:delete_all` exécute un
seul DELETE, `:nullify` un seul UPDATE qui met la clé à NULL. `on_delete:`
sur la clé étrangère ([Index et clés étrangères](models.md#indexes-and-foreign-keys))
laisse SQLite le faire, quel que soit celui qui supprime la ligne. Utilisez
`dependent: :destroy` quand les enfants ont des callbacks, des compteurs ou
leurs propres enfants&nbsp;; utilisez `on_delete: :cascade` pour la vitesse,
et quand d’autres programmes écrivent dans la base. Sans l’un ni l’autre, la
clé étrangère refuse de supprimer un parent qui a encore des enfants.

## Compteurs en cache

`belongs_to :post, counter_cache: true` tient `posts.comments_count` (ou
`<nom du has_many>_count`) à jour&nbsp;: +1 après la création d’un enfant,
-1 après sa destruction, et les deux côtés quand un enfant passe à un autre
parent, chaque changement dans la transaction propre de l’enfant. La colonne
doit exister (un entier avec `default: "0"`). Le propre `save` du parent la
laisse hors de son UPDATE, puisque sa copie peut être périmée. Un parent
détruit avec `dependent: :destroy` se décrémente une fois par enfant avant de
disparaître, ce qui est sans conséquence.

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
- `types:` est un `%w[]` ou un Array de littéraux String. `dependent:
  :destroy` détruit avec l'entrée l'enregistrement vers lequel elle
  pointe ; `optional: true` permet que les colonnes soient vides.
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

`includes(*names)` (et `preload`, identique pour le chargement) exécute une requête de plus par
association au chargement des enregistrements
(`Comment.where(article_id: ids)` pour un `has_many` ou un `has_one`, les
parents par id pour un `belongs_to`, deux pour une
[association through](#through-associations)), si bien qu’une boucle sur
`article.comments` ou `comment.article` n’exécute aucune requête à elle. Un
enregistrement sans enfant reçoit une liste vide et un parent manquant vaut
nil, sans autre requête. `first`, `last`, `find`, `find_by` et `find_by!`
préchargent pour l’enregistrement qu’ils chargent, et `find_each` pour chaque
lot. Sur un `has_many` préchargé, `to_a`, `each`,
`first`, `last`, `size` et `empty?` répondent depuis la mémoire (les enfants
dans l’ordre des id), et de même `map`, `select { }` et les autres méthodes d’une
liste, ainsi que `pluck` de colonnes simples. `count`, `ids`, `exists?` et
`sum(:stars)` interrogent toujours la base. La relation que répond une méthode de
chaînage (`where`, `order`, ...) le fait aussi&nbsp;; `article.comments` garde ses
enregistrements. Un enfant préchargé n’a pas
son parent renseigné (`comment.article` le lit, ou préchargez-le aussi,
ci-dessous).

`preload` et `includes` diffèrent dans les calculs, comme dans Rails, où `includes`
joint alors la table&nbsp;: `Article.includes(:comments).pluck(:id)` lève une erreur, et
`Article.preload(:comments).pluck(:id)` non ([Agrégats](models.md#aggregates)).

`eager_load(*names)` est `includes` avec un LEFT OUTER JOIN de chaque
association, pour une condition ou un ordre sur sa table&nbsp;:
`Article.eager_load(:comments).where(comments: { approved: true })`. Chaque
article est chargé une fois, et ses `comments` y sont tous&nbsp;; Rails ne
charge ici que ceux qui correspondent. `includes` seul ne joint jamais, même
avec `references`. Un nom imbriqué est préchargé sans être joint, et un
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
au-dessus (une par lot d’id, pour un niveau qui a plus d’id que SQLite n’en
lie dans une instruction)&nbsp;: les commentaires de tous les articles, puis les auteurs de
tous ces commentaires. Un niveau sans rien à charger (aucun commentaire, ou
des parents tous nil) n’en exécute aucune. Un second `includes` dans une
chaîne s’ajoute au premier. Un nom qui n’est pas une association du modèle
à ce niveau lève `ArgumentError` (`unknown association nope for Comment`)
à l’appel d’`includes`, avant toute requête&nbsp;; la vérification a lieu à
l’exécution, pas dans le générateur (`docs/design.md` D95). Sous un
`belongs_to` polymorphe, chaque type de parent ajoute une requête, et le
chemin doit être une association de chaque type que nomment les
déclarations `as:`. Une [association through](#through-associations)
s’imbrique comme les autres, à deux requêtes pour son niveau.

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

`Post.new(post_params)` et `post.update(post_params)` prennent `comments_attributes` tel que le formulaire l'envoie (`{"0" => {...}, "1" => {...}}`, dans l'ordre des clés) ou comme un Array de Hash. Une entrée sans `id` crée un nouveau commentaire ; une entrée avec un `id` met à jour ce commentaire, qui doit appartenir à ce billet (sinon `Cybertrain::RecordNotFound` : `Couldn't find Comment with ID=7 for Post with ID=3`) ; avec `allow_destroy: true`, un `_destroy` vrai le supprime. `reject_if: :all_blank` ignore une nouvelle entrée dont toutes les valeurs sont vides. Le `valid?` du billet valide les enfants et recopie leurs erreurs sous `comments.body` (message complet `Comments body can't be blank`) ; `save` écrit le billet et ses enfants dans une seule transaction, met la clé de chaque enfant à l'id du billet et, en cas d'échec, laisse un nouveau billet nouveau. Dans les règles et les callbacks d'un enfant, `post` est le billet en cours d'enregistrement, avec ses nouvelles valeurs. Quand un `before_destroy` arrête la suppression d'un commentaire marqué `_destroy`, l'enregistrement lève `Cybertrain::RecordNotDestroyed` et n'écrit rien ; pour un enfant `has_one`, l'arrêt est ignoré et l'enfant reste, comme dans Rails. Pour un `has_one`, une nouvelle entrée remplace l'enfant actuel, dont la clé passe à NULL si la colonne l'autorise et qui est supprimé sinon ; `update_only: true` met plutôt à jour l'enfant actuel sur place.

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

- Le modèle de la table est la classe nommée d'après la table (`users` ->
  `User`) ; gen écrit chaque sous-classe et sa Relation dans le fichier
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
