---
description: "CyberTrain's attached files and rich text on Rails' Active Storage and Action Text tables: has_one_attached, has_many_attached, S3 storage, has_rich_text."
---
# Attached files and rich text

Files and formatted text kept beside a model's rows, in the tables Rails' Active Storage and Action Text use: `has_one_attached` and `has_many_attached`, on the disk or in an S3-compatible bucket, and `has_rich_text` with the Trix editor. A file upload written as the application's own code, five columns and the methods around them, is the advanced tutorial's [Add a cover image](advanced-tutorial.md#attachments).

## Attached files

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

`has_one_attached` and `has_many_attached` keep their files in Rails'
own tables, `active_storage_blobs` and `active_storage_attachments`, and on
disk as Rails' disk service lays them out: under
`c.storage_root` of config/app.rb (`storage` by default; `tmp/test_storage` in
`cybertrain test`), at `<key[0,2]>/<key[2,2]>/<key>`, with Rails' 28-character
keys and MD5 checksums. A database and a `storage/` directory taken over from
a Rails application ([Taking over a database Rails
created](models.md#taking-over-a-database-rails-created)) keep their files.

- `user.avatar` is a `Cybertrain::Storage::Attachment`: `attached?`,
  `attach`, `detach` (the blob stays), `purge`, `filename`,
  `content_type`, `byte_size`, `checksum`, `key`, `download`, `blob`,
  `signed_id`, `url`, `metadata`, `width`, `height`, `analyzed?`,
  `variable?` and `variant` ([Image variants](#image-variants)). `user.photos` answers `attach`, `to_a`, `each`,
  `count`, `attached?`, `blobs` and `purge`; in a template it is an Array
  of attachments (`user.photos.size`, `.any?`, `.each`).
- `attach` needs a saved record. `user.avatar = file` (or `= nil`) and
  `user.photos = [files]` wait for the save, which replaces what was
  attached, as in Rails. So do the attributes of `new`, `create`, `update`
  and `assign_attributes`: `User.create(params.require(:user).permit(:name,
  :avatar, photos: []))` attaches the files the form sent (a direct
  upload's signed id too), and `update(avatar: nil)` removes the file.
  Anything but a file, a signed id, a list of them or nil is an
  ArgumentError.
- A form sends several files with `f.file_field :photos, multiple: true`
  (Rails' `user[photos][]`, after a hidden empty input unless
  `include_hidden: false`). `params.nested(:user).attachables(:photos)`
  reads them in the order sent, as uploaded files or, with
  `direct_upload: true`, as the blobs' signed ids; `uploads(:photos)` reads
  the uploaded files alone. Assigning the list replaces the attached files,
  and, as in Rails, a form sent with no file chosen detaches them all: to
  keep them, assign only a list that is not empty, or `attach` each file.
- A destroy purges the record's files (`dependent: false` keeps them).
  The purge is immediate, not a job.
- A blob no record holds (a direct upload whose form was never sent, a
  detached file) stays until it is purged:
  `Cybertrain::Storage::Blob.unattached` lists them (Rails' `unattached`),
  and `Cybertrain::Storage.purge_unattached(older_than: 172_800)` purges
  those created more than two days ago and answers how many. Schedule it in
  config/app.rb, as Rails applications schedule theirs:
  `Cybertrain::Scheduler.cron("0 3 * * *", "purge unattached blobs") {
  Cybertrain::Storage.purge_unattached }`
  ([Jobs and scheduled tasks](background-and-operations.md)). A variant's
  image is held by its variant record and is not touched.
- `url_for(attachment)`, `image_tag attachment` and
  `rails_blob_path(attachment)` answer Rails' path,
  `/rails/active_storage/blobs/redirect/<signed id>/<filename>`, which the
  application serves itself from the file: anyone with the URL can read it,
  as with Rails' default URLs; a file only some users may see is served by
  a controller action that checks them (`send_blob`). The file is sent
  inline only when its bytes are a PNG, JPEG, GIF or WebP image, with
  `nosniff` and a sandboxing Content-Security-Policy, as `send_blob` sends.
- A file the application sends (these paths, a variant's, `send_blob`, and
  the signed URLs of a [files origin](#files-on-an-origin-of-their-own)) has a
  strong `ETag` and `Accept-Ranges: bytes`. A request whose
  `If-None-Match` lists the tag gets a `304`; a GET with a `Range` of one
  byte range gets a `206` with those bytes, so a browser can seek in a video
  and a stopped download can resume, and a `416` when the range lies past
  the end. `If-Range` is honoured with the `ETag`. Several ranges in one
  request get the whole file. The file is still read whole into memory for
  each `200` or `206`.
- The stored content type is the one the bytes show when they show one,
  else the client's.
- A blob is analyzed as Rails' analyzers do: `metadata` holds
  `{"identified":true,"width":640,"height":480,"analyzed":true}` for a PNG,
  JPEG, GIF or WebP image and `{"identified":true,"analyzed":true}` for any
  other file. The size is read from the image's header when the file is
  stored, without libvips; a JPEG's EXIF orientation is applied, so a
  portrait photo is reported as shown. A direct upload is analyzed when it
  is attached. `width` and `height` are Rails' `metadata[:width]` and
  `metadata[:height]` (0 when not an image); `metadata` is the JSON text.
  Videos, audio and PDFs get no duration or page count.
- `User.with_attached_avatar` (and `with_attached_photos`, on a relation
  too: `User.where(...).with_attached_photos`) loads the attachments and
  blobs of every record in one more query, so a page listing users with
  their avatars does not query once per user. It preloads where an
  `includes` does (`to_a`, `each`), not in `first` or `find`, and
  `includes(avatar_attachment: :blob)` is not read: use `with_attached_*`.
  Attaching, assigning or purging afterwards updates the preloaded list;
  `reload` drops it.
- Not offered (yet): a service per attachment
  (`service:` is refused; one service holds every blob). Signed ids are this
  framework's, not Rails' (a URL Rails made does not resolve here). The
  migration has no foreign key on `blob_id`; one Rails created stays.
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments)
  stays: it writes five columns on the model's table and code the
  application owns. `Cybertrain::BlobStore.purge_orphans` removes the files
  its records no longer refer to ([Files no record refers
  to](advanced-tutorial.md#files-no-record-refers-to)).

## Image variants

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

A variant is a resized copy of an attached image, made by
[libvips](https://www.libvips.org/) the first time its URL is requested and
kept as a blob of its own, recorded in Rails' `active_storage_variant_records`
table with its `image` attachment, as Rails records it. Later requests
serve that blob; purging the original purges its variants.

- The options are Rails' image_processing names: `resize_to_limit:
  [w, h]` (shrink to fit inside, never enlarge), `resize_to_fit:` (fit
  inside, enlarging a smaller image), `resize_to_fill:` (cover the size,
  then crop at the centre), one of them per variant, and `format:`
  (`"png"`, `"jpg"`, `"webp"` or `"gif"`; the original's otherwise). Sizes
  go up to 10000.
- libvips is needed only where variants are processed, and only the
  library: `apt install libvips42t64` (Debian, Ubuntu), `brew install vips`
  (macOS). The application builds and runs without it; processing a variant
  then raises `Cybertrain::Storage::Error` saying so.
  `Cybertrain::Storage.libvips = "/opt/vips/lib/libvips.so.42"` in
  config/app.rb points at a copy elsewhere. A binary for Linux built with
  `cybertrain build --static` cannot load libvips, so it makes no variants
  ([Static binaries](how-it-works.md#static-binaries)).
- Only a PNG, JPEG, GIF or WebP original is variable (`variable?`);
  `variant` raises for anything else, and the URL of one is a 404. An
  original over `Cybertrain::Storage.variant_max_pixels` (40 million) is
  refused before it is decoded. The EXIF orientation is applied and the
  metadata dropped, so a photo's location does not reach the variant.
- The URL is Rails' representation path; its variation key is signed, so
  a client can ask only for the sizes your pages ask for. The variant is
  served like its original (a redirect to the bucket with S3).
- Not offered: named variants (`has_one_attached :avatar do |a| ...`;
  a model method that calls `variant` does the same), `preview` of PDFs
  and videos, transformations besides the three resizes and the format.

## S3-compatible storage

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

Blobs then go to an S3-compatible bucket (AWS S3, R2, MinIO) instead of
the disk; nothing else in the models, views or tables changes. The keys
are `access_key_id:` and `secret_access_key:`, or `AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY` (and `AWS_SESSION_TOKEN`) when not given. An object
is named by the blob's key alone, as Rails' S3 service names it, and new
blobs are written with the service name `"amazon"` (`service_name:`
changes it), so a bucket and a database Rails wrote are read as they are.

- The requests are signed with Signature Version 4 and go through
  [`Cybertrain::HttpClient`](external-services.md), so every wait is bounded and
  a private address is refused unless `c.http_allow_private` is on. An
  upload sends Content-MD5, so the store refuses bytes changed on the way.
- `url_for(user.avatar)` still gives Rails' redirect path; the application
  answers it with a 302 to a presigned GET good for `url_expires_in:`
  seconds (300), whose type and disposition the store sends. The file is
  then served from the bucket's origin. The `/proxy/` path sends the bytes
  through the application, as Rails' proxy mode does.
- A status S3 refuses raises `Cybertrain::Storage::Error` (the operation,
  the status and S3's error code); a network failure raises
  `Cybertrain::HttpClient::Error`. A download is held in memory, up to
  `max_body:` (100 MiB).
- Not offered: Rails' `config/storage.yml` (the service is Ruby in
  config/app.rb), mirrors, and public (unsigned) URLs.

### Direct uploads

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
# the controller: the field holds the blob's signed id, or a file when JavaScript is off
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

With direct uploads on, Rails' own `@rails/activestorage` JavaScript sends
the chosen file to storage before the form is submitted, and the form
carries only the new blob's signed id. The endpoints are Rails':

- `POST /rails/active_storage/direct_uploads` takes the file's name, type,
  size and MD5, creates the blob row and answers its JSON with
  `signed_id` and where to send the bytes. It runs after the session and
  the CSRF check, so the request needs the page's token, which the
  JavaScript sends from `csrf_meta_tags`. A description without a
  filename, with a size that is not a whole number or over
  `Cybertrain::Storage.direct_upload_max_bytes` (100 MiB), or with a
  checksum that is not an MD5 is refused with 422.
- With the disk service the bytes are PUT to the application at
  `/rails/active_storage/disk/<token>`, a token signed for that blob that
  expires after five minutes. The body must have the size, MD5 and
  Content-Type the blob was described with (422 otherwise), and must fit in
  `c.max_body_bytes` (or the path's entry in `c.body_limits`). The stored
  content type becomes the one the bytes show, as for a form upload.
- With `S3Service` the browser PUTs to the bucket with a presigned URL
  (good for `url_expires_in:`) that signs the length, MD5 and type, so the
  bucket takes only those bytes. The bucket needs a CORS rule that allows
  PUT from the application's origin with the `Content-Type` and
  `Content-MD5` headers.
- `params.attachable(:avatar)` answers the uploaded file, or a file that
  names the blob by the signed id the form sent; the save attaches it
  without copying the bytes. A signed id that does not verify raises
  `Cybertrain::Storage::Error` at the save. Sent back unchanged (an edit
  form), the blob already attached stays.
- The endpoints are off by default, unlike Rails, where the route is always
  there: once on, anyone who can load a form can create blobs. A blob whose
  form is never submitted stays unattached until it is purged ([Attached
  files](#attached-files) shows `Cybertrain::Storage.purge_unattached`).

## Files on an origin of their own

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.files_origin = "https://files.example-usercontent.com" if c.production?
end
```

Files that users uploaded can be served from a second hostname of the same
application. A browser keeps origins apart, so a file it were ever made to
run as a page would find no session cookie and none of the application's
pages there. Set `c.files_origin`, or `CYBERTRAIN_FILES_ORIGIN`, to
`https://host` or `https://host:port`; without it nothing changes.

- `url_for(user.avatar)` and the variants' URLs stay as they are, on the
  application's origin. The application answers them with a 302 to
  `<files origin>/rails/active_storage/disk/<token>/<filename>`, a URL signed
  for that file and good for five minutes; an expired or changed one is a 404.
  Until then it opens the file for anyone who holds it. The `/proxy/` paths
  still send the bytes from the application.
- On the files hostname the application answers a GET or HEAD of those URLs
  and of the health path, and 404 for everything else: no pages, no static
  files, no session. The signed URLs answer on no other hostname. The request
  log writes their token as `[FILTERED]`.
- The file has the headers it has without an origin: its type is decided from
  its bytes, only a PNG, JPEG, GIF or WebP is shown inline, with `nosniff` and
  a sandboxing Content-Security-Policy.
- `<img>` and links work from the application's pages as they are. An
  application with its own
  [Content Security Policy](requests.md#content-security-policy-force_ssl-and-hosts)
  adds the origin to `img-src` (`p.img_src :self,
  "https://files.example-usercontent.com"`). No CORS header is sent, so a
  script on the page cannot read the file.
- Files in an S3-compatible bucket already come from the bucket's origin, and
  a direct upload is still PUT to the application: neither uses this setting.

The five-column attachment of
[`cybertrain generate attachment`](advanced-tutorial.md#attachments) sends its
file with `send_blob`. To serve it from the files origin, change that call to
`redirect_to_blob`:

```ruby
# app/controllers/articles_controller.rb
def cover
  redirect_to_blob @article.cover_key, filename: @article.cover_filename, content_type: @article.cover_content_type
end
```

The action still decides who may see the file, then redirects to a signed URL.
Without `files_origin` it sends the file itself, as `send_blob` does, and a key
with no file is a 404 either way, so the call works in development too.

To deploy it, point the second hostname at the same server, with a certificate
of its own, and pass its requests to the application with the `Host` header
unchanged:

```text
# Caddyfile
app.example.com, files.example-usercontent.com {
  reverse_proxy 127.0.0.1:3000
}
```

- Use a domain registered apart from the application's
  (`example-usercontent.com`), not a subdomain of it: a subdomain is another
  origin, but the same site, and a page there can set cookies for the parent
  domain.
- The application reads the hostname from `Host` only, never from
  `X-Forwarded-Host`; Caddy keeps it, nginx needs `proxy_set_header Host $host`.
  If the proxy serves `public/` itself, leave that out for the files hostname.
- `CYBERTRAIN_HOSTS` need not list the files hostname, and must not: boot
  refuses an origin on one of the application's own hostnames. With
  `force_ssl` the origin must be `https`, and plain http requests to it are
  redirected as any other.
- To try it in development, set `CYBERTRAIN_FILES_ORIGIN=http://127.0.0.1:3000`
  and open the application at `http://localhost:3000`. `cybertrain test`
  leaves it unset unless `config/app.rb` assigns it.

## Rich text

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

`has_rich_text` keeps the HTML in Rails' own table,
`action_text_rich_texts` (one row per record and name), so a database Rails'
Action Text wrote is read as it is ([Taking over a database Rails
created](models.md#taking-over-a-database-rails-created)).

- `article.content` is a `Cybertrain::RichText`, read on first use. It is
  assigned with `content=` or through `new`, `update` and
  `assign_attributes`, and written after the record's own row when the
  record saves (not when validation fails). A destroy deletes the rows.
- `<%= article.content %>` prints the body sanitized with Action Text's
  allowlist (Rails' safe list of tags and attributes plus `figure` and
  `figcaption`) inside Rails' `<div class="trix-content">` layout, and
  nothing for a blank body. The HTML is stored as the browser sent it and
  sanitized every time it is shown.
- `f.rich_text_area` (or `f.rich_textarea`) writes Action Text's pair: a
  hidden input holding the stored HTML and a `<trix-editor>` bound to it.
  No JavaScript ships with the framework; Trix comes from the import map
  ([The import map](assets.md#the-import-map)), and its stylesheet
  (`trix/dist/trix.css`) is the application's to add.
- Not offered (yet): embedded attachments (images pasted into the editor
  need direct uploads; `@rails/actiontext` is therefore not pinned),
  `encrypted: true`, `store_if_blank: false`, `with_rich_text_*`
  preloading, and `to_trix_html`. `to_plain_text` turns block ends and
  `<br>` into line breaks and decodes the common character references; it
  is close to Rails', not the same.
