---
description: "Прикреплённые файлы и форматированный текст CyberTrain в таблицах Active Storage и Action Text из Rails: has_one_attached, has_many_attached, S3, has_rich_text."
source_sha256: 6c31ad73607309396d4a3a14bd2604e78b856cae0fd818e79a1b6a2343a15d59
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
user.photos = params.nested(:user).attachables(:photos)          # a multiple: true field, at the save
user.avatar.attached?        # true
user.avatar.filename         # "me.png"
user.avatar.download         # the bytes
user.avatar.width            # 640 (and height): read from the image when it was stored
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
  `signed_id`, `url`, `metadata`, `width`, `height`, `analyzed?`,
  `variable?` и `variant` ([Варианты изображений](#image-variants)). `user.photos` отвечает на `attach`, `to_a`, `each`,
  `count`, `attached?`, `blobs` и `purge`; в шаблоне это Array вложений
  (`user.photos.size`, `.any?`, `.each`).
- `attach` требует сохранённой записи. `user.avatar = file` (или `= nil`) и
  `user.photos = [files]` ждут сохранения, которое заменяет прежние
  вложения, как в Rails. То же делают атрибуты `new`, `create`, `update` и
  `assign_attributes`: `User.create(params.require(:user).permit(:name,
  :avatar, photos: []))` прикрепляет файлы, отправленные формой (и
  подписанный id прямой загрузки), а `update(avatar: nil)` убирает файл.
  Всё, кроме файла, подписанного id, их списка или nil, — ArgumentError.
- Несколько файлов форма отправляет через `f.file_field :photos, multiple: true`
  (имя `user[photos][]`, как в Rails, после скрытого пустого поля, если не
  указано `include_hidden: false`). `params.nested(:user).attachables(:photos)`
  читает их в порядке отправки: как загруженные файлы или, с
  `direct_upload: true`, как подписанные id blob; `uploads(:photos)` читает
  только загруженные файлы. Присваивание списка заменяет вложения, и, как в
  Rails, форма, отправленная без выбранного файла, снимает их все: чтобы
  сохранить их, присваивайте только непустой список или вызывайте `attach`
  для каждого файла.
- destroy удаляет файлы записи (`dependent: false` их оставляет). Удаление
  происходит сразу, а не в задаче.
- Blob, который не держит ни одна запись (прямая загрузка, форма которой
  так и не была отправлена, открепленный файл), остаётся, пока его не
  удалят: `Cybertrain::Storage::Blob.unattached` перечисляет такие (как
  `unattached` в Rails), а `Cybertrain::Storage.purge_unattached(older_than:
  172_800)` удаляет созданные больше двух дней назад и отвечает, сколько
  удалено. Запускайте его по расписанию в config/app.rb, как это делают
  приложения Rails: `Cybertrain::Scheduler.cron("0 3 * * *", "purge
  unattached blobs") { Cybertrain::Storage.purge_unattached }`
  ([Задачи и расписание](background-and-operations.md)). Изображение
  варианта держит запись варианта, и оно не затрагивается.
- `url_for(attachment)`, `image_tag attachment` и
  `rails_blob_path(attachment)` возвращают путь Rails,
  `/rails/active_storage/blobs/redirect/<подписанный id>/<имя файла>`, который
  приложение само отдаёт из файла: прочесть его может любой, у кого есть URL,
  как и с URL Rails по умолчанию; файл, который видят лишь некоторые
  пользователи, отдаёт действие контроллера, которое их проверяет
  (`send_blob`). Файл отправляется inline, только если его байты — картинка
  PNG, JPEG, GIF или WebP, с `nosniff` и изолирующей Content-Security-Policy,
  как это делает `send_blob`.
- Файл, который отправляет само приложение (по этим путям, по пути варианта,
  через `send_blob` и по подписанным URL [отдельного origin для файлов](#files-on-an-origin-of-their-own)), имеет сильный `ETag` и `Accept-Ranges: bytes`. Запрос,
  в `If-None-Match` которого есть этот тег, получает `304`; GET с `Range` из
  одного диапазона байтов получает `206` с этими байтами, поэтому браузер
  может перематывать видео, а прерванная загрузка — продолжиться; если
  диапазон лежит за концом файла, ответ — `416`. `If-Range` проверяется по
  `ETag`. На несколько диапазонов в одном запросе отправляется весь файл. Для
  каждого `200` и `206` файл по-прежнему целиком читается в память.
- Сохраняемый тип содержимого — тот, что видно по байтам, если видно, иначе
  заявленный клиентом.
- Blob анализируется так же, как это делают анализаторы Rails: `metadata`
  содержит `{"identified":true,"width":640,"height":480,"analyzed":true}`
  для изображения PNG, JPEG, GIF или WebP и `{"identified":true,"analyzed":true}`
  для любого другого файла. Размер читается из заголовка изображения при
  сохранении файла, без libvips; ориентация EXIF у JPEG учитывается, так что
  вертикальная фотография получает размер, в котором она показывается.
  Прямая загрузка анализируется при прикреплении. `width` и `height` — это
  `metadata[:width]` и `metadata[:height]` в Rails (0, если это не
  изображение); `metadata` — текст JSON. Длительность видео и аудио и число
  страниц PDF не определяются.
- `User.with_attached_avatar` (и `with_attached_photos`, также на
  отношении: `User.where(...).with_attached_photos`) загружает вложения и
  blob всех записей одним дополнительным запросом, так что страница со
  списком пользователей и их аватарами не делает запрос на каждого. Он
  предзагружает там же, где
  [`includes`](associations.md#preloading-with-includes), а
  `includes(avatar_attachment: :blob)` не распознаётся:
  используйте `with_attached_*`. Прикрепление, присваивание или удаление
  после этого обновляют предзагруженный список; `reload` его сбрасывает.
- Нет (пока): отдельного сервиса для вложения
  (`service:` отклоняется; все blob хранит один сервис). Подписанные id — свои
  у фреймворка, не Rails (URL, созданный Rails, здесь не распознаётся). У
  миграции нет внешнего ключа на `blob_id`; созданный Rails остаётся.
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments)
  остаётся: он пишет пять столбцов в таблицу модели и код, которым владеет
  приложение. Файлы, на которые записи больше не ссылаются, удаляет
  `Cybertrain::BlobStore.purge_orphans`
  ([Файлы, на которые не ссылается ни одна запись](advanced-tutorial.md#files-no-record-refers-to)).

## Варианты изображений

```erb
<%= image_tag user.avatar.variant(resize_to_limit: [100, 100]) %>
<%= image_tag user.avatar.variant(resize_to_fill: [64, 64], format: "webp"), alt: "" %>
```

```ruby
thumb = user.avatar.variant(resize_to_limit: [300, 0]) # 0 (nil in a template): no bound on that side
thumb.url        # "/rails/active_storage/representations/redirect/<signed id>/limit-300x0--<hmac>/me.png"
thumb.processed  # makes it now (otherwise the first request does)
thumb.download   # the variant's bytes
```

Вариант — это копия прикреплённого изображения другого размера. Её делает
[libvips](https://www.libvips.org/) при первом запросе её URL и хранит как
отдельный blob, записанный, как это делает Rails, в таблицу Rails
`active_storage_variant_records` с вложением `image`. Следующие запросы
отдают этот blob; удаление (`purge`) оригинала удаляет и его варианты.

- Опции называются как в image_processing у Rails: `resize_to_limit:
  [w, h]` (уменьшить, чтобы поместилось, никогда не увеличивать),
  `resize_to_fit:` (вписать, увеличивая меньшее изображение),
  `resize_to_fill:` (покрыть размер и обрезать по центру) — одна на вариант,
  и `format:` (`"png"`, `"jpg"`, `"webp"` или `"gif"`; иначе формат
  оригинала). Размеры — до 10000.
- libvips нужна только там, где делаются варианты, и только сама
  библиотека: `apt install libvips42t64` (Debian, Ubuntu), `brew install
  vips` (macOS). Без неё приложение собирается и работает; создание
  варианта тогда выбрасывает `Cybertrain::Storage::Error` с объяснением.
  `Cybertrain::Storage.libvips = "/opt/vips/lib/libvips.so.42"` в
  config/app.rb указывает на копию в другом месте. Бинарный файл для Linux, собранный
  командой `cybertrain build --static`, не может загрузить libvips и поэтому
  не создаёт вариантов
  ([Статические бинарные файлы](how-it-works.md#static-binaries)).
- Вариант можно сделать только из PNG, JPEG, GIF или WebP (`variable?`);
  для остального `variant` выбрасывает исключение, а его URL отвечает 404.
  Оригинал больше `Cybertrain::Storage.variant_max_pixels` (40 миллионов
  пикселей) отклоняется до декодирования. Ориентация из EXIF применяется,
  а метаданные отбрасываются, так что координаты снимка не попадают в
  вариант.
- URL — путь representation из Rails; ключ вариации подписан, поэтому
  клиент может запросить только те размеры, которые используют ваши
  страницы. Вариант отдаётся так же, как оригинал (с S3 — редиректом в
  бакет).
- Нет: именованных вариантов (`has_one_attached :avatar do |a| ...`;
  то же делает метод модели, вызывающий `variant`), `preview` для PDF и
  видео, преобразований, кроме трёх изменений размера и формата.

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

### Прямые загрузки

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
# контроллер: в поле подписанный id blob (или файл, если JavaScript выключен)
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

Когда прямые загрузки включены, собственный JavaScript Rails `@rails/activestorage` отправляет выбранный файл в хранилище до отправки формы, и форма несёт только подписанный id нового blob. Конечные точки те же, что в Rails:

- `POST /rails/active_storage/direct_uploads` принимает имя, тип, размер и MD5 файла, создаёт строку blob и отвечает её JSON с `signed_id` и адресом, куда отправить байты. Она работает после сессии и проверки CSRF, поэтому запросу нужен токен страницы, который JavaScript берёт из `csrf_meta_tags`. Описание без имени файла, с размером, который не является целым числом или больше `Cybertrain::Storage.direct_upload_max_bytes` (100 МиБ), или с контрольной суммой, которая не является MD5, отклоняется с 422.
- С дисковым сервисом байты отправляются PUT в приложение на `/rails/active_storage/disk/<token>`, где токен подписан для этого blob и истекает через пять минут. Тело должно иметь размер, MD5 и Content-Type из описания blob (иначе 422) и укладываться в `c.max_body_bytes` (или в значение из `c.body_limits` для этого пути). Сохранённым типом содержимого становится тот, который показывают байты, как при загрузке через форму.
- С `S3Service` браузер делает PUT в бакет по предподписанному URL (действует `url_expires_in:`), который подписывает длину, MD5 и тип, так что бакет принимает только эти байты. Бакету нужно правило CORS, разрешающее PUT с origin приложения с заголовками `Content-Type` и `Content-MD5`.
- `params.attachable(:avatar)` возвращает загруженный файл или файл, который указывает на blob по подписанному id из формы; сохранение прикрепляет его без копирования байтов. Подписанный id, который не проходит проверку, вызывает `Cybertrain::Storage::Error` при сохранении. Если он отправлен обратно без изменений (форма редактирования), уже прикреплённый blob остаётся.
- В отличие от Rails, где маршрут есть всегда, конечные точки по умолчанию выключены: после включения любой, кто может открыть форму, может создавать blob. Blob, чья форма так и не была отправлена, остаётся неприкреплённым, пока его не удалят ([Прикреплённые файлы](#attached-files) показывают `Cybertrain::Storage.purge_unattached`).

## Отдельный origin для файлов

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.files_origin = "https://files.example-usercontent.com" if c.production?
end
```

Файлы, загруженные пользователями, можно отдавать со второго имени хоста того
же приложения. Браузер разделяет origin, поэтому файл, который всё же
удалось бы выполнить как страницу, не найдёт там ни cookie сессии, ни страниц
приложения. Задайте `c.files_origin` или `CYBERTRAIN_FILES_ORIGIN` как
`https://host` или `https://host:port`; без этого ничего не меняется.

- `url_for(user.avatar)` и URL вариантов остаются прежними, на origin
  приложения. Приложение отвечает на них 302 на
  `<origin файлов>/rails/active_storage/disk/<токен>/<имя файла>`: этот URL
  подписан для данного файла и действует пять минут; истёкший или изменённый
  даёт 404. До тех пор он открывает файл любому, у кого он есть. Пути
  `/proxy/` по-прежнему отправляют байты из приложения.
- На имени хоста для файлов приложение отвечает на GET и HEAD этих URL и пути
  проверки здоровья, а на всё остальное — 404: ни страниц, ни статических
  файлов, ни сессии. На других именах хоста подписанные URL не отвечают. В
  логе запросов их токен записывается как `[FILTERED]`.
- Заголовки файла те же, что и без origin: тип определяется по байтам, inline
  показываются только PNG, JPEG, GIF и WebP, с `nosniff` и изолирующей
  Content-Security-Policy.
- `<img>` и ссылки работают на страницах приложения без изменений.
  Приложение со своей
  [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts)
  добавляет этот origin в `img-src` (`p.img_src :self,
  "https://files.example-usercontent.com"`). Заголовки CORS не отправляются,
  поэтому скрипт на странице не может прочитать файл.
- Файлы в S3-совместимом бакете и так отдаются с origin бакета, а прямая
  загрузка по-прежнему отправляется PUT в приложение: эта настройка их не
  касается.

Вложение из пяти столбцов, которое создаёт
[`cybertrain generate attachment`](advanced-tutorial.md#attachments), отдаёт
файл через `send_blob`. Чтобы отдавать его с origin для файлов, замените этот
вызов на `redirect_to_blob`:

```ruby
# app/controllers/articles_controller.rb
def cover
  redirect_to_blob @article.cover_key, filename: @article.cover_filename, content_type: @article.cover_content_type
end
```

Кому виден файл, по-прежнему решает действие, а затем перенаправляет на
подписанный URL. Без `files_origin` оно отправляет файл само, как `send_blob`,
а ключ без файла в обоих случаях даёт 404, так что вызов работает и в
разработке.

При развёртывании направьте второе имя хоста на тот же сервер, с собственным
сертификатом, и передавайте его запросы приложению с неизменённым заголовком
`Host`:

```text
# Caddyfile
app.example.com, files.example-usercontent.com {
  reverse_proxy 127.0.0.1:3000
}
```

- Используйте домен, зарегистрированный отдельно от домена приложения
  (`example-usercontent.com`), а не его поддомен: поддомен — другой origin, но
  тот же сайт, и страница на нём может устанавливать cookies для
  родительского домена.
- Приложение читает имя хоста только из `Host`, никогда из
  `X-Forwarded-Host`; Caddy его сохраняет, для nginx нужен
  `proxy_set_header Host $host`. Если прокси сам отдаёт `public/`, не делайте
  этого для имени хоста файлов.
- В `CYBERTRAIN_HOSTS` имя хоста файлов указывать не нужно и нельзя: запуск
  отклоняет origin на одном из собственных имён хоста приложения. С
  `force_ssl` origin должен быть `https`, а запросы к нему по http
  перенаправляются, как и любые другие.
- Чтобы попробовать в разработке, задайте
  `CYBERTRAIN_FILES_ORIGIN=http://127.0.0.1:3000` и откройте приложение по
  адресу `http://localhost:3000`. `cybertrain test` оставляет настройку
  пустой, если `config/app.rb` её не присваивает.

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
