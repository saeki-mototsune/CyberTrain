---
description: "Ассоциации в CyberTrain: belongs_to, has_many и has_one по внешним ключам или объявлениям, through и полиморфные, delegated type, includes, STI."
source_sha256: d8f2dea903b0bddc41fcfb3a1e271743519744699dc25698e73aa075a1fed1e9
---
# Ассоциации и наследование

Как модели ссылаются друг на друга: ассоциации, которые даёт внешний ключ, и те, что объявляет модель, ассоциации through и полиморфные, delegated type, кэши счётчиков, предзагрузка через `includes`, вложенные атрибуты и наследование с одной таблицей. Столбцы, запросы и валидации, на которых они строятся, описаны в руководстве [Модели и база данных](models.md).

## Объявление ассоциаций

Внешний ключ даёт ассоциацию обеим сторонам без единой строки кода
(`t.references :article` даёт `Comment#article` и `Article#comments`). Файл
модели может и объявить их, чтобы переименовать или добавить опции:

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

- `has_many` возвращает relation детей, поэтому цепочки работают:
  `@article.comments.where(approved: true).count`,
  `@article.comments.find(params[:id])`. Relation отвечает и на
  методы списка (`map`, `first(3)`,
  [Записи как список](models.md#the-records-as-a-list)); добавьте `.to_a`, чтобы
  получить Array. Шаблоны перебирают его как Array.
- Запись в `has_many`, как в Rails: `@article.comments.build(body: "x")`,
  `create` и `create!` начинают с ключа статьи (у любого relation — со
  значений равенств его `where`: `Article.where(draft: true).build`), как и
  `find_or_create_by` и `first_or_create`;
  `@article.comments << comment` ставит ключ и сохраняет комментарий;
  `@article.comments.delete(comment)` уничтожает его при `dependent:
  :destroy`, удаляет при `:delete_all` и иначе ставит его ключ в NULL;
  `@article.comment_ids` читает id. В отличие от Rails, `<<` для ещё не
  сохранённой статьи бросает `ArgumentError` (Rails ждёт её сохранения),
  `<<` возвращает relation, даже если комментарий невалиден, а `delete`
  возвращает nil (`docs/design.md` D152).
- `has_one` читает одного ребёнка (первого по id, если их несколько), nil,
  если его нет; он заменяет `has_many`, который дал бы внешний ключ.
- `belongs_to` читает родителя и хранит его, пока не изменится внешний ключ
  или не будет `reload`. Он и пишет, как в Rails: `comment.article = article`
  (и `Comment.new(article: article)`, `create`, `update`) ставит ключ и
  запоминает запись, а nil очищает ключ; запись другой модели бросает
  `ArgumentError`. Сначала сохраните родителя: в отличие от Rails, сохранение
  комментария его не сохраняет, а у несохранённого id равен 0, и с
  `optional: true` этот 0 попадёт в строку. В атрибутах из запроса текст под
  именем `article` игнорируется; разрешайте (`permit`) `article_id`.
  Условия тоже принимают запись: `where(article: article)`, а также Array статей
  или relation статей ([Условия и поиск](models.md#conditions-and-finders)).
  `def article=` в файле модели заменяет сгенерированный (`docs/design.md`
  D230).
- Объявленный `belongs_to` без `optional: true` делает запись невалидной,
  пока её ключ nil, пуст или 0 («can't be blank» на `article_id`,
  сгенерированный `validates_foreign_key :article_id`), так что `save`
  возвращает false раньше, чем база отвергнет строку. Ассоциации только из
  внешнего ключа валидаций не добавляют.
- Опции — литералы: `class_name:` (String или Symbol), `foreign_key:`,
  `dependent:` (`has_many` и `has_one`; для одного DELETE `has_one` принимает
  и `:delete`, как Rails, и `:delete_all`), `optional:` и `counter_cache:`
  (`belongs_to`). Объявление может занимать несколько строк и стоять в блоке
  `with_options`; несуществующая модель, столбец или опция
  останавливает генератор с указанием файла и строки.
- Недоступно: лямбда-скоуп у `has_many`
  (продолжайте цепочку на возвращённом relation), `inverse_of`,
  `dependent: :restrict_with_error`.

## Ассоциации through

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

`through:` называет другую ассоциацию той же модели (`has_many`, `has_one`
или `belongs_to`, объявленную или взятую из внешнего ключа), и читатель
отвечает записями, к которым ведёт ассоциация той модели: её называет
`source:`, иначе это единственное или множественное число имени читателя
(`tag` или `tags` у Tagging). Читатель — один relation над целевой
таблицей с подзапросом (`tags.id IN (SELECT tag_id FROM taggings WHERE
post_id = ?)`), так что он продолжает цепочку, как любой другой
(`@post.tags.where(name: "ruby").order(:name)`, `.count`), и отвечает
каждым тегом один раз, даже когда к нему ведут два tagging; Rails, который
делает JOIN, повторил бы его. `includes(:tags)` загружает промежуточные
строки, а затем целевые записи: ещё два запроса. Только один уровень: ни
ассоциация, через которую идёт путь, ни её source не могут быть through.
Опций `dependent:`, `class_name:` и `foreign_key:` нет (ключ и класс берутся
из двух ассоциаций).

`has_many` через `has_many` к промежуточной модели, чей source — её
`belongs_to` (`belongs_to :tag` у Tagging выше), ещё и пишет, как в Rails:

```ruby
@post.tag_ids                  # [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.create(name: "ruby")
```

`tag_ids=` принимает Integer или String и отбрасывает пустые, так что
`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` с
`permit(tag_ids: [])` сохраняет отмеченные теги через `Post.new(post_params)`
или `update`. Для сохранённого поста `tag_ids=` и `<<` пишут сразу (`tag_ids=` в
одной транзакции); для нового — ждут его сохранения, внутри его транзакции.
Промежуточные строки удаляются одним DELETE (без колбэков, как по умолчанию
в Rails для through) и создаются `save!` промежуточной модели (колбэки
выполняются).

`has_one :author_profile, through: :author, source: :profile` так же читает
одну запись (первую из through-relation, nil, если её нет), а `includes`
предзагружает её теми же двумя запросами; она не пишет.

В отличие от Rails: нет `tags=` (записей), `clear`, `destroy(record)` и
`replace`; `build` у through строит цель без tagging; through через
`belongs_to` или к source-`has_many` только читает (`docs/design.md` D152).

## `dependent:` или `on_delete:`

`dependent:` выполняется внутри `destroy`, до DELETE родителя и в той же
транзакции: `:destroy` загружает каждого ребёнка и уничтожает его (его
колбэки и его собственный `dependent:` выполняются; ребёнок, чей `before_destroy`
делает `throw :abort`, сохраняет и родителя, а `destroy` отвечает false), `:delete_all` выполняет
один DELETE, `:nullify` — один UPDATE, ставящий ключ в NULL. `on_delete:` у
внешнего ключа ([Индексы и внешние ключи](models.md#indexes-and-foreign-keys))
поручает это SQLite, кто бы ни удалял строку. Используйте
`dependent: :destroy`, когда у детей есть колбэки, счётчики или свои дети;
используйте `on_delete: :cascade` ради скорости и когда в базу пишут другие
программы. Без того и другого внешний ключ не даёт удалить родителя, у
которого ещё есть дети.

## Кэши счётчиков

`belongs_to :post, counter_cache: true` поддерживает `posts.comments_count`
(или `<имя has_many>_count`): +1 после создания ребёнка, -1 после его
уничтожения и обе стороны, когда ребёнок переходит к другому родителю, каждое
изменение — в собственной транзакции ребёнка. Столбец должен существовать
(целое число с `default: "0"`). Собственный `save` родителя оставляет его вне
своего UPDATE, поскольку его копия может устареть. Родитель, уничтожаемый с
`dependent: :destroy`, перед исчезновением уменьшает себя по разу на каждого
ребёнка, что безвредно.

## Полиморфные ассоциации

Полиморфный `belongs_to` указывает на запись одной из нескольких моделей:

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

- `t.references :commentable, polymorphic: true` (и `add_reference ...,
  polymorphic: true` в миграции) добавляет строковый `commentable_type`,
  затем `commentable_id`, оба NOT NULL, если не указано `null: true`, и один
  индекс по обоим с именем `index_comments_on_commentable`: те же столбцы и
  индекс, что создаёт Rails, так что база, созданная Rails, читается как
  есть. Внешнего ключа нет (`on_delete:` отклоняется);
  `remove_reference ..., polymorphic: true` удаляет индекс и оба столбца.
- Столбец типа хранит имя класса родителя, как его хранит Rails (`"Post"`).
  Писатель `comment.commentable = post` (и `Comment.new(commentable: post)`)
  заполняет оба столбца, а nil очищает их. Сначала сохраните родителя: у
  несохранённого id равен 0.
- Читатель возвращает запись одной из моделей, объявивших для Comment
  `has_many` или `has_one ..., as: :commentable`, или nil, пока тип пуст или
  строки нет, и поднимает `ArgumentError` для любого другого типа. Под
  Spinel тип читателя — объединение этих моделей, поэтому только их он и
  может вернуть, а полиморфный `belongs_to`, которому не отвечает ни одна
  модель, останавливает генератор. Метод, который есть у каждой из них
  (`id` или общий столбец), можно вызвать на значении сразу; для остального
  сузьте его через `case`.
- Без `optional: true` проверяются оба столбца ("can't be blank" на
  `commentable_type` и `commentable_id`).
- `has_many` и `has_one` с `as:` читают детей, чей тип — имя этой модели, а
  ключ — id этой записи; `dependent:` действует только на них (`:nullify`
  ставит NULL в оба столбца, так что оба должны допускать NULL). `includes`
  предзагружает любую сторону.
- Недоступно: `class_name:`, `foreign_key:`, `foreign_type:` или
  `counter_cache:` вместе с `polymorphic: true`, `foreign_key:` вместе с
  `as:`, имена классов с пространством имён в столбце типа (`Admin::Post`)
  и метка родителя в фикстуре (`commentable: one (Post)`; заполните два
  столбца).

## Делегированные типы

`delegated_type` — полиморфный `belongs_to`, модели которого перечислены
там, где он объявлен, с читателем для каждой модели (delegated types из
Rails):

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

- Столбцы, писатель, читатель и `includes` — те же, что у полиморфного
  `belongs_to` (выше); читатель возвращает модели из `types:`, которым не
  нужны собственные `has_many` / `has_one ..., as:`.
- `types:` — это `%w[]` или Array строковых литералов. `dependent:
  :destroy` удаляет вместе с записью ту, на которую она указывает;
  `optional: true` разрешает пустые столбцы.
- `<name>_name` — имя типа в snake_case, `""`, пока тип пуст. Метод или
  scope, который он определил бы и который у модели уже есть (столбец
  `message`, scope `messages`), останавливает генератор.
- Недоступно: `entryable_class` (он возвращал бы класс) и
  `build_entryable`.

## Предзагрузка через `includes`

```ruby
@articles = Article.recent.includes(:comments).to_a   # two queries
```

```erb
<% @articles.each do |article| %>
  <%= article.title %> (<%= article.comments.size %>)
<% end %>
```

`includes(*names)` (и `preload`, который загружает так же) выполняет ещё один запрос на
ассоциацию при загрузке записей (`Comment.where(article_id: ids)` для
`has_many` или `has_one`, родителей по id для `belongs_to`; два для
[ассоциации through](#through-associations)), так что цикл по
`article.comments` или `comment.article` своих запросов не выполняет. Запись
без детей получает пустой список, а отсутствующий родитель — nil, без
дальнейших запросов. `first`, `last`, `find`, `find_by` и `find_by!`
предзагружают для загруженной ими записи, а `find_each` — для каждой пачки.
У предзагруженного `has_many` `to_a`, `each`, `first`,
`last`, `size` и `empty?` отвечают из памяти (дети в порядке id), как и
`map`, `select { }` и другие методы списка и `pluck` обычных столбцов. `count`, `ids`,
`exists?` и `sum(:stars)` по-прежнему обращаются к базе. Обращается к ней и relation,
которым отвечает метод цепочки (`where`, `order`, ...); сам `article.comments` свои записи
сохраняет. У
предзагруженного ребёнка не выставлен родитель (`comment.article` читает
его; или предзагрузите и его, как ниже).

`preload` и `includes` различаются в вычислениях, как в Rails, где `includes` тогда
соединяет таблицу: `Article.includes(:comments).pluck(:id)` вызывает ошибку, а
`Article.preload(:comments).pluck(:id)` — нет ([Агрегаты](models.md#aggregates)).

`eager_load(*names)` — это `includes` вместе с LEFT OUTER JOIN каждой
ассоциации, для условия или порядка по её таблице:
`Article.eager_load(:comments).where(comments: { approved: true })`. Каждая
статья загружается один раз, и в её `comments` входят все комментарии; Rails
загружает здесь только подходящие. Сам `includes` никогда не соединяет
таблицы, в том числе с `references`. Вложенное имя предзагружается, но не
соединяется, а полиморфный `belongs_to` вызывает ошибку.

Вложенные ассоциации записываются в формах Hash и Array, как в Rails, на
любую глубину:

```ruby
Article.includes(comments: :author)                        # три запроса
Article.includes(comments: [:author, :likes])              # четыре
Article.includes(:author, comments: { author: :profile })  # пять
Comment.preload(article: { author: :profile })             # четыре
```

Каждый уровень добавляет один запрос, сколько бы записей ни было выше (по
одному на порцию id, если id на уровне больше, чем SQLite связывает в одном
операторе):
комментарии всех статей, затем авторы всех этих комментариев. Уровень, где
нечего загружать (нет комментариев или все родители nil), запросов не
выполняет. Второй `includes` в цепочке добавляется к первому. Имя,
которое не является ассоциацией модели на этом уровне, вызывает
`ArgumentError` (`unknown association nope for Comment`) при вызове
`includes`, до любого запроса; проверка выполняется во время работы, а не
генератором (`docs/design.md` D95). Под полиморфным `belongs_to` каждый тип
родителя добавляет один запрос, и путь должен быть ассоциацией каждого типа,
названного объявлениями `as:`. [Ассоциация through](#through-associations)
вкладывается как любая другая, по два запроса на её уровень.

## Вложенные атрибуты

`accepts_nested_attributes_for` позволяет одной форме сохранить запись и её дочерние записи `has_many` или `has_one`, как в Rails:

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

`Post.new(post_params)` и `post.update(post_params)` принимают `comments_attributes` в том виде, в каком их отправляет форма (`{"0" => {...}, "1" => {...}}`, в порядке ключей), или как Array из Hash. Элемент без `id` создаёт новый комментарий; элемент с `id` обновляет этот комментарий, который должен принадлежать этому посту (иначе `Cybertrain::RecordNotFound`: `Couldn't find Comment with ID=7 for Post with ID=3`); при `allow_destroy: true` истинный `_destroy` удаляет его. `reject_if: :all_blank` пропускает новый элемент, все значения которого пусты. `valid?` поста проверяет дочерние записи и копирует их ошибки как `comments.body` (полное сообщение `Comments body can't be blank`); `save` записывает пост и дочерние записи в одной транзакции, ставит ключ каждой дочерней записи равным id поста, а при сбое оставляет новый пост новым. В правилах и колбэках дочерней записи `post` — это сохраняемый пост с его новыми значениями. Если `before_destroy` останавливает удаление комментария с пометкой `_destroy`, сохранение выбрасывает `Cybertrain::RecordNotDestroyed` и ничего не записывает; для дочерней записи `has_one` это пропускается, и она остаётся, как в Rails. Для `has_one` новый элемент заменяет текущую дочернюю запись: её ключ становится NULL, если столбец это допускает, иначе она удаляется; `update_only: true` вместо этого обновляет текущую запись на месте.

`permit` принимает нумерованную форму, проверяя каждый элемент по данному списку. `f.fields_for :comments` повторяет свой блок для каждого комментария (присваиваемых, иначе сохранённых; или записей, переданных вторым аргументом), называет поля `post[comments_attributes][0][body]` и добавляет скрытое поле `id` для сохранённого.

Отличия от Rails: генератор отказывает `belongs_to` и through-ассоциациям; `reject_if:` принимает только `:all_blank` (без lambda или имени метода), `limit:` нет; обнулить или удалить заменённую запись `has_one`, решает столбец ключа, а не `dependent:`; `marked_for_destruction?` нет (`docs/design.md` D151).

## Наследование с одной таблицей

Класс в `app/models`, суперкласс которого — модель, является разновидностью
этой модели, хранится в той же таблице и различается по столбцу `type`
(наследование с одной таблицей из Rails):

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

- Модель таблицы — класс, названный по таблице (`users` -> `User`); gen
  пишет каждый подкласс и его Relation в файл `gen/models` модели таблицы.
  Таблице нужен строковый столбец `type`, в котором новая запись подкласса
  начинается с имени своего класса, как и строка `insert`, `upsert`,
  `insert_all` или `upsert_all`, вызванного на подклассе, если `type` в ней не
  указан. Модель таблицы оставляет его nil.
- Запрос подкласса совпадает с его собственным именем и именами его
  потомков (`Admin` читает и строки `SuperAdmin`). Запрос модели таблицы
  читает каждую строку как класс, который называет её `type`; тип, которого
  нет ни у одного подкласса, и nil читаются как модель таблицы (Rails для
  неизвестного типа поднимает `ActiveRecord::SubclassNotFound`).
- У подкласса есть столбцы, ассоциации, scopes, валидации и колбэки
  классов над ним. В своём файле он может добавить методы, scopes, колбэки
  (и `skip_callback`), валидации с их условиями и объявления
  [атрибутов](models.md#normalizing-values-declared-attributes-and-stores);
  колбэки и валидации сначала выполняются у модели таблицы, затем у каждого
  подкласса вплоть до класса записи. Метод, который читает
  шаблон или `as_json(methods:)`, может быть собственным методом подкласса.
- Всё остальное объявляется в модели таблицы; в подклассе gen отказывает
  ассоциациям, уникальности, подтверждению и согласию, `encrypts`,
  `has_secure_password`, `has_secure_token`, `enum`, вложенным атрибутам,
  прикреплённым файлам, форматированному тексту и `self.locking_column`.
- `model_name` — имя подкласса, поэтому `dom_id` и `cache_key` — подкласса
  (`admin_3`, `admins/3`), как в Rails.
- Недоступно: другой столбец вместо `type` (`inheritance_column`),
  `becomes`, `sti_name` и ассоциация к подклассу (`has_many :admins`; используйте scope модели
  таблицы). Класс со своей таблицей не может быть подклассом другой модели.
