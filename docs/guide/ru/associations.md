---
description: "Ассоциации в CyberTrain: belongs_to, has_many и has_one по внешним ключам или объявлениям, through и полиморфные, delegated type, includes, STI."
source_sha256: bf4f72c1380e60ec44d78617928e9d67d318f53efab14cc1fb293b597d307725
---
# Ассоциации и наследование

Как модели ссылаются друг на друга: ассоциации, которые даёт внешний ключ, и
те, что объявляет модель, скоупы у них, сохранение родителя вместе с детьми,
ассоциации through, `has_and_belongs_to_many` и полиморфные, delegated type,
кэши счётчиков, предзагрузка через `includes`, вложенные атрибуты и
наследование с одной таблицей. Столбцы, запросы и валидации, на которых они
строятся, описаны в руководстве [Модели и база данных](models.md).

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
  `@article.comments.find(params[:id])`. Relation отвечает и на методы списка
  (`map`, `first(3)`, [Записи как список](models.md#the-records-as-a-list));
  добавьте `.to_a`, чтобы получить Array. Шаблоны перебирают его как Array.
- `has_one` читает одного ребёнка (первого по id, если их несколько), nil, если
  его нет; он заменяет `has_many`, который дал бы внешний ключ.
- `belongs_to` читает родителя и хранит его, пока не изменится внешний ключ или
  не будет `reload`. `reload_author` читает его заново, а `reset_author`
  забывает; у `has_one` есть оба метода.
- Объявленный `belongs_to` без `optional: true` делает запись невалидной, пока
  у неё нет родителя («can't be blank» на `article_id`), так что `save`
  возвращает false раньше, чем база отвергнет строку. Ассоциации только из
  внешнего ключа валидаций не добавляют.
- Условия принимают запись: `where(article: article)`, а также Array статей или
  relation статей ([Условия и поиск](models.md#conditions-and-finders)).

Объявление может занимать несколько строк и стоять в блоке `with_options`. Его
опции — литералы; несуществующая модель, столбец или опция останавливает
генератор с указанием файла и строки, а опция Rails, которая здесь не
поддерживается, останавливает его с подсказкой, что написать вместо неё.
Поддерживаются такие:

| Опция | Где | |
| --- | --- | --- |
| `class_name:`, `foreign_key:`, `primary_key:` | у всех трёх | `primary_key:` — целочисленный или строковый столбец, на который ключ ссылается вместо `id` |
| `dependent:` | у всех трёх | [`dependent:` или `on_delete:`](#dependent-or-on_delete) |
| `inverse_of:` | у всех трёх | [Стороны держат друг друга](#both-sides-hold-each-other) |
| `autosave:`, `validate:` | у всех трёх | [Сохранение родителя и его детей](#saving-a-parent-and-its-children) |
| `through:`, `source:`, `source_type:` | `has_many`, `has_one` | [Ассоциации through](#through-associations) |
| `as:`, `polymorphic:`, `foreign_type:` | | [Полиморфные ассоциации](#polymorphic-associations) |
| `optional:`, `required:` | `belongs_to` | |
| `counter_cache:` | `belongs_to` | [Кэши счётчиков](#counter-caches) |
| `touch:` | `belongs_to` | [Запись одного столбца](models.md#single-column-writes-counters-and-touch) |
| `default:` | `belongs_to` | лямбда, которая выполняется перед каждой валидацией, пока родителя нет: `belongs_to :account, default: -> { board.account }` |

### Скоупы у ассоциации

Лямбда после имени сужает или упорядочивает то, что читает ассоциация:

```ruby
# app/models/article.rb
class Article < ApplicationRecord
  has_many :comments
  has_many :approved_comments, -> { where(approved: true).order(:created_at) }, class_name: "Comment"
  has_one :latest_comment, -> { order(created_at: :desc) }, class_name: "Comment"
  has_many :own_comments, ->(article) { where(author_id: article.author_id) }, class_name: "Comment"
end
```

Скоуп действует везде, где используется ассоциация: в читателе, `includes`,
`joins`, through и `dependent:`. Построенный от неё ребёнок начинает со
значений равенств скоупа (`article.approved_comments.build.approved` равно
true). Обязательный `belongs_to` со скоупом валиден, только если скоуп
показывает родителя. Скоуп, который принимает запись, работает в читателе, а в
`includes` — с одним запросом на каждую запись; `joins` для него вызывает
ошибку, как в Rails. Тело пишется так же, как [скоуп
модели](models.md#conditions-and-finders); `readonly` в нём отклоняется. Скоуп с
`group` даёт по записи на каждую группу
([Группы](models.md#groups-group-and-having)), и предзагрузить его нельзя.

### Стороны держат друг друга

Ребёнок, прочитанный от родителя, держит этого родителя, тот же самый объект,
поэтому `article.comments.each { |c| c.article.title }` отправляет один запрос.
Другая сторона находится так же, как в Rails: по имени модели или по `as:`,
если ни одна из двух строк не задаёт `foreign_key:`, `through:` или
`inverse_of: false`, а у `belongs_to` нет скоупа. В этих случаях назовите
другую сторону через `inverse_of:`:

```ruby
class Article < ApplicationRecord
  has_many :remarks, class_name: "Comment", foreign_key: :article_id, inverse_of: :article
end
```

Поэтому колбэк ребёнка, меняющий `comment.article`, меняет объект, который у
вас в руках, и на нём же видны `counter_cache:` и `touch:`.

## Запись в ассоциации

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

- `build` начинает с ключа родителя и значений равенств relation, у любого
  relation (`Article.where(draft: true).build`), как и `create`,
  `find_or_create_by` и `first_or_create`.
- `delete`, `delete_all`, `clear` и записи, которых нет среди присвоенных через
  `=` и `comment_ids=`, следуют `dependent:`. `:destroy` уничтожает их
  (`delete_all` и `clear` удаляют, без колбэков), `:delete_all` удаляет, а без
  `dependent:` их ключ становится NULL. Если столбец не допускает NULL,
  возникает ошибка; о таких `delete`, `delete_all` и `clear` сообщает
  [`cybertrain check`](check.md), а об `=` и `comment_ids=` — нет. Удаляются
  или теряют ключ только строки в пределах скоупа ассоциации. `destroy` и
  `destroy_all` уничтожают всегда.
- Id, которого нет ни у одной строки, вызывает `Cybertrain::RecordNotFound` до
  того, как что-либо записано.
- `=` и `comment_ids=` есть у объявленного `has_many`. У того, что взят только
  из внешнего ключа, нет ни того, ни другого, а его `delete_all` удаляет
  строки.
- `new`, `create` и `update` принимают под именем ассоциации записи. Id, текст или
  Hash там бросает `ArgumentError`: из запроса разрешайте (`permit`) `article_id`,
  `comment_ids` или `comments_attributes`.
- Запись, которой вы дали id, сохраняет его:
  `Comment.create(id: 77, body: "x")`.

Писатель или читатель, определённый в файле модели, заменяет сгенерированный,
`super` вызывает сгенерированный, а `new`, `create` и `update` вызывают ваш:

```ruby
class Article < ApplicationRecord
  has_many :comments

  def comment_ids=(ids)
    super(ids.first(100))
  end
end
```

### Сохранение родителя и его детей

`save` пишет и то, что связано с записью, в одной транзакции: сначала нового
родителя, затем саму запись, затем её новых детей, каждого со своим ключом.

```ruby
article = Article.new(title: "Hello", comments: [Comment.new(body: "One")])
article.comments.build(body: "Two")
article.comments.size   # => 2
article.save            # one article and two comments, or nothing
```

- Построенный ребёнок стоит в списке вместе с сохранёнными (`each`, `size`,
  `any?`), в том числе когда статья уже сохранена. `count`, `pluck` и
  `comment_ids` спрашивают базу и его не учитывают.
- Невалидный новый ребёнок делает невалидной и статью («Comments is invalid»).
- Новые записи сохраняются всегда, изменённые — только с `autosave: true`.
  Тогда ошибки лежат в `errors[:"comments.body"]`, а `mark_for_destruction`
  помечает ребёнка, которого уничтожит следующее сохранение. `autosave: false`
  не сохраняет ни тех, ни других.
- `@article.changed_for_autosave?` говорит, новая ли запись или изменённая, или
  таков ребёнок ассоциации с `autosave: true` или вложенными атрибутами.

```ruby
class Article < ApplicationRecord
  has_many :comments, autosave: true
end

comments = article.comments.to_a
comments.first.body = "Edited"
comments.last.mark_for_destruction
article.save                         # one UPDATE, one DELETE
```

Когда транзакция откатывается, новые записи снова становятся новыми.
Сохранение, которое остановило правило, оставляет присвоенный список, так что
форма может показать его снова.

## Ассоциации through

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

`through:` называет другую ассоциацию той же модели, объявленную или взятую из
внешнего ключа, и читатель отвечает записями, к которым ведёт ассоциация той
модели: её называет `source:`, иначе это единственное или множественное число
имени читателя (`tag` или `tags` у Tagging). Любая из двух сама может быть
through. `source_type: "Post"` выбирает одну модель полиморфного source.

Читатель соединяет таблицы на пути, как в Rails:

- запись приходит по разу на каждую ведущую к ней промежуточную строку. Чтобы
  получить каждую один раз, напишите `distinct`: `author.tags.distinct` или
  `has_many :tags, -> { distinct }, through: :posts`;
- столбцы промежуточных таблиц можно использовать в условиях, в порядке и в
  `pluck`: `post.tags.order("taggings.created_at")`,
  `post.tags.where(taggings: { featured: true })`;
- столбец, который есть у двух таблиц, в тексте SQL пишется вместе с таблицей:
  `where("tags.created_at > ?", time)`. Имя без таблицы база считает
  неоднозначным, и [`cybertrain check`](check.md) сообщает о нём. Условия в
  виде Hash и `order(:created_at)` относятся к целевой таблице.

`includes(:tags)` загружает их одним запросом. Не соединяйте промежуточную
таблицу ещё раз: `post.tags.joins(:taggings)` и `Post.joins(:tags, :taggings)`
вызывают ошибку. Уберите `:taggings`: условия всё равно могут называть его
таблицу.

`has_many` через `has_many`, чей source — `belongs_to` промежуточной модели
(`belongs_to :tag` у Tagging выше), ещё и пишет:

```ruby
@post.tag_ids                  # => [3, 5]
@post.tag_ids = [3, 7]         # deletes the tagging of 5, creates one for 7
@post.tags = [ruby, rails]
@post.tags << tag              # saves a new tag, creates its tagging
@post.tags.create(name: "ruby")
@post.tags.delete(tag)         # deletes the tagging; the tag stays
@post.tags.clear               # deletes every tagging of the post
```

`tag_ids=` принимает Integer или String и отбрасывает пустые, так что
`f.collection_check_boxes :tag_ids, Tag.all, :id, :name` с
`permit(tag_ids: [])` сохраняет отмеченные теги через `Post.new(post_params)`
или `update`; если `update` ответил false, ни один tagging не изменился. Id,
которого нет ни у одной записи, `"0"` и текст, который не число, вызывают
`Cybertrain::RecordNotFound`. Для
сохранённого поста строки выше пишут сразу, для нового — ждут его сохранения.
Промежуточные строки создаются `save!` промежуточной модели (колбэки
выполняются) и удаляются одним DELETE (без колбэков, как по умолчанию в Rails
для through), а с `destroy` и `destroy_all` уничтожаются по одной. Сами теги
остаются.

`has_one :author_profile, through: :author, source: :profile` так же читает
одну запись, nil, если её нет; она не пишет.

## `has_and_belongs_to_many`

Две модели, которые соединяет таблица, без модели для этой таблицы:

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

Он читает и пишет так же, как through (`post.tags << tag`, `tag_ids=`,
`includes`, `joins`), со строкой таблицы соединения на каждую пару. Имя таблицы
— как в Rails: имена обеих таблиц по алфавиту. Принимаются `join_table:`,
`foreign_key:`, `association_foreign_key:`, `class_name:` и скоуп. Строки
соединения уходят, когда запись уничтожается, поэтому `dependent:` нет. Если
таблице соединения нужен свой столбец или колбэк, дайте ей модель и напишите
`has_many ..., through:`.

## `dependent:` или `on_delete:`

`dependent:` говорит, что `destroy` делает с детьми в той же транзакции:

| | |
| --- | --- |
| `:destroy` | загружает каждого ребёнка и уничтожает его: выполняются его колбэки и его собственный `dependent:`. Ребёнок, чей `before_destroy` делает `throw :abort`, сохраняет и родителя, а `destroy` отвечает false |
| `:delete_all` | один DELETE, без колбэков (у `has_one` — `:delete`) |
| `:nullify` | один UPDATE, ставящий ключ в NULL |
| `:restrict_with_error` | пока есть дети, `destroy` отвечает false, с ошибкой на `base` |
| `:restrict_with_exception` | пока есть дети, `destroy` вызывает `Cybertrain::DeleteRestrictionError` |

У `belongs_to` `:destroy` и `:delete` удаляют родителя, после собственного
DELETE записи. `has_one` действует на ту одну запись, которой отвечает его
читатель.

Как в Rails, дети уходят на строке ассоциации, среди колбэков `before_destroy`.
Колбэк, который читает детей, стоит выше этой строки или берёт `prepend: true`:

```ruby
class Article < ApplicationRecord
  before_destroy { Audit.create(body: "#{comments.count} comments") }
  has_many :comments, dependent: :destroy
end
```

`on_delete:` у внешнего ключа ([Индексы и внешние
ключи](models.md#indexes-and-foreign-keys)) поручает это базе, кто бы ни удалял
строку. Используйте `dependent: :destroy`, когда у детей есть колбэки, счётчики
или свои дети; используйте `on_delete: :cascade` ради скорости и когда в базу
пишут другие программы. Без того и другого внешний ключ не даёт удалить
родителя, у которого ещё есть дети.

## Кэши счётчиков

`belongs_to :post, counter_cache: true` поддерживает `posts.comments_count`
(или `<имя has_many>_count`): +1 после создания ребёнка, -1 после его
уничтожения и обе стороны, когда ребёнок переходит к другому родителю, каждое
изменение — в собственной транзакции ребёнка. Столбец должен существовать
(целое число с `default: "0"`). Собственный `save` родителя оставляет его вне
своего UPDATE, поскольку его копия может устареть. Родитель, которого держит
ребёнок ([Стороны держат друг друга](#both-sides-hold-each-other)), сразу
показывает новое число. Дети, уходящие вместе с родителем, счётчик не
уменьшают.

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
  заполняет оба столбца, а nil очищает их; несохранённый родитель сохраняется
  вместе с комментарием.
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
- Недоступно: `class_name:`, `primary_key:`, `counter_cache:`, `touch:` или
  скоуп вместе с `polymorphic: true` и метка родителя в фикстуре
  (`commentable: one (Post)`; заполните два столбца).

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
- `types:` — это `%w[]` или Array строковых литералов. `dependent: :destroy`
  уничтожает после записи ту, на которую она указывает; `optional: true`
  разрешает пустые столбцы.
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

`includes(*names)` (и `preload`, который загружает так же) выполняет ещё один
запрос на ассоциацию при загрузке записей (`Comment.where(article_id: ids)` для
`has_many` или `has_one`, родителей по id для `belongs_to`; одно соединение для
[ассоциации through](#through-associations)), так что цикл по
`article.comments` или `comment.article` своих запросов не выполняет. Запись
без детей получает пустой список, а отсутствующий родитель — nil, без
дальнейших запросов. `first`, `last`, `find`, `find_by` и `find_by!`
предзагружают для загруженной ими записи, а `find_each` — для каждой пачки. У
предзагруженного `has_many` `to_a`, `each`, `first`, `last`, `size` и `empty?`
отвечают из памяти (дети в порядке id или в порядке самой ассоциации), как и
`map`, `select { }` и другие методы списка и `pluck` обычных столбцов. `count`,
`ids`, `exists?` и `sum(:stars)` по-прежнему обращаются к базе. Обращается к
ней и relation, которым отвечает метод цепочки (`where`, `order`, ...); сам
`article.comments` свои записи сохраняет. Предзагруженный ребёнок держит своего
родителя, поэтому `comment.article` запросов не выполняет.

`preload` и `includes` различаются в вычислениях, как в Rails, где `includes` тогда
соединяет таблицу: `Article.includes(:comments).pluck(:id)` вызывает ошибку, а
`Article.preload(:comments).pluck(:id)` — нет ([Агрегаты](models.md#aggregates)).

`includes` тоже соединяет ассоциацию через LEFT OUTER JOIN, когда её таблицу
называет условие в виде Hash (`Article.includes(:comments).where(comments: {
approved: true })`) или, для текста SQL, `references(:comments)`.
`eager_load(*names)` соединяет всегда. Каждая статья загружается один раз, и в её
`comments` входят все комментарии; Rails загружает здесь только подходящие. Вложенное имя предзагружается, но не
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
операторе): комментарии всех статей, затем авторы всех этих комментариев.
Уровень, где нечего загружать (нет комментариев или все родители nil), запросов
не выполняет. Второй `includes` в цепочке добавляется к первому. Имя, которое
не является ассоциацией модели на этом уровне, вызывает `ArgumentError`
(`unknown association nope for Comment`) при вызове `includes`, до любого
запроса; проверка выполняется во время работы, а не генератором
(`docs/design.md` D95). Под полиморфным `belongs_to` каждый тип родителя
добавляет один запрос, и путь должен быть ассоциацией каждого типа, названного
объявлениями `as:`. [Ассоциация through](#through-associations) вкладывается
как любая другая.

### Что хранит запись: `association(:name)`

```ruby
post.association(:comments).loaded?            # => false
post.association(:author).target = author      # post.author now answers it, without a query
post.association(:comments).target = comments
post.association(:author).reset                # the next post.author reads it again
```

Он отвечает на `loaded?`, `target`, `target=`, `reset`, `reload`, `owner` и
`reader`. `target=` ничего не сохраняет. gen читает имена из вашего кода, поэтому
пишите их явно: с переменной (`association(name)`) каждая модель получает методы
для всех своих ассоциаций.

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

`Post.new(post_params)` и `post.update(post_params)` принимают `comments_attributes` в том виде, в каком их отправляет форма (`{"0" => {...}, "1" => {...}}`, в порядке ключей), или как Array из Hash. Элемент без `id` создаёт новый комментарий; элемент с `id` обновляет этот комментарий, который должен принадлежать этому посту (иначе `Cybertrain::RecordNotFound`: `Couldn't find Comment with ID=7 for Post with ID=3`); при `allow_destroy: true` истинный `_destroy` удаляет его. `reject_if: :all_blank` пропускает новый элемент, все значения которого пусты. `valid?` поста проверяет дочерние записи и копирует их ошибки как `comments.body` (полное сообщение `Comments body can't be blank`); `save` записывает пост и дочерние записи в одной транзакции, ставит ключ каждой дочерней записи равным id поста, а при сбое оставляет новый пост новым. В правилах и колбэках дочерней записи `post` — это сохраняемый пост с его новыми значениями. Если `before_destroy` останавливает удаление комментария с пометкой `_destroy`, сохранение выбрасывает `Cybertrain::RecordNotDestroyed` и ничего не записывает; для дочерней записи `has_one` это пропускается, и она остаётся, как в Rails. Для `has_one` новый элемент заменяет текущую дочернюю запись при сохранении поста; `update_only: true` вместо этого обновляет текущую запись на месте. С заменённой поступают по `dependent:` у `has_one`, как при `post.cover = cover`; без него её ключ становится NULL, а если столбец не допускает NULL или `belongs_to` дочерней записи обязателен, сохранение выбрасывает `Cybertrain::RecordNotSaved`. Ваш собственный `comments_attributes=` вызывается, а его `super` — сгенерированный.

`permit` принимает нумерованную форму, проверяя каждый элемент по данному списку. `f.fields_for :comments` повторяет свой блок для каждого комментария (присваиваемых, иначе сохранённых; или записей, переданных вторым аргументом), называет поля `post[comments_attributes][0][body]` и добавляет скрытое поле `id` для сохранённого.

Недоступно: вложенные атрибуты у `belongs_to` или through, `reject_if:`, кроме `:all_blank`, и `limit:`.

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

- Модель таблицы — класс, который
  [читает таблицу](models.md#models-in-modules-and-table-names) (`users` -> `User`); gen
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

## Отличия от Rails

Что читается или пишется иначе, помимо того, что в разделах выше названо
недоступным (причины — в `docs/design.md` D273):

- Ассоциация не хранит записей, если их не загрузил `includes`: каждое чтение
  снова делает запрос. `article.comments.load` отвечает relation, у которого они есть,
  а следующий `article.comments` — уже новый. С `autosave: true` или вложенными
  атрибутами прочитанные объекты сохраняются.
- `delete` отвечает nil, а `<<` — relation, в том числе когда запись невалидна.
- `pluck` и `comment_ids` не учитывают построенных и ещё не сохранённых детей.
  Rails учитывает их, когда список уже загружен.
- Невалидный новый ребёнок `has_one`, невалидный новый родитель и невалидный
  ребёнок `has_many` с `validate: false` заставляют `save` ответить false.
  Rails сохраняет запись, а другую молча отбрасывает.
- `build`, `new` и `create` ассоциации принимают один Hash, а
  не их список: `list.each { |attributes| post.comments.build(attributes) }`.
- `eager_load`, `joins` и `where.missing` не дают второго имени таблице,
  которая уже есть в запросе: ассоциация модели с самой собой вызывает там
  ошибку, но работает в читателе и в `includes`.
- `inverse_of:` у `belongs_to` не действует, если у названной ассоциации другой
  ключ. Rails всё равно помещает запись в эту ассоциацию, поэтому сохранение
  родителя сохраняет и её.
- `:destroy_async`, `strict_loading:`, `query_constraints:`, колбэки ассоциации
  (`before_add:`) и блок с методами после неё отклоняются.
