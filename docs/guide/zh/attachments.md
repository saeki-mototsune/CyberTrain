---
description: "CyberTrain 的附加文件与富文本，使用 Rails 的 Active Storage 和 Action Text 表：has_one_attached、S3 兼容存储、has_rich_text。"
source_sha256: 6c31ad73607309396d4a3a14bd2604e78b856cae0fd818e79a1b6a2343a15d59
---
# 附加文件与富文本

保存在模型记录旁边的文件和带格式文本，使用 Rails 的 Active Storage 与 Action Text 所用的表：存放在磁盘或 S3 兼容存储桶中的 `has_one_attached` 和 `has_many_attached`，以及配合 Trix 编辑器的 `has_rich_text`。以应用自己的代码（五个列及其相关方法）实现的文件上传，见进阶教程的[添加封面图片](advanced-tutorial.md#attachments)。

## 附加文件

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

`has_one_attached` 和 `has_many_attached` 把文件记录在 Rails 自己的表 `active_storage_blobs` 和 `active_storage_attachments` 中，并按 Rails 磁盘服务的布局存放在磁盘上：在 config/app.rb 的 `c.storage_root`（默认 `storage`；`cybertrain test` 中为 `tmp/test_storage`）下的 `<key[0,2]>/<key[2,2]>/<key>`，使用 Rails 的 28 字符键和 MD5 校验和。从 Rails 应用接手的数据库和 `storage/` 目录（[接手 Rails 创建的数据库](models.md#taking-over-a-database-rails-created)）会保留它们的文件。

- `user.avatar` 是一个 `Cybertrain::Storage::Attachment`：`attached?`、`attach`、`detach`（blob 保留）、`purge`、`filename`、`content_type`、`byte_size`、`checksum`、`key`、`download`、`blob`、`signed_id`、`url`、`metadata`、`width`、`height`、`analyzed?`、`variable?` 和 `variant`（[图片变体](#image-variants)）。`user.photos` 响应 `attach`、`to_a`、`each`、`count`、`attached?`、`blobs` 和 `purge`；在模板中它是附件的 Array（`user.photos.size`、`.any?`、`.each`）。
- `attach` 需要已保存的记录。`user.avatar = file`（或 `= nil`）和 `user.photos = [files]` 等到保存时才生效，并像 Rails 一样替换原有的附件；`new`、`create`、`update` 和 `assign_attributes` 的属性也一样：`User.create(params.require(:user).permit(:name, :avatar, photos: []))` 会附加表单发送的文件（直接上传的签名 id 也可以），`update(avatar: nil)` 会移除文件。文件、签名 id、它们的列表或 nil 之外的值会引发 ArgumentError。
- 表单用 `f.file_field :photos, multiple: true` 发送多个文件（与 Rails 相同的 `user[photos][]` 名称，除非 `include_hidden: false`，前面先写一个空的隐藏输入框）。`params.nested(:user).attachables(:photos)` 按发送顺序读取它们：上传的文件，或在 `direct_upload: true` 时为 blob 的签名 id；`uploads(:photos)` 只读取上传的文件。赋值该列表会替换已附加的文件，并且与 Rails 一样，未选择文件就提交的表单会移除全部附件：要保留它们，只在列表非空时赋值，或逐个 `attach`。
- destroy 会清除记录的文件（`dependent: false` 保留它们）。清除是立即进行的，不是作业。
- 没有记录持有的 blob（表单从未提交的直接上传、被 detach 的文件）会一直保留到被清除。`Cybertrain::Storage::Blob.unattached` 列出它们（Rails 的 `unattached`），`Cybertrain::Storage.purge_unattached(older_than: 172_800)` 清除创建超过两天的 blob 并返回清除的数量。像 Rails 应用那样在 config/app.rb 中定时运行它：`Cybertrain::Scheduler.cron("0 3 * * *", "purge unattached blobs") { Cybertrain::Storage.purge_unattached }`（[作业与定时任务](background-and-operations.md)）。变体的图片由其变体记录持有，不会被清除。
- `url_for(attachment)`、`image_tag attachment` 和 `rails_blob_path(attachment)` 返回 Rails 的路径 `/rails/active_storage/blobs/redirect/<签名 id>/<文件名>`，由应用自己从文件提供：和 Rails 的默认 URL 一样，持有 URL 的任何人都能读取；只给部分用户看的文件，请由检查用户的控制器动作（`send_blob`）提供。只有当字节是 PNG、JPEG、GIF 或 WebP 图片时才内联发送，并像 `send_blob` 一样带上 `nosniff` 和沙箱化的 Content-Security-Policy。
- 应用自己发送的文件（这些路径、变体的路径、`send_blob` 以及[文件专用的源](#files-on-an-origin-of-their-own)的签名 URL）带有强 `ETag` 和 `Accept-Ranges: bytes`。`If-None-Match` 列出该标签的请求得到 `304`；带有单个字节范围 `Range` 的 GET 得到只含这些字节的 `206`，因此浏览器可以在视频中跳转，中断的下载也可以续传；范围超出文件末尾时为 `416`。`If-Range` 按 `ETag` 判断。一个请求中有多个范围时返回整个文件。每次 `200` 或 `206` 仍会把整个文件读入内存。
- 保存的内容类型是字节显示出的类型，若无法判断则取客户端声明的类型。
- blob 会像 Rails 的分析器那样被分析：PNG、JPEG、GIF 或 WebP 图片的 `metadata` 为 `{"identified":true,"width":640,"height":480,"analyzed":true}`，其他文件为 `{"identified":true,"analyzed":true}`。尺寸在保存文件时从图片头部读取，不需要 libvips；JPEG 的 EXIF 方向会被应用，所以竖拍的照片按显示的样子报告尺寸。直接上传的文件在附加时分析。`width` 和 `height` 对应 Rails 的 `metadata[:width]` 和 `metadata[:height]`（不是图片时为 0）；`metadata` 是 JSON 文本。视频、音频和 PDF 不读取时长或页数。
- `User.with_attached_avatar`（以及 `with_attached_photos`，也可用于关系：`User.where(...).with_attached_photos`）多用一次查询就加载所有记录的附件和 blob，因此列出带头像的用户的页面不会每个用户查询一次。它在 [`includes`](associations.md#preloading-with-includes) 预加载的地方预加载；`includes(avatar_attachment: :blob)` 不被识别，请使用 `with_attached_*`。之后附加、赋值或清除会更新预加载的列表；`reload` 会丢弃它。
- （暂）不提供：每个附件单独的服务（`service:` 会被拒绝；所有 blob 由同一个服务保存）。签名 id 是本框架自己的，不是 Rails 的（Rails 生成的 URL 在这里无法解析）。迁移不给 `blob_id` 加外键；Rails 创建的外键会保留。
- [`cybertrain generate attachment`](advanced-tutorial.md#attachments) 仍然保留：它在模型的表上写五个列，以及归应用所有的代码。`Cybertrain::BlobStore.purge_orphans` 删除其记录不再引用的文件（[没有记录引用的文件](advanced-tutorial.md#files-no-record-refers-to)）。

## 图片变体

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

变体是附加图片的缩放副本，在其 URL 第一次被请求时由 [libvips](https://www.libvips.org/) 生成，并作为单独的 blob 保存；和 Rails 一样，记录在 Rails 的 `active_storage_variant_records` 表中，并带有 `image` 附件。之后的请求直接提供该 blob；清除原图会一并清除它的变体。

- 选项使用 Rails image_processing 的名称：`resize_to_limit: [w, h]`（缩小到框内，从不放大）、`resize_to_fit:`（适应框内，较小的图片会放大）、`resize_to_fill:`（铺满尺寸后在中心裁剪），每个变体只能用其中一个；以及 `format:`（`"png"`、`"jpg"`、`"webp"` 或 `"gif"`；否则沿用原图格式）。尺寸最大 10000。
- 只有处理变体的地方才需要 libvips，而且只需要库本身：`apt install libvips42t64`（Debian、Ubuntu）、`brew install vips`（macOS）。没有它应用也能构建和运行；此时处理变体会抛出 `Cybertrain::Storage::Error` 说明原因。库在其他位置时，在 config/app.rb 中写 `Cybertrain::Storage.libvips = "/opt/vips/lib/libvips.so.42"`。用 `cybertrain build --static` 构建的 Linux 二进制文件不能加载 libvips，因此无法生成变体（[静态二进制文件](how-it-works.md#static-binaries)）。
- 只有 PNG、JPEG、GIF 或 WebP 原图可以生成变体（`variable?`）；其他文件调用 `variant` 会抛出异常，其 URL 返回 404。超过 `Cybertrain::Storage.variant_max_pixels`（4000 万）像素的原图在解码前就会被拒绝。会应用 EXIF 方向并丢弃元数据，因此照片的位置信息不会进入变体。
- URL 是 Rails 的 representation 路径；variation key 带签名，因此客户端只能请求页面用到的尺寸。变体的提供方式与原图相同（使用 S3 时重定向到存储桶）。
- 不提供：命名变体（`has_one_attached :avatar do |a| ...`；调用 `variant` 的模型方法可以做到同样的事）、PDF 和视频的 `preview`、三种缩放和格式之外的变换。

## 兼容 S3 的存储

```ruby
# config/app.rb
require "cybertrain/storage/s3"

Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
  bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
# Cloudflare R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
# MinIO:         endpoint: "http://127.0.0.1:9000" (with c.http_allow_private = true)
```

这样 blob 就保存到兼容 S3 的存储桶（AWS S3、R2、MinIO）而不是磁盘；模型、视图和表都不需要其他改动。密钥是 `access_key_id:` 和 `secret_access_key:`，省略时使用 `AWS_ACCESS_KEY_ID`、`AWS_SECRET_ACCESS_KEY`（以及 `AWS_SESSION_TOKEN`）。对象只以 blob 的 key 命名，与 Rails 的 S3 服务相同；新的 blob 以服务名 `"amazon"` 写入（可用 `service_name:` 修改），因此 Rails 写入的存储桶和数据库可以原样读取。

- 请求使用 Signature Version 4 签名，并经过 [`Cybertrain::HttpClient`](external-services.md)，所以每次等待都有上限，除非开启 `c.http_allow_private`，否则私有地址会被拒绝。上传会发送 Content-MD5，因此存储会拒绝传输途中被改变的字节。
- `url_for(user.avatar)` 仍然给出 Rails 的重定向路径；应用对它返回 302，指向一个在 `url_expires_in:` 秒（300）内有效的预签名 GET，类型和 disposition 由存储发送。之后文件从存储桶的源提供。`/proxy/` 路径则像 Rails 的代理模式一样，经由应用发送字节。
- S3 拒绝的状态会抛出 `Cybertrain::Storage::Error`（操作、状态和 S3 的错误码）；网络失败会抛出 `Cybertrain::HttpClient::Error`。下载内容保存在内存中，最多 `max_body:`（100 MiB）。
- 不提供：Rails 的 `config/storage.yml`（服务在 config/app.rb 中用 Ruby 写）、镜像，以及公开（未签名）URL。

### 直接上传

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
# 控制器：字段中是 blob 的签名 id（JavaScript 关闭时是文件）
@user.avatar = params.nested(:user).attachable(:avatar)
@user.save
```

开启直接上传后，Rails 自己的 `@rails/activestorage` JavaScript 会在表单提交前把选中的文件发送到存储，表单只携带新 blob 的签名 id。端点与 Rails 相同：

- `POST /rails/active_storage/direct_uploads` 接收文件的名称、类型、大小和 MD5，创建 blob 行，并返回包含 `signed_id` 和字节发送地址的 blob JSON。它在会话和 CSRF 检查之后运行，因此请求需要页面的令牌（JavaScript 从 `csrf_meta_tags` 读取并发送）。没有文件名、大小不是整数或超过 `Cybertrain::Storage.direct_upload_max_bytes`（100 MiB）、或校验和不是 MD5 的描述会以 422 拒绝。
- 使用磁盘服务时，字节通过 PUT 发送到应用的 `/rails/active_storage/disk/<token>`，令牌为该 blob 签名，五分钟后过期。请求体的大小、MD5 和 Content-Type 必须与描述 blob 时一致（否则 422），并且必须在 `c.max_body_bytes`（或其路径在 `c.body_limits` 中的值）之内。保存的内容类型与表单上传一样，取字节所显示的类型。
- 使用 `S3Service` 时，浏览器用签名了长度、MD5 和类型的预签名 URL（在 `url_expires_in:` 期间有效）PUT 到存储桶，因此存储桶只接受这些字节。存储桶需要一条 CORS 规则，允许来自应用源的、带 `Content-Type` 和 `Content-MD5` 头的 PUT。
- `params.attachable(:avatar)` 返回上传的文件，或一个通过表单发送的签名 id 指向 blob 的文件；保存时附加它而不复制字节。无法验证的签名 id 会在保存时抛出 `Cybertrain::Storage::Error`。原样发回时（编辑表单），已附加的 blob 保持不变。
- 与路由始终存在的 Rails 不同，这些端点默认关闭：一旦开启，任何能打开表单的人都能创建 blob。表单从未提交的 blob 会一直保持未附加状态，直到被清除（[附加文件](#attached-files)介绍 `Cybertrain::Storage.purge_unattached`）。

## 文件专用的源

```ruby
# config/app.rb
Cybertrain.configure do |c|
  c.files_origin = "https://files.example-usercontent.com" if c.production?
end
```

用户上传的文件可以从同一个应用的第二个主机名提供。浏览器把不同的源隔开，所以即使某个文件被当作页面运行，那里也没有会话 cookie，也没有应用的页面。把 `c.files_origin` 或 `CYBERTRAIN_FILES_ORIGIN` 设为 `https://host` 或 `https://host:port`；不设置则一切不变。

- `url_for(user.avatar)` 和变体的 URL 保持不变，仍在应用的源上。应用对它们返回 302，指向 `<文件的源>/rails/active_storage/disk/<令牌>/<文件名>`：这个 URL 专为该文件签名，五分钟内有效；过期或被改动的 URL 得到 404。在有效期内，持有它的任何人都能打开文件。`/proxy/` 路径仍由应用发送字节。
- 在文件的主机名上，应用只回答对这些 URL 和健康检查路径的 GET 或 HEAD，其他一律 404：没有页面，没有静态文件，也没有会话。签名的 URL 在其他主机名上不起作用。请求日志把其中的令牌写成 `[FILTERED]`。
- 文件的响应头与不设置源时相同：类型由字节决定，只有 PNG、JPEG、GIF 或 WebP 内联显示，并带有 `nosniff` 和沙箱化的 Content-Security-Policy。
- 应用页面中的 `<img>` 和链接照常工作。有自己的[内容安全策略](requests.md#content-security-policy-force_ssl-and-hosts)的应用要把这个源加入 `img-src`（`p.img_src :self, "https://files.example-usercontent.com"`）。不发送 CORS 头，所以页面上的脚本读不到文件内容。
- 兼容 S3 的存储桶中的文件本来就从存储桶的源提供，直接上传仍然 PUT 到应用：两者都不使用这个设置。

[`cybertrain generate attachment`](advanced-tutorial.md#attachments) 的五列附件用 `send_blob` 发送文件。要从文件的源提供它，把该调用改为 `redirect_to_blob`：

```ruby
# app/controllers/articles_controller.rb
def cover
  redirect_to_blob @article.cover_key, filename: @article.cover_filename, content_type: @article.cover_content_type
end
```

谁能看到文件仍由动作决定，之后它重定向到签名的 URL。没有设置 `files_origin` 时，它像 `send_blob` 一样自己发送文件；没有文件的 key 在两种情况下都是 404，所以这个调用在开发环境中同样可用。

部署时，把第二个主机名指向同一台服务器，给它自己的证书，并在不改变 `Host` 头的情况下把请求交给应用：

```text
# Caddyfile
app.example.com, files.example-usercontent.com {
  reverse_proxy 127.0.0.1:3000
}
```

- 使用与应用分开注册的域名（`example-usercontent.com`），不要用应用的子域名：子域名是另一个源，但属于同一个站点，那里的页面可以为父域名设置 cookie。
- 应用只从 `Host` 读取主机名，从不读取 `X-Forwarded-Host`；Caddy 会保留它，nginx 需要 `proxy_set_header Host $host`。如果代理自己提供 `public/`，请不要对文件的主机名这样做。
- `CYBERTRAIN_HOSTS` 不需要列出文件的主机名，也不能列出：源使用应用自己的主机名时，启动会被拒绝。开启 `force_ssl` 时源必须是 `https`，对它的 http 请求与其他请求一样被重定向。
- 要在开发环境中试用，设置 `CYBERTRAIN_FILES_ORIGIN=http://127.0.0.1:3000`，并在 `http://localhost:3000` 打开应用。`cybertrain test` 中它不被设置，除非 `config/app.rb` 对它赋值。

## 富文本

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

`has_rich_text` 把 HTML 保存在 Rails 自己的表 `action_text_rich_texts` 中（每条记录每个名字一行），所以 Rails 的 Action Text 写入的数据库可以原样读取（[接管 Rails 创建的数据库](models.md#taking-over-a-database-rails-created)）。

- `article.content` 是一个 `Cybertrain::RichText`，在第一次使用时读取。用 `content=` 或通过 `new`、`update` 和 `assign_attributes` 赋值，在记录保存时、记录自身的行之后写入（验证失败时不写入）。destroy 会删除这些行。
- `<%= article.content %>` 用 Action Text 的允许列表（Rails 的安全标签和属性列表，加上 `figure` 和 `figcaption`）清理正文，放进 Rails 的 `<div class="trix-content">` 布局中输出；正文为空时什么也不输出。HTML 按浏览器发送的样子保存，每次显示时清理。
- `f.rich_text_area`（或 `f.rich_textarea`）写出 Action Text 的一对元素：保存已存 HTML 的 hidden input，以及绑定到它的 `<trix-editor>`。框架不附带 JavaScript；Trix 来自 import map（[import map](assets.md#the-import-map)），其样式表（`trix/dist/trix.css`）由应用自行添加。
- （暂）不提供：嵌入附件（粘贴到编辑器中的图片需要直接上传，因此不 pin `@rails/actiontext`）、`encrypted: true`、`store_if_blank: false`、`with_rich_text_*` 预加载，以及 `to_trix_html`。`to_plain_text` 把块的结尾和 `<br>` 变成换行，并解码常见的字符引用；它接近 Rails 的结果，但不完全相同。
