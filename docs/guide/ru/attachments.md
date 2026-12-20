---
description: "Прикреплённые файлы и форматированный текст CyberTrain в таблицах Active Storage и Action Text из Rails: has_one_attached, has_many_attached, S3, has_rich_text."
source_sha256: fb64185f1c0f2662844bdf8dbf39160403b04a1c493443448a2f1e1acabf9fe1
---
# Прикреплённые файлы и форматированный текст

Файлы и форматированный текст, хранимые рядом со строками модели, в таблицах, которые используют Active Storage и Action Text из Rails: `has_one_attached` и `has_many_attached` на диске или в S3-совместимом бакете и `has_rich_text` с редактором Trix. Загрузка файла, написанная кодом самого приложения (пять столбцов и методы вокруг них), описана в шаге продвинутого учебника [Добавляем обложку](advanced-tutorial.md#attachments).

## Прикреплённые файлы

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

`has_one_attached` и `has_many_attached` хранят файлы в собственных
таблицах Rails, `active_storage_blobs` и `active_storage_attachments`, а на
диске так, как их раскладывает дисковый сервис Rails: под `c.storage_root`
из config/app.rb (`storage` по умолчанию; `tmp/test_storage` в
`cybertrain test`), по пути `<key[0,2]>/<key[2,2]>/<key>`, с 28-символьными
ключами и контрольными суммами MD5, как у Rails. База данных и каталог
`storage/`, взятые у приложения Rails ([Как перенять базу данных, созданную
Rails](models.md#taking-over-a-database-rails-created)), сохраняют свои файлы.

- `user.avatar` — это `Cybertrain::Storage::Attachment`: `attached?`,
  `attach`, `detach` (blob остаётся), `purge`, `filename`,
  `content_type`, `byte_size`, `checksum`, `key`, `download`, `blob`,
  `signed_id`, `url`. `user.photos` отвечает на `attach`, `to_a`, `each`,
  `count`, `attached?`, `blobs` и `purge`; в шаблоне это Array вложений
  (`user.photos.size`, `.any?`, `.each`).
- `attach` требует сохранённой записи. `user.avatar = file` (или `= nil`) и
  `user.photos = [files]` ждут сохранения, которое заменяет прежние
  вложения, как в Rails; `User.new(avatar: file)` не читается.
- destroy удаляет файлы записи (`dependent: false` их оставляет). Удаление
  происходит сразу, а не в задаче.
- `url_for(attachment)`, `image_tag attachment` и
  `rails_blob_path(attachment)` возвращают путь Rails,
  `/rails/active_storage/blobs/redirect/<подписанный id>/<имя файла>`, который
  приложение само отдаёт из файла: прочесть его может любой, у кого есть URL,
  как и с URL Rails по умолчанию; файл, который видят лишь некоторые
  пользователи, отдаёт действие контроллера, которое их проверяет
  (`send_blob`). Файл отправляется inline, только если его байты — картинка
  PNG, JPEG, GIF или WebP, с `nosniff` и изолирующей Content-Security-Policy,
  как это делает `send_blob`.
- Сохраняемый тип содержимого — тот, что видно по байтам, если видно, иначе
  заявленный клиентом.
- Нет (пока): вариантов и анализа (`metadata` содержит
  `{"identified":true}`), прямых загрузок, отдельного сервиса для вложения
  (`service:` отклоняется; все blob хранит один сервис), предзагрузки `with_attached_*`, присваивания
  вложения через атрибуты `new` или `update` и файловых полей
  `multiple: true` (форма отправляет один файл на поле). Подписанные id — свои
  у фреймворка, не Rails (URL, созданный Rails, здесь не распознаётся). У
  миграции нет внешнего ключа на `blob_id`; созданный Rails остаётся.
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments)
  остаётся: он пишет пять столбцов в таблицу модели и код, которым владеет
  приложение.

## S3-совместимое хранилище

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

Тогда blob сохраняются не на диск, а в S3-совместимый бакет (AWS S3, R2,
MinIO); в моделях, представлениях и таблицах больше ничего не меняется.
Ключи задаются `access_key_id:` и `secret_access_key:`, а без них берутся
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` (и `AWS_SESSION_TOKEN`). Объект
называется только ключом blob, как в S3-сервисе Rails, а новые blob
записываются с именем сервиса `"amazon"` (`service_name:` меняет его), так
что бакет и база данных, записанные Rails, читаются как есть.

- Запросы подписываются Signature Version 4 и идут через
  [`Cybertrain::HttpClient`](external-services.md), поэтому каждое ожидание
  ограничено, а частный адрес отклоняется, если не включён
  `c.http_allow_private`. Загрузка отправляет Content-MD5, так что хранилище
  отклоняет байты, изменённые по дороге.
- `url_for(user.avatar)` по-прежнему даёт путь перенаправления Rails;
  приложение отвечает на него 302 на подписанный GET, действующий
  `url_expires_in:` секунд (300), тип и disposition которого отдаёт
  хранилище. Файл затем отдаётся с источника бакета. Путь `/proxy/`
  отправляет байты через приложение, как режим прокси в Rails.
- Статус, которым S3 отказывает, поднимает `Cybertrain::Storage::Error`
  (операция, статус и код ошибки S3); сбой сети поднимает
  `Cybertrain::HttpClient::Error`. Загруженный файл держится в памяти, до
  `max_body:` (100 МиБ).
- Нет: `config/storage.yml` из Rails (сервис задаётся на Ruby в
  config/app.rb), зеркал и публичных (неподписанных) URL.

## Форматированный текст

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

`has_rich_text` хранит HTML в собственной таблице Rails,
`action_text_rich_texts` (одна строка на запись и имя), так что база данных,
записанная Action Text в Rails, читается как есть ([Перенос базы данных,
созданной Rails](models.md#taking-over-a-database-rails-created)).

- `article.content` — это `Cybertrain::RichText`, читаемый при первом
  обращении. Он присваивается через `content=` или через `new`, `update` и
  `assign_attributes` и записывается после собственной строки записи при её
  сохранении (не при неудачной валидации). Удаление записи удаляет строки.
- `<%= article.content %>` выводит тело, очищенное по списку разрешённого
  Action Text (безопасный список тегов и атрибутов Rails плюс `figure` и
  `figcaption`), внутри разметки Rails `<div class="trix-content">`, и
  ничего для пустого тела. HTML хранится так, как его прислал браузер, и
  очищается при каждом показе.
- `f.rich_text_area` (или `f.rich_textarea`) пишет пару Action Text:
  скрытое поле с сохранённым HTML и привязанный к нему `<trix-editor>`.
  Фреймворк не поставляет JavaScript; Trix берётся из import map
  ([Import map](assets.md#the-import-map)), а его таблицу стилей
  (`trix/dist/trix.css`) добавляет приложение.
- Нет (пока): встроенных вложений (картинкам, вставленным в редактор,
  нужны прямые загрузки, поэтому `@rails/actiontext` не подключается),
  `encrypted: true`, `store_if_blank: false`, предзагрузки
  `with_rich_text_*` и `to_trix_html`. `to_plain_text` превращает концы
  блоков и `<br>` в переводы строк и декодирует распространённые ссылки на
  символы; результат близок к Rails, но не тот же.
